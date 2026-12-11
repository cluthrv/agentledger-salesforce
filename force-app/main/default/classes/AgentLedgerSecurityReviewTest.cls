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

    @isTest
    static void lookupResultsStayValidAndCheckable() {
        // Too big for the field: the longest values give way, and the JSON stays whole.
        Map<String, Object> values = new Map<String, Object>{
            'Subject' => 'short', 'Description' => 'x'.repeat(AgentAuditRecorder.LONG_TEXT)
        };
        String json = AgentLedgerRecordSupport.serializeValuesWithin(values, AgentAuditRecorder.LONG_TEXT);
        System.assert(json.length() <= AgentAuditRecorder.LONG_TEXT);
        Map<String, Object> back = (Map<String, Object>) System.JSON.deserializeUntyped(json);
        System.assertEquals('short', back.get('Subject'));
        System.assertEquals(AgentLedgerRecordSupport.TOO_LONG, back.get('Description'));

        AgentLedgerRecordSupport.FieldChange big = new AgentLedgerRecordSupport.FieldChange();
        big.field = 'Description'; big.label = 'Description';
        big.before = 'y'.repeat(AgentAuditRecorder.LONG_TEXT); big.after = 'z';
        String changes = AgentLedgerRecordSupport.serializeChanges(new List<AgentLedgerRecordSupport.FieldChange>{ big });
        System.assert(changes.length() <= AgentAuditRecorder.LONG_TEXT);
        System.assert(changes.contains(AgentLedgerRecordSupport.TOO_LONG) && changes.contains('"after":"z"'), changes.left(200));

        // A result that cannot be checked field by field is not shown, on the timeline or in an export.
        Map<String, Schema.SObjectField> caseFields = Schema.SObjectType.Case.fields.getMap();
        String cut = '{"Subject":"a","Description":"cut off';
        System.assertEquals(AgentLedgerTimelineController.UNCHECKABLE, AgentLedgerTimelineController.readableResult(cut, caseFields));
        System.assertEquals(AgentLedgerTimelineController.UNCHECKABLE,
            AgentLedgerTimelineController.readableResult('{"Subject":{"nested":1}}', caseFields));
        System.assertEquals(AgentLedgerTimelineController.UNCHECKABLE,
            AgentLedgerTimelineController.outputFor('{"Secret__c":"x"}', 'Deleted_Object__c'), 'an object that no longer exists hides its result');
        System.assertEquals('{"note":"agent text"}', AgentLedgerTimelineController.outputFor('{"note":"agent text"}', null),
            'what an agent wrote about no particular object is shown as written');

        Agent_Audit_Record__c e = new Agent_Audit_Record__c(Target_Object__c = 'Case', Output_Result__c = cut);
        List<String> hidden = AgentLedgerEvidence.hideUnreadableFields(e);
        System.assert(!hidden.isEmpty());
        System.assert(!e.Output_Result__c.contains('cut off'), 'the export leaves it out');

        Agent_Audit_Record__c goneObject = new Agent_Audit_Record__c(Target_Object__c = 'Deleted_Object__c',
            Output_Result__c = '{"Secret__c":"x"}', Field_Changes__c = '[{"field":"Secret__c","before":"a","after":"b"}]');
        System.assert(!AgentLedgerEvidence.hideUnreadableFields(goneObject).isEmpty());
        System.assert(!goneObject.Output_Result__c.contains('Secret') && !goneObject.Field_Changes__c.contains('Secret'),
            'the export hides what it cannot check');
        Agent_Audit_Record__c agentText = new Agent_Audit_Record__c(Output_Result__c = '{"note":"agent text"}');
        System.assert(AgentLedgerEvidence.hideUnreadableFields(agentText).isEmpty(), 'no object: exported as written');

        Agent_Audit_Record__c badChanges = new Agent_Audit_Record__c(Target_Object__c = 'Case', Field_Changes__c = '[{"field":"Sub',
            Output_Result__c = 'Subject: a → b');
        AgentLedgerEvidence.hideUnreadableFields(badChanges);
        System.assert(!badChanges.Field_Changes__c.contains('Sub') && !badChanges.Output_Result__c.contains('a → b'));
    }

    @isTest
    static void aLookupOfEveryFieldKeepsOnlyTheNames() {
        AgentLedgerSettings.recordsForTest = (List<AgentLedger_Setting__mdt>) System.JSON.deserialize(
            '[{"DeveloperName":"Org_Default","Enabled__c":true,"Mode__c":"Activity_Log","Store_Field_Values__c":true}]',
            List<AgentLedger_Setting__mdt>.class);
        Case c = new Case(Subject = 'Customer phone 555-0100', Status = 'New', Origin = 'Web');
        insert c;
        GetRecordAgentLedgerAction.Request g = new GetRecordAgentLedgerAction.Request();
        g.agentId = 'case-escalation-agent'; g.recordId = c.Id;
        GetRecordAgentLedgerAction.Result all = GetRecordAgentLedgerAction.execute(new List<GetRecordAgentLedgerAction.Request>{ g })[0];
        System.assert(all.success, all.errorMessage);
        System.assert(all.recordJson.contains('555-0100'), 'the agent still gets the values');
        Agent_Audit_Record__c stored = [SELECT Output_Result__c, Input_Context__c FROM Agent_Audit_Record__c WHERE Audit_Session__c = :all.sessionId];
        System.assert(!stored.Output_Result__c.contains('555-0100'), 'but the log keeps only the field names');
        System.assert(stored.Output_Result__c.contains('"Subject"'));
        System.assert(stored.Input_Context__c.contains('values not stored'), stored.Input_Context__c);

        g.fields = 'Subject';
        GetRecordAgentLedgerAction.Result named = GetRecordAgentLedgerAction.execute(new List<GetRecordAgentLedgerAction.Request>{ g })[0];
        System.assert([SELECT Output_Result__c FROM Agent_Audit_Record__c WHERE Audit_Session__c = :named.sessionId
                       ORDER BY Sequence_Number__c DESC LIMIT 1].Output_Result__c.contains('555-0100'), 'a named field keeps its value');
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
