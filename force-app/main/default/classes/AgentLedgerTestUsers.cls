/**
 * AgentLedgerTestUsers
 *
 * Test users that do not depend on who runs the tests. The guard tests need a
 * user who can reach every ledger record (Modify All on the ledger objects, as
 * an admin has) but holds no AgentLedger custom permission, whatever profile
 * the running user has.
 */
@isTest
public class AgentLedgerTestUsers {

    private static final List<String> LEDGER_OBJECTS = new List<String>{
        'Agent_Audit_Session__c', 'Agent_Audit_Record__c', 'Agent_Instructions_Snapshot__c'
    };

    /** A Standard User with Modify All on the ledger objects and no AgentLedger permission. */
    public static User ledgerAdmin(String alias) {
        return create(alias, false);
    }

    /** As ledgerAdmin, plus the AgentLedger Tamper Testing permission set. */
    public static User tamperTester(String alias) {
        return create(alias, true);
    }

    /**
     * As ledgerAdmin, plus the custom permission AgentLedger_Allow_Entry_Edits
     * through another permission set, the way the "Install for Admins Only"
     * profile grant gives it, but without the Tamper Testing permission set.
     */
    public static User editPermissionWithoutTamperTesting(String alias) {
        User u = create(alias, false);
        System.runAs(new User(Id = UserInfo.getUserId())) {
            PermissionSet ps = new PermissionSet(Name = 'AL_Grant_' + alias.left(8) + '_' + String.valueOf(Math.abs(Crypto.getRandomInteger())),
                                                 Label = 'AgentLedger grant ' + alias);
            insert ps;
            Id permissionId = [SELECT Id FROM CustomPermission WHERE DeveloperName = :AgentLedgerGuard.EDIT_PERMISSION LIMIT 1].Id;
            insert new SetupEntityAccess(ParentId = ps.Id, SetupEntityId = permissionId);
            insert new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.Id);
        }
        return u;
    }

    /** A Standard User with one of the package's permission sets, for example AgentLedger_User. */
    public static User withPermissionSet(String alias, String permissionSetName) {
        User u = create(alias, false);
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert new PermissionSetAssignment(AssigneeId = u.Id,
                PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = :permissionSetName LIMIT 1].Id);
        }
        return u;
    }

    private static User create(String alias, Boolean tamperTesting) {
        User me = [SELECT LocaleSidKey, LanguageLocaleKey, EmailEncodingKey, TimeZoneSidKey FROM User WHERE Id = :UserInfo.getUserId()];
        User u = new User(
            ProfileId = plainProfileId(),
            Username = 'agentledger.' + alias + '.' + Crypto.getRandomInteger() + DateTime.now().getTime() + '@example.com',
            Email = 'agentledger.' + alias + '@example.com', LastName = 'Test ' + alias, Alias = alias.left(8),
            TimeZoneSidKey = me.TimeZoneSidKey, LocaleSidKey = me.LocaleSidKey,
            LanguageLocaleKey = me.LanguageLocaleKey, EmailEncodingKey = me.EmailEncodingKey);
        // Setup objects in their own context, so tests can mix them with ledger data.
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert u;
            PermissionSet ps = new PermissionSet(Name = 'AL_Test_' + alias.left(8) + '_' + String.valueOf(Math.abs(Crypto.getRandomInteger())),
                                                 Label = 'AgentLedger test ' + alias);
            insert ps;
            List<ObjectPermissions> perms = new List<ObjectPermissions>();
            for (String objectName : LEDGER_OBJECTS) {
                perms.add(new ObjectPermissions(ParentId = ps.Id, SobjectType = objectName,
                    PermissionsRead = true, PermissionsCreate = true, PermissionsEdit = true, PermissionsDelete = true,
                    PermissionsViewAllRecords = true, PermissionsModifyAllRecords = true));
            }
            insert perms;
            List<PermissionSetAssignment> assignments = new List<PermissionSetAssignment>{
                new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.Id)
            };
            if (tamperTesting) {
                assignments.add(new PermissionSetAssignment(AssigneeId = u.Id,
                    PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'AgentLedger_Tamper_Testing' LIMIT 1].Id));
            }
            insert assignments;
        }
        return u;
    }

    /** The Standard User profile, or any profile without Modify All Data or Customize Application. */
    private static Id plainProfileId() {
        List<Profile> standard = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
        if (!standard.isEmpty()) {
            return standard[0].Id;
        }
        return [SELECT Id FROM Profile WHERE UserType = 'Standard' AND PermissionsModifyAllData = false
                AND PermissionsCustomizeApplication = false LIMIT 1].Id;
    }
}
