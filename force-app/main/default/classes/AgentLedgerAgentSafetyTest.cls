/**
 * AgentLedgerAgentSafetyTest
 *
 * Fixes from the December 13, 2026 test pass: the record actions refuse
 * AgentLedger's own objects and the objects that give users access, so an
 * agent running as an admin cannot assign itself AgentLedger Tamper Testing,
 * and failed changes report the rule's or field's own message.
 */
@isTest
private class AgentLedgerAgentSafetyTest {

    private static final String AGENT = 'agent-safety-agent';

    private static CreateRecordAgentLedgerAction.Result create(String objectName, String fieldValues) {
        CreateRecordAgentLedgerAction.Request q = new CreateRecordAgentLedgerAction.Request();
        q.objectApiName = objectName;
        q.fieldValues = fieldValues;
        q.reasoning = 'test';
        q.agentId = AGENT;
        return CreateRecordAgentLedgerAction.execute(new List<CreateRecordAgentLedgerAction.Request>{ q })[0];
    }

    private static UpdateRecordAgentLedgerAction.Result change(Id recordId, String fieldValues) {
        UpdateRecordAgentLedgerAction.Request q = new UpdateRecordAgentLedgerAction.Request();
        q.recordId = recordId;
        q.fieldValues = fieldValues;
        q.reasoning = 'test';
        q.agentId = AGENT;
        return UpdateRecordAgentLedgerAction.execute(new List<UpdateRecordAgentLedgerAction.Request>{ q })[0];
    }

    @isTest
    static void anAgentCannotGrantItselfTamperTesting() {
        Id tamper = [SELECT Id FROM PermissionSet WHERE Name = :AgentLedgerGuard.TAMPER_TESTING_PERMISSION_SET].Id;
        Test.startTest();
        CreateRecordAgentLedgerAction.Result r = create('PermissionSetAssignment',
            '{"AssigneeId":"' + UserInfo.getUserId() + '","PermissionSetId":"' + tamper + '"}');
        Test.stopTest();
        System.assert(!r.success, 'refused even for an admin');
        System.assert(r.errorMessage.contains('control what users can access'), r.errorMessage);
        System.assertEquals(0, [SELECT COUNT() FROM PermissionSetAssignment WHERE PermissionSetId = :tamper]);
        System.assertEquals(1, [SELECT COUNT() FROM Agent_Audit_Record__c WHERE Action_Type__c = 'Error'],
            'the refusal is logged as an Error step');
    }

    @isTest
    static void theRecordActionsRefuseUsersAndAccessObjects() {
        System.assert(!change(UserInfo.getUserId(), '{"Title":"Boss"}').success, 'User');
        System.assert(!create('PermissionSet', '{"Name":"x","Label":"x"}').success, 'PermissionSet');
        System.assert(!create('GroupMember', '{"GroupId":"00G000000000001"}').success, 'GroupMember');
        System.assert(!create('permissionsetassignment', '{}').success, 'object names in any case');
    }

    @isTest
    static void theRecordActionsRefuseAgentLedgersOwnRecords() {
        Id runId = AgentAuditRecorder.startSession(AGENT, '500000000000001', 'agentforce');
        Id entryId = AgentAuditRecorder.recordAction(runId, AGENT, 'Decision', 'in', 'out', 'why').Id;
        AgentAuditRecorder.sealSession(runId);

        UpdateRecordAgentLedgerAction.Result entry = change(entryId, '{"Reasoning__c":"rewritten"}');
        System.assert(!entry.success);
        System.assert(entry.errorMessage.contains('AgentLedger'), entry.errorMessage);
        System.assert(!change(runId, '{"Status__c":"Active"}').success, 'run');
        System.assert(!create('Agent_Audit_Record__c', '{"Audit_Session__c":"' + runId + '"}').success, 'forged entry');
        System.assert(!create('Agent_Instructions_Snapshot__c', '{"Agent_Name__c":"x"}').success, 'snapshot');

        System.assertEquals('why', [SELECT Reasoning__c FROM Agent_Audit_Record__c WHERE Id = :entryId].Reasoning__c);
        System.assert(AgentAuditRecorder.verifySession(runId).valid);
    }

    @isTest
    static void aFailedChangeReportsTheFieldsOwnMessage() {
        Case c = new Case(Subject = 'TEST - AgentLedger', Status = 'New');
        insert c;
        UpdateRecordAgentLedgerAction.Result r = change(c.Id, '{"Subject":"' + 'x'.repeat(300) + '"}');
        System.assert(!r.success);
        System.assert(!r.errorMessage.contains('xxxxxxxxxx'), 'the oversized value is not repeated: ' + r.errorMessage);
        System.assert(!r.errorMessage.startsWith('Update failed'), r.errorMessage);
        System.assert(r.errorMessage.contains('longer than the field allows'), r.errorMessage);
    }

    @isTest
    static void failureMessagesUseTheFirstDmlError() {
        try {
            insert new Account();
            System.assert(false, 'expected a DmlException');
        } catch (DmlException e) {
            String msg = AgentLedgerRecordSupport.failureMessage(e);
            System.assert(!msg.startsWith('Insert failed'), msg);
            System.assert(msg.contains('Name'), msg);
        }
        System.assertEquals('plain', AgentLedgerRecordSupport.failureMessage(new AgentLedgerRecordSupport.RecordException('plain')));
    }

    @isTest
    static void manyRequestsInOneCallNeverHitALimit() {
        List<RecordAgentActionAction.Request> reqs = new List<RecordAgentActionAction.Request>();
        for (Integer i = 0; i < 150; i++) {
            RecordAgentActionAction.Request q = new RecordAgentActionAction.Request();
            q.actionType = 'Decision';
            q.agentId = AGENT;
            q.reasoning = 'step ' + i;
            reqs.add(q);
        }
        Test.startTest();
        List<RecordAgentActionAction.Result> results = RecordAgentActionAction.execute(reqs);
        Integer leftForOrg = Limits.getLimitQueries() - Limits.getQueries();
        Test.stopTest();
        Integer ok = 0;
        Integer refused = 0;
        for (RecordAgentActionAction.Result r : results) {
            if (r.success) {
                ok++;
            } else {
                System.assertEquals(AgentLedgerRuns.NO_ROOM, r.errorMessage);
                refused++;
            }
        }
        System.assertEquals(150, results.size());
        System.assert(ok > 0 && refused > 0, 'some logged, the rest refused: ' + ok + '/' + refused);
        System.assertEquals(ok, [SELECT COUNT() FROM Agent_Audit_Record__c]);
        System.assert(leftForOrg >= AgentLedgerRuns.BULK_HEADROOM_QUERIES - 4, 'the org keeps headroom: ' + leftForOrg);
    }

    @isTest
    static void bulkUpdatesFromAFlowAreRefusedNotFailed() {
        List<Case> cases = new List<Case>();
        for (Integer i = 0; i < 60; i++) {
            cases.add(new Case(Subject = 'TEST - AgentLedger ' + i, Status = 'New'));
        }
        insert cases;
        List<UpdateRecordAgentLedgerAction.Request> reqs = new List<UpdateRecordAgentLedgerAction.Request>();
        for (Case c : cases) {
            UpdateRecordAgentLedgerAction.Request q = new UpdateRecordAgentLedgerAction.Request();
            q.recordId = c.Id;
            q.fieldValues = '{"Status":"Working"}';
            q.reasoning = 'bulk';
            q.agentId = AGENT;
            reqs.add(q);
        }
        Test.startTest();
        List<UpdateRecordAgentLedgerAction.Result> results = UpdateRecordAgentLedgerAction.execute(reqs);
        Test.stopTest();
        Integer ok = 0;
        for (UpdateRecordAgentLedgerAction.Result r : results) {
            if (r.success) {
                ok++;
            } else {
                System.assertEquals(AgentLedgerRuns.NO_ROOM, r.errorMessage);
            }
        }
        System.assert(ok > 0 && ok < 60, 'some changed, the rest refused: ' + ok);
        System.assertEquals(ok, [SELECT COUNT() FROM Case WHERE Status = 'Working'], 'a refused change is not made');
    }

    @isTest
    static void fortyFiveStepsStillFitInOneTransaction() {
        Test.startTest();
        Integer ok = 0;
        String sessionId;
        for (Integer i = 0; i < 45; i++) {
            RecordAgentActionAction.Request q = new RecordAgentActionAction.Request();
            q.actionType = 'Decision';
            q.agentId = AGENT;
            q.reasoning = 'step ' + i;
            q.sessionId = sessionId; // as the instructions tell the agent to
            RecordAgentActionAction.Result r = RecordAgentActionAction.execute(new List<RecordAgentActionAction.Request>{ q })[0];
            if (r.success) {
                ok++;
                sessionId = r.sessionId;
            }
        }
        Test.stopTest();
        System.assertEquals(45, ok, 'the documented capacity is kept');
    }
}
