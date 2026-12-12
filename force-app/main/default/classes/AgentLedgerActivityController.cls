/**
 * AgentLedgerActivityController
 *
 * Data for the Agent Activity page: recent runs across the org, filtered by
 * status, integrity or agent. Runs with sharing: admins (AgentLedger Admin has
 * View All) see every run, other users their own.
 */
public with sharing class AgentLedgerActivityController {

    private static final Integer MAX_ROWS = 200;

    public class RunRow {
        @AuraEnabled public Id runId;
        @AuraEnabled public String name;
        @AuraEnabled public String agent;
        @AuraEnabled public String status;
        @AuraEnabled public String integrity;
        @AuraEnabled public String mode;
        @AuraEnabled public DateTime startTime;
        @AuraEnabled public DateTime lastActivity;
        @AuraEnabled public String startedBy;
        @AuraEnabled public Integer steps;
        @AuraEnabled public String relatedRecordId;
        @AuraEnabled public String relatedObject;
        /** The related record's name, when the user can see it. */
        @AuraEnabled public String relatedName;
        @AuraEnabled public String agentVersion;
    }

    /**
     * Whether the running user sees every run here: View All on Agent Runs
     * (AgentLedger Admin) or View All Data. Others see only runs they own, so
     * the page tells them where to find the rest.
     */
    @AuraEnabled(cacheable=true)
    public static Boolean seesAllRuns() {
        Id me = UserInfo.getUserId();
        try {
            if ([SELECT COUNT() FROM PermissionSetAssignment
                 WHERE AssigneeId = :me AND PermissionSet.PermissionsViewAllData = true] > 0) {
                return true;
            }
            return [SELECT COUNT() FROM PermissionSetAssignment
                    WHERE AssigneeId = :me AND PermissionSetId IN (
                        SELECT ParentId FROM ObjectPermissions
                        WHERE SobjectType = 'Agent_Audit_Session__c' AND PermissionsViewAllRecords = true)] > 0;
        } catch (Exception e) {
            return false; // cannot tell: show the note
        }
    }

    /**
     * @param status    Active, Closed or Incomplete; blank for all
     * @param integrity Verified, Tampered or Not_Checked; blank for all
     * @param agent     part of an Agent Id; blank for all
     * @param maxRows   at most 200
     */
    @AuraEnabled
    public static List<RunRow> getRuns(String status, String integrity, String agent, Integer maxRows) {
        Integer rowLimit = maxRows == null || maxRows <= 0 ? 50 : Math.min(maxRows, MAX_ROWS);
        List<String> filters = new List<String>();
        Map<String, Object> binds = new Map<String, Object>{ 'rowLimit' => rowLimit };
        if (status == AgentAuditRecorder.STATUS_CLOSED) {
            filters.add('Status__c IN (\'Closed\', \'Sealed\', \'Verified\', \'Tampered\')');
        } else if (String.isNotBlank(status)) {
            filters.add('Status__c = :status');
            binds.put('status', status);
        }
        if (integrity == 'Not_Checked') {
            filters.add('(Integrity__c = null OR Integrity__c = \'Not_Checked\')');
        } else if (String.isNotBlank(integrity)) {
            filters.add('Integrity__c = :integrity');
            binds.put('integrity', integrity);
        }
        if (String.isNotBlank(agent)) {
            filters.add('Agent_Id__c LIKE :agent');
            binds.put('agent', '%' + agent.trim() + '%');
        }
        String soql = 'SELECT Id, Name, Agent_Id__c, Status__c, Integrity__c, Mode__c, Start_Time__c, Last_Activity__c, '
            + 'Started_By__r.Name, Record_Count__c, Related_Record_Id__c, Related_Object__c, Agent_Version__c '
            + 'FROM Agent_Audit_Session__c'
            + (filters.isEmpty() ? '' : ' WHERE ' + String.join(filters, ' AND '))
            + ' ORDER BY Start_Time__c DESC LIMIT :rowLimit';

        List<RunRow> rows = new List<RunRow>();
        List<Agent_Audit_Session__c> runs = (List<Agent_Audit_Session__c>) Database.queryWithBinds(soql, binds, AccessLevel.SYSTEM_MODE);
        Map<Id, String> names = recordNames(runs);
        for (Agent_Audit_Session__c r : runs) {
            RunRow row = new RunRow();
            row.runId = r.Id;
            row.name = r.Name;
            row.agent = r.Agent_Id__c;
            row.status = AgentAuditRecorder.isClosed(r.Status__c) && r.Status__c != AgentAuditRecorder.STATUS_INCOMPLETE
                ? AgentAuditRecorder.STATUS_CLOSED : r.Status__c;
            row.integrity = r.Integrity__c == null || r.Integrity__c == 'Not_Checked' ? 'Not checked' : r.Integrity__c;
            row.mode = r.Mode__c == null ? 'Tamper-Evident' : r.Mode__c.replace('_', ' ');
            row.startTime = r.Start_Time__c;
            row.lastActivity = r.Last_Activity__c;
            row.startedBy = r.Started_By__r == null ? null : r.Started_By__r.Name;
            row.steps = r.Record_Count__c == null ? 0 : r.Record_Count__c.intValue();
            row.relatedRecordId = r.Related_Record_Id__c;
            row.relatedObject = r.Related_Object__c;
            row.relatedName = relatedId(r) == null ? null : names.get(relatedId(r));
            row.agentVersion = r.Agent_Version__c;
            rows.add(row);
        }
        return rows;
    }

    private static Id relatedId(Agent_Audit_Session__c run) {
        try {
            return String.isBlank(run.Related_Record_Id__c) ? null : Id.valueOf(run.Related_Record_Id__c);
        } catch (Exception e) {
            return null;
        }
    }

    /**
     * Names of the runs' related records, read as the user: a record the user
     * cannot see keeps showing its Id. One query per object type.
     */
    @TestVisible
    private static Map<Id, String> recordNames(List<Agent_Audit_Session__c> runs) {
        Map<Schema.SObjectType, Set<Id>> idsByType = new Map<Schema.SObjectType, Set<Id>>();
        for (Agent_Audit_Session__c r : runs) {
            Id recordId = relatedId(r);
            if (recordId == null) {
                continue;
            }
            Schema.SObjectType t = recordId.getSObjectType();
            if (!idsByType.containsKey(t)) {
                idsByType.put(t, new Set<Id>());
            }
            idsByType.get(t).add(recordId);
        }
        Map<Id, String> names = new Map<Id, String>();
        for (Schema.SObjectType t : idsByType.keySet()) {
            String nameField = nameFieldOf(t);
            if (nameField == null) {
                continue;
            }
            Boolean isCase = t == Case.SObjectType;
            Set<Id> ids = idsByType.get(t);
            String soql = 'SELECT Id, ' + nameField + (isCase ? ', Subject' : '') + ' FROM ' + t.getDescribe().getName()
                + ' WHERE Id IN :ids';
            try {
                for (SObject rec : Database.queryWithBinds(soql, new Map<String, Object>{ 'ids' => ids }, AccessLevel.USER_MODE)) {
                    String name = String.valueOf(rec.get(nameField));
                    if (isCase && rec.get('Subject') != null) {
                        name += ' ' + String.valueOf(rec.get('Subject'));
                    }
                    names.put(rec.Id, name);
                }
            } catch (Exception e) {
                // No access to the object or its name field: the Id is shown instead.
                continue;
            }
        }
        return names;
    }

    private static String nameFieldOf(Schema.SObjectType t) {
        for (Schema.SObjectField f : t.getDescribe().fields.getMap().values()) {
            Schema.DescribeFieldResult d = f.getDescribe();
            if (d.isNameField()) {
                return d.getName();
            }
        }
        return null;
    }
}
