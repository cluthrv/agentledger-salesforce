# Changelog

What changed in each version of AgentLedger for Agentforce, and what to check
after upgrading, newest first. Install or upgrade from the link in the
[README](README.md#install); settings, runs and the auto-close job are kept.

## 0.1.0-40

Includes the changes listed under 0.1.0-34, which was not released on its own.

- **An agent can no longer grant itself access.** Create Record (AgentLedger)
  could create a permission set assignment when the agent ran as an admin, so an
  agent could assign itself AgentLedger Tamper Testing and then edit entries.
  Create and Update Record now refuse AgentLedger's own records and the objects
  that control access: users, profiles, roles, groups, permission sets and
  their assignments.
- **A Flow on many records no longer fails the save.** An AgentLedger action
  called for 60 or more records in one transaction ran out of Salesforce's
  query limit, which cannot be caught, so the whole save failed. Each action
  now checks for room before each request and refuses the rest with "Not
  done". A call with many requests stops while 30 queries and 30 DML
  statements are still free for the org's own triggers and flows.
- **Failed changes show the rule's own message,** for example "Amount cannot be
  negative.", not "Update failed. First exception on row 0...", and a value
  that is too long is no longer repeated in the message.

- **Agents can now seal their runs reliably.** Found on a classic Agent Builder
  agent:
  - Record Agent Action did not return a Session Id, so an agent that used only
    Record Agent Action and Seal had nothing to pass to Seal. It passed the
    entry's Id, nothing was sealed, and the run stayed open until auto-close
    marked it Incomplete.
  - Record Agent Action now returns the Session Id of the run it recorded into.
  - Seal takes an optional Agent Id. When the Session Id is missing or already
    sealed, the agent's open run is sealed instead.
  - Sealing a run that is already sealed now succeeds and changes nothing.
  - A Session Id that is not a run, with no open run to fall back on, fails
    with an error that says what to pass.
- **An empty or invented Session Id no longer breaks an action.** Planners
  sometimes send an empty value for an optional input. Salesforce rejected it
  before AgentLedger's code ran, and the agent abandoned the user's request.
  Session Id inputs are now text: blank counts as missing, and anything that is
  not a run goes to the agent's open run, with a note in the entry.
- **The agent instructions say how to use the Session Id:** each request is
  its own run, leave Session Id out of the first AgentLedger action, pass back
  the one it returns, seal with it and your Agent Id, and carry on if an
  AgentLedger action fails. The rules are marked as required, the Tool Call
  rule applies every time one of the agent's own actions returns, and the seal
  comes before every reply. The agent is told not to mention AgentLedger
  actions or their results to the user, so a failed seal no longer shows up in
  its reply. In tests on an agent with long instructions of its own, the
  earlier wording was followed in 1 of 5 conversations and this wording in 3
  of 4. Copy the instructions again from the Setup page.
- **Agents that already have the actions keep their old copies of them.**
  Their active version keeps working after the upgrade: tested on agents from
  both builders, upgraded from 0.1.0-33. To get the fixes above, remove all
  five AgentLedger actions from the agent, add them again and copy the
  instructions again. In the new Agentforce Builder this is required before
  you can commit a new version: Salesforce rejects the old Session Id type.

## 0.1.0-34

- **Record Agent Action is now "Record Agent Action (AgentLedger)",** so a
  search for "AgentLedger" in the action library finds all five actions. Its
  API name is unchanged: agents that already have it keep working, but show
  the old name until you remove the action and add it again.
- **The agent instructions work for agents with their own flow or Apex
  actions.** They no longer say to change records ONLY through the AgentLedger
  actions; they say never to use the standard Update Record or Create Record
  actions, and ask the agent to log each run of its own record-changing actions
  as a Tool Call step with its reasoning. Copy the instructions again from the
  Setup page.

## 0.1.0-31 to 0.1.0-33

- **Only the AgentLedger Tamper Testing permission set allows editing entries.**
  Installing "for Admins Only" gives the System Administrator profile the
  permission inside it; earlier versions let every admin edit entries through
  that grant. AgentLedger now ignores it and requires the permission set, which
  the Setup page counts.
- **Page layouts ship with the package** for Agent Runs, Agent Run Entries and
  Agent Instructions Snapshots, with every field read-only. A new install gets
  them. An upgrade keeps the layouts the org already has. To add the fields,
  edit each layout (Setup → Object Manager → the object → Page Layouts), or,
  from a clone of this repo, deploy the new ones: `sf project deploy start -o
  <org> --source-dir force-app/main/default/layouts`. **view instructions** on a run now opens
  the instructions in a dialog, grouped by subagent, whatever the layout.
- **Update and Create Record (AgentLedger) refuse picklist values the field
  does not offer** (for example Stage "Banana"), and list the valid ones.
  Values can be given by API value or label.
- **Check history names logged fields that are not tracked** ("Not tracked, so
  not checked: Stage").
- Users without an AgentLedger permission set see a plain message on record
  pages, and the Agent Activity tab says which runs it lists for non-admins.
- **Every field of a run is protected,** including Related Object, Platform,
  Initiator and Turn Count, which admins with "Edit Read Only Fields" could
  change inline before.

## 0.1.0-27 to 0.1.0-30

- **Record Agent Action has a clearer description** for agents (it is for the
  agent's own log, not a task for users). Agents built on an earlier version
  keep the old text until you remove the action from each subagent and add it
  back. Salesforce may still list it among the panel's suggested prompts.
- **Dates and numbers read as the field shows them** in new log entries
  (2026-12-14, not 2026-12-14T00:00:00.000Z; 2222.2, not 2222.2000000000003).
  Earlier entries keep their stored text and still verify.
- **Fields can be named by label** in Get, Update and Create Record
  (AgentLedger), for example "Stage" or "Close Date" as well as `StageName`.
  After upgrading, create a new version of each agent and activate it, so the
  agent sees the updated action descriptions.
- **Copy the agent instructions again** (Setup page → **Edit** → **Copy
  instructions**): they now ask the agent to name the fields it needs in Get
  Record (AgentLedger), so their values are kept.
- **The Setup page says whether a save applied,** and shows Salesforce's reason
  when it did not.
- **A step given a Session Id that is not an open run of the same agent,
  started by the same user,** is recorded in that agent's open run (or a new
  one), with a note naming the Session Id it was given.

## 0.1.0-25

- **AgentLedger can no longer be turned off for one agent.** The Agent Id comes
  from the agent, so a per-agent switch could be used to skip the log. Agents
  that were turned off are recorded again, and the Setup page marks them. Only
  the org-wide switch turns AgentLedger off. To keep an agent out of the log,
  do not give it the AgentLedger actions.
- **A lookup that names no fields keeps only the field names,** not their
  values. Name the fields in Get Record (AgentLedger) to keep their values.
