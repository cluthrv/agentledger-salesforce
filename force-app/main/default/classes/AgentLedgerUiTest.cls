/**
 * AgentLedgerUiTest
 *
 * Phase 1 step 6: the record-page timeline, the Agent Activity page and the
 * Setup page controllers.
 */
@isTest
private class AgentLedgerUiTest {

    private static final String AGENT = 'CaseEscalationAgent';

    private static void settings(String mode) {
        AgentLedgerSettings.recordsForTest = (List<AgentLedger_Setting__mdt>) System.JSON.deserialize(
            '[{"DeveloperName":"Org_Default","Enabled__c":true,"Mode__c":"' + mode + '","Store_Field_Values__c":true}]',
            List<AgentLedger_Setting__mdt>.class);
        AgentLedgerPolicy.definitionsForTest = new Map<String, AgentLedgerPolicy.AgentDefinition>();
    }

    private static Case newCase() {
        Case c = new Case(Subject = 'Timeline test', Status = 'New', Priority = 'High', Origin = 'Web');
        insert c;
        return c;
    }

    private static UpdateRecordAgentLedgerAction.Result escalate(Id recordId, Id sessionId) {
        UpdateRecordAgentLedgerAction.Request req = new UpdateRecordAgentLedgerAction.Request();
        req.recordId = recordId;
        req.fieldValues = '{"Status": "Escalated"}';
        req.reasoning = 'High priority and not yet escalated.';
        req.agentId = AGENT;
        req.sessionId = sessionId;
        return UpdateRecordAgentLedgerAction.execute(new List<UpdateRecordAgentLedgerAction.Request>{ req })[0];
    }

    @isTest
    static void theTimelineShowsStepsInPlainLanguage() {
        settings('Tamper_Evident');
        Case c = newCase();
        UpdateRecordAgentLedgerAction.Result res = escalate(c.Id, null);
        AgentAuditRecorder.recordAction(res.sessionId, AGENT, 'Decision', 'High, New', 'Escalate', 'Meets the criteria.\nSecond line.');
        AgentAuditRecorder.sealSession(res.sessionId);

        AgentLedgerTimelineController.Timeline t = AgentLedgerTimelineController.getTimeline(c.Id, 10, null);
        System.assertEquals(1, t.runs.size());
        AgentLedgerTimelineController.RunView run = t.runs[0];
        System.assert(run.aboutThisRecord);
        System.assert(run.tamperEvident);
        System.assertEquals('Tamper-Evident', run.modeLabel);
        System.assertEquals('Closed', run.status);
        System.assertEquals(2, run.entries.size());

        AgentLedgerTimelineController.EntryView change = run.entries[0];
        System.assertEquals('Data change', change.typeLabel);
        System.assert(change.capturedByCode);
        System.assertEquals('Recorded automatically', change.captureLabel);
        System.assertEquals(1, change.fieldChanges.size());
        System.assertEquals('New', change.fieldChanges[0].before);
        System.assertEquals('Escalated', change.fieldChanges[0].after);
        System.assert(change.targetsThisRecord);
        System.assertNotEquals(null, change.hash, 'tamper-evident runs show hashes');

        AgentLedgerTimelineController.EntryView decision = run.entries[1];
        System.assertEquals('Reported by the agent', decision.captureLabel);
        System.assertEquals('Meets the criteria.', decision.summary, 'summary falls back to the first line of the reasoning');

        AgentLedgerTimelineController.RunView verified = AgentLedgerTimelineController.verifyRun(run.runId);
        System.assertEquals('Verified', verified.integrity);
        System.assertNotEquals(null, verified.lastVerifiedAt);
    }

    @isTest
    static void aLookupResultReadsAsFieldsAndValues() {
        Map<String, Schema.SObjectField> caseFields = Schema.SObjectType.Case.fields.getMap();
        String readable = AgentLedgerTimelineController.readableResult(
            '{"Priority":"High","Status":"New","Subject":null}', caseFields);
        System.assert(readable.contains('Priority: High'), readable);
        System.assert(readable.contains('Status: New'), readable);
        System.assert(readable.contains('Subject: (blank)'), readable);
        System.assert(!readable.contains('{'), readable);
        System.assertEquals('Escalate', AgentLedgerTimelineController.readableResult('Escalate', caseFields));
        System.assertEquals('{"a":{"b":1}}', AgentLedgerTimelineController.outputFor('{"a":{"b":1}}', null), 'no object: as written');
        System.assertEquals('{not json', AgentLedgerTimelineController.outputFor('{not json', ''));
    }

    @isTest
    static void activityLogRunsHideIntegrityDetails() {
        settings('Activity_Log');
        Case c = newCase();
        escalate(c.Id, null);
        AgentLedgerTimelineController.RunView run = AgentLedgerTimelineController.getTimeline(c.Id, null, null).runs[0];
        System.assert(!run.tamperEvident);
        System.assertEquals('Activity Log', run.modeLabel);
        System.assertEquals(null, run.entries[0].hash);
    }

    @isTest
    static void aRunAboutAnotherRecordAppearsWhereItTouched() {
        settings('Activity_Log');
        Case about = newCase();
        Case touched = newCase();
        Id runId = AgentAuditRecorder.startSession(AGENT, about.Id, 'agentforce');
        escalate(touched.Id, runId);

        AgentLedgerTimelineController.Timeline t = AgentLedgerTimelineController.getTimeline(touched.Id, 10, null);
        System.assertEquals(1, t.runs.size());
        System.assert(!t.runs[0].aboutThisRecord);
        System.assert(t.runs[0].entries[0].targetsThisRecord);
        System.assert(!AgentLedgerTimelineController.getTimeline(about.Id, 10, null).runs[0].entries[0].targetsThisRecord);
    }

    @isTest
    static void theTimelinePagesAndChecksAccess() {
        settings('Activity_Log');
        Case c = newCase();
        for (Integer i = 0; i < 3; i++) {
            Id runId = AgentAuditRecorder.startSession('agent-' + i, c.Id, 'agentforce');
            AgentAuditRecorder.recordAction(runId, 'agent-' + i, 'Query', 'in', 'out', 'step');
        }
        AgentLedgerTimelineController.Timeline page = AgentLedgerTimelineController.getTimeline(c.Id, 2, null);
        System.assertEquals(2, page.runs.size());
        System.assert(page.hasMore);
        System.assert(!AgentLedgerTimelineController.getTimeline(c.Id, 5, null).hasMore);
        System.assertEquals(0, AgentLedgerTimelineController.getTimeline(c.Id, 5, DateTime.now().addYears(-1)).runs.size());

        AgentLedgerAccess.readAccessForTest = new Map<Id, Boolean>{ c.Id => false };
        System.assertEquals(0, AgentLedgerTimelineController.getTimeline(c.Id, 5, null).runs.size());
        System.assertEquals(0, AgentLedgerTimelineController.getTimeline('not-an-id', 5, null).runs.size());
    }

    @isTest
    static void theActivityPageSaysWhoSeesEveryRun() {
        System.runAs(AgentLedgerTestUsers.ledgerAdmin('alseeall')) {
            System.assert(AgentLedgerActivityController.seesAllRuns(), 'View All on Agent Runs sees every run');
        }
    }

    @isTest
    static void viewInstructionsShowsTheSnapshotText() {
        Agent_Instructions_Snapshot__c snap = new Agent_Instructions_Snapshot__c(Instructions_Hash__c = 'abc',
            Agent_Name__c = 'Sales_Agent', Agent_Version__c = 'v2', Content__c = 'Qualify opportunities.');
        AgentLedgerGuard.beginLedgerWrite();
        insert snap;
        AgentLedgerGuard.endLedgerWrite();

        System.runAs(AgentLedgerTestUsers.withPermissionSet('alinstr', 'AgentLedger_User')) {
            AgentLedgerTimelineController.InstructionsView v = AgentLedgerTimelineController.getInstructions(snap.Id);
            System.assertEquals('Qualify opportunities.', v.content);
            System.assertEquals('Sales_Agent', v.agent);
            System.assertEquals('v2', v.agentVersion);

            Id missing = Id.valueOf(Agent_Instructions_Snapshot__c.SObjectType.getDescribe().getKeyPrefix() + '000000000000');
            try {
                AgentLedgerTimelineController.getInstructions(missing);
                System.assert(false, 'a missing snapshot is refused');
            } catch (AuraHandledException e) {
                System.assert(true);
            }
        }
        // Without an AgentLedger permission set, the instructions are not shown.
        System.runAs(AgentLedgerTestUsers.withPermissionSet('alnoperm', 'AgentLedger_Agent')) {
            try {
                AgentLedgerTimelineController.getInstructions(snap.Id);
                System.assert(false, 'no read access, no instructions');
            } catch (AuraHandledException e) {
                System.assert(true);
            }
        }
    }

    @isTest
    static void theActivityPageFilters() {
        settings('Tamper_Evident');
        Case c = newCase();
        Id open = AgentAuditRecorder.startSession('alpha-agent', c.Id, 'agentforce');
        Id closed = AgentAuditRecorder.startSession('beta-agent', c.Id, 'agentforce');
        AgentAuditRecorder.recordAction(closed, 'beta-agent', 'Query', 'in', 'out', 'step');
        AgentAuditRecorder.sealSession(closed);
        AgentAuditRecorder.verifySession(closed);

        System.assertEquals(2, AgentLedgerActivityController.getRuns(null, null, null, null).size());
        System.assertEquals(open, AgentLedgerActivityController.getRuns('Active', null, null, 10)[0].runId);
        System.assertEquals(closed, AgentLedgerActivityController.getRuns('Closed', 'Verified', null, 10)[0].runId);
        System.assertEquals(1, AgentLedgerActivityController.getRuns(null, 'Not_Checked', null, 10).size());
        System.assertEquals(1, AgentLedgerActivityController.getRuns(null, null, 'alpha', 10).size());
        AgentLedgerActivityController.RunRow row = AgentLedgerActivityController.getRuns(null, null, 'beta', 10)[0];
        System.assertEquals('Closed', row.status);
        System.assertEquals('Verified', row.integrity);
        System.assertEquals(1, row.steps);
        System.assertEquals('Case', row.relatedObject);
        Case named = [SELECT CaseNumber, Subject FROM Case WHERE Id = :c.Id];
        System.assertEquals(named.CaseNumber + (named.Subject == null ? '' : ' ' + named.Subject), row.relatedName,
            'the page shows the record, not its Id');
    }

    @isTest
    static void subagentSettingsAreListedUnderTheirAgent() {
        AgentLedgerSetupController.AgentView combined = new AgentLedgerSetupController.AgentView();
        combined.apiName = 'Sales_Service_Agent';
        AgentLedgerSetupController.AgentView solo = new AgentLedgerSetupController.AgentView();
        solo.apiName = 'Case_Agent';
        List<AgentLedgerSetupController.SettingView> settings = new List<AgentLedgerSetupController.SettingView>{
            settingView('Sales_Service_Agent_Quote', 'Sales_Service_Agent', 'Tamper_Evident'),
            settingView('Sales_Service_Agent', 'Sales_Service_Agent', null),
            settingView('Sales_Service_Agent_Case', 'Sales_Service_Agent', null),
            settingView('Case_Agent', null, null),
            settingView('retired-agent', 'Retired_Agent', null)
        };

        List<AgentLedgerSetupController.SettingView> unmatched = AgentLedgerSetupController.attachSettings(
            new List<AgentLedgerSetupController.AgentView>{ combined, solo }, settings);

        System.assertEquals('Sales_Service_Agent', combined.setting.agentApiName, 'the agent keeps its own setting');
        System.assertEquals(2, combined.subagentSettings.size(), 'the other Agent Ids are its subagents');
        System.assertEquals('Sales_Service_Agent_Quote', combined.subagentSettings[0].agentApiName);
        System.assertEquals('Case_Agent', solo.setting.agentApiName, 'matched by Agent Id when no agent is named');
        System.assertEquals(0, solo.subagentSettings.size());
        System.assertEquals(1, unmatched.size());
        System.assertEquals('retired-agent', unmatched[0].agentApiName);
    }

    private static AgentLedgerSetupController.SettingView settingView(String agentId, String agentforceAgent, String mode) {
        AgentLedgerSetupController.SettingView v = new AgentLedgerSetupController.SettingView();
        v.agentApiName = agentId;
        v.agentforceAgent = agentforceAgent;
        v.mode = mode;
        return v;
    }

    @isTest
    static void theSetupPageReadsAndSavesSettings() {
        AgentLedgerSetupController.recordsForTest = (List<AgentLedger_Setting__mdt>) System.JSON.deserialize(
            '[{"DeveloperName":"Org_Default","Enabled__c":true,"Mode__c":"Tamper_Evident","Auto_Close_Minutes__c":45},' +
            '{"DeveloperName":"Unknown_Agent","Agent_Api_Name__c":"retired-agent","Enabled__c":false}]',
            List<AgentLedger_Setting__mdt>.class);
        AgentLedgerSetupController.SetupData data = AgentLedgerSetupController.getSetup();
        System.assertEquals('Tamper_Evident', data.orgDefault.mode);
        System.assertEquals(45, data.orgDefault.autoCloseMinutes);
        System.assertEquals(1, data.otherAgentSettings.size(), 'a setting for an agent that no longer exists is still shown');
        System.assertNotEquals(null, data.health);
        System.assert(data.health.permissionSetUsers.containsKey('AgentLedger_Admin'));

        if (AgentLedgerSetupController.canEdit()) {
            AgentLedgerSetupController.SettingView org = data.orgDefault;
            org.mode = 'Activity_Log';
            System.assertEquals(null, AgentLedgerSetupController.saveSetting(org), 'tests build the deployment but do not run it');

            AgentLedgerSetupController.SettingView agentSetting = new AgentLedgerSetupController.SettingView();
            agentSetting.agentApiName = 'case-escalation-agent';
            agentSetting.agentforceAgent = AGENT;
            agentSetting.mode = 'Tamper_Evident';
            agentSetting.policyReference = 'Escalation Policy v3';
            AgentLedgerSetupController.saveSetting(agentSetting);

            AgentLedgerSetupController.SettingView tooLong = new AgentLedgerSetupController.SettingView();
            tooLong.agentApiName = 'case-escalation-agent';
            tooLong.policyReference = 'x'.repeat(256);
            try {
                AgentLedgerSetupController.saveSetting(tooLong);
                System.assert(false, 'a policy reference longer than its field is refused before saving');
            } catch (AuraHandledException e) {
                System.assert(true);
            }

            AgentLedgerSetupController.SettingView noId = new AgentLedgerSetupController.SettingView();
            try {
                AgentLedgerSetupController.saveSetting(noId);
                System.assert(false, 'an agent setting needs an Agent Id');
            } catch (AuraHandledException e) {
                System.assert(true);
            }

            Test.startTest();
            System.assert(AgentLedgerSetupController.setAutoClose(true).autoCloseScheduled);
            System.assert(!AgentLedgerSetupController.setAutoClose(false).autoCloseScheduled);
            System.assertNotEquals(null, AgentLedgerSetupController.runAutoCloseNow());
            Test.stopTest();
        }
    }

    @isTest
    static void agentRecordNamesAreValid() {
        System.assertEquals('case_escalation_agent', AgentLedgerSetupController.developerNameFor(' case-escalation-agent '));
        System.assertEquals('Agent_1st_agent', AgentLedgerSetupController.developerNameFor('1st agent'));
        System.assertEquals(40, AgentLedgerSetupController.developerNameFor('a'.repeat(60)).length());
    }

    @isTest
    static void aFailedSettingsSaveIsReportedToTheSetupPage() {
        String failedJob = 'aaaa1111bbbb2222cccc3333dddd4444';
        String goodJob = 'eeee5555ffff6666aaaa7777bbbb8888';

        Metadata.DeployResult failed = new Metadata.DeployResult();
        failed.status = Metadata.DeployStatus.Failed;
        failed.errorMessage = 'test failure';
        Metadata.DeployMessage problem = new Metadata.DeployMessage();
        problem.problem = 'Policy Reference: data value too large';
        failed.details = new Metadata.DeployDetails();
        failed.details.componentFailures = new List<Metadata.DeployMessage>{ problem };
        new AgentLedgerSettingsCallback(failedJob).handleResult(failed, null);

        Metadata.DeployResult ok = new Metadata.DeployResult();
        ok.status = Metadata.DeployStatus.Succeeded;
        new AgentLedgerSettingsCallback(goodJob).handleResult(ok, null);

        // A result from two days ago is removed when the next one is kept.
        insert new AgentLedger_Save_Status__c(Name = 'old', Completed_At__c = System.now().addDays(-2));
        new AgentLedgerSettingsCallback(goodJob).handleResult(ok, null);
        System.assertEquals(null, AgentLedger_Save_Status__c.getInstance('old'), 'results older than a day are removed');

        AgentLedger_Save_Status__c failedRow = AgentLedger_Save_Status__c.getInstance(failedJob);
        System.assertEquals(false, failedRow.Succeeded__c);
        System.assert(failedRow.Message__c.contains('test failure') && failedRow.Message__c.contains('too large'), failedRow.Message__c);

        // No job, no result: nothing is kept and nothing throws.
        new AgentLedgerSettingsCallback(null).handleResult(null, null);
        System.assertEquals(2, [SELECT COUNT() FROM AgentLedger_Save_Status__c], 'a save with no token keeps nothing');
        System.assert(AgentLedgerSettingsCallback.describeFailure(null).contains('did not report'));

        if (AgentLedgerSetupController.canEdit()) {
            AgentLedgerSetupController.SaveStatus st = AgentLedgerSetupController.getSaveStatus(failedJob);
            System.assert(st.done && !st.succeeded, 'a failed save is reported as failed');
            System.assert(st.message.contains('too large'));
            st = AgentLedgerSetupController.getSaveStatus(goodJob);
            System.assert(st.done && st.succeeded, 'a good save is reported as applied');
            st = AgentLedgerSetupController.getSaveStatus('cccc9999dddd0000eeee1111ffff2222');
            System.assert(!st.done, 'a save still running is not done');
            System.assert(!AgentLedgerSetupController.getSaveStatus(null).done);
        }
    }
}
