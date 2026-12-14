/**
 * SealAgentLedgerSessionAction
 *
 * Invocable Action exposed to Agentforce and Flow. Seals an
 * AgentLedger session by computing its Merkle root. Once sealed,
 * no further actions can be recorded against the session. Call
 * this last, after all decisions and actions for the agent run
 * have been recorded, and before delivering the final response
 * to the user.
 *
 * Agents do not always pass the Session Id they were given: they
 * send an empty value, an Id of something else, or the Id of a run
 * that an earlier request already sealed. So:
 *  - an open run's Session Id seals that run;
 *  - otherwise, with an Agent Id, the agent's open run is sealed;
 *  - a run that is already sealed is reported as sealed (success);
 *  - with nothing to seal and no Session Id, it succeeds quietly
 *    (AgentLedger may be off, or no step was recorded);
 *  - a Session Id that is not a run, with no open run to fall back
 *    on, fails with an error that says what to pass.
 */
public with sharing class SealAgentLedgerSessionAction {

    public class Request {
        @InvocableVariable(label='Session Id' description='The Session Id returned by an earlier AgentLedger action in this run.' required=false)
        public String sessionId;

        @InvocableVariable(label='Agent Id' description='Optional. Your Agent Id. When the Session Id is missing or already sealed, your open run is sealed instead.' required=false)
        public String agentId;
    }

    public class Result {
        @InvocableVariable(label='Merkle Root' description='The computed Merkle root for the sealed session. A 64-character SHA-256 hex string.')
        public String merkleRoot;

        @InvocableVariable(label='Session Id' description='The run that was sealed.')
        public Id sessionId;

        @InvocableVariable(label='Success')
        public Boolean success;

        @InvocableVariable(label='Error Message')
        public String errorMessage;
    }

    @InvocableMethod(
        label='Seal AgentLedger Session'
        description='Seals the session and computes the Merkle root. Call this last, after all decisions and actions are recorded, before responding to the user.'
        category='AgentLedger'
    )
    public static List<Result> execute(List<Request> requests) {
        List<Result> results = new List<Result>();

        for (Request req : requests) {
            Result res = new Result();
            if (!AgentLedgerRuns.roomForStep(AgentLedgerRuns.NOTE_QUERIES, AgentLedgerRuns.NOTE_DML, requests.size() > 1)) {
                res.success = false;
                res.errorMessage = AgentLedgerRuns.NO_ROOM;
                results.add(res);
                continue;
            }
            try {
                AgentLedgerRuns.refuseReserved(req.agentId);
                Id given = AgentLedgerRuns.runIdOrNull(req.sessionId);
                List<Agent_Audit_Session__c> found = given == null
                    ? new List<Agent_Audit_Session__c>()
                    : [SELECT Id, Status__c, Merkle_Root__c FROM Agent_Audit_Session__c WHERE Id = :given LIMIT 1];
                Agent_Audit_Session__c run = found.isEmpty() ? null : found[0];

                if (run != null && run.Status__c == AgentAuditRecorder.STATUS_ACTIVE) {
                    res.merkleRoot = AgentAuditRecorder.sealSession(run.Id);
                    res.sessionId  = run.Id;
                    res.success    = true;
                    results.add(res);
                    continue;
                }

                Id open = AgentLedgerRuns.findOpen(req.agentId);
                if (open != null) {
                    res.merkleRoot = AgentAuditRecorder.sealSession(open);
                    res.sessionId  = open;
                    res.success    = true;
                } else if (run != null) {
                    // Already sealed (or closed after inactivity): nothing left to do.
                    res.merkleRoot = run.Merkle_Root__c;
                    res.sessionId  = run.Id;
                    res.success    = true;
                } else if (String.isBlank(req.sessionId)) {
                    // No run to close: AgentLedger is turned off, or no step was
                    // recorded. Succeed so the agent can finish; a run that was
                    // started but not closed is closed later and marked Incomplete.
                    res.success = true;
                } else {
                    res.success = false;
                    res.errorMessage = 'Session Id ' + req.sessionId.trim().left(40)
                        + ' is not an AgentLedger run. Pass the Session Id returned by an earlier AgentLedger action, or your Agent Id to seal your open run.';
                }
            } catch (Exception ex) {
                res.success = false;
                res.errorMessage = ex.getMessage();
            }
            results.add(res);
        }

        return results;
    }
}
