/**
 * AgentLedgerSecurityReviewTest
 *
 * Fixes from the December 2026 security review: unknown fields stay hidden,
 * oversized values are cut to fit instead of failing, sample removal touches
 * only sample runs, and settings from the browser are validated.
 */
@isTest
private class AgentLedgerSecurityReviewTest {

    private static final String CASE_ID = '500000000000001';

    @isTest
    static void unknownFieldsAreHidden() {
        Map<String, Schema.SObjectField> caseFields = Schema.SObjectType.Case.fields.getMap();
        System.assert(AgentLedgerAccess.canReadField(caseFields, 'Subject'));
        System.assert(!AgentLedgerAccess.canReadField(caseFields, 'Deleted_Field__c'), 'a field that no longer exists is hidden');
        System.assert(!AgentLedgerAccess.canReadField(null, 'Subject'), 'a field that cannot be checked is hidden');
    }

    @isTest
    static void oversizedValuesAreCutToFitAndStillVerify() {
        Id runId = AgentAuditRecorder.startSession('case-escalation-agent', CASE_ID, 'agentforce');
        String huge = 'x'.repeat(AgentAuditRecorder.LONG_TEXT + 500);
        AgentAuditRecorder.recordAction(runId, 'case-escalation-agent', 'Decision', 'in', 'out', huge);
        Agent_Audit_Record__c e = [SELECT Reasoning__c FROM Agent_Audit_Record__c WHERE Audit_Session__c = :runId];
        System.assertEquals(AgentAuditRecorder.LONG_TEXT, e.Reasoning__c.length());
        System.assert(e.Reasoning__c.endsWith('characters]'), 'the cut is visible');
        AgentAuditRecorder.sealSession(runId);
        System.assert(AgentAuditRecorder.verifySession(runId).valid, 'the entry is hashed as stored');

        System.assertEquals(null, AgentAuditRecorder.clip(null, 10));
        System.assertEquals('short', AgentAuditRecorder.clip('short', 10));
    }

    @isTest
    static void removingTheSampleNeverDeletesAnAgentsRuns() {
        // A run an agent made with the sample Agent Id before it was reserved.
        Id agentRun = AgentAuditRecorder.startSession(AgentLedgerSample.AGENT_ID, CASE_ID, 'agentforce');
        System.assertEquals(0, AgentLedgerSample.count());
        System.assertEquals(0, AgentLedgerSample.removeRuns());
        System.assertEquals(1, [SELECT COUNT() FROM Agent_Audit_Session__c WHERE Id = :agentRun]);
    }

    @isTest
    static void settingsFromTheBrowserAreValidated() {
        AgentLedgerSetupController.SettingView ok = new AgentLedgerSetupController.SettingView();
        ok.agentApiName = 'case-escalation-agent';
        ok.mode = 'Tamper_Evident';
        ok.onLogFailure = 'Roll_Back';
        AgentLedgerSetupController.validate(ok, 'case_escalation_agent', false);

        AgentLedgerSetupController.SettingView org = new AgentLedgerSetupController.SettingView();
        org.autoCloseMinutes = 60;
        AgentLedgerSetupController.validate(org, 'Org_Default', true);

        System.assert(rejects(ok, 'Bad Name!', false), 'invalid setting name');
        System.assert(rejects(ok, 'Org_Default', false), 'an agent setting cannot replace the org default');

        AgentLedgerSetupController.SettingView badMode = new AgentLedgerSetupController.SettingView();
        badMode.agentApiName = 'a';
        badMode.mode = 'Off';
        System.assert(rejects(badMode, 'a', false), 'unknown mode');

        AgentLedgerSetupController.SettingView badFailure = new AgentLedgerSetupController.SettingView();
        badFailure.agentApiName = 'a';
        badFailure.onLogFailure = 'Ignore';
        System.assert(rejects(badFailure, 'a', false), 'unknown failure option');

        AgentLedgerSetupController.SettingView badClose = new AgentLedgerSetupController.SettingView();
        badClose.autoCloseMinutes = 0;
        System.assert(rejects(badClose, 'Org_Default', true), 'auto-close out of range');

        AgentLedgerSetupController.SettingView sample = new AgentLedgerSetupController.SettingView();
        sample.agentApiName = AgentLedgerSample.AGENT_ID;
        System.assert(rejects(sample, 'agentledger_sample', false), 'the sample Agent Id is reserved');

        AgentLedgerSetupController.SettingView longId = new AgentLedgerSetupController.SettingView();
        longId.agentApiName = 'a'.repeat(256);
        System.assert(rejects(longId, 'a', false), 'Agent Id too long');
    }

    private static Boolean rejects(AgentLedgerSetupController.SettingView s, String devName, Boolean isOrg) {
        try {
            AgentLedgerSetupController.validate(s, devName, isOrg);
            return false;
        } catch (AuraHandledException e) {
            return true;
        }
    }
}
