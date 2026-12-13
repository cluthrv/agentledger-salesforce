/**
 * AgentLedgerRuns
 *
 * Automatic runs: an AgentLedger action that is not given a Session Id uses
 * the agent's open run for the current user (and the same related record,
 * when one is given), or starts a new one. Agents therefore do not have to
 * call Start, and a run that is never closed is closed later by
 * AgentLedgerAutoClose and marked Incomplete.
 */
public with sharing class AgentLedgerRuns {

    /**
     * The open run to record into, or null when AgentLedger is turned off for
     * the whole org. Turning one agent off only stops the change detector for
     * it: an agent that calls AgentLedger's own actions is always recorded, so
     * passing another agent's Agent Id can never switch logging off.
     *
     * @param agentId         the agent's Agent Id
     * @param relatedRecordId the record the step is about; may be blank
     */
    public static Id findOrStart(String agentId, String relatedRecordId) {
        refuseReserved(agentId);
        if (!AgentLedgerSettings.orgDefault().enabled) {
            return null;
        }
        AgentLedgerSettings.Resolved settings = AgentLedgerSettings.forAgent(agentId);
        String related = AgentAuditRecorder.normalizeId(relatedRecordId);
        DateTime activeSince = DateTime.now().addMinutes(-settings.autoCloseMinutes);
        Id me = UserInfo.getUserId();

        List<Agent_Audit_Session__c> open = related == null
            ? [SELECT Id FROM Agent_Audit_Session__c
               WHERE Status__c = :AgentAuditRecorder.STATUS_ACTIVE AND Agent_Id__c = :agentId
                 AND Started_By__c = :me AND Last_Activity__c >= :activeSince
               ORDER BY Last_Activity__c DESC LIMIT 1]
            : [SELECT Id FROM Agent_Audit_Session__c
               WHERE Status__c = :AgentAuditRecorder.STATUS_ACTIVE AND Agent_Id__c = :agentId
                 AND Started_By__c = :me AND Related_Record_Id__c = :related AND Last_Activity__c >= :activeSince
               ORDER BY Last_Activity__c DESC LIMIT 1];
        if (!open.isEmpty()) {
            return open[0].Id;
        }
        return AgentAuditRecorder.startSession(agentId, related, 'agentforce');
    }

    /**
     * The agent's most recent open run for the current user, or null when it
     * has none (or AgentLedger is turned off). Never starts a run.
     */
    public static Id findOpen(String agentId) {
        if (String.isBlank(agentId) || !AgentLedgerSettings.orgDefault().enabled) {
            return null;
        }
        AgentLedgerSettings.Resolved settings = AgentLedgerSettings.forAgent(agentId);
        DateTime activeSince = DateTime.now().addMinutes(-settings.autoCloseMinutes);
        Id me = UserInfo.getUserId();
        List<Agent_Audit_Session__c> open = [SELECT Id FROM Agent_Audit_Session__c
            WHERE Status__c = :AgentAuditRecorder.STATUS_ACTIVE AND Agent_Id__c = :agentId.trim()
              AND Started_By__c = :me AND Last_Activity__c >= :activeSince
            ORDER BY Last_Activity__c DESC LIMIT 1];
        return open.isEmpty() ? null : open[0].Id;
    }

    /**
     * A Session Id as the agent sent it: the run's record Id, or null when it
     * is blank or is not the Id of an AgentLedger run. Planners sometimes send
     * an empty string or an invented value for an optional input; those are
     * treated as "no Session Id", never as an error.
     */
    public static Id runIdOrNull(String value) {
        if (String.isBlank(value)) {
            return null;
        }
        try {
            Id candidate = Id.valueOf(value.trim());
            return candidate.getSObjectType() == Agent_Audit_Session__c.SObjectType ? candidate : null;
        } catch (Exception e) {
            return null;
        }
    }

    /**
     * The given Session Id when it is an open run of the same agent, started by
     * the current user; otherwise the agent's open run, as when no Session Id
     * is given. A Session Id never lets one agent write into another's run.
     */
    public static Id resolve(String sessionText, String agentId, String relatedRecordId) {
        refuseReserved(agentId);
        if (String.isBlank(sessionText)) {
            return findOrStart(agentId, relatedRecordId);
        }
        Id sessionId = runIdOrNull(sessionText);
        if (sessionId != null) {
            String key = sessionId + '|' + (agentId == null ? '' : agentId.trim().toLowerCase());
            Boolean usable = usableRuns.get(key);
            if (usable == null) {
                Id me = UserInfo.getUserId();
                List<Agent_Audit_Session__c> given = [SELECT Agent_Id__c FROM Agent_Audit_Session__c
                                                      WHERE Id = :sessionId AND Status__c = :AgentAuditRecorder.STATUS_ACTIVE
                                                        AND Started_By__c = :me LIMIT 1];
                usable = !given.isEmpty() && sameAgent(given[0].Agent_Id__c, agentId);
                // Agent and starter never change, so one check per transaction is enough.
                usableRuns.put(key, usable);
            }
            if (usable) {
                return sessionId;
            }
        }
        // Not usable (sealed, another agent's, someone else's, or not a run
        // Id at all): the step goes to the agent's open run, and its entry says so.
        Id runId = findOrStart(agentId, relatedRecordId);
        if (runId != null) {
            rejectedSessions.put(runId, sessionText.trim().left(40));
        }
        return runId;
    }

    private static Map<Id, String> rejectedSessions = new Map<Id, String>();

    /**
     * A note for the next entry in this run when the agent passed a Session Id
     * that could not be used, or null. Taken once.
     */
    public static String takeRejectedNote(Id runId) {
        String rejected = rejectedSessions.remove(runId);
        return rejected == null ? null
            : 'Session Id ' + rejected + ' was given but is not an open run of this agent started by this user (it may already be sealed), so this step was recorded here.';
    }

    private static Map<String, Boolean> usableRuns = new Map<String, Boolean>();

    @TestVisible
    private static Boolean sameAgent(String a, String b) {
        return String.isNotBlank(a) && String.isNotBlank(b) && a.trim().equalsIgnoreCase(b.trim());
    }

    /** The sample's Agent Id belongs to AgentLedger: an agent may not use it. */
    public static void refuseReserved(String agentId) {
        if (agentId != null && agentId.trim().equalsIgnoreCase(AgentLedgerSample.AGENT_ID)) {
            throw new ReservedAgentIdException('The Agent Id ' + AgentLedgerSample.AGENT_ID
                + ' is reserved for the AgentLedger sample run. Use your agent\'s own Agent Id.');
        }
    }

    public class ReservedAgentIdException extends Exception {}
}
