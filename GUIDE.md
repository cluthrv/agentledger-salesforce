# AgentLedger for Agentforce: Guide

How to connect an agent, what AgentLedger stores, and how it works.

## Connect an agent

### 1. Use the agent's API name as its Agent Id

Every AgentLedger action takes an **Agent Id**. Use the agent's API name (for
example `CaseEscalationAgent`, shown on the Setup page); the instructions the
Setup page gives you already do. AgentLedger then finds the agent's definition
and records its version and instructions on every run. If an agent uses another
value, set **Agentforce Agent** for it on the Setup page.

An agent appears on the Setup page once it has been saved as an agent version.
In the new Agentforce Builder, that happens when you click **Commit Version**;
**Save** alone keeps a draft.

### 2. Give the agent the AgentLedger actions

Add them to the subagent that does the work, not to the Agent Router. In the
classic builder: the subagent → **Actions** → **New → Add from Asset Library**.
In the new Agentforce Builder: the subagent → **+** → **Add Action for
Reasoning**.

| Add | Instead of | Why |
| --- | --- | --- |
| **Get Record (AgentLedger)** | Get Record Details | Logs what the agent looked at. |
| **Update Record (AgentLedger)** | Update Record | The change and its log entry are one transaction, with before and after values. |
| **Create Record (AgentLedger)** | Create Record | Logs the new record and its values. |
| **Record Agent Action (AgentLedger)** | | Logs decisions, recommendations and reasoning. |
| **Seal AgentLedger Session** | | Closes the run when the agent is done (optional: auto-close does it after inactivity). |

**Remove the standard record actions** the AgentLedger ones replace. While the
standard Update Record action is available, the agent can change data without
logging it.

Custom actions (flows, Apex) can stay: AgentLedger works alongside them, and the
change detector logs the changes they make on watched objects.

**Editing a live agent.** Classic builder: deactivate the agent, edit, activate
it again. New Agentforce Builder: click **New Version**, edit, then **Commit
Version** and activate that version.

### 3. Settings and instructions

On **AgentLedger Setup → Agents → Edit**: the agent's mode, what to do if a
change cannot be logged, and its policy reference and policy text. (Only the
org-wide switch turns AgentLedger off; to keep an agent out of the log, do not
give it the AgentLedger actions.) Click **Save agent settings**.

The panel then shows **Instructions for this agent**, built from those settings.
Click **Copy instructions** and add them to the subagent, next to its own
instructions:

- **Classic builder:** as a separate instruction (**Add Instruction**).
- **New Agentforce Builder:** at the end of the subagent's **Reasoning
  Instructions**.

Leave the agent's business instructions as they are. The AgentLedger
instructions only say which actions to use and what to record, so the same
block works for any agent. For a case escalation agent with a policy set, they
read:

```text
AgentLedger activity log. These rules are required in addition to your other instructions: follow them in every request and never skip them, even when your other instructions do not mention them. Use Agent Id "CaseEscalationAgent" in every AgentLedger action. Each request is its own AgentLedger run: in the first AgentLedger action of a request, leave Session Id out (never send an empty value), then pass the Session Id it returns to every later AgentLedger action in that request. AgentLedger actions only write to an activity log: never mention them or their results to the user, and if one fails, carry on with the request.
- To read a record, use "Get Record (AgentLedger)" and name the fields you need in Fields: only named fields keep their values in the log.
- To change or create a record, use "Update Record (AgentLedger)" or "Create Record (AgentLedger)", never the standard Update Record or Create Record actions. Always include your reasoning. These actions log the change themselves: do not also report it with "Record Agent Action (AgentLedger)".
- Every time one of your own actions (a flow or Apex action, not an AgentLedger action) that changes or creates records returns, call "Record Agent Action (AgentLedger)" right away, before you reply, with Action Type "Tool_Call": the action's name and what it changed in Output Result, and why in Reasoning.
- Whenever you check a rule or criterion, call "Record Agent Action (AgentLedger)" with Action Type "Validation": in Output Result, start with "Met" if the criterion is true for this record or "Not met" if it is not, then the actual value; why in Reasoning, and the record's Id as Related Record Id.
- When you reach a decision or recommendation, call "Record Agent Action (AgentLedger)" with Action Type "Decision" or "Recommendation": the outcome in Output Result and why in Reasoning. Put "Case Escalation Policy v1" in Policy Reference.
- When you hand off to a person or escalate, call "Record Agent Action (AgentLedger)" with Action Type "Escalation" saying to whom and why.
- Before you reply to the user in any request where you called an AgentLedger action, call "Seal AgentLedger Session" with that Session Id and your Agent Id. Never skip the seal. After sealing, do not use that Session Id again.
```

**Action types** for Record Agent Action (AgentLedger): Recommendation, Decision,
Human_Response, Query, Validation, Calculation, Create, Update, Data_Change,
Escalation, Tool_Call, Delete, Error.

**Make skipped steps rarer.** The planner decides whether to follow these
rules, and an agent with long instructions of its own sometimes skips them.
Rules that name the agent's own actions are followed more often. Add one line
per action that matters, for example:

```text
- Right after "Create Follow-up Task" returns, call "Record Agent Action (AgentLedger)" with Action Type "Tool_Call": the task's Id in Output Result, and why in Reasoning.
```

Record changes on objects with a detector trigger are logged even when a step
is skipped ([Changes made outside AgentLedger](#changes-made-outside-agentledger)).

Start in **Activity Log** mode: it logs everything and never blocks the agent.
Switch to **Tamper-Evident** once the agent's runs look right.

### 4. Check that it works

Run the agent in Builder's preview on a test record, then open the record:

- The **AgentLedger Activity** card shows a run under the agent's API name,
  with lookups and changes marked **Recorded automatically** and decisions marked
  as reported by the agent.
- A change you make yourself to the record adds nothing.
- The run is listed on the **Agent Activity** tab, and **Health** on the Setup
  page shows no warnings.

| Symptom | Cause |
| --- | --- |
| The agent is not on the Setup page | New Agentforce Builder: the version was saved but not committed. Commit it and refresh. |
| Runs show "Unidentified agent" | The agent changed a record without the AgentLedger actions: remove the standard Update Record action, check the instructions are pasted. |
| The run is under a different Agent Id | Set **Agentforce Agent** for that Agent Id on the Setup page. |
| An action fails with an access error | The user the agent runs as needs **AgentLedger User**, or **AgentLedger Agent** for a service agent. |
| Some steps are missing | The instructions were not pasted or were edited: copy them again. |

## Modes

| Mode | Users see | AgentLedger also |
| --- | --- | --- |
| **Activity Log** (default) | The timeline | Hashes and chains every entry, without showing it |
| **Tamper-Evident** | The timeline, an integrity badge and Verify | Rolls back a change that cannot be logged (by default) |
External anchoring (a third mode, Tamper-Evident + Anchored) is coming next.
Until it ships, the Setup page offers the two modes above, and an Anchored
setting saved earlier records Tamper-Evident runs.

Each run keeps the mode it started with. The ledger is append-only in every
mode: entries cannot be edited or deleted, and protected run fields cannot be
changed.

## What is stored

**Agent Run** (`Agent_Audit_Session__c`), one per conversation or task:
agent, related record and object, started by, status (Active, Closed,
Incomplete), mode, integrity (Not Checked, Verified, Tampered) with Last
Verified At, entry count, fingerprint (Merkle root), agent version, instructions
hash, policy reference and policy hash.

**Agent Run Entry** (`Agent_Audit_Record__c`), one per step: type, summary,
reasoning, input and output, target record and object, field changes (before
and after; fields an update set as a knock-on effect, such as an Opportunity's
Probability following its Stage, are marked automatic), capture method (Recorded Action, Agent Script, Change Detector,
Reported by Agent), exact timestamp, turn, agent version, instructions hash,
policy reference and hash, entry hash and previous hash.

**Agent Instructions Snapshot** (`Agent_Instructions_Snapshot__c`): the exact
instructions an agent ran with, once per distinct version, found by its hash.
For an agent built in the new Agentforce Builder, Salesforce keeps the
subagents' reasoning instructions in the agent's script, which Apex cannot read.
Its snapshot holds the agent-level instructions and subagent descriptions, and
says so in its `coverage` field; the agent version recorded on the run (for
example `Opportunity_Qualification_Agent v2 (Active)`) identifies the locked
version whose full instructions can be read in Builder.

**AgentLedger Setting** (`AgentLedger_Setting__mdt`): the `Org_Default` record
and one record per agent. Custom metadata, so settings deploy between orgs.

## Integrity

- **Entry hash (v2):** `SHA-256("agentledger/record-hash/v2\n" + canonical JSON)`
  of the entry (RFC 8785, keys sorted), the same rule as the open-source
  libraries. The timestamp is the stored text, so hashes do not depend on time
  zones. Tests check Apex against vectors from the npm library.
- **Chain:** each entry stores the previous entry's hash.
- **Fingerprint:** when a run closes, a Merkle root (RFC 6962 style) over all
  entry hashes.
- **Verify:** recomputes every hash, the chain and the root, checks that each
  entry's displayed time matches its hashed timestamp, and records the result
  and its time. A run found Tampered says so until a later check finds it
  intact again.
- **Runs from before v2** keep verifying with the original (v1) rules, in the
  time zone of the user who recorded them.
- **Export:** the Export button on a tamper-evident run downloads it as JSON in
  the open-source libraries' exported-session format: each entry exactly as
  hashed, with its hash, and the run's fingerprint. Verify it anywhere:

  ```bash
  npx @vluthra/agent-ledger verify agentledger-AAS-0047.json   # Node.js
  python -m agentledger verify agentledger-AAS-0047.json      # pip install vluthra-agent-ledger
  ```

  Both need version 0.3.0 or later. Whoever can see a run can export it. Values of fields the
  exporting user cannot read are left out, and so is all content of steps on
  records they cannot read; those entries are listed in the file
  (`salesforce.hiddenFields`) and do not verify. Runs from before v2 cannot be
  exported. `node scripts/check-export.mjs <org> [run names]` exports runs from
  an org and verifies them with the published npm library.
- **Protection:** triggers block creating, editing or deleting ledger records
  outside AgentLedger. For testing tamper detection, users assigned the
  **AgentLedger Tamper Testing** permission set may edit entries; verification
  still detects every edit. Do not assign it in production. Installing "for
  Admins Only" also gives the System Administrator profile the permission
  inside it (AgentLedger_Allow_Entry_Edits); AgentLedger ignores that grant and
  requires the permission set itself, which the Setup page counts.

## Access

Runs are private. Whoever can read a record can see and verify what agents did
to it (Salesforce's own record access decides). A run can touch several
records: a step on a record the viewer cannot read is shown only as "A step on
a record you do not have access to", with none of its content, and is left out
of exports and Check history. A field change is shown only if the viewer can
read that field.

**Privacy settings** apply everywhere a value could appear: with **Store field
values** off, or a field in **Fields never stored**, its values are kept out of
the field changes, the result and the logged request. The agent's own
reasoning is free text and is stored as written, so instructions should not
ask the agent to repeat sensitive values in it.

| Permission set | For |
| --- | --- |
| AgentLedger Admin | Admins: every run (read-only), the AgentLedger app and Setup page |
| AgentLedger User | People who use agents or own records: the timeline, Verify, the actions. The Agent Activity tab lists only runs they own; every run on a record they can open is on that record's card |
| AgentLedger Agent | The user a service agent runs as: the actions |
| AgentLedger Tamper Testing | Testing only |

## Auto-close

An hourly job closes runs with no activity for longer than the auto-close time
(default 30 minutes): a run with entries is sealed, and either way it is marked
**Incomplete**, so a missing close is visible. Turn it on or off, or run it now,
on the Setup page.

If an agent skips the seal, the same user's next request to that agent within
the auto-close time joins the open run, and both requests are sealed together
when the agent seals it.

## Changes made outside AgentLedger

**Change detector.** Triggers on Account, Contact, Lead, Opportunity and Case
log a change an agent makes without an AgentLedger action (for example through
the standard Update Record action or a Flow action). The entry goes into the
user's open run for that record, or their most recent open run, or a new run for
"Unidentified agent", and is labelled **Detected: not logged by the agent**:
it has before and after values but no reasoning. In Tamper-Evident mode
(roll back), a change the detector cannot log is refused.

How it knows: an Apex action run by an agent executes with the request type
`INVOCABLE_ACTION`; a Flow action run by an agent arrives through the agent
runtime's call to `/services/data/vNN.N/support/functions/`. A person's change
through the UI or API, and a Flow called through the Actions API, are neither. AgentLedger's own actions mark their changes, so
they are not logged twice. Bulk changes log the first 20 records one by one and
the rest in one entry.

**Automation during a recorded change.** When Update or Create Record
(AgentLedger) changes a record and a flow, trigger or process then changes
*other* watched records in the same transaction, those changes are logged in
the same run, right after the agent's change, as "Changed … by automation".
Changes to the same record appear in the agent's own entry, marked as set
automatically. Asynchronous automation (scheduled paths, queueable jobs,
platform events) runs in a later transaction and is not attributed to the run.

For another object, add a trigger:

```apex
trigger MyObjectAgentLedger on My_Object__c (after insert, after update, after delete) {
    AgentLedgerChangeDetector.handle();
}
```

The org default's **Watched objects** limits detection to the objects listed;
empty means every object with a detector trigger.

**Check history.** The **Check history** button on a run compares it with
Salesforce's own Field History: the tracked field changes made by the run's user
on the records it touched, while it ran. Each is matched, oldest first, to a
logged change of its own for the same record and field, so a field changed
twice needs two logged changes; any the log does not have are listed. Records
the viewer cannot read are not checked, and the result says how many. This does not rely on AgentLedger's capture. It
covers fields with Field History Tracking turned on: logged fields that are not
tracked are named ("Not tracked, so not checked: Stage"), and so are objects
without field history. A person's own edit during the run is listed too, for the
reviewer to judge.

## Limits

- **Entries per transaction:** each entry costs 2 SOQL queries (3 when no
  Session Id is passed), so about 45 entries fit in one Apex transaction
  (Salesforce allows 100 queries). Agents
  call one action per transaction; code that logs many steps at once should
  split them across transactions. A Flow that runs an AgentLedger action on many
  records at once sends all of them in one transaction: once there is no room
  left, the remaining requests return "Not done" (for Create and Update Record,
  the change is not made) instead of failing the save. Such a call stops while
  30 queries and 30 DML statements are still free for the org's own automation.
- **Objects the record actions refuse:** Create and Update Record (AgentLedger)
  never write AgentLedger's own records or the objects that control access
  (users, profiles, roles, groups, permission sets and their assignments), even
  for an admin, so an agent cannot grant itself AgentLedger Tamper Testing.
- **Run size:** a run of 200 entries seals in under 0.1 s of CPU, verifies in
  about 0.3 s and exports as about 150 KB of JSON.
- **Concurrent writers:** steps written to one run at the same time are
  serialized by a row lock; the chain stays linear.

## Uninstall

Uninstalling deletes every run, entry and instructions snapshot. Export the
runs you need first (the Export button on a tamper-evident run, or a data
export of Agent Run and Agent Run Entry).

Salesforce refuses to uninstall while anything in the org uses the package, and
lists what does. Remove, in this order:

1. **The AgentLedger actions from every agent**, in every version. Classic
   builder: delete the agent or the actions. New Agentforce Builder: deleting
   the agent removes all its versions.
2. **The AgentLedger Activity component** from every Lightning record page
   (Lightning App Builder, then **Save**).
3. **AgentLedger Setting records**: Setup → Custom Metadata Types →
   AgentLedger Setting → **Manage Records**, delete each.
4. **AgentLedger permission set assignments**, for every user.
5. **Auto-close**: turn it off on the Setup page.

Then uninstall from Setup → Installed Packages. Installing again starts empty.

## Development

```bash
node scripts/deploy.mjs <org> --validate   # every test, no deploy
node scripts/deploy.mjs <org>              # every test, then deploy
node scripts/make-permission-sets.mjs      # regenerate permission sets from the metadata
node scripts/make-hash-vectors.mjs         # regenerate hash vectors from the npm library
```

The deploy script pauses the auto-close job during the deploy and resumes it.

### Hardening suite

Exercises an installed package in a clean org, the way a customer would get
there, and prints PASS or FAIL per check:

```bash
node hardening/setup.mjs <dev-hub> al-hard <earlier 04t> <new 04t>   # org, install, use, upgrade, users
node hardening/run.mjs al-hard                                       # the scenarios
node scripts/check-export.mjs al-hard <run names>                    # verify exports with the npm library
```

Setup installs the earlier version, sets the org default and records a run,
upgrades, and checks that settings and runs survived. It then deploys test-only
metadata (`hardening/main`: a private object with a field one user cannot read,
a validation rule, a trigger that can force a log failure, and agent settings
per mode) and creates a viewer and an agent user. The scenarios cover agent
flows on Case, Account, Contact, Lead, Opportunity and a custom object; failed
changes and failed log entries in each mode; recording off and closed runs;
volume; concurrent writers; and, as Apex tests that run as those users, what a
viewer without access sees and what an agent user can reach. `ONLY=volume,access`
runs a subset.
`make-hash-vectors.mjs` needs `npm install --prefix scripts/.vectors @vluthra/agent-ledger@0.2.0`.

| Test class | Covers |
| --- | --- |
| AgentLedgerTest, AgentLedgerActionsTest | Core engine, Record Agent Action (AgentLedger) and Seal |
| AgentLedgerV2Test, AgentLedgerHashVectorsTest | v2 hashing, time zones, cross-checks with the npm library |
| AgentLedgerGuardTest | Append-only ledger, lifecycle and integrity |
| AgentLedgerSettingsTest | Settings and modes |
| AgentLedgerRecordedActionsTest | Recorded actions, automatic runs, auto-close |
| AgentLedgerPolicyTest | Agent version, instructions and policy capture; access |
| AgentLedgerUiTest | Timeline, Agent Activity and Setup pages |
| AgentLedgerReviewFixesTest | Steps on records the viewer cannot read, privacy in the logged request, automation on other records, displayed time, one-to-one Check history |
