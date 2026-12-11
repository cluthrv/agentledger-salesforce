/**
 * AgentLedgerSetupController
 *
 * Data and actions for the AgentLedger Setup page: org-wide settings, settings
 * per Agentforce agent (and per subagent, when an agent's subagents pass their
 * own Agent Ids), health, and the auto-close job.
 *
 * Settings are custom metadata (AgentLedger_Setting__mdt), saved through the
 * Metadata API, so they deploy between sandboxes and production like any other
 * configuration. Saving needs the Customize Application permission.
 */
public with sharing class AgentLedgerSetupController {

    public class SettingView {
        @AuraEnabled public String developerName { get; set; }
        @AuraEnabled public String agentApiName { get; set; }
        @AuraEnabled public String agentforceAgent { get; set; }
        @AuraEnabled public Boolean enabled { get; set; }
        @AuraEnabled public String mode { get; set; }
        @AuraEnabled public String onLogFailure { get; set; }
        @AuraEnabled public Integer autoCloseMinutes { get; set; }
        @AuraEnabled public Boolean storeFieldValues { get; set; }
        @AuraEnabled public String neverStoreFields { get; set; }
        @AuraEnabled public String policyReference { get; set; }
        @AuraEnabled public String policyText { get; set; }
    }

    public class AgentView {
        @AuraEnabled public String label;
        @AuraEnabled public String apiName;
        @AuraEnabled public String kind;
        @AuraEnabled public SettingView setting;
        /** Settings for this agent's subagents: other Agent Ids mapped to this agent. */
        @AuraEnabled public List<SettingView> subagentSettings = new List<SettingView>();
    }

    public class Health {
        @AuraEnabled public Integer totalRuns = 0;
        @AuraEnabled public Integer activeRuns = 0;
        @AuraEnabled public Integer incompleteRuns = 0;
        @AuraEnabled public Integer tamperedRuns = 0;
        @AuraEnabled public Integer snapshots = 0;
        @AuraEnabled public Boolean autoCloseScheduled = false;
        @AuraEnabled public DateTime autoCloseNextRun;
        @AuraEnabled public Map<String, Integer> permissionSetUsers = new Map<String, Integer>();
    }

    /** Getting started: what a new admin still has to do. */
    public class Checklist {
        @AuraEnabled public Boolean orgSaved = false;
        @AuraEnabled public Boolean agentConnected = false;
        @AuraEnabled public Integer agentRuns = 0;
        @AuraEnabled public Integer sampleRuns = 0;
        /** The sample Account, while a sample run exists, so the page can link to it. */
        @AuraEnabled public Id sampleAccountId;
    }

    public class SetupData {
        @AuraEnabled public Boolean canEdit;
        @AuraEnabled public Checklist checklist;
        @AuraEnabled public SettingView orgDefault;
        @AuraEnabled public List<AgentView> agents = new List<AgentView>();
        @AuraEnabled public List<SettingView> otherAgentSettings = new List<SettingView>();
        @AuraEnabled public Health health;
    }

    /** Records to use instead of the org's, for tests. */
    @TestVisible
    private static List<AgentLedger_Setting__mdt> recordsForTest;

    @AuraEnabled
    public static SetupData getSetup() {
        SetupData data = new SetupData();
        data.canEdit = canEdit();
        List<AgentLedger_Setting__mdt> records = recordsForTest != null ? recordsForTest : AgentLedger_Setting__mdt.getAll().values();

        List<SettingView> agentSettings = new List<SettingView>();
        for (AgentLedger_Setting__mdt rec : records) {
            SettingView v = toView(rec);
            if (rec.DeveloperName == AgentLedgerSettings.ORG_DEFAULT) {
                data.orgDefault = v;
            } else {
                agentSettings.add(v);
            }
        }
        Boolean orgSaved = data.orgDefault != null;
        if (!orgSaved) {
            data.orgDefault = defaultOrgView();
        }

        for (BotDefinition bot : [SELECT DeveloperName, MasterLabel, Type FROM BotDefinition ORDER BY MasterLabel]) {
            AgentView a = new AgentView();
            a.label = bot.MasterLabel;
            a.apiName = bot.DeveloperName;
            a.kind = bot.Type == 'InternalCopilot' ? 'Employee agent' : 'Service agent';
            data.agents.add(a);
        }
        data.otherAgentSettings = attachSettings(data.agents, agentSettings);
        data.health = health();

        Checklist c = new Checklist();
        c.orgSaved = orgSaved;
        c.agentConnected = !agentSettings.isEmpty();
        c.sampleRuns = AgentLedgerSample.count();
        c.agentRuns = data.health.totalRuns - c.sampleRuns;
        if (c.sampleRuns > 0) {
            c.sampleAccountId = AgentLedgerSample.accountId();
        }
        data.checklist = c;
        return data;
    }

    /**
     * Attach settings to agents. A setting belongs to the agent it names in
     * Agentforce Agent, or, failing that, to the agent whose API name is its
     * Agent Id. The setting whose Agent Id is the agent's API name (or the first
     * one) is the agent's own; the others are its subagents' settings. Returns
     * the settings that match no agent.
     */
    @TestVisible
    private static List<SettingView> attachSettings(List<AgentView> agents, List<SettingView> settings) {
        Map<String, AgentView> byName = new Map<String, AgentView>();
        for (AgentView a : agents) {
            byName.put(a.apiName.toLowerCase(), a);
        }
        List<SettingView> unmatched = new List<SettingView>();
        for (SettingView v : settings) {
            String key = String.isNotBlank(v.agentforceAgent) ? v.agentforceAgent
                : (String.isNotBlank(v.agentApiName) ? v.agentApiName : '');
            AgentView a = byName.get(key.trim().toLowerCase());
            if (a == null) {
                unmatched.add(v);
            } else {
                a.subagentSettings.add(v);
            }
        }
        for (AgentView a : agents) {
            Integer own = 0;
            for (Integer i = 0; i < a.subagentSettings.size(); i++) {
                String id = a.subagentSettings[i].agentApiName;
                if (id != null && id.trim().equalsIgnoreCase(a.apiName)) {
                    own = i;
                    break;
                }
            }
            if (!a.subagentSettings.isEmpty()) {
                a.setting = a.subagentSettings.remove(own);
            }
        }
        return unmatched;
    }

    /** Create a sample run on a sample Account; returns the Account's Id. */
    @AuraEnabled
    public static Id createSampleRun() {
        requireEditor();
        try {
            return AgentLedgerSample.createRun();
        } catch (DmlException e) {
            throw new AuraHandledException('Could not create the sample: ' + e.getDmlMessage(0));
        }
    }

    /** Remove all sample runs; returns how many were removed. The sample Account is kept. */
    @AuraEnabled
    public static Integer removeSampleRuns() {
        requireEditor();
        return AgentLedgerSample.removeRuns();
    }

    /**
     * Save a setting: the org default (developerName Org_Default) or an agent's.
     * Returns a token for getSaveStatus; the change applies when the deployment completes.
     */
    @AuraEnabled
    public static String saveSetting(SettingView setting) {
        requireEditor();
        if (setting == null) {
            throw new AuraHandledException('Nothing to save.');
        }
        Boolean isOrg = setting.developerName == AgentLedgerSettings.ORG_DEFAULT;
        if (!isOrg && String.isBlank(setting.agentApiName)) {
            throw new AuraHandledException('Agent Id is required: the value the agent passes as Agent Id in AgentLedger actions.');
        }
        String devName = isOrg ? AgentLedgerSettings.ORG_DEFAULT
            : (String.isNotBlank(setting.developerName) ? setting.developerName : developerNameFor(setting.agentApiName));
        validate(setting, devName, isOrg);

        Metadata.CustomMetadata md = new Metadata.CustomMetadata();
        md.fullName = 'AgentLedger_Setting.' + devName;
        md.label = isOrg ? 'Org Default' : setting.agentApiName.left(40);
        md.protected_x = false;
        // Only the org default can turn AgentLedger off: an agent's Agent Id comes from the agent.
        addValue(md, 'Enabled__c', isOrg ? setting.enabled != false : true);
        addValue(md, 'Mode__c', blankToNull(setting.mode));
        addValue(md, 'On_Log_Failure__c', blankToNull(setting.onLogFailure));
        addValue(md, 'Policy_Reference__c', blankToNull(setting.policyReference));
        addValue(md, 'Policy_Text__c', blankToNull(setting.policyText));
        if (isOrg) {
            addValue(md, 'Auto_Close_Minutes__c', setting.autoCloseMinutes);
            addValue(md, 'Store_Field_Values__c', setting.storeFieldValues != false);
            addValue(md, 'Never_Store_Fields__c', blankToNull(setting.neverStoreFields));
        } else {
            addValue(md, 'Agent_Api_Name__c', setting.agentApiName.trim());
            addValue(md, 'Agentforce_Agent__c', blankToNull(setting.agentforceAgent));
        }

        Metadata.DeployContainer container = new Metadata.DeployContainer();
        container.addMetadata(md);
        if (Test.isRunningTest()) {
            return null; // the Metadata API cannot deploy from tests
        }
        String token = EncodingUtil.convertToHex(Crypto.generateAesKey(128));
        Metadata.Operations.enqueueDeployment(container, new AgentLedgerSettingsCallback(token));
        return token;
    }

    public class SaveStatus {
        @AuraEnabled public Boolean done = false;
        @AuraEnabled public Boolean succeeded = false;
        @AuraEnabled public String message;
    }

    /** Whether a settings save (by the token saveSetting returned) has finished, and how. */
    @AuraEnabled
    public static SaveStatus getSaveStatus(String token) {
        requireEditor();
        SaveStatus st = new SaveStatus();
        if (String.isBlank(token) || token.length() > 38) {
            return st;
        }
        AgentLedger_Save_Status__c row = AgentLedger_Save_Status__c.getInstance(token);
        if (row != null) {
            st.done = true;
            st.succeeded = row.Succeeded__c == true;
            st.message = row.Message__c;
        }
        return st;
    }

    /** Turn the hourly auto-close job on or off (off while upgrading AgentLedger). */
    @AuraEnabled
    public static Health setAutoClose(Boolean enabled) {
        requireEditor();
        List<CronTrigger> jobs = [SELECT Id FROM CronTrigger WHERE CronJobDetail.Name = :AgentLedgerAutoClose.JOB_NAME];
        if (enabled == true && jobs.isEmpty()) {
            AgentLedgerAutoClose.scheduleHourly();
        } else if (enabled != true) {
            for (CronTrigger job : jobs) {
                System.abortJob(job.Id);
            }
        }
        return health();
    }

    /** Close inactive runs now. */
    @AuraEnabled
    public static Id runAutoCloseNow() {
        requireEditor();
        return Database.executeBatch(new AgentLedgerAutoClose(), AgentLedgerAutoClose.BATCH_SIZE);
    }

    // ── Helpers ──

    @TestVisible
    private static Boolean canEdit() {
        return [
            SELECT COUNT() FROM PermissionSetAssignment
            WHERE AssigneeId = :UserInfo.getUserId() AND PermissionSet.PermissionsCustomizeApplication = true
        ] > 0;
    }

    private static void requireEditor() {
        if (!canEdit()) {
            throw new AuraHandledException('Changing AgentLedger settings needs the Customize Application permission.');
        }
    }

    private static Health health() {
        Health h = new Health();
        for (AggregateResult ar : [SELECT Status__c s, COUNT(Id) n FROM Agent_Audit_Session__c GROUP BY Status__c]) {
            Integer n = (Integer) ar.get('n');
            String s = (String) ar.get('s');
            h.totalRuns += n;
            if (s == AgentAuditRecorder.STATUS_ACTIVE) {
                h.activeRuns += n;
            } else if (s == AgentAuditRecorder.STATUS_INCOMPLETE) {
                h.incompleteRuns += n;
            }
        }
        h.tamperedRuns = [SELECT COUNT() FROM Agent_Audit_Session__c WHERE Integrity__c = 'Tampered'];
        h.snapshots = [SELECT COUNT() FROM Agent_Instructions_Snapshot__c];
        for (CronTrigger job : [SELECT NextFireTime FROM CronTrigger WHERE CronJobDetail.Name = :AgentLedgerAutoClose.JOB_NAME LIMIT 1]) {
            h.autoCloseScheduled = true;
            h.autoCloseNextRun = job.NextFireTime;
        }
        for (String ps : new List<String>{ 'AgentLedger_Admin', 'AgentLedger_User', 'AgentLedger_Agent', 'AgentLedger_Tamper_Testing' }) {
            h.permissionSetUsers.put(ps, 0);
        }
        for (AggregateResult ar : [
            SELECT PermissionSet.Name ps, COUNT(Id) n FROM PermissionSetAssignment
            WHERE PermissionSet.Name IN ('AgentLedger_Admin', 'AgentLedger_User', 'AgentLedger_Agent', 'AgentLedger_Tamper_Testing')
            GROUP BY PermissionSet.Name
        ]) {
            h.permissionSetUsers.put((String) ar.get('ps'), (Integer) ar.get('n'));
        }
        return h;
    }

    private static SettingView toView(AgentLedger_Setting__mdt rec) {
        SettingView v = new SettingView();
        v.developerName = rec.DeveloperName;
        v.agentApiName = rec.Agent_Api_Name__c;
        v.agentforceAgent = rec.Agentforce_Agent__c;
        v.enabled = rec.Enabled__c;
        v.mode = rec.Mode__c;
        v.onLogFailure = rec.On_Log_Failure__c;
        v.autoCloseMinutes = rec.Auto_Close_Minutes__c == null ? null : rec.Auto_Close_Minutes__c.intValue();
        v.storeFieldValues = rec.Store_Field_Values__c;
        v.neverStoreFields = rec.Never_Store_Fields__c;
        v.policyReference = rec.Policy_Reference__c;
        v.policyText = rec.Policy_Text__c;
        return v;
    }

    private static SettingView defaultOrgView() {
        SettingView v = new SettingView();
        v.developerName = AgentLedgerSettings.ORG_DEFAULT;
        v.enabled = true;
        v.mode = AgentLedgerSettings.MODE_ACTIVITY_LOG;
        v.autoCloseMinutes = 30;
        v.storeFieldValues = true;
        return v;
    }

    private static final Set<String> MODES = new Set<String>{
        AgentLedgerSettings.MODE_ACTIVITY_LOG, AgentLedgerSettings.MODE_TAMPER_EVIDENT, AgentLedgerSettings.MODE_ANCHORED
    };
    private static final Set<String> ON_FAILURE = new Set<String>{
        AgentLedgerSettings.ON_FAILURE_CONTINUE, AgentLedgerSettings.ON_FAILURE_ROLL_BACK
    };

    /** Values from the browser are checked here, not trusted. */
    @TestVisible
    private static void validate(SettingView setting, String devName, Boolean isOrg) {
        if (!Pattern.matches('[A-Za-z][A-Za-z0-9]*(_[A-Za-z0-9]+)*', devName) || devName.length() > 40
                || (!isOrg && devName.equalsIgnoreCase(AgentLedgerSettings.ORG_DEFAULT))) {
            throw new AuraHandledException('That setting name is not valid.');
        }
        if (String.isNotBlank(setting.mode) && !MODES.contains(setting.mode)) {
            throw new AuraHandledException('Unknown mode: ' + setting.mode);
        }
        if (String.isNotBlank(setting.onLogFailure) && !ON_FAILURE.contains(setting.onLogFailure)) {
            throw new AuraHandledException('Unknown "If logging fails" value: ' + setting.onLogFailure);
        }
        if (setting.autoCloseMinutes != null && (setting.autoCloseMinutes < 1 || setting.autoCloseMinutes > 10080)) {
            throw new AuraHandledException('Auto-close must be between 1 and 10080 minutes (one week).');
        }
        if (setting.policyReference != null && setting.policyReference.length() > 255) {
            throw new AuraHandledException('Policy reference can be at most 255 characters.');
        }
        if (setting.policyText != null && setting.policyText.length() > 32768) {
            throw new AuraHandledException('Policy text can be at most 32768 characters.');
        }
        if (setting.neverStoreFields != null && setting.neverStoreFields.length() > 32768) {
            throw new AuraHandledException('Never-store fields can be at most 32768 characters.');
        }
        if (!isOrg) {
            if (setting.agentApiName.trim().length() > 255) {
                throw new AuraHandledException('Agent Id can be at most 255 characters.');
            }
            if (setting.agentApiName.trim().equalsIgnoreCase(AgentLedgerSample.AGENT_ID)) {
                throw new AuraHandledException('The Agent Id ' + AgentLedgerSample.AGENT_ID + ' is reserved for the sample run.');
            }
        }
    }

    /** A valid custom metadata record name for an agent: letters, digits, single underscores, at most 40. */
    @TestVisible
    private static String developerNameFor(String agentApiName) {
        String s = agentApiName.trim().replaceAll('[^A-Za-z0-9]+', '_').replaceAll('^_+|_+$', '');
        if (String.isBlank(s) || !s.left(1).isAlpha()) {
            s = 'Agent_' + s;
        }
        s = s.left(40).replaceAll('_+$', '');
        return s;
    }

    private static void addValue(Metadata.CustomMetadata md, String field, Object value) {
        Metadata.CustomMetadataValue v = new Metadata.CustomMetadataValue();
        v.field = field;
        v.value = value;
        md.values.add(v);
    }

    private static String blankToNull(String s) {
        return String.isBlank(s) ? null : s.trim();
    }
}
