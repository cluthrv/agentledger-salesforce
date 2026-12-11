/**
 * AgentLedgerSample
 *
 * A sample run, so a new admin can see what AgentLedger records before
 * connecting an agent: a sample Account, and a closed, tamper-evident run on it
 * with a lookup, a decision and a field change. The field change is real: the
 * Account's Rating is set, so the record and the log agree.
 *
 * Sample runs use the Agent Id agentledger-sample, which no real agent uses,
 * and can be removed from the Setup page.
 */
public with sharing class AgentLedgerSample {

    public static final String AGENT_ID = 'agentledger-sample';
    /** Only the sample code starts runs on this platform, so removal never touches an agent's runs. */
    private static final String PLATFORM = 'sample';
    public static final String ACCOUNT_NAME = 'AgentLedger Sample Co';
    private static final String POLICY = 'Sample policy: rate an account Hot after three orders in 90 days';

    /** Create a sample run; returns the sample Account's Id. */
    public static Id createRun() {
        Account acc = sampleAccount();
        String before = acc.Rating;

        Id runId = AgentAuditRecorder.startSession(AGENT_ID, acc.Id, PLATFORM, POLICY);
        // Sample runs are always tamper-evident, so Verify and Export can be tried.
        new LedgerWriter().updateRun(new Agent_Audit_Session__c(
            Id = runId, Mode__c = AgentLedgerSettings.MODE_TAMPER_EVIDENT));

        AgentAuditRecorder.EntryInput lookup = entry('Query', 'Recorded_Action');
        lookup.summary = 'Looked up Account ' + ACCOUNT_NAME;
        lookup.inputContext = 'Account ' + acc.Id;
        lookup.outputResult = 'Rating: ' + (before == null ? '(blank)' : before) + '; orders in the last 90 days: 3';
        lookup.targetRecordId = acc.Id;
        lookup.targetObject = 'Account';
        AgentAuditRecorder.recordEntry(runId, lookup);

        AgentAuditRecorder.EntryInput decision = entry('Decision', 'Reported_by_Agent');
        decision.summary = 'Decided to rate the account Hot';
        decision.reasoning = 'Three orders in the last 90 days meets the policy threshold, and the account is not already rated Hot.';
        decision.policyReference = POLICY;
        AgentAuditRecorder.recordEntry(runId, decision);

        acc.Rating = 'Hot';
        update as user acc;
        AgentLedgerRecordSupport.FieldChange c = new AgentLedgerRecordSupport.FieldChange();
        c.field = 'Rating';
        c.label = 'Account Rating';
        c.before = before;
        c.after = 'Hot';
        AgentAuditRecorder.EntryInput change = entry('Data_Change', 'Recorded_Action');
        change.summary = 'Set Account Rating to Hot';
        change.reasoning = 'Applying the decision above.';
        change.targetRecordId = acc.Id;
        change.targetObject = 'Account';
        change.fieldChanges = AgentLedgerRecordSupport.serializeChanges(new List<AgentLedgerRecordSupport.FieldChange>{ c });
        AgentAuditRecorder.recordEntry(runId, change);

        MerkleTreeService.sealSession(runId);
        return acc.Id;
    }

    /** Remove every sample run and its entries; returns how many runs were removed. */
    public static Integer removeRuns() {
        return new LedgerWriter().removeSampleRuns();
    }

    /** How many sample runs exist. */
    public static Integer count() {
        return [SELECT COUNT() FROM Agent_Audit_Session__c WHERE Agent_Id__c = :AGENT_ID AND Platform__c = :PLATFORM];
    }

    /** The sample Account's Id, or null when there is none (or the user cannot see it). */
    public static Id accountId() {
        List<Account> existing = [
            SELECT Id FROM Account WHERE Name = :ACCOUNT_NAME WITH USER_MODE ORDER BY CreatedDate LIMIT 1
        ];
        return existing.isEmpty() ? null : existing[0].Id;
    }

    private static Account sampleAccount() {
        // The sample Account is a business record: read and written as the user.
        List<Account> existing = [
            SELECT Id, Rating FROM Account WHERE Name = :ACCOUNT_NAME WITH USER_MODE ORDER BY CreatedDate LIMIT 1
        ];
        if (!existing.isEmpty()) {
            // Start each sample from Warm, so the change is visible every time.
            Account acc = existing[0];
            if (acc.Rating == 'Hot') {
                acc.Rating = 'Warm';
                update as user acc;
            }
            return acc;
        }
        Account acc = new Account(Name = ACCOUNT_NAME, Rating = 'Warm',
            Description = 'Created by AgentLedger to show a sample run. Safe to delete.');
        insert as user acc;
        return acc;
    }

    private static AgentAuditRecorder.EntryInput entry(String actionType, String captureMethod) {
        AgentAuditRecorder.EntryInput e = new AgentAuditRecorder.EntryInput();
        e.agentId = AGENT_ID;
        e.actionType = actionType;
        e.captureMethod = captureMethod;
        return e;
    }

    /** Writes and removes ledger rows, which the append-only guard otherwise blocks. */
    private without sharing class LedgerWriter {
        void updateRun(Agent_Audit_Session__c row) {
            AgentLedgerGuard.beginLedgerWrite();
            try {
                update row;
            } finally {
                AgentLedgerGuard.endLedgerWrite();
            }
        }

        Integer removeSampleRuns() {
            List<Agent_Audit_Session__c> runs = [SELECT Id FROM Agent_Audit_Session__c WHERE Agent_Id__c = :AGENT_ID AND Platform__c = :PLATFORM];
            if (runs.isEmpty()) {
                return 0;
            }
            List<Agent_Audit_Record__c> entries = [SELECT Id FROM Agent_Audit_Record__c WHERE Audit_Session__c IN :runs];
            AgentLedgerGuard.beginLedgerWrite();
            try {
                delete entries;
                delete runs;
            } finally {
                AgentLedgerGuard.endLedgerWrite();
            }
            return runs.size();
        }
    }
}
