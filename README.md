# AgentLedger for Agentforce

**See what your AI agents did on every record, and prove it was not changed afterwards.**

AgentLedger keeps an activity log of every Agentforce run on the records the
agent touched: what it looked at, what it decided and why, and exactly which
fields it changed, from what to what. A record owner who wonders three weeks
later why an agent escalated a Case, or did not, finds the answer on the Case
itself.

For teams that need more than visibility, AgentLedger can also make that log
**tamper-evident**: every step is hashed and chained, each run is sealed, and
anyone can verify later that nothing was changed, including outside Salesforce
with the open-source verifiers.

Open source (MIT), native to Salesforce, no external services.

## What you get

| | |
| --- | --- |
| **Activity timeline** | A component for any record page: each agent run, its steps in plain language, field changes with before and after values, and whether each step was recorded automatically or reported by the agent. |
| **Recorded actions** | Get, Update and Create Record (AgentLedger): drop-in replacements for the standard record actions. The change and its log entry are written together, so a change made through them is always logged. Fields the change sets as a knock-on effect (a stage's default Probability, a flow or trigger) are logged too, marked as set automatically, and so are changes that automation makes to other watched records in the same transaction. |
| **What the agent acted under** | Every run records the agent version, a fingerprint of its instructions (the full text is kept once per version) and the policy it acted under. For agents built in the new Agentforce Builder, the captured instructions are the agent-level instructions and subagent descriptions; subagent reasoning instructions are read in that agent version in Builder. |
| **Modes** | Activity Log (default) or Tamper-Evident, set for the org and per agent. External anchoring is coming next. |
| **Change detector** | Triggers on Account, Contact, Lead, Opportunity and Case log changes an agent makes without an AgentLedger action, such as through the standard Update Record action. They are marked "Detected: not logged by the agent". |
| **Check history** | Compares a run with the field changes Salesforce recorded in Field History during it, and lists any the log does not have. |
| **Export and verify anywhere** | Export downloads a run as JSON. Anyone can verify it outside Salesforce with `npx @vluthra/agent-ledger verify` or `python -m agentledger verify`. |
| **Agent Activity page** | Recent runs across the org, filtered by status, integrity or agent. |
| **Setup page** | A Getting started checklist, a sample run to try before connecting an agent, settings for the org and each agent, health, and the auto-close job, without Setup menus. |

## How it works

```text
Agent runs ──► Get / Update / Create Record (AgentLedger) ──► change + log entry, one transaction
           └─► Record Agent Action ──────────────────────────► decisions, recommendations, reasoning

Each entry: summary · reasoning · field changes · how it was captured · agent version · policy
            └─ hashed (SHA-256, canonical JSON) and chained to the entry before it

Run closes (agent, or auto-close after inactivity) ──► Merkle root over all entries
Verify (tamper-evident modes) ──► recompute hashes, chain and root ──► Verified / Tampered
Export ──► run as JSON ──► npx @vluthra/agent-ledger verify run.json (outside Salesforce)
```

Runs open automatically on the first AgentLedger action, so agents do not need a
Start step, and runs left open are closed and marked **Incomplete** by an hourly
job.

## What it does and does not prove

- **It proves** that the recorded steps have not changed since they were
  recorded (tamper-evident modes), and records which steps were captured by code
  and which were reported by the agent.
- **It does not prove** that the agent's decision was correct, or that its
  stated reasoning is how the model actually decided: the reasoning is the
  agent's own explanation.
- **Completeness depends on capture.** Changes made through the recorded actions
  are always logged, with the agent's reasoning. A change an agent makes through
  any other action on Account, Contact, Lead, Opportunity or Case is still
  logged by the change detector, marked as not logged by the agent. Steps the
  agent only reports (decisions, recommendations) are logged when it reports
  them. **Check history** compares a run with Salesforce's own Field History and
  lists tracked changes the log does not have.
- **Inside one org, a determined administrator** can deactivate triggers and
  rewrite records and fingerprints together. A copy exported earlier and kept
  outside the org shows such a rewrite; external anchoring (coming next) shows it
  without a copy.
- **The change detector relies on how Salesforce marks an agent's requests.**
  If Salesforce changes that, it can miss changes; Check history is the
  completeness check. Objects other than the five above need their own trigger.

**Not supported yet:**

- **Customer-facing service agents with many conversations at once.** Such an
  agent runs every conversation as one Salesforce user, and runs are matched by
  user, agent and record, so two conversations about no particular record can
  share a run. Employee agents, where each person runs their own agent, are
  supported.
- **Retention and erasure.** Entries are append-only and are never deleted, so
  do not log values that may have to be erased later: use **Never store values
  of these fields**, or turn off **Store field values in the log**.

## Install

Requires Agentforce in the org.

**Package.** Install the latest version, 0.1.0-30, from this link (for a
sandbox, use `test.salesforce.com` instead of `login.salesforce.com`), and choose
**Install for Admins Only**:

```text
https://login.salesforce.com/packaging/installPackage.apexp?p0=04tgK000000fqAjQAI
```

This is a beta version: it installs in Developer Edition orgs, sandboxes and
scratch orgs, not in production.

**From source** (Salesforce CLI):

```bash
git clone https://github.com/cluthrv/agentledger-salesforce
cd agentledger-salesforce
sf org login web --alias my-org
node scripts/deploy.mjs my-org          # runs every test, then deploys
```

Then, in the org (the Setup page's **Getting started** checklist tracks these):

1. **Open the AgentLedger app** (App Launcher → AgentLedger) → **AgentLedger
   Setup**. Installed for admins only, the package gives admins access
   straight away; from source, assign **AgentLedger Admin** to yourself first
   (Setup → Permission Sets).
2. **Try the sample** (optional): **Create a sample run** makes a sealed,
   tamper-evident run on an Account named "AgentLedger Sample Co" and shows its
   timeline right there, so you can try Verify and Export before connecting an
   agent. **Remove** it from the same place.
3. **Assign permission sets** (Setup → Permission Sets):
   - **AgentLedger User** to everyone who uses agents or owns records agents work on.
   - **AgentLedger Agent** to the user a service agent runs as.
   - **AgentLedger Admin** to other admins.
4. **Add the component:** in Lightning App Builder, add **AgentLedger Activity**
   to the record page of each object your agents work on.
5. **Save the org settings** on the Setup page (default mode), then **Edit**
   each agent to set its mode and policy, and turn on auto-close.
6. **Give your agents the AgentLedger actions**, then paste the instructions the
   Setup page gives you for each agent (**Edit** → **Copy instructions**) into
   its subagent. Works for agents in the classic builder and the new Agentforce
   Builder: see [GUIDE.md](GUIDE.md#connect-an-agent).

**Upgrading:** install the new version from the same link. Settings, runs and
the auto-close job are kept. Deploying from source instead, use
`scripts/deploy.mjs`: Salesforce does not deploy Apex while a scheduled job is
pending, and the script pauses and resumes the auto-close job for you.

**Changes in 0.1.0-31 to check when upgrading:**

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

**Changes in 0.1.0-27 to 0.1.0-30 to check when upgrading:**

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

**Changes in 0.1.0-25 to check when upgrading:**

- **AgentLedger can no longer be turned off for one agent.** The Agent Id comes
  from the agent, so a per-agent switch could be used to skip the log. Agents
  that were turned off are recorded again, and the Setup page marks them. Only
  the org-wide switch turns AgentLedger off. To keep an agent out of the log,
  do not give it the AgentLedger actions.
- **A lookup that names no fields keeps only the field names,** not their
  values. Name the fields in Get Record (AgentLedger) to keep their values.

## Documentation

- [GUIDE.md](GUIDE.md): connecting an agent, the data model, hashing,
  permissions, settings, testing.
- [DESIGN.md](DESIGN.md): design decisions, what was tested on the platform, and
  what comes next.
- Hashing and verification rules shared with the open-source libraries:
  [SIGNING.md](https://github.com/cluthrv/agentledger/blob/main/SIGNING.md).

## Related

AgentLedger for Agentforce is part of [AgentLedger](https://github.com/cluthrv/agentledger),
which also provides the [npm](https://www.npmjs.com/package/@vluthra/agent-ledger)
and [PyPI](https://pypi.org/project/vluthra-agent-ledger/) libraries and an MCP
gateway. Runs recorded in Salesforce use the same v2 hashing, so they verify
with those libraries.

## License

MIT. See [LICENSE](LICENSE).
