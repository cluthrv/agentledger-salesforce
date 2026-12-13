/**
 * AgentLedgerRecordSupport
 *
 * Shared by the recorded actions (Get, Update and Create Record
 * (AgentLedger)): field lookup and type conversion, reading and writing
 * business records with the running user's permissions, the privacy settings,
 * and the field-change list stored on an entry.
 */
public with sharing class AgentLedgerRecordSupport {

    public static final String NOT_STORED = '(not stored)';
    private static final Integer MAX_DEFAULT_FIELDS = 100;

    public class RecordException extends Exception {}

    /** One changed or written field, as stored in Field_Changes__c. */
    public class FieldChange {
        public String field;
        public String label;
        public String before;
        public String after;
        /** True when the field changed as a knock-on effect, not because it was asked for. */
        public Boolean automatic;
    }

    private static final Set<String> SYSTEM_FIELDS = new Set<String>{
        'id', 'createddate', 'createdbyid', 'lastmodifieddate', 'lastmodifiedbyid', 'systemmodstamp',
        'lastvieweddate', 'lastreferenceddate', 'lastactivitydate', 'isdeleted'
    };

    /**
     * The fields of an object, other than those named, that a change could set
     * and the running user can read: not formulas, auto-numbers, compound
     * fields, system fields or fields only Salesforce maintains.
     */
    public static List<Schema.DescribeFieldResult> otherSettableFields(Schema.DescribeSObjectResult d, Set<String> exclude) {
        Set<String> skip = new Set<String>();
        for (String s : exclude) {
            skip.add(s.toLowerCase());
        }
        List<Schema.DescribeFieldResult> out = new List<Schema.DescribeFieldResult>();
        for (Schema.SObjectField f : d.fields.getMap().values()) {
            Schema.DescribeFieldResult fd = f.getDescribe();
            String name = fd.getName().toLowerCase();
            if (skip.contains(name) || SYSTEM_FIELDS.contains(name) || !fd.isAccessible()
                    || fd.isCalculated() || fd.isAutoNumber()
                    || fd.getType() == Schema.DisplayType.ADDRESS || fd.getType() == Schema.DisplayType.LOCATION
                    || (!fd.isCreateable() && !fd.isUpdateable() && !fd.isPermissionable())) {
                continue;
            }
            out.add(fd);
        }
        return out;
    }

    /**
     * The agent's request as logged: its field values with the privacy
     * settings applied, so a "never store" value is not kept in the request
     * text either.
     */
    public static String loggableRequest(AgentLedgerSettings.Resolved settings, Schema.DescribeSObjectResult d, Map<String, Object> values) {
        Map<String, Object> out = new Map<String, Object>();
        for (String key : values.keySet()) {
            Schema.SObjectField f;
            Boolean ambiguous = false;
            try {
                f = resolveField(d, key);
            } catch (RecordException e) {
                ambiguous = true; // a label shared by several fields: store no value
            }
            String name = f == null ? key.trim() : f.getDescribe().getName();
            out.put(name, !ambiguous && mayStoreValue(settings, d.getName(), name) ? values.get(key) : NOT_STORED);
        }
        return 'Requested: ' + System.JSON.serialize(out);
    }

    /** The changes as stored in Field_Changes__c; "automatic" appears only on knock-on changes. */
    public static String serializeChanges(List<FieldChange> changes) {
        List<Map<String, Object>> out = new List<Map<String, Object>>();
        for (FieldChange c : changes) {
            Map<String, Object> m = new Map<String, Object>{
                'field' => c.field, 'label' => c.label, 'before' => c.before, 'after' => c.after
            };
            if (c.automatic == true) {
                m.put('automatic', true);
            }
            out.add(m);
        }
        String json = System.JSON.serialize(out);
        // Too big for the field: drop the longest values until it fits, so the JSON stays whole.
        while (json.length() > AgentAuditRecorder.LONG_TEXT) {
            Map<String, Object> longestChange;
            String longestKey;
            Integer longest = -1;
            for (Map<String, Object> m : out) {
                for (String k : new List<String>{ 'before', 'after' }) {
                    Object v = m.get(k);
                    Integer len = v instanceof String ? ((String) v).length() : 0;
                    if (len > longest && v != TOO_LONG) {
                        longest = len;
                        longestChange = m;
                        longestKey = k;
                    }
                }
            }
            if (longestChange == null || longest <= TOO_LONG.length()) {
                break;
            }
            longestChange.put(longestKey, TOO_LONG);
            json = System.JSON.serialize(out);
        }
        return json;
    }

    /** Stored instead of a value too long to fit in the log. */
    public static final String TOO_LONG = '(not stored: too long)';

    /** Stored instead of each value when a lookup names no fields: only the field names are kept. */
    public static final String NOT_STORED_UNNAMED = '(not stored: the lookup named no fields)';

    /**
     * Field values as a JSON object that fits in a long text field: the
     * longest values are replaced by a note until it fits, so it stays valid.
     */
    public static String serializeValuesWithin(Map<String, Object> values, Integer max) {
        String json = System.JSON.serialize(values);
        while (json.length() > max) {
            String longestKey;
            Integer longest = -1;
            for (String k : values.keySet()) {
                Object v = values.get(k);
                Integer len = v instanceof String ? ((String) v).length() : 0;
                if (len > longest && v != TOO_LONG) {
                    longest = len;
                    longestKey = k;
                }
            }
            if (longestKey == null || longest <= TOO_LONG.length()) {
                break;
            }
            values.put(longestKey, TOO_LONG);
            json = System.JSON.serialize(values);
        }
        return json;
    }

    /** Field values from the JSON object the agent passes, e.g. {"Status":"Escalated"}. */
    public static Map<String, Object> parseFieldValues(String json) {
        if (String.isBlank(json)) {
            throw new RecordException('Field Values is required, as a JSON object such as {"Status": "Escalated"}.');
        }
        Object parsed;
        try {
            parsed = System.JSON.deserializeUntyped(json);
        } catch (Exception e) {
            throw new RecordException('Field Values is not valid JSON: ' + e.getMessage());
        }
        if (!(parsed instanceof Map<String, Object>)) {
            throw new RecordException('Field Values must be a JSON object such as {"Status": "Escalated"}.');
        }
        return (Map<String, Object>) parsed;
    }

    /**
     * A field by API name or, since agents often use what they see on the page,
     * by label (case and spaces ignored). A label counts only when exactly one
     * field the running user can read has it. Null when nothing matches.
     */
    public static Schema.SObjectField resolveField(Schema.DescribeSObjectResult objectDescribe, String name) {
        if (String.isBlank(name)) {
            return null;
        }
        Map<String, Schema.SObjectField> fieldMap = objectDescribe.fields.getMap();
        Schema.SObjectField f = fieldMap.get(name.trim().toLowerCase());
        if (f != null) {
            return f;
        }
        String wanted = labelKey(name);
        List<Schema.SObjectField> byLabel = new List<Schema.SObjectField>();
        for (Schema.SObjectField candidate : fieldMap.values()) {
            Schema.DescribeFieldResult d = candidate.getDescribe();
            if (d.isAccessible() && labelKey(d.getLabel()) == wanted) {
                byLabel.add(candidate);
            }
        }
        if (byLabel.size() > 1) {
            List<String> names = new List<String>();
            for (Schema.SObjectField candidate : byLabel) {
                names.add(candidate.getDescribe().getName());
            }
            throw new RecordException('More than one ' + objectDescribe.getName() + ' field is labelled ' + name.trim()
                + ': use its API name (' + String.join(names, ', ') + ').');
        }
        return byLabel.isEmpty() ? null : byLabel[0];
    }

    private static String labelKey(String s) {
        return s == null ? '' : s.replaceAll('[\\s_]+', '').toLowerCase();
    }

    /** The message for a field name that matches no field. */
    public static String noSuchField(Schema.DescribeSObjectResult objectDescribe, String name) {
        return objectDescribe.getName() + ' has no field named ' + name.trim()
            + '. Use the field\'s API name or its label as shown on the page.';
    }

    /** Refuse a request that names the same field twice (for example by label and API name). */
    public static void refuseRepeat(List<Schema.DescribeFieldResult> already, Schema.DescribeFieldResult fd) {
        for (Schema.DescribeFieldResult other : already) {
            if (other.getName() == fd.getName()) {
                throw new RecordException(fd.getName() + ' is named more than once in Field Values.');
            }
        }
    }

    /**
     * Objects the record actions never create or change: AgentLedger's own
     * records, and the objects that give users access. An agent must not be
     * able to grant itself or anyone else a permission set (such as
     * AgentLedger Tamper Testing), even when it runs as an admin.
     */
    @TestVisible
    private static final Set<String> REFUSED_OBJECTS = new Set<String>{
        'agent_audit_record__c', 'agent_audit_session__c', 'agent_instructions_snapshot__c',
        'permissionset', 'permissionsetassignment', 'permissionsetgroup', 'permissionsetgroupcomponent',
        'permissionsetlicenseassign', 'mutingpermissionset', 'objectpermissions', 'fieldpermissions',
        'setupentityaccess', 'permissionsettabsetting', 'user', 'userrole', 'profile', 'group',
        'groupmember', 'userpackagelicense', 'userterritory2association'
    };

    /** Refuses AgentLedger's own objects and the objects that control user access. */
    public static void refuseProtectedObject(Schema.DescribeSObjectResult objectDescribe) {
        if (REFUSED_OBJECTS.contains(objectDescribe.getName().toLowerCase())) {
            throw new RecordException(objectDescribe.getLabel() + ' records cannot be created or changed with '
                + 'AgentLedger actions: they are AgentLedger\'s own records or control what users can access.');
        }
    }

    /**
     * The message to show for a failed insert or update: a validation rule's or
     * field's own message rather than Salesforce's "Update failed. First
     * exception on row 0..." wrapper, and never a whole oversized value.
     */
    public static String failureMessage(Exception e) {
        if (e instanceof DmlException && ((DmlException) e).getNumDml() > 0) {
            DmlException d = (DmlException) e;
            String msg = d.getDmlMessage(0);
            List<String> fieldNames = d.getDmlFieldNames(0);
            if (d.getDmlType(0) == StatusCode.STRING_TOO_LONG) {
                msg = 'A value is longer than the field allows' + (fieldNames.isEmpty() ? '' : ' (' + String.join(fieldNames, ', ') + ')') + '.';
            } else if (!fieldNames.isEmpty() && msg != null && !msg.contains(fieldNames[0])) {
                msg += ' (' + String.join(fieldNames, ', ') + ')';
            }
            return String.isBlank(msg) ? e.getMessage().left(500) : msg.left(500);
        }
        return e.getMessage().left(1000);
    }

    /** The describe of a field the running user may write, or an exception saying why not. */
    public static Schema.DescribeFieldResult writableField(Schema.DescribeSObjectResult objectDescribe, String fieldName, Boolean forCreate) {
        Schema.SObjectField f = resolveField(objectDescribe, fieldName);
        if (f == null) {
            throw new RecordException(noSuchField(objectDescribe, fieldName));
        }
        Schema.DescribeFieldResult d = f.getDescribe();
        if (forCreate ? !d.isCreateable() : !d.isUpdateable()) {
            throw new RecordException('You cannot ' + (forCreate ? 'set' : 'change') + ' ' + objectDescribe.getName() + '.' + d.getName() + '.');
        }
        return d;
    }

    /** Convert a JSON value to the field's Apex type. */
    public static Object coerce(Schema.DescribeFieldResult d, Object value) {
        if (value == null || (value instanceof String && String.isBlank((String) value))) {
            return null;
        }
        String s = String.valueOf(value).trim();
        if (d.getType() == Schema.DisplayType.PICKLIST) {
            return picklistValue(d, s);
        }
        if (d.getType() == Schema.DisplayType.MULTIPICKLIST) {
            List<String> chosen = new List<String>();
            for (String part : s.split(';')) {
                if (String.isNotBlank(part)) {
                    chosen.add(picklistValue(d, part.trim()));
                }
            }
            return chosen.isEmpty() ? null : String.join(chosen, ';');
        }
        try {
            switch on d.getType() {
                when BOOLEAN {
                    if (value instanceof Boolean) {
                        return value;
                    }
                    if (s.equalsIgnoreCase('true') || s.equalsIgnoreCase('false')) {
                        return Boolean.valueOf(s);
                    }
                    throw new RecordException('not true or false');
                }
                when INTEGER {
                    return Integer.valueOf(s);
                }
                when LONG {
                    return Long.valueOf(s);
                }
                when DOUBLE, CURRENCY, PERCENT {
                    return Decimal.valueOf(s);
                }
                when DATE {
                    return Date.valueOf(s.left(10));
                }
                when DATETIME {
                    return (DateTime) System.JSON.deserialize('"' + s + '"', DateTime.class);
                }
                when REFERENCE, ID {
                    return Id.valueOf(s);
                }
                when else {
                    return s;
                }
            }
        } catch (Exception e) {
            throw new RecordException('"' + s + '" is not a valid value for ' + d.getName() + ' (' + String.valueOf(d.getType()) + ').');
        }
    }

    private static final Integer MAX_LISTED_VALUES = 25;

    /**
     * The API value of an active picklist value, named by its API value or its
     * label (case ignored). Salesforce accepts any text in a picklist that is
     * not restricted, so this refuses values the field does not offer.
     */
    @TestVisible
    private static String picklistValue(Schema.DescribeFieldResult d, String given) {
        List<String> labels = new List<String>();
        for (Schema.PicklistEntry e : d.getPicklistValues()) {
            if (!e.isActive()) {
                continue;
            }
            if (e.getValue().equalsIgnoreCase(given) || (e.getLabel() != null && e.getLabel().equalsIgnoreCase(given))) {
                return e.getValue();
            }
            labels.add(e.getLabel());
        }
        String listed = String.join(firstOf(labels, MAX_LISTED_VALUES), ', ')
            + (labels.size() > MAX_LISTED_VALUES ? ' and ' + (labels.size() - MAX_LISTED_VALUES) + ' more' : '');
        throw new RecordException(given + ' is not a valid value for ' + d.getLabel() + '.'
            + (labels.isEmpty() ? '' : ' Valid values: ' + listed + '.'));
    }

    private static List<String> firstOf(List<String> items, Integer count) {
        List<String> out = new List<String>();
        for (Integer i = 0; i < count && i < items.size(); i++) {
            out.add(items[i]);
        }
        return out;
    }

    /**
     * A field value as text for the log, using the field's type: a date as
     * yyyy-MM-dd (Apex reports a Date as instanceof DateTime, so the value
     * alone is not enough), and a number rounded to the field's scale.
     */
    public static String format(Object value, Schema.DescribeFieldResult d) {
        if (value == null || d == null) {
            return format(value);
        }
        try {
            Schema.DisplayType t = d.getType();
            if (t == Schema.DisplayType.DATE) {
                Date day = (Date) value;
                return String.valueOf(day.year()) + '-' + String.valueOf(day.month()).leftPad(2, '0')
                    + '-' + String.valueOf(day.day()).leftPad(2, '0');
            }
            if (t == Schema.DisplayType.CURRENCY || t == Schema.DisplayType.DOUBLE || t == Schema.DisplayType.PERCENT
                    || t == Schema.DisplayType.INTEGER || t == Schema.DisplayType.LONG) {
                Decimal n = Decimal.valueOf(String.valueOf(value));
                Integer scale = d.getScale();
                if (scale != null && scale >= 0) {
                    n = n.setScale(scale, System.RoundingMode.HALF_UP);
                }
                return n.stripTrailingZeros().toPlainString();
            }
        } catch (Exception e) {
            // Not the type the describe says (e.g. a history value): fall back below.
        }
        return format(value);
    }

    /** A field value as text for the log, when the field is not known. */
    public static String format(Object value) {
        if (value == null) {
            return null;
        }
        if (value instanceof DateTime) {
            return ((DateTime) value).formatGmt('yyyy-MM-dd\'T\'HH:mm:ss.SSS\'Z\'');
        }
        if (value instanceof Date) {
            return String.valueOf((Date) value);
        }
        if (value instanceof Decimal) {
            return ((Decimal) value).stripTrailingZeros().toPlainString();
        }
        return String.valueOf(value);
    }

    /** The object's name field (Name, CaseNumber, Subject...), or null. */
    public static String nameField(Schema.DescribeSObjectResult objectDescribe) {
        for (Schema.SObjectField f : objectDescribe.fields.getMap().values()) {
            Schema.DescribeFieldResult d = f.getDescribe();
            if (d.isNameField()) {
                return d.getName();
            }
        }
        return null;
    }

    /** Fields to read when the agent names none: accessible fields, up to a limit. */
    public static List<String> defaultReadFields(Schema.DescribeSObjectResult objectDescribe) {
        List<String> names = new List<String>();
        for (Schema.SObjectField f : objectDescribe.fields.getMap().values()) {
            Schema.DescribeFieldResult d = f.getDescribe();
            if (d.isAccessible() && d.getType() != Schema.DisplayType.ADDRESS && d.getType() != Schema.DisplayType.LOCATION
                && d.getType() != Schema.DisplayType.BASE64) {
                names.add(d.getName());
                if (names.size() >= MAX_DEFAULT_FIELDS) {
                    break;
                }
            }
        }
        return names;
    }

    /** Read fields of one record with the running user's permissions. */
    public static SObject readRecord(Id recordId, Set<String> fields) {
        Schema.DescribeSObjectResult d = recordId.getSObjectType().getDescribe();
        Set<String> selected = new Set<String>{ 'Id' };
        selected.addAll(fields);
        String soql = 'SELECT ' + String.join(new List<String>(selected), ', ') + ' FROM ' + d.getName() + ' WHERE Id = :recordId';
        List<SObject> rows = Database.queryWithBinds(soql, new Map<String, Object>{ 'recordId' => recordId }, AccessLevel.USER_MODE);
        if (rows.isEmpty()) {
            throw new RecordException('Record ' + recordId + ' was not found, or you do not have access to it.');
        }
        return rows[0];
    }

    /** The record's display name, e.g. "Case 00001027". */
    public static String displayName(SObject record, Schema.DescribeSObjectResult d) {
        String nf = nameField(d);
        Object name = null;
        if (nf != null) {
            try {
                name = record.get(nf);
            } catch (SObjectException e) {
                name = null;
            }
        }
        return d.getLabel() + ' ' + (name != null ? String.valueOf(name) : String.valueOf(record.Id));
    }

    /** Whether a field's values may be stored in the log under the privacy settings. */
    public static Boolean mayStoreValue(AgentLedgerSettings.Resolved settings, String objectName, String fieldName) {
        if (!settings.storeFieldValues) {
            return false;
        }
        String key = (objectName + '.' + fieldName).toLowerCase();
        for (String never : settings.neverStoreFields) {
            if (never.toLowerCase() == key) {
                return false;
            }
        }
        return true;
    }

    public static FieldChange change(AgentLedgerSettings.Resolved settings, String objectName,
                                     Schema.DescribeFieldResult d, Object before, Object after) {
        FieldChange c = new FieldChange();
        c.field = d.getName();
        c.label = d.getLabel();
        Boolean store = mayStoreValue(settings, objectName, d.getName());
        c.before = store ? format(before, d) : NOT_STORED;
        c.after = store ? format(after, d) : NOT_STORED;
        return c;
    }

    /** Field values for the log, with the privacy settings applied. */
    public static Map<String, Object> loggableValues(AgentLedgerSettings.Resolved settings, String objectName,
                                                     SObject record, List<String> fields) {
        Map<String, Object> out = new Map<String, Object>();
        Map<String, Schema.SObjectField> fieldMap = record.getSObjectType().getDescribe().fields.getMap();
        for (String f : fields) {
            Object v;
            try {
                v = record.get(f);
            } catch (SObjectException e) {
                continue;
            }
            Schema.SObjectField field = fieldMap.get(f.toLowerCase());
            out.put(f, mayStoreValue(settings, objectName, f)
                ? format(v, field == null ? null : field.getDescribe()) : NOT_STORED);
        }
        return out;
    }

    /** "Status: New → Escalated; Priority: High" style summary of changes. */
    public static String describeChanges(List<FieldChange> changes) {
        List<String> parts = new List<String>();
        for (FieldChange c : changes) {
            parts.add(c.label + ': ' + (c.before == null ? '(blank)' : c.before) + ' → ' + (c.after == null ? '(blank)' : c.after)
                + (c.automatic == true ? ' (set automatically)' : ''));
        }
        return String.join(parts, '; ');
    }

    /** Text cut to a field length. */
    public static String fit(String s, Integer length) {
        return s == null || s.length() <= length ? s : s.left(length - 1) + '…';
    }

    /** What an action that failed was asked to do, for its Error entry. */
    public class Failure {
        public String sessionId;
        public String agentId;
        public String recordId;
        public String objectName;
        public String action;     // e.g. 'Get Record'
        public String reasoning;
        public String requested;  // already filtered by the privacy settings
        public String message;
    }

    /**
     * Logs an AgentLedger action that failed as an Error entry in the agent's
     * run, so a failed read or change shows on the record. Call it after any
     * rollback. Never throws: the action's own error is what the agent gets.
     * The error text is kept only when field values may be stored, because a
     * Salesforce error can quote a value.
     */
    public static void logFailure(Failure f) {
        try {
            if (String.isBlank(f.agentId)) {
                return;
            }
            String related = null;
            try {
                related = String.isBlank(f.recordId) ? null : String.valueOf(Id.valueOf(AgentAuditRecorder.normalizeId(f.recordId)));
            } catch (Exception badId) {
                related = null;
            }
            Id runId = AgentLedgerRuns.resolve(f.sessionId, f.agentId, related);
            if (runId == null) {
                return; // AgentLedger is turned off for this agent
            }
            AgentLedgerSettings.Resolved settings = AgentLedgerSettings.forAgent(f.agentId);
            Boolean keepText = settings.storeFieldValues && settings.neverStoreFields.isEmpty();
            String message = keepText ? f.message : '(error text not stored, because this agent does not store all field values)';
            AgentAuditRecorder.EntryInput entry = new AgentAuditRecorder.EntryInput();
            entry.agentId = f.agentId;
            entry.actionType = 'Error';
            entry.captureMethod = 'Recorded_Action';
            entry.reasoning = String.isNotBlank(f.reasoning) ? f.reasoning : f.action + ' failed.';
            entry.targetRecordId = related;
            entry.targetObject = String.isNotBlank(f.objectName) || related == null
                ? f.objectName
                : Id.valueOf(related).getSObjectType().getDescribe().getName();
            entry.inputContext = f.requested;
            entry.outputResult = 'Failed: ' + message;
            entry.summary = fit(f.action + ' failed: ' + message, 255);
            AgentAuditRecorder.recordEntry(runId, entry);
        } catch (Exception logError) {
            return;
        }
    }
}
