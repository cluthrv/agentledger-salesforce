/**
 * AgentLedgerRecordedActionsTest
 *
 * Phase 1 step 4: Get, Update and Create Record (AgentLedger), automatic runs,
 * the "If Logging Fails" setting, privacy settings, and auto-close.
 */
@isTest
private class AgentLedgerRecordedActionsTest {

    private static final String AGENT = 'case-escalation-agent';

    private static void settings(String orgMode, String extraOrgJson) {
        AgentLedgerSettings.recordsForTest = (List<AgentLedger_Setting__mdt>) System.JSON.deserialize(
            '[{"DeveloperName":"Org_Default","Enabled__c":true,"Mode__c":"' + orgMode + '","Store_Field_Values__c":true' +
            (extraOrgJson == null ? '' : ',' + extraOrgJson) + '},' +
            '{"DeveloperName":"Off","Agent_Api_Name__c":"off-agent","Enabled__c":false}]',
            List<AgentLedger_Setting__mdt>.class);
    }

    private static Case newCase() {
        Case c = new Case(Subject = 'Generator assembly unclear', Status = 'New', Priority = 'Medium', Origin = 'Web');
        insert c;
        return c;
    }

    private static UpdateRecordAgentLedgerAction.Result updateCase(Id caseId, String fieldValues, String agentId, Id sessionId) {
        UpdateRecordAgentLedgerAction.Request req = new UpdateRecordAgentLedgerAction.Request();
        req.recordId = caseId;
        req.fieldValues = fieldValues;
        req.reasoning = 'High priority and not yet escalated.';
        req.agentId = agentId;
        req.sessionId = sessionId;
        return UpdateRecordAgentLedgerAction.execute(new List<UpdateRecordAgentLedgerAction.Request>{ req })[0];
    }

    @isTest
    static void updateChangesTheRecordAndLogsBeforeAndAfter() {
        settings('Tamper_Evident', null);
        Case c = newCase();

        UpdateRecordAgentLedgerAction.Result res = updateCase(c.Id, '{"Status": "Escalated", "priority": "High"}', AGENT, null);
        System.assert(res.success, res.errorMessage);
        System.assert(res.logged);
        System.assert(res.changes.contains('Status: New → Escalated'), res.changes);

        Case after = [SELECT Status, Priority FROM Case WHERE Id = :c.Id];
        System.assertEquals('Escalated', after.Status);
        System.assertEquals('High', after.Priority);

        Agent_Audit_Record__c entry = [SELECT Action_Type__c, Capture_Method__c, Target_Record_Id__c, Target_Object__c,
                                       Field_Changes__c, Summary__c, Reasoning__c, Audit_Session__c
                                       FROM Agent_Audit_Record__c WHERE Audit_Session__c = :res.sessionId];
        System.assertEquals('Data_Change', entry.Action_Type__c);
        System.assertEquals('Recorded_Action', entry.Capture_Method__c);
        System.assertEquals(String.valueOf(c.Id), entry.Target_Record_Id__c);
        System.assertEquals('Case', entry.Target_Object__c);
        System.assert(entry.Summary__c.startsWith('Updated Case '), entry.Summary__c);

        List<Object> changes = (List<Object>) System.JSON.deserializeUntyped(entry.Field_Changes__c);
        System.assertEquals(2, changes.size());
        Map<String, Object> status = (Map<String, Object>) changes[0];
        if (status.get('field') != 'Status') {
            status = (Map<String, Object>) changes[1];
        }
        System.assertEquals('New', status.get('before'));
        System.assertEquals('Escalated', status.get('after'));

        Agent_Audit_Session__c run = [SELECT Related_Record_Id__c, Mode__c FROM Agent_Audit_Session__c WHERE Id = :res.sessionId];
        System.assertEquals(String.valueOf(c.Id), run.Related_Record_Id__c, 'the run is about the updated record');
        System.assertEquals('Tamper_Evident', run.Mode__c);

        AgentAuditRecorder.sealSession(res.sessionId);
        System.assert(AgentAuditRecorder.verifySession(res.sessionId).valid);
    }

    @isTest
    static void stepsOfOneConversationShareARun() {
        settings('Activity_Log', null);
        Case c = newCase();

        GetRecordAgentLedgerAction.Request get = new GetRecordAgentLedgerAction.Request();
        get.recordId = c.Id;
        get.fields = 'Status, Priority, Subject';
        get.agentId = AGENT;
        GetRecordAgentLedgerAction.Result got = GetRecordAgentLedgerAction.execute(new List<GetRecordAgentLedgerAction.Request>{ get })[0];
        System.assert(got.success, got.errorMessage);
        Map<String, Object> values = (Map<String, Object>) System.JSON.deserializeUntyped(got.recordJson);
        System.assertEquals('Medium', values.get('Priority'));

        UpdateRecordAgentLedgerAction.Result updated = updateCase(c.Id, '{"Status": "Escalated"}', AGENT, null);
        System.assertEquals(got.sessionId, updated.sessionId, 'lookup and update are in the same run');
        System.assertEquals(2, [SELECT COUNT() FROM Agent_Audit_Record__c WHERE Audit_Session__c = :got.sessionId]);

        // Another record starts its own run.
        Case other = newCase();
        System.assertNotEquals(got.sessionId, updateCase(other.Id, '{"Status": "Escalated"}', AGENT, null).sessionId);
    }

    private static GetRecordAgentLedgerAction.Result getFields(Id recordId, String fields) {
        GetRecordAgentLedgerAction.Request get = new GetRecordAgentLedgerAction.Request();
        get.recordId = recordId;
        get.fields = fields;
        get.agentId = AGENT;
        return GetRecordAgentLedgerAction.execute(new List<GetRecordAgentLedgerAction.Request>{ get })[0];
    }

    @isTest
    static void fieldsCanBeNamedByTheirLabels() {
        settings('Activity_Log', '"Never_Store_Fields__c":"Opportunity.StageName"');
        Opportunity o = new Opportunity(Name = 'Label test', StageName = 'Prospecting', CloseDate = Date.today().addDays(30),
                                        Amount = 20000, NextStep = 'Demo');
        insert o;

        // Labels, including ones with spaces, as agents see them on the page.
        GetRecordAgentLedgerAction.Result got = getFields(o.Id, 'Amount, Close Date, Next Step, Stage');
        System.assert(got.success, got.errorMessage);
        Map<String, Object> values = (Map<String, Object>) System.JSON.deserializeUntyped(got.recordJson);
        System.assert(values.containsKey('CloseDate') && values.containsKey('NextStep') && values.containsKey('StageName'), got.recordJson);

        // A space-separated list of API names still works.
        System.assert(getFields(o.Id, 'Amount NextStep').success);

        GetRecordAgentLedgerAction.Result unknown = getFields(o.Id, 'Amount, Close Daet');
        System.assert(!unknown.success);
        System.assert(unknown.errorMessage.contains('no field named Close Daet'), unknown.errorMessage);
        unknown = getFields(o.Id, 'Amount Stagee');
        System.assert(unknown.errorMessage.contains('no field named Stagee'), unknown.errorMessage);

        // An update by label changes the field, and a never-store field named by
        // its label keeps its value out of the log.
        UpdateRecordAgentLedgerAction.Result res = updateCase(o.Id, '{"Stage": "Needs Analysis"}', AGENT, null);
        System.assert(res.success, res.errorMessage);
        System.assertEquals('Needs Analysis', [SELECT StageName FROM Opportunity WHERE Id = :o.Id].StageName);
        for (Agent_Audit_Record__c e : [SELECT Input_Context__c, Field_Changes__c FROM Agent_Audit_Record__c
                                        WHERE Audit_Session__c = :res.sessionId AND Action_Type__c = 'Data_Change']) {
            System.assert(e.Input_Context__c == null || !e.Input_Context__c.contains('Needs Analysis'), e.Input_Context__c);
            System.assert(e.Field_Changes__c == null || !e.Field_Changes__c.contains('Needs Analysis'), e.Field_Changes__c);
        }

        // The same field twice (label and API name) is refused.
        UpdateRecordAgentLedgerAction.Result twice = updateCase(o.Id, '{"Stage": "Qualification", "StageName": "Qualification"}', AGENT, null);
        System.assert(!twice.success);
        System.assert(twice.errorMessage.contains('more than once'), twice.errorMessage);
        System.assertEquals('Needs Analysis', [SELECT StageName FROM Opportunity WHERE Id = :o.Id].StageName);
    }

    @isTest
    static void picklistValuesMustBeOnesTheFieldOffers() {
        settings('Activity_Log', null);
        Opportunity o = new Opportunity(Name = 'Picklist test', StageName = 'Prospecting', CloseDate = Date.today().addDays(30));
        insert o;

        // A value the picklist does not offer is refused, with the valid values, and logged as an Error.
        UpdateRecordAgentLedgerAction.Result banana = updateCase(o.Id, '{"StageName": "Banana"}', AGENT, null);
        System.assert(!banana.success);
        System.assert(banana.errorMessage.contains('Banana is not a valid value for Stage.'), banana.errorMessage);
        System.assert(banana.errorMessage.contains('Valid values: ') && banana.errorMessage.contains('Prospecting'), banana.errorMessage);
        System.assertEquals('Prospecting', [SELECT StageName FROM Opportunity WHERE Id = :o.Id].StageName);
        Agent_Audit_Record__c failed = [SELECT Action_Type__c, Summary__c FROM Agent_Audit_Record__c WHERE Action_Type__c = 'Error'];
        System.assertEquals('Error', failed.Action_Type__c);

        // Case is ignored, and the stored value is the API value.
        UpdateRecordAgentLedgerAction.Result ok = updateCase(o.Id, '{"StageName": "needs analysis"}', AGENT, null);
        System.assert(ok.success, ok.errorMessage);
        System.assertEquals('Needs Analysis', [SELECT StageName FROM Opportunity WHERE Id = :o.Id].StageName);

        // Create checks picklists too.
        CreateRecordAgentLedgerAction.Request req = new CreateRecordAgentLedgerAction.Request();
        req.objectApiName = 'Task';
        req.fieldValues = '{"Subject": "Follow up", "Status": "Sort of started"}';
        req.reasoning = 'Follow up with the customer.';
        req.agentId = AGENT;
        CreateRecordAgentLedgerAction.Result created = CreateRecordAgentLedgerAction.execute(new List<CreateRecordAgentLedgerAction.Request>{ req })[0];
        System.assert(!created.success);
        System.assert(created.errorMessage.contains('Sort of started is not a valid value for Status.'), created.errorMessage);
        System.assertEquals(0, [SELECT COUNT() FROM Task WHERE Subject = 'Follow up']);
    }

    @isTest
    static void aPicklistValueCanBeNamedByItsLabel() {
        Schema.DescribeFieldResult stage = Opportunity.StageName.getDescribe();
        Schema.PicklistEntry first;
        for (Schema.PicklistEntry e : stage.getPicklistValues()) {
            if (e.isActive()) {
                first = e;
                break;
            }
        }
        System.assertEquals(first.getValue(), AgentLedgerRecordSupport.coerce(stage, '  ' + first.getLabel().toUpperCase() + ' '));
        System.assertEquals(null, AgentLedgerRecordSupport.coerce(stage, ' '));
    }

    @isTest
    static void datesAndNumbersAreLoggedAsTheFieldShowsThem() {
        Schema.DescribeFieldResult closeDate = Opportunity.CloseDate.getDescribe();
        Schema.DescribeFieldResult expected = Opportunity.ExpectedRevenue.getDescribe();
        System.assertEquals('2027-01-08', AgentLedgerRecordSupport.format(Date.newInstance(2027, 1, 8), closeDate));
        System.assertEquals('1111.1', AgentLedgerRecordSupport.format(Double.valueOf('1111.1000000000001'), expected));
        System.assertEquals('20000', AgentLedgerRecordSupport.format(Decimal.valueOf('20000.00'), Opportunity.Amount.getDescribe()));
        System.assertEquals('not a date', AgentLedgerRecordSupport.format('not a date', closeDate), 'an unexpected value falls back to text');
        System.assertEquals(null, AgentLedgerRecordSupport.format(null, closeDate));

        settings('Activity_Log', null);
        Opportunity o = new Opportunity(Name = 'Format test', StageName = 'Prospecting', CloseDate = Date.newInstance(2027, 1, 1),
                                        Amount = 11111, NextStep = 'Demo');
        insert o;
        UpdateRecordAgentLedgerAction.Result res = updateCase(o.Id, '{"Close Date": "2026-12-14", "Stage": "Needs Analysis"}', AGENT, null);
        System.assert(res.success, res.errorMessage);
        Agent_Audit_Record__c e = [SELECT Summary__c, Field_Changes__c FROM Agent_Audit_Record__c
                                   WHERE Audit_Session__c = :res.sessionId AND Action_Type__c = 'Data_Change' LIMIT 1];
        System.assert(e.Summary__c.contains('Close Date: 2027-01-01 → 2026-12-14'), e.Summary__c);
        System.assert(!e.Field_Changes__c.contains('T00:00:00'), e.Field_Changes__c);
        System.assert(!e.Field_Changes__c.contains('00000'), 'no floating-point noise: ' + e.Field_Changes__c);

        GetRecordAgentLedgerAction.Result got = getFields(o.Id, 'Close Date, Amount');
        System.assert(got.recordJson.contains('"CloseDate":"2026-12-14"'), got.recordJson);
    }

    @isTest
    static void invalidRequestsChangeNothingAndAreLoggedAsErrors() {
        settings('Activity_Log', null);
        Case c = newCase();

        UpdateRecordAgentLedgerAction.Result unknownField = updateCase(c.Id, '{"NotAField__c": "x"}', AGENT, null);
        System.assert(!unknownField.success);
        System.assert(unknownField.errorMessage.contains('no field named'), unknownField.errorMessage);

        UpdateRecordAgentLedgerAction.Result notJson = updateCase(c.Id, 'Status = Escalated', AGENT, null);
        System.assert(!notJson.success);
        System.assert(notJson.errorMessage.contains('JSON'), notJson.errorMessage);

        UpdateRecordAgentLedgerAction.Result badDate = updateCase(c.Id, '{"Status": "Escalated", "ClosedDate": "not a date"}', AGENT, null);
        System.assert(!badDate.success);

        System.assertEquals('New', [SELECT Status FROM Case WHERE Id = :c.Id].Status);
        // Each failed attempt is in the log as an Error, and no change is.
        List<Agent_Audit_Record__c> entries = [SELECT Action_Type__c, Summary__c, Target_Object__c FROM Agent_Audit_Record__c];
        System.assertEquals(3, entries.size());
        for (Agent_Audit_Record__c e : entries) {
            System.assertEquals('Error', e.Action_Type__c);
            System.assert(e.Summary__c.startsWith('Update Record failed: '), e.Summary__c);
            System.assertEquals('Case', e.Target_Object__c);
        }
    }

    @isTest
    static void aFailedReadIsLoggedAndPrivacySettingsHideTheErrorText() {
        settings('Activity_Log', null);
        Case c = newCase();
        GetRecordAgentLedgerAction.Request get = new GetRecordAgentLedgerAction.Request();
        get.recordId = c.Id;
        get.agentId = AGENT;
        get.fields = 'Status, Stage';
        get.reasoning = 'Check the case status.';
        System.assert(!GetRecordAgentLedgerAction.execute(new List<GetRecordAgentLedgerAction.Request>{ get })[0].success);
        Agent_Audit_Record__c failed = [SELECT Action_Type__c, Capture_Method__c, Reasoning__c, Input_Context__c, Output_Result__c,
                                        Audit_Session__r.Related_Record_Id__c FROM Agent_Audit_Record__c];
        System.assertEquals('Error', failed.Action_Type__c);
        System.assertEquals('Recorded_Action', failed.Capture_Method__c);
        System.assertEquals('Check the case status.', failed.Reasoning__c);
        System.assertEquals('Fields: Status, Stage', failed.Input_Context__c);
        System.assert(failed.Output_Result__c.contains('no field named Stage'), failed.Output_Result__c);
        System.assertEquals(String.valueOf(c.Id), failed.Audit_Session__r.Related_Record_Id__c, 'logged in the run for this record');

        // When some values must not be stored, the error text is not kept: it can quote a value.
        settings('Activity_Log', '"Never_Store_Fields__c":"Case.Description"');
        System.assert(!GetRecordAgentLedgerAction.execute(new List<GetRecordAgentLedgerAction.Request>{ get })[0].success);
        Agent_Audit_Record__c hidden = [SELECT Output_Result__c FROM Agent_Audit_Record__c ORDER BY Sequence_Number__c DESC LIMIT 1];
        System.assert(!hidden.Output_Result__c.contains('Stage'), hidden.Output_Result__c);

        // A turned-off Agent Id cannot hide a failure: AgentLedger actions always record.
        Integer before = [SELECT COUNT() FROM Agent_Audit_Record__c];
        get.agentId = 'off-agent';
        System.assert(!GetRecordAgentLedgerAction.execute(new List<GetRecordAgentLedgerAction.Request>{ get })[0].success);
        System.assertEquals(before + 1, [SELECT COUNT() FROM Agent_Audit_Record__c]);
    }

    @isTest
    static void knockOnChangesAreLoggedAsAutomatic() {
        settings('Tamper_Evident', null);
        // Moving the Stage resets Probability to the new stage's default.
        Opportunity o = new Opportunity(Name = 'Knock-on', StageName = 'Prospecting', Probability = 22,
                                        Amount = 50000, CloseDate = Date.today().addDays(30));
        insert o;

        UpdateRecordAgentLedgerAction.Request req = new UpdateRecordAgentLedgerAction.Request();
        req.recordId = o.Id;
        req.fieldValues = '{"StageName": "Needs Analysis"}';
        req.reasoning = 'All three criteria passed.';
        req.agentId = AGENT;
        UpdateRecordAgentLedgerAction.Result res = UpdateRecordAgentLedgerAction.execute(
            new List<UpdateRecordAgentLedgerAction.Request>{ req })[0];
        System.assert(res.success, res.errorMessage);

        Decimal probability = [SELECT Probability FROM Opportunity WHERE Id = :o.Id].Probability;
        Agent_Audit_Record__c entry = [SELECT Field_Changes__c FROM Agent_Audit_Record__c WHERE Audit_Session__c = :res.sessionId];
        Map<String, Map<String, Object>> byField = new Map<String, Map<String, Object>>();
        for (Object c : (List<Object>) System.JSON.deserializeUntyped(entry.Field_Changes__c)) {
            Map<String, Object> m = (Map<String, Object>) c;
            byField.put((String) m.get('field'), m);
        }
        System.assertEquals(null, byField.get('StageName').get('automatic'), 'the requested change is not automatic');
        if (probability != 22) {
            System.assertEquals(true, byField.get('Probability').get('automatic'), entry.Field_Changes__c);
            System.assert(res.changes.contains('(set automatically)'), res.changes);
        } else {
            System.assert(!byField.containsKey('Probability'), 'an unchanged field is not logged');
        }
        System.assert(!byField.containsKey('LastModifiedDate') && !byField.containsKey('SystemModstamp'), entry.Field_Changes__c);

        AgentAuditRecorder.sealSession(res.sessionId);
        System.assert(AgentAuditRecorder.verifySession(res.sessionId).valid);
    }

    @isTest
    static void noChangeIsStillLogged() {
        settings('Activity_Log', null);
        Case c = newCase();
        UpdateRecordAgentLedgerAction.Result res = updateCase(c.Id, '{"Status": "New"}', AGENT, null);
        System.assert(res.success, res.errorMessage);
        System.assert(res.changes.startsWith('No change'), res.changes);
        System.assertEquals(1, [SELECT COUNT() FROM Agent_Audit_Record__c]);
    }

    @isTest
    static void inTamperModesAChangeThatCannotBeLoggedIsRolledBack() {
        settings('Tamper_Evident', null);
        Case c = newCase();
        AgentAuditRecorder.failEntriesForTest = true;
        UpdateRecordAgentLedgerAction.Result res = updateCase(c.Id, '{"Status": "Escalated"}', AGENT, null);
        AgentAuditRecorder.failEntriesForTest = false;
        System.assert(!res.success);
        System.assert(res.errorMessage.startsWith('The change was not made because it could not be logged'), res.errorMessage);
        System.assertEquals('New', [SELECT Status FROM Case WHERE Id = :c.Id].Status, 'the change was rolled back');
    }

    @isTest
    static void inActivityLogModeAChangeThatCannotBeLoggedIsKept() {
        settings('Activity_Log', null);
        Case c = newCase();
        AgentAuditRecorder.failEntriesForTest = true;
        UpdateRecordAgentLedgerAction.Result res = updateCase(c.Id, '{"Status": "Escalated"}', AGENT, null);
        AgentAuditRecorder.failEntriesForTest = false;
        System.assert(res.success);
        System.assert(!res.logged);
        System.assert(res.errorMessage.startsWith('The change was made but could not be logged'), res.errorMessage);
        System.assertEquals('Escalated', [SELECT Status FROM Case WHERE Id = :c.Id].Status);
    }

    @isTest
    static void aClosedRunsSessionIdStartsANewRun() {
        settings('Tamper_Evident', null);
        Case c = newCase();
        Id closedRun = AgentAuditRecorder.startSession(AGENT, c.Id, 'agentforce');
        AgentAuditRecorder.recordAction(closedRun, AGENT, 'Query', 'in', 'out', 'first step');
        AgentAuditRecorder.sealSession(closedRun);

        UpdateRecordAgentLedgerAction.Result res = updateCase(c.Id, '{"Status": "Escalated"}', AGENT, closedRun);
        System.assert(res.success, res.errorMessage);
        System.assert(res.logged);
        System.assertNotEquals(closedRun, res.sessionId, 'a closed run is never written to; the step goes to an open run');
        Boolean noted = false;
        for (Agent_Audit_Record__c e : [SELECT Input_Context__c FROM Agent_Audit_Record__c WHERE Audit_Session__c = :res.sessionId]) {
            if (e.Input_Context__c != null && e.Input_Context__c.startsWith('Session Id ' + closedRun)) {
                noted = true;
            }
        }
        System.assert(noted, 'the step says which Session Id was given and why it was recorded elsewhere');
    }

    @isTest
    static void privacySettingsKeepValuesOutOfTheLog() {
        settings('Activity_Log', '"Never_Store_Fields__c":"Case.Subject"');
        Case c = newCase();
        UpdateRecordAgentLedgerAction.Result res = updateCase(c.Id, '{"Subject": "Customer SSN 123-45-6789", "Status": "Escalated"}', AGENT, null);
        System.assert(res.success, res.errorMessage);
        String stored = [SELECT Field_Changes__c FROM Agent_Audit_Record__c WHERE Audit_Session__c = :res.sessionId].Field_Changes__c;
        System.assert(!stored.contains('123-45-6789'), 'a never-store field keeps its value out of the log');
        System.assert(stored.contains(AgentLedgerRecordSupport.NOT_STORED));
        System.assert(stored.contains('Escalated'), 'other fields are stored');
    }

    @isTest
    static void aTurnedOffAgentIdIsStillRecordedByAgentLedgerActions() {
        settings('Activity_Log', null);
        Case c = newCase();
        UpdateRecordAgentLedgerAction.Result res = updateCase(c.Id, '{"Status": "Escalated"}', 'off-agent', null);
        System.assert(res.success, res.errorMessage);
        System.assertNotEquals(null, res.sessionId, 'passing a turned-off Agent Id does not skip the log');
        System.assertEquals('Escalated', [SELECT Status FROM Case WHERE Id = :c.Id].Status);
        System.assertEquals(1, [SELECT COUNT() FROM Agent_Audit_Record__c WHERE Audit_Session__c = :res.sessionId]);
    }

    @isTest
    static void aSessionIdOnlyWorksForTheSameAgentsOpenRun() {
        settings('Activity_Log', null);
        Case c = newCase();
        Id other = AgentAuditRecorder.startSession('other-agent', String.valueOf(c.Id), 'agentforce');

        UpdateRecordAgentLedgerAction.Result res = updateCase(c.Id, '{"Status": "Escalated"}', AGENT, other);
        System.assert(res.success, res.errorMessage);
        System.assertNotEquals(other, res.sessionId, 'another agent\'s run is not written to');
        System.assertEquals(0, [SELECT COUNT() FROM Agent_Audit_Record__c WHERE Audit_Session__c = :other]);
        System.assertEquals(AGENT, [SELECT Agent_Id__c FROM Agent_Audit_Session__c WHERE Id = :res.sessionId].Agent_Id__c);

        UpdateRecordAgentLedgerAction.Result again = updateCase(c.Id, '{"Priority": "High"}', AGENT, res.sessionId);
        System.assertEquals(res.sessionId, again.sessionId, 'the agent\'s own open run is used');
        System.assert(AgentLedgerRuns.sameAgent(' Case-Escalation-Agent ', AGENT));
    }

    @isTest
    static void theSampleAgentIdIsReserved() {
        settings('Activity_Log', null);
        Case c = newCase();
        UpdateRecordAgentLedgerAction.Result res = updateCase(c.Id, '{"Status": "Escalated"}', AgentLedgerSample.AGENT_ID, null);
        System.assert(!res.success, 'an agent cannot pass the sample Agent Id');
        System.assert(res.errorMessage.contains('reserved'), res.errorMessage);
        System.assertEquals('New', [SELECT Status FROM Case WHERE Id = :c.Id].Status, 'and its change is not made');
        System.assertEquals(0, [SELECT COUNT() FROM Agent_Audit_Session__c WHERE Agent_Id__c = :AgentLedgerSample.AGENT_ID]);
    }

    @isTest
    static void createMakesTheRecordAndLogsIt() {
        settings('Activity_Log', null);
        Case parent = newCase();
        CreateRecordAgentLedgerAction.Request req = new CreateRecordAgentLedgerAction.Request();
        req.objectApiName = 'Task';
        req.fieldValues = '{"Subject": "Call the customer about the escalation", "WhatId": "' + parent.Id + '", "Status": "Not Started", "ActivityDate": "2026-11-20"}';
        req.reasoning = 'The customer should hear about the escalation today.';
        req.agentId = AGENT;
        req.relatedRecordId = parent.Id;
        CreateRecordAgentLedgerAction.Result res = CreateRecordAgentLedgerAction.execute(new List<CreateRecordAgentLedgerAction.Request>{ req })[0];
        System.assert(res.success, res.errorMessage);
        System.assert(res.logged);
        System.assertEquals(Date.newInstance(2026, 11, 20), [SELECT ActivityDate FROM Task WHERE Id = :res.recordId].ActivityDate);

        Agent_Audit_Record__c entry = [SELECT Action_Type__c, Target_Object__c, Target_Record_Id__c, Field_Changes__c
                                       FROM Agent_Audit_Record__c WHERE Audit_Session__c = :res.sessionId];
        System.assertEquals('Create', entry.Action_Type__c);
        System.assertEquals('Task', entry.Target_Object__c);
        System.assertEquals(String.valueOf(res.recordId), entry.Target_Record_Id__c);
        System.assertEquals(String.valueOf(parent.Id),
            [SELECT Related_Record_Id__c FROM Agent_Audit_Session__c WHERE Id = :res.sessionId].Related_Record_Id__c,
            'the run appears on the related record');

        req.objectApiName = 'NoSuchObject__c';
        System.assert(!CreateRecordAgentLedgerAction.execute(new List<CreateRecordAgentLedgerAction.Request>{ req })[0].success);
    }

    @isTest
    static void getWithoutFieldsReadsAccessibleFields() {
        settings('Activity_Log', null);
        Case c = newCase();
        GetRecordAgentLedgerAction.Request get = new GetRecordAgentLedgerAction.Request();
        get.recordId = c.Id;
        get.agentId = AGENT;
        GetRecordAgentLedgerAction.Result got = GetRecordAgentLedgerAction.execute(new List<GetRecordAgentLedgerAction.Request>{ get })[0];
        System.assert(got.success, got.errorMessage);
        System.assert(((Map<String, Object>) System.JSON.deserializeUntyped(got.recordJson)).containsKey('Subject'));

        get.fields = 'Status, NotAField';
        System.assert(!GetRecordAgentLedgerAction.execute(new List<GetRecordAgentLedgerAction.Request>{ get })[0].success);
    }

    @isTest
    static void autoCloseMarksInactiveRunsIncomplete() {
        settings('Tamper_Evident', '"Auto_Close_Minutes__c":30');
        Case c = newCase();
        Id withEntries = AgentAuditRecorder.startSession(AGENT, c.Id, 'agentforce');
        AgentAuditRecorder.recordAction(withEntries, AGENT, 'Query', 'in', 'out', 'looked');
        Id empty = AgentAuditRecorder.startSession(AGENT, c.Id, 'agentforce');
        Id recent = AgentAuditRecorder.startSession(AGENT, c.Id, 'agentforce');

        AgentLedgerGuard.allowManualEditsForTest = true; // age two runs
        update new List<Agent_Audit_Session__c>{
            new Agent_Audit_Session__c(Id = withEntries, Last_Activity__c = DateTime.now().addHours(-2)),
            new Agent_Audit_Session__c(Id = empty, Last_Activity__c = DateTime.now().addHours(-2))
        };
        AgentLedgerGuard.allowManualEditsForTest = false;

        Test.startTest();
        Database.executeBatch(new AgentLedgerAutoClose(), AgentLedgerAutoClose.BATCH_SIZE);
        Test.stopTest();

        Agent_Audit_Session__c closed = [SELECT Status__c, Merkle_Root__c FROM Agent_Audit_Session__c WHERE Id = :withEntries];
        System.assertEquals('Incomplete', closed.Status__c);
        System.assertNotEquals(null, closed.Merkle_Root__c, 'a run with entries is sealed');
        System.assert(AgentAuditRecorder.verifySession(withEntries).valid);
        System.assertEquals('Incomplete', [SELECT Status__c FROM Agent_Audit_Session__c WHERE Id = :empty].Status__c);
        System.assertEquals('Active', [SELECT Status__c FROM Agent_Audit_Session__c WHERE Id = :recent].Status__c, 'recent runs stay open');
    }

    @isTest
    static void autoCloseCanBeScheduled() {
        Test.startTest();
        Id jobId = AgentLedgerAutoClose.scheduleHourly();
        Id again = AgentLedgerAutoClose.scheduleHourly();
        Test.stopTest();
        System.assertNotEquals(null, jobId);
        System.assertEquals(jobId, again, 'scheduling twice keeps the one job, whether or not the org already had it');
        System.assertEquals('0 0 * * * ?', [SELECT CronExpression FROM CronTrigger WHERE Id = :jobId].CronExpression);
    }

    @isTest
    static void theSchedulerStartsAutoCloseByName() {
        Test.startTest();
        new AgentLedgerScheduler().execute(null);
        Test.stopTest();
        System.assertEquals(1, [SELECT COUNT() FROM AsyncApexJob WHERE ApexClass.Name = 'AgentLedgerAutoClose' AND JobType = 'BatchApex']);
    }
}
