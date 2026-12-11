/**
 * AgentLedgerPolicySourceTest
 *
 * Reading an agent's definition, with fixed rows in place of the org's agents,
 * so every branch runs the same way in any org: classic and new-builder
 * agents, active and fallback versions, and agents that do not exist.
 */
@isTest
private class AgentLedgerPolicySourceTest {

    private static final String PLANNER = '16jAq000000b1OXAAA';
    private static final String VERSION_ACTIVE = '0X9Aq0000000002AAA';
    private static final String VERSION_OLD = '0X9Aq0000000001AAA';
    private static final String PLUGIN_A = '179Aq0000000001AAA';
    private static final String PLUGIN_B = '179Aq0000000002AAA';

    /** Fixed rows: what an org with the named agents would return. */
    private class FakeSource extends AgentLedgerPolicy.Source {
        Map<String, List<AgentLedgerPolicy.PlannerRow>> exact = new Map<String, List<AgentLedgerPolicy.PlannerRow>>();
        List<AgentLedgerPolicy.PlannerRow> perVersion = new List<AgentLedgerPolicy.PlannerRow>();
        Map<String, List<AgentLedgerPolicy.VersionRow>> versionsByAgent = new Map<String, List<AgentLedgerPolicy.VersionRow>>();
        Map<String, AgentLedgerPolicy.VersionRow> versionsById = new Map<String, AgentLedgerPolicy.VersionRow>();
        List<AgentLedgerPolicy.PluginRow> pluginRows = new List<AgentLedgerPolicy.PluginRow>();
        List<AgentLedgerPolicy.InstructionRow> instructionRows = new List<AgentLedgerPolicy.InstructionRow>();

        public override List<AgentLedgerPolicy.PlannerRow> planners(String developerName) {
            return exact.containsKey(developerName) ? exact.get(developerName).clone() : new List<AgentLedgerPolicy.PlannerRow>();
        }
        public override List<AgentLedgerPolicy.PlannerRow> plannersLike(String prefix) {
            return perVersion;
        }
        public override List<AgentLedgerPolicy.VersionRow> versions(String agentName) {
            return versionsByAgent.containsKey(agentName) ? versionsByAgent.get(agentName) : new List<AgentLedgerPolicy.VersionRow>();
        }
        public override List<AgentLedgerPolicy.VersionRow> version(String versionId) {
            return versionsById.containsKey(versionId)
                ? new List<AgentLedgerPolicy.VersionRow>{ versionsById.get(versionId) } : new List<AgentLedgerPolicy.VersionRow>();
        }
        public override List<String> pluginIds(String plannerId) {
            List<String> ids = new List<String>();
            for (AgentLedgerPolicy.PluginRow p : pluginRows) {
                ids.add(p.id);
            }
            return ids;
        }
        public override List<AgentLedgerPolicy.PluginRow> plugins(Set<String> ids) {
            return pluginRows;
        }
        public override List<AgentLedgerPolicy.InstructionRow> instructions(Set<String> ids) {
            return instructionRows;
        }
    }

    private static FakeSource classicAgent() {
        FakeSource f = new FakeSource();
        f.exact.put('Case_Agent', new List<AgentLedgerPolicy.PlannerRow>{ new AgentLedgerPolicy.PlannerRow(PLANNER, 'Case_Agent', VERSION_ACTIVE) });
        f.versionsById.put(VERSION_ACTIVE, new AgentLedgerPolicy.VersionRow(VERSION_ACTIVE, 3, 'Active'));
        f.pluginRows.add(new AgentLedgerPolicy.PluginRow(PLUGIN_A, 'Escalation', 'Escalation', 'Escalates cases', 'Cases only'));
        f.pluginRows.add(new AgentLedgerPolicy.PluginRow(PLUGIN_B, 'Lookup', 'Lookup', null, null));
        f.instructionRows.add(new AgentLedgerPolicy.InstructionRow(PLUGIN_A, 'rule_1', 'Escalate when Priority is High.'));
        f.instructionRows.add(new AgentLedgerPolicy.InstructionRow('179Aq0000000009AAA', 'stray', 'Belongs to no listed subagent.'));
        return f;
    }

    @isTest
    static void aClassicAgentIsReadWithItsVersionAndInstructions() {
        AgentLedgerPolicy.source = classicAgent();
        AgentLedgerPolicy.AgentDefinition def = AgentLedgerPolicy.readDefinition('Case_Agent');
        System.assertEquals('Case_Agent v3 (Active)', def.version);
        System.assert(def.content.contains('Escalate when Priority is High.'), def.content);
        System.assert(def.content.contains('Cases only'), 'scope is part of the document');
        System.assert(!def.content.contains('Belongs to no listed subagent'), 'instructions of other subagents are ignored');
        System.assert(!def.content.contains(AgentLedgerPolicy.AGENT_SCRIPT_COVERAGE), 'a classic agent states no partial coverage');
    }

    @isTest
    static void aNewBuilderAgentUsesItsActiveVersionsPlanner() {
        FakeSource f = new FakeSource();
        f.versionsByAgent.put('Sales_Agent', new List<AgentLedgerPolicy.VersionRow>{
            new AgentLedgerPolicy.VersionRow(VERSION_ACTIVE, 2, 'Active'),
            new AgentLedgerPolicy.VersionRow(VERSION_OLD, 1, 'Inactive')
        });
        f.perVersion.add(new AgentLedgerPolicy.PlannerRow('16jAq000000b1OYAAA', 'Sales_Agent_v1', VERSION_OLD));
        f.perVersion.add(new AgentLedgerPolicy.PlannerRow(PLANNER, 'Sales_Agent_v2', VERSION_ACTIVE));
        f.versionsById.put(VERSION_ACTIVE, new AgentLedgerPolicy.VersionRow(VERSION_ACTIVE, 2, 'Active'));
        f.pluginRows.add(new AgentLedgerPolicy.PluginRow(PLUGIN_A, 'Quote_' + PLANNER.left(15), 'Quote', 'Quotes', null));
        AgentLedgerPolicy.source = f;

        AgentLedgerPolicy.AgentDefinition def = AgentLedgerPolicy.readDefinition('Sales_Agent');
        System.assertEquals('Sales_Agent v2 (Active)', def.version);
        System.assert(def.content.contains(AgentLedgerPolicy.AGENT_SCRIPT_COVERAGE), 'a new-builder agent says what it cannot hold');
    }

    @isTest
    static void withoutAnActiveVersionTheHighestIsUsed() {
        FakeSource f = new FakeSource();
        f.versionsByAgent.put('Draft_Agent', new List<AgentLedgerPolicy.VersionRow>{
            new AgentLedgerPolicy.VersionRow(VERSION_ACTIVE, 2, 'Inactive'),
            new AgentLedgerPolicy.VersionRow(VERSION_OLD, 1, 'Inactive')
        });
        f.perVersion.add(new AgentLedgerPolicy.PlannerRow(PLANNER, 'Draft_Agent_v2', VERSION_ACTIVE));
        AgentLedgerPolicy.source = f;

        AgentLedgerPolicy.AgentDefinition def = AgentLedgerPolicy.readDefinition('Draft_Agent');
        System.assertEquals('Draft_Agent', def.version, 'with no version row the agent name stands in');
        System.assert(def.content.contains('Draft_Agent'));
    }

    @isTest
    static void anAgentThatDoesNotExistHasNoDefinition() {
        FakeSource f = new FakeSource();
        AgentLedgerPolicy.source = f;
        System.assertEquals(null, AgentLedgerPolicy.readDefinition('No_Such_Agent'), 'no planner, no versions');

        f.versionsByAgent.put('Orphan_Agent', new List<AgentLedgerPolicy.VersionRow>{ new AgentLedgerPolicy.VersionRow(VERSION_ACTIVE, 1, 'Active') });
        f.perVersion.add(new AgentLedgerPolicy.PlannerRow(PLANNER, 'Orphan_Agent_v9', VERSION_OLD));
        System.assertEquals(null, AgentLedgerPolicy.readDefinition('Orphan_Agent'), 'no planner for the active version');
    }

    @isTest
    static void captureRecordsTheVersionAndKeepsOneSnapshot() {
        AgentLedgerPolicy.source = classicAgent();
        AgentLedgerPolicy.Captured first = AgentLedgerPolicy.capture('Case_Agent', 'Escalation Policy v3');
        AgentLedgerPolicy.Captured second = AgentLedgerPolicy.capture('Case_Agent', null);
        System.assertEquals('Case_Agent v3 (Active)', first.agentVersion);
        System.assertEquals('Escalation Policy v3', first.policyReference);
        System.assertEquals(first.instructionsHash, second.instructionsHash, 'read once per transaction, same document');
        System.assertEquals(1, [SELECT COUNT() FROM Agent_Instructions_Snapshot__c WHERE Instructions_Hash__c = :first.instructionsHash]);
        System.assertEquals(null, AgentLedgerPolicy.capture('Unknown_Agent', null).agentVersion);
    }

    @isTest
    static void theOrgSourceRunsItsQueriesSafely() {
        // Whatever agents this org has, the real queries run and return rows of the right shape.
        AgentLedgerPolicy.Source org = new AgentLedgerPolicy.Source();
        String versionId = Schema.SObjectType.BotVersion.getKeyPrefix() + '000000000001';
        String plannerId = Schema.SObjectType.GenAiPlannerDefinition.getKeyPrefix() + '000000000001';
        String pluginId = Schema.SObjectType.GenAiPluginDefinition.getKeyPrefix() + '000000000001';
        System.assertNotEquals(null, org.planners('AgentLedger_No_Such_Agent'));
        System.assertNotEquals(null, org.plannersLike('AgentLedger_No_Such_Agent_v%'));
        System.assertNotEquals(null, org.versions('AgentLedger_No_Such_Agent'));
        System.assertNotEquals(null, org.version(versionId));
        System.assertNotEquals(null, org.pluginIds(plannerId));
        System.assertNotEquals(null, org.plugins(new Set<String>{ pluginId }));
        System.assertNotEquals(null, org.instructions(new Set<String>{ pluginId }));
    }
}
