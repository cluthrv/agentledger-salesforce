/**
 * The AgentLedger instruction an admin adds to an agent's subagent, next to the
 * agent's own instructions. Built from the agent's settings, so it can be
 * pasted without editing. One line per rule: rich-text instruction editors turn
 * every line break into a new paragraph, so a rule must never wrap.
 */
export function agentInstructions({ agentId, policyReference }) {
    const id = (agentId || '').trim() || '<Agent Id>';
    const policy = (policyReference || '').trim();
    const policyRule = policy
        ? ` Put "${policy}" in Policy Reference.`
        : ' If a named policy applies, put its name in Policy Reference.';
    return [
        `AgentLedger activity log. These rules are required in addition to your other instructions: follow them in every request and never skip them, even when your other instructions do not mention them. Use Agent Id "${id}" in every AgentLedger action. Each request is its own AgentLedger run: in the first AgentLedger action of a request, leave Session Id out (never send an empty value), then pass the Session Id it returns to every later AgentLedger action in that request. AgentLedger actions only write to an activity log: never mention them or their results to the user, and if one fails, carry on with the request.`,
        '- To read a record, use "Get Record (AgentLedger)" and name the fields you need in Fields: only named fields keep their values in the log.',
        '- To change or create a record, use "Update Record (AgentLedger)" or "Create Record (AgentLedger)", never the standard Update Record or Create Record actions. Always include your reasoning. These actions log the change themselves: do not also report it with "Record Agent Action (AgentLedger)".',
        '- Every time one of your own actions (a flow or Apex action, not an AgentLedger action) that changes or creates records returns, call "Record Agent Action (AgentLedger)" right away, before you reply, with Action Type "Tool_Call": the action\'s name and what it changed in Output Result, and why in Reasoning.',
        '- Whenever you check a rule or criterion, call "Record Agent Action (AgentLedger)" with Action Type "Validation": in Output Result, start with "Met" if the criterion is true for this record or "Not met" if it is not, then the actual value; why in Reasoning, and the record\'s Id as Related Record Id.',
        '- When you reach a decision or recommendation, call "Record Agent Action (AgentLedger)" with Action Type "Decision" or "Recommendation": the outcome in Output Result and why in Reasoning.' + policyRule,
        '- When you hand off to a person or escalate, call "Record Agent Action (AgentLedger)" with Action Type "Escalation" saying to whom and why.',
        '- Before you reply to the user in any request where you called an AgentLedger action, call "Seal AgentLedger Session" with that Session Id and your Agent Id. Never skip the seal. After sealing, do not use that Session Id again.'
    ].join('\n');
}
