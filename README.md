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

<p>
  <img src="docs/images/timeline-opportunity.png" alt="Agent Activity on an Opportunity: the agent's lookup, four validations, the stage change with the fields set automatically, and its decision" width="49%">
  <img src="docs/images/verified-quote-run.png" alt="A tamper-evident run on a Quote, marked Verified, with Verify, Check history and Export" width="49%">
</p>

Open source (MIT), native to Salesforce, no external services.

## What you get

| | |
| --- | --- |
| **Activity timeline** | A component for any record page: each agent run, its steps in plain language, field changes with before and after values, and whether each step was recorded automatically or reported by the agent. |
| **Recorded actions** | Get, Update and Create Record (AgentLedger): drop-in replacements for the standard record actions. The change and its log entry are written together, so a change made through them is always logged. Fields the change sets as a knock-on effect (a stage's default Probability, a flow or trigger) are logged too, marked as set automatically, and so are changes that automation makes to other watched records in the same transaction. |
| **What the agent acted under** | Every run records the agent version, a fingerprint of its instructions (the full text is kept once per version) and the policy it acted under. For agents built in the new Agentforce Builder, the captured instructions are the agent-level instructions and subagent descriptions; subagent reasoning instructions are read in that agent version in Builder. |
| **Modes** | Activity Log (default) or Tamper-Evident, set for the org and per agent. External anchoring is planned. |
| **Change detector** | Triggers on Account, Contact, Lead, Opportunity and Case log changes an agent makes without an AgentLedger action, such as through the standard Update Record action. They are marked "Detected: not logged by the agent". |
| **Check history** | Compares a run with the field changes Salesforce recorded in Field History during it, and lists any the log does not have. |
| **Export and verify anywhere** | Export downloads a run as JSON. Anyone can verify it outside Salesforce with `npx @vluthra/agent-ledger verify` or `python -m agentledger verify`. |
| **Agent Activity page** | Recent runs across the org, filtered by status, integrity or agent. |
| **Setup page** | A Getting started checklist, a sample run to try before connecting an agent, settings for the org and each agent, health, and the auto-close job, without Setup menus. |

## How it works

```text
Agent runs ──► Get / Update / Create Record (AgentLedger) ──► change + log entry, one transaction
           └─► Record Agent Action (AgentLedger) ──────────────────────────► decisions, recommendations, reasoning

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
  outside the org shows such a rewrite; external anchoring (planned) would show
  it without a copy.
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

**Limits:**

- **Reported steps depend on the agent following its instructions.** The
  agent's planner decides whether to call Record Agent Action and Seal, and it
  sometimes skips them, more often when the agent has long instructions of its
  own. In our tests, an agent like that logged 3 of 4 conversations with the
  instructions from the Setup page. Nothing fails when a step is skipped: the
  step is simply missing. An unsealed run is closed later and marked
  **Incomplete**, or the same user's next request to that agent within the
  auto-close time joins it. Record changes don't depend on the planner: the change
  detector logs them on the objects below, **Recorded automatically**, even
  when the agent calls no AgentLedger action. To make skips rarer, add a line
  that names each of the agent's own actions
  ([GUIDE.md](GUIDE.md#3-settings-and-instructions)).
- **About 45 entries per Apex transaction** (each costs 2 SOQL queries).
  Agents call one action per transaction, so this matters only for code that
  logs many steps at once.
- **Bulk changes** caught by the change detector: the first 20 records are
  logged one by one, the rest together in one entry.
- **The change detector covers Account, Contact, Lead, Opportunity and Case.**
  Other objects, custom ones included, need a one-line trigger
  ([GUIDE.md](GUIDE.md#changes-made-outside-agentledger)).
- **Asynchronous automation** (scheduled paths, queueable, batch or future
  jobs) runs in a later transaction, so changes it makes are not attributed to
  the run.
- **Agents built in the new Agentforce Builder:** Apex cannot read the
  subagents' reasoning instructions, so their instructions snapshot holds the
  agent-level instructions and subagent descriptions only; the agent version on
  the run identifies the full version in Builder.

## How this relates to Agentforce's own observability

Salesforce's own agent tracing and analytics show in depth what agents did,
for debugging and monitoring, and keep that data inside Salesforce.

AgentLedger is narrower: a log on each record of what the agent read, decided
and changed, with before and after values, that record owners can read,
optionally tamper-evident, and that can be exported and checked by a third
party outside Salesforce with the open-source verifiers.

They complement each other: use both.

## Install

Requires Agentforce in the org. No org to try it in? Sign up for a free
[Developer Edition with Agentforce](https://www.salesforce.com/form/developer-signup/?d=pb).

**Package.** Install the latest version, 0.1.0-33, from this link (for a
sandbox, use `test.salesforce.com` instead of `login.salesforce.com`), and choose
**Install for Admins Only**:

```text
https://login.salesforce.com/packaging/installPackage.apexp?p0=04tgK000000fqaXQAQ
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

What changed in each version, and what to check after upgrading:
[CHANGELOG.md](CHANGELOG.md).

## Documentation

- [CHANGELOG.md](CHANGELOG.md): what changed in each version and what to check
  after upgrading.
- [SECURITY.md](SECURITY.md): how to report a vulnerability.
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
