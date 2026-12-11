/**
 * AgentLedgerPolicy
 *
 * Captures, by code, what an agent was acting under when a run starts:
 *
 *   - Agent Version: the Agentforce agent and its active version.
 *   - Instructions Hash: SHA-256 of every subagent's label, description, scope
 *     and instructions, read from the agent's definition. The text itself is
 *     kept once per distinct version in Agent_Instructions_Snapshot__c, so an
 *     investigator can later read exactly what was in force.
 *   - Policy Reference and Policy Hash: from the agent's AgentLedger Setting
 *     (or passed by the agent), for policies that live outside the agent.
 *
 * Runs and entries carry these values, and entry hashes cover them, so they
 * cannot be swapped afterwards. Capture never blocks a run: if the agent's
 * definition cannot be read, the fields stay blank.
 */
public inherited sharing class AgentLedgerPolicy {

    public static final String INSTRUCTIONS_TAG = 'agentledger/agent-instructions/v1\n';
    public static final String POLICY_TAG = 'agentledger/policy/v1\n';

    public class Captured {
        public String agentVersion;
        public String instructionsHash;
        public String policyReference;
        public String policyHash;
    }

    /** Agent definitions read in this transaction, by agent API name. */
    private static Map<String, AgentDefinition> cache = new Map<String, AgentDefinition>();

    /** Definitions to use instead of the org's, for tests. */
    @TestVisible
    private static Map<String, AgentDefinition> definitionsForTest;

    @TestVisible
    private class AgentDefinition {
        public String version;
        public String content;
        public String agentName;
    }

    /**
     * What the agent identified by agentId is acting under.
     *
     * @param agentId          the Agent Id passed to AgentLedger
     * @param policyReference  a policy reference passed by the agent; overrides the setting's
     */
    public static Captured capture(String agentId, String policyReference) {
        Captured c = new Captured();
        AgentLedgerSettings.Resolved settings = AgentLedgerSettings.forAgent(agentId);

        c.policyReference = String.isNotBlank(policyReference) ? policyReference : settings.policyReference;
        if (String.isNotBlank(settings.policyText)) {
            c.policyHash = HashChainService.sha256(POLICY_TAG + settings.policyText);
        }

        String agentName = String.isNotBlank(settings.agentforceAgent) ? settings.agentforceAgent : agentId;
        AgentDefinition def = definition(agentName);
        if (def != null) {
            c.agentVersion = def.version;
            c.instructionsHash = HashChainService.sha256(INSTRUCTIONS_TAG + def.content);
            keepSnapshot(c.instructionsHash, def);
        }
        return c;
    }

    private static AgentDefinition definition(String agentName) {
        if (String.isBlank(agentName)) {
            return null;
        }
        String key = agentName.trim();
        if (definitionsForTest != null) {
            return definitionsForTest.get(key);
        }
        if (cache.containsKey(key)) {
            return cache.get(key);
        }
        AgentDefinition def = null;
        try {
            def = readDefinition(key);
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'AgentLedger could not read agent ' + key + ': ' + e.getMessage());
        }
        cache.put(key, def);
        return def;
    }

    /**
     * Where agent definitions are read from. Tests replace it with fixed rows,
     * so every branch runs with known data, whatever agents the org has.
     */
    @TestVisible
    private static Source source = new Source();

    public class PlannerRow {
        public String id;
        public String developerName;
        public String linkedVersionId;
        public PlannerRow(String id, String developerName, String linkedVersionId) {
            this.id = id;
            this.developerName = developerName;
            this.linkedVersionId = linkedVersionId;
        }
    }

    public class VersionRow {
        public String id;
        public Decimal versionNumber;
        public String status;
        public VersionRow(String id, Decimal versionNumber, String status) {
            this.id = id;
            this.versionNumber = versionNumber;
            this.status = status;
        }
    }

    public class PluginRow {
        public String id;
        public String developerName;
        public String label;
        public String description;
        public String scope;
        public PluginRow(String id, String developerName, String label, String description, String scope) {
            this.id = id;
            this.developerName = developerName;
            this.label = label;
            this.description = description;
            this.scope = scope;
        }
    }

    public class InstructionRow {
        public String pluginId;
        public String name;
        public String text;
        public InstructionRow(String pluginId, String name, String text) {
            this.pluginId = pluginId;
            this.name = name;
            this.text = text;
        }
    }

    /** Reads agent definitions from the org. */
    @TestVisible
    public virtual class Source {
        public virtual List<PlannerRow> planners(String developerName) {
            List<PlannerRow> rows = new List<PlannerRow>();
            for (GenAiPlannerDefinition p : [SELECT Id, DeveloperName, LinkedBotVersionId
                                             FROM GenAiPlannerDefinition WHERE DeveloperName = :developerName LIMIT 1]) {
                rows.add(new PlannerRow(p.Id, p.DeveloperName, p.LinkedBotVersionId));
            }
            return rows;
        }

        public virtual List<PlannerRow> plannersLike(String prefix) {
            List<PlannerRow> rows = new List<PlannerRow>();
            for (GenAiPlannerDefinition p : [SELECT Id, DeveloperName, LinkedBotVersionId
                                             FROM GenAiPlannerDefinition WHERE DeveloperName LIKE :prefix]) {
                rows.add(new PlannerRow(p.Id, p.DeveloperName, p.LinkedBotVersionId));
            }
            return rows;
        }

        /** The agent's versions, highest number first. */
        public virtual List<VersionRow> versions(String agentName) {
            List<VersionRow> rows = new List<VersionRow>();
            for (BotVersion v : [SELECT Id, VersionNumber, Status FROM BotVersion
                                 WHERE BotDefinition.DeveloperName = :agentName ORDER BY VersionNumber DESC]) {
                rows.add(new VersionRow(v.Id, v.VersionNumber, v.Status));
            }
            return rows;
        }

        public virtual List<VersionRow> version(String versionId) {
            List<VersionRow> rows = new List<VersionRow>();
            for (BotVersion v : [SELECT Id, VersionNumber, Status FROM BotVersion WHERE Id = :versionId]) {
                rows.add(new VersionRow(v.Id, v.VersionNumber, v.Status));
            }
            return rows;
        }

        /** The subagents linked to a planner (this also covers subagents added from the Asset Library). */
        public virtual List<String> pluginIds(String plannerId) {
            List<String> ids = new List<String>();
            for (GenAiPlannerFunctionDef link : [SELECT Plugin FROM GenAiPlannerFunctionDef WHERE PlannerId = :plannerId]) {
                try {
                    ids.add(String.valueOf(Id.valueOf(link.Plugin)));
                } catch (Exception e) {
                    // not a subagent reference
                }
            }
            return ids;
        }

        public virtual List<PluginRow> plugins(Set<String> pluginIds) {
            Map<String, Schema.SObjectField> pluginFields = Schema.SObjectType.GenAiPluginDefinition.fields.getMap();
            Boolean hasDescription = pluginFields.containsKey('description');
            Boolean hasScope = pluginFields.containsKey('scope');
            Set<Id> ids = new Set<Id>();
            for (String i : pluginIds) {
                ids.add(Id.valueOf(i));
            }
            String pluginQuery = 'SELECT Id, DeveloperName, MasterLabel'
                + (hasDescription ? ', Description' : '') + (hasScope ? ', Scope' : '')
                + ' FROM GenAiPluginDefinition WHERE Id IN :ids ORDER BY DeveloperName';
            List<PluginRow> rows = new List<PluginRow>();
            for (SObject p : Database.queryWithBinds(pluginQuery, new Map<String, Object>{ 'ids' => ids }, AccessLevel.SYSTEM_MODE)) {
                rows.add(new PluginRow(String.valueOf(p.get('Id')), (String) p.get('DeveloperName'), (String) p.get('MasterLabel'),
                    hasDescription ? (String) p.get('Description') : null, hasScope ? (String) p.get('Scope') : null));
            }
            return rows;
        }

        public virtual List<InstructionRow> instructions(Set<String> pluginIds) {
            Set<Id> ids = new Set<Id>();
            for (String i : pluginIds) {
                ids.add(Id.valueOf(i));
            }
            List<InstructionRow> rows = new List<InstructionRow>();
            for (GenAiPluginInstructionDef ins : [SELECT DeveloperName, Description, GenAiPluginDefinitionId
                                                  FROM GenAiPluginInstructionDef
                                                  WHERE GenAiPluginDefinitionId IN :ids ORDER BY DeveloperName]) {
                rows.add(new InstructionRow(String.valueOf(ins.GenAiPluginDefinitionId), ins.DeveloperName, ins.Description));
            }
            return rows;
        }
    }

    /** The agent's active version, or its highest-numbered one if none is active. */
    private static String activeVersionId(String agentName) {
        List<VersionRow> versions = source.versions(agentName);
        for (VersionRow v : versions) {
            if (v.status == 'Active') {
                return v.id;
            }
        }
        return versions.isEmpty() ? null : versions[0].id;
    }

    /**
     * Whether the agent was built in the new Agentforce Builder. Its subagents
     * are named after the planner (e.g. Opportunity_Qualification_16jAq000000b1OX),
     * and their reasoning instructions live in the agent's script, which Apex
     * cannot read: only agent-level instructions and subagent descriptions are.
     */
    @TestVisible
    private static Boolean isAgentScript(Id plannerId, List<String> subagentNames) {
        return isAgentScript(String.valueOf(plannerId), subagentNames);
    }

    private static Boolean isAgentScript(String plannerId, List<String> subagentNames) {
        String suffix = '_' + plannerId.left(15);
        for (String n : subagentNames) {
            if (n != null && n.endsWith(suffix)) {
                return true;
            }
        }
        return false;
    }

    /** The agent's version and its subagents' instructions as canonical JSON, or null if no such agent. */
    @TestVisible
    private static AgentDefinition readDefinition(String agentName) {
        List<PlannerRow> planners = source.planners(agentName);
        if (planners.isEmpty()) {
            // Agents built in the new Agentforce Builder (Agent Script) have one
            // planner per version, named <agent>_v<n>: use the active version's.
            String versionId = activeVersionId(agentName);
            if (versionId != null) {
                // LinkedBotVersionId cannot be filtered on in a query.
                for (PlannerRow p : source.plannersLike(agentName + '_v%')) {
                    if (p.linkedVersionId != null && p.linkedVersionId.left(15) == versionId.left(15)) {
                        planners.add(p);
                        break;
                    }
                }
            }
        }
        if (planners.isEmpty()) {
            return null;
        }
        PlannerRow planner = planners[0];

        String version = agentName;
        if (planner.linkedVersionId != null) {
            List<VersionRow> versions = source.version(planner.linkedVersionId);
            if (!versions.isEmpty()) {
                version = agentName + ' v' + versions[0].versionNumber + ' (' + versions[0].status + ')';
            }
        }

        List<PluginRow> plugins = source.plugins(new Set<String>(source.pluginIds(planner.id)));
        Map<String, List<Object>> instructionsByPlugin = new Map<String, List<Object>>();
        for (PluginRow p : plugins) {
            instructionsByPlugin.put(p.id, new List<Object>());
        }
        for (InstructionRow ins : source.instructions(instructionsByPlugin.keySet())) {
            List<Object> pluginInstructions = instructionsByPlugin.get(ins.pluginId);
            if (pluginInstructions != null) {
                pluginInstructions.add(new Map<String, Object>{ 'name' => ins.name, 'text' => ins.text });
            }
        }

        List<Map<String, Object>> subagents = new List<Map<String, Object>>();
        List<String> names = new List<String>();
        for (PluginRow p : plugins) {
            names.add(p.developerName);
            subagents.add(subagent(p.developerName, p.label, p.description, p.scope, instructionsByPlugin.get(p.id)));
        }
        return buildDefinition(agentName, version, subagents,
            isAgentScript(planner.id, names) ? AGENT_SCRIPT_COVERAGE : null);
    }

    /** Stated in the snapshot of a new-builder agent, so it never claims more than it holds. */
    public static final String AGENT_SCRIPT_COVERAGE =
        'Agent-level instructions and subagent descriptions only. This agent was built in the new '
        + 'Agentforce Builder, which keeps subagent reasoning instructions in the agent script; read '
        + 'them in that version of the agent in Agentforce Builder.';

    /** One subagent as it appears in the instructions document. */
    @TestVisible
    private static Map<String, Object> subagent(String name, String label, String description, String scope, List<Object> instructions) {
        Map<String, Object> sub = new Map<String, Object>{
            'name' => name,
            'label' => label,
            'instructions' => instructions == null ? new List<Object>() : instructions
        };
        if (description != null) {
            sub.put('description', description);
        }
        if (scope != null) {
            sub.put('scope', scope);
        }
        return sub;
    }

    /** The instructions document for an agent version: canonical JSON, so its hash is stable. */
    @TestVisible
    private static AgentDefinition buildDefinition(String agentName, String version, List<Map<String, Object>> subagents) {
        return buildDefinition(agentName, version, subagents, null);
    }

    /** As above, with a statement of what the document covers when it is not everything. */
    @TestVisible
    private static AgentDefinition buildDefinition(String agentName, String version, List<Map<String, Object>> subagents, String coverage) {
        AgentDefinition def = new AgentDefinition();
        def.agentName = agentName;
        def.version = version;
        Map<String, Object> doc = new Map<String, Object>{
            'agent' => agentName,
            'version' => version,
            'subagents' => subagents
        };
        if (coverage != null) {
            doc.put('coverage', coverage);
        }
        def.content = AgentLedgerCanonical.serialize(doc);
        return def;
    }

    /** Keep the instruction text once per distinct hash. */
    private static void keepSnapshot(String hash, AgentDefinition def) {
        if ([SELECT COUNT() FROM Agent_Instructions_Snapshot__c WHERE Instructions_Hash__c = :hash] > 0) {
            return;
        }
        AgentLedgerGuard.beginLedgerWrite();
        try {
            Database.insert(new Agent_Instructions_Snapshot__c(
                Instructions_Hash__c = hash,
                Agent_Name__c = AgentLedgerRecordSupport.fit(def.agentName, 255),
                Agent_Version__c = AgentLedgerRecordSupport.fit(def.version, 120),
                Content__c = def.content.left(131072),
                Captured_At__c = DateTime.now()
            ), false); // a concurrent run may have inserted the same version
        } finally {
            AgentLedgerGuard.endLedgerWrite();
        }
    }
}
