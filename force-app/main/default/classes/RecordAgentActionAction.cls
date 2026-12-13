/**
 * RecordAgentActionAction
 *
 * Invocable Action exposed to Agentforce and Flow. Records a single
 * agent step within an existing AgentLedger session — a Query, a
 * Decision, a Calculation, a Create, an Update, a Validation, an
 * Escalation, a Tool_Call, or a Delete. Call this once for every
 * meaningful step the agent takes while working through its task.
 *
 * The actionType value drives the colored badge and grouping shown
 * in the AgentLedger Audit Trail component on the record page.
 */
public with sharing class RecordAgentActionAction {

    public class Request {
        @InvocableVariable(label='Session Id' description='Optional. The Session Id returned by an earlier AgentLedger action. When blank, sealed or not a run of this agent, the agent\'s open run is used, or a new one is started.' required=false)
        public String sessionId;

        @InvocableVariable(label='Related Record Id' description='Optional. The record this step is about, used to find or start the run when no Session Id is given.' required=false)
        public String relatedRecordId;

        @InvocableVariable(label='Policy Reference' description='Optional. The policy or rule this step applied, e.g. "Escalation Policy v3, rule 2".' required=false)
        public String policyReference;

        @InvocableVariable(label='Agent Id' description='The agent\'s identifier, the same in every AgentLedger action of this agent.' required=true)
        public String agentId;

        @InvocableVariable(label='Action Type' description='One of: Recommendation, Decision, Human_Response, Query, Validation, Calculation, Create, Update, Data_Change, Escalation, Tool_Call, Delete, Error.' required=true)
        public String actionType;

        @InvocableVariable(label='Input Context' description='What the agent evaluated. Plain text or JSON summary of the inputs considered for this step.' required=false)
        public String inputContext;

        @InvocableVariable(label='Output Result' description='What the agent produced, decided, or returned for this step.' required=false)
        public String outputResult;

        @InvocableVariable(label='Reasoning' description='Why the agent took this step. Human-readable explanation, shown directly in the audit trail timeline.' required=true)
        public String reasoning;
    }

    public class Result {
        @InvocableVariable(label='Session Id' description='The run this step was recorded in. Pass it to later AgentLedger actions and to Seal AgentLedger Session.')
        public Id sessionId;

        @InvocableVariable(label='Audit Record Id')
        public Id auditRecordId;

        @InvocableVariable(label='Record Hash')
        public String recordHash;

        @InvocableVariable(label='Sequence Number')
        public Integer sequenceNumber;

        @InvocableVariable(label='Success')
        public Boolean success;

        @InvocableVariable(label='Error Message')
        public String errorMessage;
    }

    private static final Set<String> VALID_ACTION_TYPES = new Set<String>{
        'Query', 'Validation', 'Decision', 'Calculation',
        'Create', 'Update', 'Escalation', 'Tool_Call', 'Delete',
        'Recommendation', 'Data_Change', 'Human_Response', 'Error'
    };

    @InvocableMethod(
        label='Record Agent Action (AgentLedger)'
        description='For the agent itself, not a task to offer users: records one step the agent took (a check, a decision, a recommendation, an escalation) in the AgentLedger activity log.'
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
                if (String.isBlank(req.agentId)) {
                    res.success = false;
                    res.errorMessage = 'Agent Id is required.';
                    results.add(res);
                    continue;
                }
                if (String.isBlank(req.actionType) || !VALID_ACTION_TYPES.contains(req.actionType)) {
                    res.success = false;
                    res.errorMessage = 'Action Type must be one of: ' +
                        String.join(new List<String>(VALID_ACTION_TYPES), ', ');
                    results.add(res);
                    continue;
                }
                if (String.isBlank(req.reasoning)) {
                    res.success = false;
                    res.errorMessage = 'Reasoning is required.';
                    results.add(res);
                    continue;
                }

                Id runId = AgentLedgerRuns.resolve(req.sessionId, req.agentId, req.relatedRecordId);
                if (runId == null) {
                    // AgentLedger is turned off for this agent: nothing to record.
                    res.success = true;
                    results.add(res);
                    continue;
                }

                AgentAuditRecorder.EntryInput entry = new AgentAuditRecorder.EntryInput();
                entry.agentId = req.agentId;
                entry.actionType = req.actionType;
                entry.inputContext = req.inputContext;
                entry.outputResult = req.outputResult;
                entry.reasoning = req.reasoning;
                entry.captureMethod = 'Reported_by_Agent';
                entry.policyReference = req.policyReference;
                entry.targetRecordId = req.relatedRecordId;
                Agent_Audit_Record__c record = AgentAuditRecorder.recordEntry(runId, entry);

                res.sessionId      = runId;
                res.auditRecordId  = record.Id;
                res.recordHash     = record.Record_Hash__c;
                res.sequenceNumber = Integer.valueOf(record.Sequence_Number__c);
                res.success        = true;
            } catch (Exception ex) {
                res.success = false;
                res.errorMessage = ex.getMessage();
            }
            results.add(res);
        }

        return results;
    }
}