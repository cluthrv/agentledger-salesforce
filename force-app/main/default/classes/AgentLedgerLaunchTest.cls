/**
 * AgentLedgerLaunchTest
 *
 * First-run experience: the Setup page's Getting started checklist, the sample
 * run (recorded, sealed, verifiable, removable), and Anchored settings
 * recording Tamper-Evident runs.
 */
@isTest
private class AgentLedgerLaunchTest {

    @isTest
    static void theSampleRunIsRecordedSealedAndVerifies() {
        Id accountId = AgentLedgerSample.createRun();
        Account acc = [SELECT Name, Rating FROM Account WHERE Id = :accountId];
        System.assertEquals(AgentLedgerSample.ACCOUNT_NAME, acc.Name);
        System.assertEquals('Hot', acc.Rating, 'the logged change was really made');

        Agent_Audit_Session__c run = [
            SELECT Id, Status__c, Mode__c, Record_Count__c, Merkle_Root__c, Related_Record_Id__c
            FROM Agent_Audit_Session__c WHERE Agent_Id__c = :AgentLedgerSample.AGENT_ID
        ];
        System.assertEquals(AgentAuditRecorder.STATUS_CLOSED, run.Status__c);
        System.assertEquals(AgentLedgerSettings.MODE_TAMPER_EVIDENT, run.Mode__c);
        System.assertEquals(3, run.Record_Count__c);
        System.assertNotEquals(null, run.Merkle_Root__c);
        System.assertEquals(String.valueOf(accountId), run.Related_Record_Id__c);
        System.assert(AgentAuditRecorder.verifySession(run.Id).valid, 'the sample run verifies');

        Agent_Audit_Record__c change = [
            SELECT Field_Changes__c, Capture_Method__c FROM Agent_Audit_Record__c
            WHERE Audit_Session__c = :run.Id AND Action_Type__c = 'Data_Change'
        ];
        System.assert(change.Field_Changes__c.contains('"after":"Hot"'), change.Field_Changes__c);
        System.assertEquals('Recorded_Action', change.Capture_Method__c);

        // A second sample reuses the Account and starts again from Warm.
        System.assertEquals(accountId, AgentLedgerSample.createRun());
        System.assertEquals(2, AgentLedgerSample.count());
        System.assertEquals(1, [SELECT COUNT() FROM Account WHERE Name = :AgentLedgerSample.ACCOUNT_NAME]);

        System.assertEquals(2, AgentLedgerSample.removeRuns());
        System.assertEquals(0, AgentLedgerSample.count());
        System.assertEquals(0, [SELECT COUNT() FROM Agent_Audit_Record__c]);
        System.assertEquals(0, AgentLedgerSample.removeRuns(), 'nothing left to remove');
    }

    @isTest
    static void theChecklistReflectsSetupAndSeparatesSampleRuns() {
        AgentLedgerSetupController.recordsForTest = new List<AgentLedger_Setting__mdt>();
        AgentLedgerSetupController.SetupData before = AgentLedgerSetupController.getSetup();
        System.assert(!before.checklist.orgSaved);
        System.assert(!before.checklist.agentConnected);
        System.assertEquals(0, before.checklist.agentRuns);

        AgentLedgerSetupController.recordsForTest = (List<AgentLedger_Setting__mdt>) System.JSON.deserialize(
            '[{"DeveloperName":"Org_Default","Enabled__c":true,"Mode__c":"Activity_Log"},' +
            '{"DeveloperName":"Case_Agent","Agent_Api_Name__c":"case-agent","Enabled__c":true}]',
            List<AgentLedger_Setting__mdt>.class);
        Id sampleAccount = AgentLedgerSample.createRun();
        AgentAuditRecorder.startSession('case-agent', null, 'agentforce');

        AgentLedgerSetupController.SetupData after = AgentLedgerSetupController.getSetup();
        System.assert(after.checklist.orgSaved);
        System.assert(after.checklist.agentConnected);
        System.assertEquals(1, after.checklist.sampleRuns);
        System.assertEquals(1, after.checklist.agentRuns, 'the sample run does not count as an agent run');
        System.assertEquals(sampleAccount, after.checklist.sampleAccountId, 'the page links to the sample Account after a reload');
    }

    @isTest
    static void theSetupPageCreatesAndRemovesSamples() {
        Boolean editor = AgentLedgerSetupController.canEdit();
        try {
            Id accountId = AgentLedgerSetupController.createSampleRun();
            System.assert(editor, 'only editors can create samples');
            System.assertNotEquals(null, accountId);
            System.assertEquals(1, AgentLedgerSetupController.removeSampleRuns());
        } catch (AuraHandledException e) {
            System.assert(!editor, 'an editor can create and remove samples: ' + e.getMessage());
        }
    }

    @isTest
    static void anAnchoredSettingRecordsTamperEvidentRuns() {
        AgentLedgerSettings.recordsForTest = (List<AgentLedger_Setting__mdt>) System.JSON.deserialize(
            '[{"DeveloperName":"Org_Default","Enabled__c":true,"Mode__c":"Anchored"}]',
            List<AgentLedger_Setting__mdt>.class);
        System.assertEquals('Tamper_Evident', AgentLedgerSettings.orgDefault().mode);
        Id runId = AgentAuditRecorder.startSession('any-agent', null, 'agentforce');
        System.assertEquals('Tamper_Evident', [SELECT Mode__c FROM Agent_Audit_Session__c WHERE Id = :runId].Mode__c);
    }
}
