/**
 * GetRecordAgentLedgerAction
 *
 * Agent action "Get Record (AgentLedger)": reads fields of any record with the
 * running user's permissions and logs what the agent looked at.
 */
public with sharing class GetRecordAgentLedgerAction {

    public class Request {
        @InvocableVariable(label='Record Id' description='Id of the record to read.' required=true)
        public String recordId;

        @InvocableVariable(label='Fields' description='The fields to read, comma-separated: API names or labels, e.g. "Status, Priority, Subject". Only named fields keep their values in the log; when blank, all accessible fields (up to 100) are read but only their names are logged.' required=false)
        public String fields;

        @InvocableVariable(label='Agent Id' description='The agent\'s identifier, the same in every AgentLedger action of this agent.' required=true)
        public String agentId;

        @InvocableVariable(label='Reasoning' description='Optional. Why the agent is looking at this record.' required=false)
        public String reasoning;

        @InvocableVariable(label='Session Id' description='Optional. The Session Id returned by an earlier AgentLedger action. When blank, sealed or not a run of this agent, the agent\'s open run is used, or a new one is started.' required=false)
        public String sessionId;
    }

    public class Result {
        @InvocableVariable(label='Success') public Boolean success;
        @InvocableVariable(label='Error Message') public String errorMessage;
        @InvocableVariable(label='Record' description='The field values, as a JSON object.') public String recordJson;
        @InvocableVariable(label='Session Id' description='The run the lookup was logged in.') public Id sessionId;
    }

    @InvocableMethod(
        label='Get Record (AgentLedger)'
        description='Reads fields of a record and logs the lookup in the AgentLedger activity log.'
        category='AgentLedger'
    )
    public static List<Result> execute(List<Request> requests) {
        List<Result> results = new List<Result>();
        for (Request req : requests) {
            Result res = new Result();
            if (!AgentLedgerRuns.roomForStep(AgentLedgerRuns.READ_QUERIES, AgentLedgerRuns.READ_DML, requests.size() > 1)) {
                res.success = false;
                res.errorMessage = AgentLedgerRuns.NO_ROOM;
                results.add(res);
                continue;
            }
            try {
                AgentLedgerRuns.refuseReserved(req.agentId);
                Id recordId = Id.valueOf(AgentAuditRecorder.normalizeId(req.recordId));
                Schema.DescribeSObjectResult d = recordId.getSObjectType().getDescribe();

                List<String> fieldNames = new List<String>();
                if (String.isBlank(req.fields)) {
                    fieldNames = AgentLedgerRecordSupport.defaultReadFields(d);
                } else {
                    // Comma-separated, so labels such as "Close Date" work; a
                    // space-separated list of API names is still accepted.
                    for (String part : req.fields.split('[,;\\n]+')) {
                        if (String.isBlank(part)) {
                            continue;
                        }
                        Schema.SObjectField field = AgentLedgerRecordSupport.resolveField(d, part);
                        if (field != null) {
                            addOnce(fieldNames, field.getDescribe().getName());
                            continue;
                        }
                        List<String> found = new List<String>();
                        List<String> unknown = new List<String>();
                        for (String f : part.trim().split('\\s+')) {
                            Schema.SObjectField single = AgentLedgerRecordSupport.resolveField(d, f);
                            if (single == null) {
                                unknown.add(f);
                            } else {
                                found.add(single.getDescribe().getName());
                            }
                        }
                        if (!unknown.isEmpty()) {
                            // Nothing matched: the whole phrase was meant as one name.
                            throw new AgentLedgerRecordSupport.RecordException(
                                AgentLedgerRecordSupport.noSuchField(d, found.isEmpty() ? part : unknown[0]));
                        }
                        for (String n : found) {
                            addOnce(fieldNames, n);
                        }
                    }
                }
                String nameField = AgentLedgerRecordSupport.nameField(d);
                Set<String> toRead = new Set<String>(fieldNames);
                if (nameField != null) {
                    toRead.add(nameField);
                }
                SObject record = AgentLedgerRecordSupport.readRecord(recordId, toRead);

                Map<String, Object> values = new Map<String, Object>();
                Map<String, Schema.SObjectField> fieldMap = d.fields.getMap();
                for (String f : fieldNames) {
                    Schema.SObjectField field = fieldMap.get(f.toLowerCase());
                    values.put(f, AgentLedgerRecordSupport.format(record.get(f), field == null ? null : field.getDescribe()));
                }
                res.recordJson = System.JSON.serialize(values);
                res.success = true;

                Id runId = AgentLedgerRuns.resolve(req.sessionId, req.agentId, req.recordId);
                if (runId != null) {
                    AgentLedgerSettings.Resolved settings = AgentLedgerSettings.forAgent(req.agentId);
                    AgentAuditRecorder.EntryInput entry = new AgentAuditRecorder.EntryInput();
                    entry.agentId = req.agentId;
                    entry.actionType = 'Query';
                    entry.captureMethod = 'Recorded_Action';
                    entry.reasoning = String.isNotBlank(req.reasoning) ? req.reasoning : 'Looked up the record.';
                    entry.targetRecordId = req.recordId;
                    entry.targetObject = d.getName();
                    Boolean named = String.isNotBlank(req.fields);
                    entry.inputContext = named
                        ? 'Fields: ' + String.join(fieldNames, ', ')
                        : 'Fields: all accessible (' + fieldNames.size() + '), values not stored';
                    Map<String, Object> logged = AgentLedgerRecordSupport.loggableValues(settings, d.getName(), record, fieldNames);
                    if (!named) {
                        // A lookup of every field keeps only the names: values are stored only for fields the agent names.
                        for (String f : logged.keySet()) {
                            logged.put(f, AgentLedgerRecordSupport.NOT_STORED_UNNAMED);
                        }
                    }
                    entry.outputResult = AgentLedgerRecordSupport.serializeValuesWithin(logged, AgentAuditRecorder.LONG_TEXT);
                    entry.summary = AgentLedgerRecordSupport.fit('Looked up ' + AgentLedgerRecordSupport.displayName(record, d), 255);
                    AgentAuditRecorder.recordEntry(runId, entry);
                    res.sessionId = runId;
                }
            } catch (Exception e) {
                res.success = false;
                res.errorMessage = e.getMessage();
                AgentLedgerRecordSupport.Failure f = new AgentLedgerRecordSupport.Failure();
                f.sessionId = req.sessionId;
                f.agentId = req.agentId;
                f.recordId = req.recordId;
                f.action = 'Get Record';
                f.reasoning = req.reasoning;
                f.requested = String.isBlank(req.fields) ? 'Fields: all accessible' : 'Fields: ' + req.fields;
                f.message = e.getMessage();
                AgentLedgerRecordSupport.logFailure(f);
            }
            results.add(res);
        }
        return results;
    }

    private static void addOnce(List<String> names, String name) {
        if (!names.contains(name)) {
            names.add(name);
        }
    }
}
