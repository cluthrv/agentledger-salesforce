/**
 * AgentLedgerSessionIdTest
 *
 * How the actions handle the Session Id an agent passes. Planners do not
 * always pass back what they were given: they send an empty string, an Id of
 * something else, or the Session Id of a run an earlier request already
 * sealed. Found on a classic Agent Builder agent, where Record Agent Action
 * returned no Session Id and Seal was given the entry's Id instead.
 */
@isTest
private class AgentLedgerSessionIdTest {

    private static final String AGENT = 'session-id-agent';
    private static final String ACCOUNT_ID = '001000000000001';

    private static RecordAgentActionAction.Result record(String sessionId) {
        RecordAgentActionAction.Request req = new RecordAgentActionAction.Request();
        req.sessionId = sessionId;
        req.agentId = AGENT;
        req.actionType = 'Query';
        req.relatedRecordId = ACCOUNT_ID;
        req.outputResult = 'Looked at the account';
        req.reasoning = 'Preparing a visit';
        return RecordAgentActionAction.execute(new List<RecordAgentActionAction.Request>{ req })[0];
    }

    private static SealAgentLedgerSessionAction.Result seal(String sessionId, String agentId) {
        SealAgentLedgerSessionAction.Request req = new SealAgentLedgerSessionAction.Request();
        req.sessionId = sessionId;
        req.agentId = agentId;
        return SealAgentLedgerSessionAction.execute(new List<SealAgentLedgerSessionAction.Request>{ req })[0];
    }

    private static String status(Id runId) {
        return [SELECT Status__c FROM Agent_Audit_Session__c WHERE Id = :runId].Status__c;
    }

    @isTest
    static void recordAgentActionReturnsTheSessionIdOfItsRun() {
        RecordAgentActionAction.Result first = record(null);
        System.assert(first.success, first.errorMessage);
        System.assertNotEquals(null, first.sessionId, 'the agent needs the Session Id to seal the run');
        System.assertEquals(first.sessionId,
            [SELECT Audit_Session__c FROM Agent_Audit_Record__c WHERE Id = :first.auditRecordId].Audit_Session__c);

        RecordAgentActionAction.Result second = record(first.sessionId);
        System.assertEquals(first.sessionId, second.sessionId, 'passing it back keeps the same run');

        SealAgentLedgerSessionAction.Result sealed = seal(second.sessionId, null);
        System.assert(sealed.success, sealed.errorMessage);
        System.assertEquals(first.sessionId, sealed.sessionId);
        System.assertEquals(AgentAuditRecorder.STATUS_CLOSED, status(first.sessionId));
        System.assert(AgentAuditRecorder.verifySession(first.sessionId).valid);
    }

    @isTest
    static void anEmptyOrInventedSessionIdIsTreatedAsNone() {
        for (String given : new List<String>{ '', '   ', 'session-1', 'null', ACCOUNT_ID }) {
            RecordAgentActionAction.Result res = record(given);
            System.assert(res.success, 'Session Id "' + given + '": ' + res.errorMessage);
            System.assertNotEquals(null, res.sessionId);
        }
        System.assertEquals(1, [SELECT COUNT() FROM Agent_Audit_Session__c WHERE Agent_Id__c = :AGENT],
            'every step went to the agent\'s one open run');
    }

    @isTest
    static void aSealedSessionIdGoesToANewRunWhoseIdIsReturned() {
        RecordAgentActionAction.Result first = record(null);
        System.assert(seal(first.sessionId, AGENT).success);

        RecordAgentActionAction.Result next = record(first.sessionId);
        System.assert(next.success, next.errorMessage);
        System.assertNotEquals(first.sessionId, next.sessionId, 'a sealed run takes no more steps');
        System.assertEquals(AgentAuditRecorder.STATUS_ACTIVE, status(next.sessionId));

        SealAgentLedgerSessionAction.Result sealed = seal(next.sessionId, AGENT);
        System.assert(sealed.success, sealed.errorMessage);
        System.assertEquals(AgentAuditRecorder.STATUS_CLOSED, status(next.sessionId));
    }

    @isTest
    static void sealWithAnAgentIdClosesTheOpenRunWhenTheSessionIdIsMissingOrStale() {
        RecordAgentActionAction.Result first = record(null);
        System.assert(seal(first.sessionId, AGENT).success);
        RecordAgentActionAction.Result second = record(null);

        // The agent passes the first, already sealed run: its open run is sealed.
        SealAgentLedgerSessionAction.Result stale = seal(first.sessionId, AGENT);
        System.assert(stale.success, stale.errorMessage);
        System.assertEquals(second.sessionId, stale.sessionId);
        System.assertEquals(AgentAuditRecorder.STATUS_CLOSED, status(second.sessionId));

        // Nothing passed but the Agent Id.
        RecordAgentActionAction.Result third = record(null);
        SealAgentLedgerSessionAction.Result blank = seal('', AGENT);
        System.assert(blank.success, blank.errorMessage);
        System.assertEquals(third.sessionId, blank.sessionId);
        System.assertEquals(AgentAuditRecorder.STATUS_CLOSED, status(third.sessionId));
    }

    @isTest
    static void sealingASealedRunAgainSucceedsAndChangesNothing() {
        RecordAgentActionAction.Result first = record(null);
        SealAgentLedgerSessionAction.Result once = seal(first.sessionId, null);
        SealAgentLedgerSessionAction.Result twice = seal(first.sessionId, null);
        System.assert(twice.success, twice.errorMessage);
        System.assertEquals(once.merkleRoot, twice.merkleRoot);
        System.assert(AgentAuditRecorder.verifySession(first.sessionId).valid);
    }

    @isTest
    static void sealGivenSomethingThatIsNotARunSaysWhatToPass() {
        RecordAgentActionAction.Result first = record(null);

        // The entry's Id, which is what agents passed before Record Agent Action returned a Session Id.
        SealAgentLedgerSessionAction.Result wrong = seal(String.valueOf(first.auditRecordId), null);
        System.assertEquals(false, wrong.success);
        System.assert(wrong.errorMessage.contains('is not an AgentLedger run'), wrong.errorMessage);
        System.assertEquals(AgentAuditRecorder.STATUS_ACTIVE, status(first.sessionId), 'nothing was sealed');

        // The same mistake with the Agent Id seals the agent's open run.
        SealAgentLedgerSessionAction.Result rescued = seal(String.valueOf(first.auditRecordId), AGENT);
        System.assert(rescued.success, rescued.errorMessage);
        System.assertEquals(first.sessionId, rescued.sessionId);
    }

    @isTest
    static void sealNeverClosesAnotherAgentsRun() {
        RecordAgentActionAction.Result mine = record(null);
        SealAgentLedgerSessionAction.Result other = seal('', 'some-other-agent');
        System.assert(other.success, 'nothing to seal is not an error');
        System.assertEquals(null, other.sessionId);
        System.assertEquals(AgentAuditRecorder.STATUS_ACTIVE, status(mine.sessionId));
    }

    @isTest
    static void runIdOrNullAcceptsOnlyRunIds() {
        Id run = record(null).sessionId;
        System.assertEquals(run, AgentLedgerRuns.runIdOrNull(String.valueOf(run)));
        System.assertEquals(run, AgentLedgerRuns.runIdOrNull(' ' + String.valueOf(run).left(15) + ' '));
        System.assertEquals(null, AgentLedgerRuns.runIdOrNull(null));
        System.assertEquals(null, AgentLedgerRuns.runIdOrNull(''));
        System.assertEquals(null, AgentLedgerRuns.runIdOrNull('AAS-0001'));
        System.assertEquals(null, AgentLedgerRuns.runIdOrNull(ACCOUNT_ID));
    }
}
