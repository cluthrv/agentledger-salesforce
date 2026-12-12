/**
 * AgentLedgerGuardTest
 *
 * Phase 1 step 2: the ledger is append-only, run status is the lifecycle, and
 * verification is recorded as Integrity with Last Verified At.
 */
@isTest
private class AgentLedgerGuardTest {

    private static final String CASE_ID = '500000000000001';

    private static Id closedRun() {
        Id sessionId = AgentAuditRecorder.startSession('case-escalation-agent', CASE_ID, 'agentforce');
        AgentAuditRecorder.recordAction(sessionId, 'case-escalation-agent', 'Query', 'in', 'out', 'Looked up the Case');
        AgentAuditRecorder.recordAction(sessionId, 'case-escalation-agent', 'Decision', 'in', 'Escalate', 'Meets the criteria');
        AgentAuditRecorder.sealSession(sessionId);
        return sessionId;
    }

    /**
     * A user who can reach every ledger record, as an admin can, without the
     * testing permission, whoever runs the tests.
     */
    private static User plainUser() {
        return AgentLedgerTestUsers.ledgerAdmin('alguard');
    }

    private static Agent_Audit_Session__c load(Id sessionId) {
        return [SELECT Status__c, Integrity__c, Last_Verified_At__c, Started_By__c, Related_Object__c, Initiator__c
                FROM Agent_Audit_Session__c WHERE Id = :sessionId];
    }

    @isTest
    static void entriesCannotBeEditedOrDeleted() {
        Id sessionId = closedRun();
        Agent_Audit_Record__c entry = [SELECT Id FROM Agent_Audit_Record__c WHERE Audit_Session__c = :sessionId LIMIT 1];

        System.runAs(plainUser()) {
            System.assert(!AgentLedgerGuard.manualEditsAllowed());
            Database.SaveResult edited = Database.update(new Agent_Audit_Record__c(Id = entry.Id, Reasoning__c = 'rewritten'), false);
            System.assert(!edited.isSuccess(), 'editing an entry is blocked');
            System.assert(edited.getErrors()[0].getMessage().contains('cannot be edited'), edited.getErrors()[0].getMessage());

            Database.DeleteResult deleted = Database.delete(entry.Id, false);
            System.assert(!deleted.isSuccess(), 'deleting an entry is blocked');
        }
    }

    @isTest
    static void protectedRunFieldsCannotBeChanged() {
        Id sessionId = closedRun();

        System.runAs(plainUser()) {
            Database.SaveResult reopened = Database.update(new Agent_Audit_Session__c(Id = sessionId, Status__c = 'Active'), false);
            System.assert(!reopened.isSuccess(), 'reopening a closed run is blocked');

            Database.SaveResult forged = Database.update(new Agent_Audit_Session__c(Id = sessionId, Integrity__c = 'Verified'), false);
            System.assert(!forged.isSuccess(), 'setting the integrity result by hand is blocked');

            // Every field AgentLedger writes is protected, including the ones
            // Check history, the export and the Activity page read.
            Database.SaveResult related = Database.update(new Agent_Audit_Session__c(Id = sessionId, Related_Object__c = 'Account'), false);
            System.assert(!related.isSuccess(), 'changing the related object is blocked');
            System.assert(related.getErrors()[0].getMessage().contains('cannot be changed'), related.getErrors()[0].getMessage());
            System.assert(!Database.update(new Agent_Audit_Session__c(Id = sessionId, Platform__c = 'other'), false).isSuccess(),
                'changing the platform is blocked');
            System.assert(!Database.update(new Agent_Audit_Session__c(Id = sessionId, Initiator__c = 'Support desk'), false).isSuccess(),
                'changing the initiator is blocked');
            System.assert(!Database.update(new Agent_Audit_Session__c(Id = sessionId, Turn_Count__c = 9), false).isSuccess(),
                'changing the turn count is blocked');

            Database.DeleteResult deleted = Database.delete(sessionId, false);
            System.assert(!deleted.isSuccess(), 'deleting a run is blocked');
        }
    }

    @isTest
    static void theTestingPermissionAllowsEditsAndVerificationStillCatchesThem() {
        Id sessionId = closedRun();
        Agent_Audit_Record__c entry = [SELECT Id, Reasoning__c FROM Agent_Audit_Record__c WHERE Audit_Session__c = :sessionId AND Sequence_Number__c = 1];

        AgentLedgerGuard.allowManualEditsForTest = true;
        update new Agent_Audit_Record__c(Id = entry.Id, Reasoning__c = 'rewritten');
        AgentLedgerGuard.allowManualEditsForTest = false;

        System.assert(!AgentAuditRecorder.verifySession(sessionId).valid);
        System.assertEquals('Tampered', load(sessionId).Integrity__c);
    }

    @isTest
    static void theTamperTestingPermissionAllowsEntryEditsOnly() {
        Id sessionId = closedRun();
        Agent_Audit_Record__c entry = [SELECT Id FROM Agent_Audit_Record__c WHERE Audit_Session__c = :sessionId AND Sequence_Number__c = 1];
        Agent_Instructions_Snapshot__c snap = new Agent_Instructions_Snapshot__c(Instructions_Hash__c = 'h');
        AgentLedgerGuard.beginLedgerWrite();
        insert snap;
        AgentLedgerGuard.endLedgerWrite();

        System.runAs(AgentLedgerTestUsers.tamperTester('altamper')) {
            System.assert(AgentLedgerGuard.manualEditsAllowed());
            System.assert(Database.update(new Agent_Audit_Record__c(Id = entry.Id, Reasoning__c = 'rewritten'), false).isSuccess(),
                'the permission allows editing an entry');
            System.assert(!Database.delete(entry.Id, false).isSuccess(), 'but never deleting one');
            System.assert(!Database.insert(new Agent_Audit_Record__c(Audit_Session__c = sessionId, Sequence_Number__c = 9,
                Agent_Id__c = 'x', Action_Type__c = 'Decision', Action_Timestamp__c = DateTime.now(), Record_Hash__c = 'forged'), false).isSuccess(),
                'or adding one');
            System.assert(!Database.update(new Agent_Audit_Session__c(Id = sessionId, Integrity__c = 'Verified'), false).isSuccess(),
                'or changing a run\'s protected fields');
            System.assert(!Database.delete(sessionId, false).isSuccess(), 'or deleting a run');
            System.assert(!Database.update(new Agent_Instructions_Snapshot__c(Id = snap.Id, Content__c = 'rewritten'), false).isSuccess(),
                'or changing a snapshot');
        }
        System.assert(!AgentAuditRecorder.verifySession(sessionId).valid, 'and verification catches the edit');
    }

    @isTest
    static void theEditPermissionWithoutTheTamperTestingPermissionSetIsRefused() {
        Id sessionId = closedRun();
        Agent_Audit_Record__c entry = [SELECT Id FROM Agent_Audit_Record__c WHERE Audit_Session__c = :sessionId AND Sequence_Number__c = 1];

        System.runAs(AgentLedgerTestUsers.editPermissionWithoutTamperTesting('algrant')) {
            System.assert(FeatureManagement.checkPermission(AgentLedgerGuard.EDIT_PERMISSION),
                'the user holds the custom permission, as admins do after an Admins Only install');
            System.assert(!AgentLedgerGuard.manualEditsAllowed(), 'but without the Tamper Testing permission set it is ignored');
            Database.SaveResult edited = Database.update(new Agent_Audit_Record__c(Id = entry.Id, Reasoning__c = 'rewritten'), false);
            System.assert(!edited.isSuccess(), 'editing an entry is blocked');
            System.assert(edited.getErrors()[0].getMessage().contains('cannot be edited'), edited.getErrors()[0].getMessage());
        }
        System.assert(AgentAuditRecorder.verifySession(sessionId).valid, 'the run is unchanged');
    }

    @isTest
    static void verificationRecordsTheResultWithItsTimeAndKeepsTheLifecycle() {
        Id sessionId = closedRun();
        Agent_Audit_Session__c before = load(sessionId);
        System.assertEquals('Closed', before.Status__c);
        System.assertEquals('Not_Checked', before.Integrity__c);
        System.assertEquals(null, before.Last_Verified_At__c);

        System.assert(AgentAuditRecorder.verifySession(sessionId).valid);
        Agent_Audit_Session__c verified = load(sessionId);
        System.assertEquals('Closed', verified.Status__c, 'status stays the lifecycle');
        System.assertEquals('Verified', verified.Integrity__c);
        System.assertNotEquals(null, verified.Last_Verified_At__c);

        // Tamper, then restore: the result follows the current content.
        Agent_Audit_Record__c entry = [SELECT Id, Reasoning__c FROM Agent_Audit_Record__c WHERE Audit_Session__c = :sessionId AND Sequence_Number__c = 0];
        String original = entry.Reasoning__c;
        AgentLedgerGuard.allowManualEditsForTest = true;
        update new Agent_Audit_Record__c(Id = entry.Id, Reasoning__c = 'rewritten');
        System.assert(!AgentAuditRecorder.verifySession(sessionId).valid);
        System.assertEquals('Tampered', load(sessionId).Integrity__c);
        update new Agent_Audit_Record__c(Id = entry.Id, Reasoning__c = original);
        AgentLedgerGuard.allowManualEditsForTest = false;
        System.assert(AgentAuditRecorder.verifySession(sessionId).valid);
        System.assertEquals('Verified', load(sessionId).Integrity__c);
    }

    @isTest
    static void runsWithAnEarlierStatusMoveToClosedWhenVerified() {
        Id sessionId = closedRun();
        AgentLedgerGuard.allowManualEditsForTest = true;
        update new Agent_Audit_Session__c(Id = sessionId, Status__c = 'Verified');
        AgentLedgerGuard.allowManualEditsForTest = false;

        System.assert(AgentAuditRecorder.verifySession(sessionId).valid, 'a run with an earlier status still verifies');
        Agent_Audit_Session__c after = load(sessionId);
        System.assertEquals('Closed', after.Status__c);
        System.assertEquals('Verified', after.Integrity__c);
    }

    @isTest
    static void newRunsRecordWhoStartedThemAndTheRelatedObject() {
        Id sessionId = AgentAuditRecorder.startSession('case-escalation-agent', CASE_ID, 'agentforce');
        Agent_Audit_Session__c run = load(sessionId);
        System.assertEquals(UserInfo.getUserId(), run.Started_By__c);
        System.assertEquals('Case', run.Related_Object__c);
        System.assertEquals('Active', run.Status__c);
    }

    @isTest
    static void theRecordPageShowsLifecycleAndIntegrity() {
        Id sessionId = closedRun();
        AgentAuditRecorder.verifySession(sessionId);
        AgentLedgerAccess.readAccessForTest = new Map<Id, Boolean>{ Id.valueOf(CASE_ID) => true }; // the viewer can read the record
        AgentLedgerTimelineController.RunView summary = AgentLedgerTimelineController.getTimeline(CASE_ID, 10, null).runs[0];
        System.assertEquals('Closed', summary.status);
        System.assertEquals('Verified', summary.integrity);
        System.assertNotEquals(null, summary.lastVerifiedAt);
    }
}
