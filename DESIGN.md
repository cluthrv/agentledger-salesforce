# AgentLedger for Agentforce: Design

**Status as of 0.1.0-33 (December 2026).** This started as the design written
before building (2026-11-08). Each section is now tagged:

- **[Built]**: in the package today, covered by Apex tests and the hardening
  suite.
- **[Planned]**: designed, not built. All planned items are collected in
  [section 15](#15-planned-not-built), so nothing here should be read as a
  feature the package has.

Built today: Activity Log and Tamper-Evident modes; the run, entry and
instructions snapshot objects; the five AgentLedger actions; the change
detector on Account, Contact, Lead, Opportunity and Case; Check history;
auto-close; hash v2 with Verify and Export (checked by the open-source npm and
Python verifiers); in-org protection; the Setup page, record timeline and Agent
Activity page; four permission sets.

Not built: external anchoring, a verification log, an Agent Script template,
salted commitments, single-entry proofs, and a retention or erasure job.

## 1. What it is [Built]

**An activity log for every Agentforce run, shown on the records the agent
touched, with tamper evidence available for the orgs that need it.**

A record owner opens an Opportunity three weeks after an agent worked on it and
sees, in plain language: what the agent looked at, what it recommended, what it
decided and why, and exactly which fields it changed, from what to what. In
Tamper-Evident mode, anyone can check later that the log has not been altered
since the run, including outside Salesforce with an exported copy.

### Principles

1. **Visibility first.** The default experience is a readable log. Hashes and
   verification appear only when an org or agent turns them on.
2. **Capture must not depend on the model remembering.** Data changes are
   recorded by code. The model is asked only for what only it knows: its
   recommendation and its reasoning.
3. **Any agent, any object, no code.** Configuration, not development (other
   objects need a one-line trigger for the change detector).
4. **Cheap to run.** No extra billable agent action for anything code can
   record on its own.
5. **Honest claims.** The UI and docs state how each entry was captured and
   what verification does and does not prove.

## 2. Users and what they need [Built]

| Who | Needs | Where |
| --- | --- | --- |
| Record owner, manager | What did the agent do on this record, and why | Record page timeline |
| Admin | Install, configure per org and per agent, see health | AgentLedger Setup page |
| Compliance, risk, audit | Evidence the log is unaltered, to hand over | Verify and Export on the run; Agent Activity page |
| Developer | Add AgentLedger to an agent with minimal change | The AgentLedger actions and the instructions the Setup page gives |

## 3. Modes [Built: two of three]

Set at org level, overridable per agent. The mode is stamped on each run when it
starts, so changing settings later never changes how an existing run is shown or
checked.

| Mode | User sees | Under the hood | Status |
| --- | --- | --- | --- |
| **Activity Log** (default) | Readable timeline | Entries hashed and chained, root computed at close. Nothing about it is shown. | Built |
| **Tamper-Evident** | Timeline plus integrity badge, Verify, Export | Same hashing; Verify on demand; a change that cannot be logged is rolled back (by default) | Built |
| **Tamper-Evident + Anchored** | Also "Anchored at (time) by (authority)" | The run's root timestamped by an outside authority after close | Planned (section 15). An Anchored setting saved earlier records Tamper-Evident runs. |

Hashing in every mode means an org that switches from Activity Log keeps its
history hashed from the start.

## 4. Data model [Built]

Existing API names stay (renaming custom objects breaks upgrades); labels say
what users understand.

### 4.1 Agent Run (`Agent_Audit_Session__c`) [Built]

One per agent conversation or task.

| Field | Purpose |
| --- | --- |
| `Session_Id__c` | UUID, used in hashes and exports |
| `Agent_Id__c` | Agent API name; the key for per-agent settings |
| `Related_Record_Id__c` (indexed), `Related_Object__c` | Primary record, always stored as 18 characters, and its object |
| `Status__c` | Lifecycle only: Active, Closed, Incomplete (auto-closed). Legacy Sealed, Verified, Tampered read as Closed. |
| `Mode__c`, `Hash_Version__c` | Mode stamped at start; v1 (legacy) or v2 |
| `Started_By__c`, `Turn_Count__c`, `Initiator__c`, `Platform__c` | Who started it, turns seen, labels |
| `Record_Count__c`, `Merkle_Root__c`, `Start_Time__c`, `End_Time__c`, `Last_Activity__c` | Root shown as the run's fingerprint |
| `Integrity__c`, `Last_Verified_At__c` | Not Checked, Verified, Tampered: the result of the latest check, shown with its time |
| `Agent_Version__c`, `Instructions_Hash__c`, `Policy_Reference__c`, `Policy_Hash__c` | What the agent acted under (4.3) |

### 4.2 Agent Run Entry (`Agent_Audit_Record__c`) [Built]

One per step.

| Field | Purpose |
| --- | --- |
| `Entry_Id__c` | UUID generated before insert, used in the hash |
| `Action_Type__c` | Recommendation, Decision, Human Response, Query, Validation, Calculation, Create, Update, Data Change, Escalation, Tool Call, Delete, Error |
| `Summary__c` | One-line headline for the timeline |
| `Reasoning__c`, `Input_Context__c`, `Output_Result__c` | Why, what was considered, what was produced |
| `Target_Record_Id__c`, `Target_Object__c` (indexed) | The record this step read or changed (may differ from the run's related record) |
| `Field_Changes__c` | JSON list of field, before, after, and whether it was set automatically |
| `Capture_Method__c` | Recorded Action, Change Detector, Reported by Agent (Agent Script is reserved for the planned template). Shown on each entry. |
| `Timestamp_Text__c` | The exact ISO 8601 UTC string with milliseconds that is hashed |
| `Turn_Number__c`, `Sequence_Number__c`, `Record_Hash__c`, `Previous_Hash__c`, `Agent_Id__c`, `Action_Timestamp__c` | |
| `Agent_Version__c`, `Instructions_Hash__c`, `Policy_Reference__c`, `Policy_Hash__c` | Copied from the run, and covered by the entry hash |

A run that touches several records appears on each of them: the timeline shows
runs related to the record plus runs with entries targeting it.

### 4.3 What the agent acted under [Built]

Added after the CACM review: so an investigator, months later, can tell which
policy was in force when the agent acted. Captured by code when the run starts:

| Field | Source |
| --- | --- |
| `Agent_Version__c` | The Agentforce agent and its active version (`GenAiPlannerDefinition`, `BotVersion`) |
| `Instructions_Hash__c` | SHA-256 (tag `agentledger/agent-instructions/v1`) of every subagent's label, description, scope and instructions, found through `GenAiPlannerFunctionDef` |
| `Policy_Reference__c` | The agent's AgentLedger Setting, or passed by the agent |
| `Policy_Hash__c` | SHA-256 (tag `agentledger/policy/v1`) of the policy text in the agent's setting. Only the fingerprint is stored on runs, not the text. |

Entry hashes cover these fields, so a step cannot later be made to cite a
different policy. The instruction text is kept once per distinct hash in
`Agent_Instructions_Snapshot__c` (created only by AgentLedger, never changed),
and **view instructions** on a run shows it. For agents built in the new
Agentforce Builder, the subagents' reasoning instructions live in the agent's
script, which Apex cannot read, so their snapshot holds the agent-level
instructions and subagent descriptions and says so. Capture never blocks a
run: if the agent definition cannot be read, the fields stay blank.

## 5. Capture: how nothing is skipped

| Layer | What it captures | Guarantee | Status |
| --- | --- | --- | --- |
| **1. Recorded actions** | Lookups, creates, updates, with before and after values | The change and its log entry commit in the same transaction. If the entry cannot be written, the change rolls back (configurable). | Built |
| **2. Agent Script template** | Run start, an entry after every action, turn close | Executed by code on every request, not chosen by the model | Planned (section 15) |
| **3. Change detector** | A change to a watched object made by an agent without an AgentLedger action | Backstop: logged as "Detected: not logged by the agent" | Built |
| **4. Reported by agent** | Recommendations, decisions, validations, reasoning | Best effort, prompt-driven; labeled as such | Built |

### 5.1 Recorded actions (layer 1) [Built]

Generic, object-agnostic replacements for the standard record actions:

- **Get Record (AgentLedger)**: reads fields, logs a Lookup entry.
- **Update Record (AgentLedger)**: takes a record Id and field values (API
  names or labels), checks picklist values, applies them with field-level
  security enforced, and logs a Data Change entry with before and after values,
  including fields set as a knock-on effect and changes automation makes to
  other watched records in the same transaction.
- **Create Record (AgentLedger)**: creates a record, logs it.
- **Record Agent Action (AgentLedger)**: the model-reported entries (decision,
  recommendation, validation, escalation and others).
- **Seal AgentLedger Session**: closes the run.

**Runs are implicit.** Any AgentLedger action finds the caller's open run (same
user, same agent) or starts one. Forgetting to close a run is handled by
auto-close (5.5).

### 5.2 Agent Script template (layer 2) [Planned]

See section 15.

### 5.3 Change detector (layer 3) [Built]

A trigger handler on watched objects. Triggers are compiled per object, so the
package ships them for Account, Contact, Lead, Opportunity and Case, and the
docs give a one-line trigger for any other object.

`AgentLedgerChangeDetector` acts only on `INVOCABLE_ACTION` requests that are
not a recorded action (`AgentLedgerGuard.beginRecordedChange`), and on the agent
runtime's `support/functions` requests. Checked in a live org: the agent's
escalation through AgentLedger produced no duplicate; a Flow called through the
Actions API was not flagged. The first live test of a Flow action run by the
agent found it was missed (it runs as `SYNCHRONOUS`); after adding the
`support/functions` request check, it was logged, and a person's API edit right
after it was not. Changes made later by asynchronous automation (scheduled
paths, queueable, batch or future jobs) run in another transaction and are not
attributed to the run.

### 5.4 Reconciliation with independent histories [Built]

Added after the CACM review. Cryptographic checks cannot find steps that were
never recorded. As a completeness check that does not rely on the agent,
`AgentLedgerReconciliation` (the **Check history** button) compares a run's
logged changes with Salesforce's own Field History for the records it touched,
and lists changes made during the run that have no matching entry. It covers
only history-tracked fields; logged fields that are not tracked, and objects
without field history, are named in the result. Checked in a live org against
CaseHistory: two agent runs reconciled completely; a Status change made directly
during an open run was listed as not in the log.

### 5.5 Closing runs [Built]

The agent calls Seal AgentLedger Session when it finishes. Otherwise an hourly
job closes runs inactive longer than the configured time (default 30 minutes):
a run with entries is sealed, and either way it is marked **Incomplete**, so a
missing close is visible rather than silent.

## 6. Integrity

### 6.1 Hash v2, compatible with the open-source library [Built]

The same rules as `@vluthra/agent-ledger` v2 ([SIGNING.md](https://github.com/cluthrv/agentledger/blob/main/SIGNING.md)), so an exported run
verifies with `verifyExportedSession` (npm) or `verify_exported_session` (PyPI):

- record hash = `SHA-256("agentledger/record-hash/v2\n" + RFC 8785 canonical JSON)`
  over `id`, `sessionId`, `sequenceNumber`, `timestamp`, `agentId`,
  `actionType`, `input`, `output`, `reasoning`, `metadata`, `previousHash`;
- `input` and `output` are objects of the stored text values; `metadata` holds
  summary, target, field changes and capture method;
- Merkle tree: RFC 6962 style (domain-separated leaves and nodes, odd node
  carried up);
- timestamps hashed from `Timestamp_Text__c`, never from a formatted DateTime.

Canonical JSON is implemented in Apex (string escaping and UTF-16 key order) and
tested against vectors generated by the npm library, so both sides produce the
same bytes.

### 6.2 Legacy v1 runs [Built]

Existing runs keep verifying with v1. The v1 timestamp is formatted in the time
zone of the user who created the run (`CreatedBy.TimeZoneSidKey`), so a verifier
anywhere gets the same answer.

### 6.3 Protection inside the org [Built]

Enforced by triggers today (AgentLedger's own code bypasses them only for its
own writes):

- Runs, entries and instruction snapshots are created only by AgentLedger.
- Entries cannot be edited, except by users assigned the **AgentLedger Tamper
  Testing** permission set (for testing tamper detection; verification catches
  every such edit). The custom permission inside it alone is not enough, so the
  profile grant from an "Admins Only" install does not allow edits.
- Every custom field of a run is protected: identity, status, counts, root,
  mode, integrity, related record and object, times, agent version, policy and
  instructions fields.
- Snapshots cannot be changed or deleted.
- **Nothing can be deleted**: not runs, not entries, not snapshots. There is
  no retention job (section 15).
- Verification runs **on demand** (Verify on the run). The run keeps the result
  of the latest check and its time; earlier checks are not logged (a
  verification log is planned, section 15).

A user with full admin rights can still disable or work around any in-org
control, for example by deactivating triggers or deploying code. An export kept
outside the org shows such a rewrite; anchoring (planned) would too. The README
says so.

### 6.4 Selective disclosure [Planned]

See section 15. Today, privacy is handled by not storing values at all: with
**Store field values** off, or a field in **Never store values of these
fields**, its values are kept out of the field changes, the result and the
logged request, and recorded as "(not stored)".

### 6.5 Export [Built]

Downloads a Tamper-Evident run as JSON in the library's `ExportedSession`
shape. Anyone can verify it offline: `npx @vluthra/agent-ledger verify` or
`python -m agentledger verify` (0.3.0 or later).

`AgentLedgerEvidence`. Each record is `HashChainService.entryContentV2` plus the
stored hash, so the verifiers recompute from the file alone; a `salesforce`
block (org, run, exporter) is ignored by them. Values of fields the exporter
cannot read are replaced by `[hidden]` (with the summary, request and result of
that change, which repeat the values) and listed in `salesforce.hiddenFields`;
those entries do not verify, by design. Checking real exports with the
published libraries found that the Python verifier rejected action types outside
its enum ("Query", "Data_Change"); 0.3.0 keeps unknown types as strings.

### 6.6 Hardening (November 2026)

`hardening/` installs the package in a clean org and exercises it as an admin,
a viewer and an agent user (87 checks, passing on every version from 0.1.0-4
to 0.1.0-11; the first run upgraded from 0.1.0-3). Findings:

- **An upgrade reset the org's settings.** The package shipped the
  `Org_Default` custom metadata record, and installing a new version
  overwrote the customer's copy (Tamper-Evident and 45 minutes became Activity
  Log and 30). The record is no longer shipped; the code already falls back to
  built-in defaults and the Setup page creates the record on first save.
  Upgrading from a version that shipped it keeps the customer's record.
- **About 45 entries per transaction** (2 SOQL each); see GUIDE Limits.
- **No unlogged change on any failure path:** an invalid field, a validation
  rule, a deleted record, bad JSON, or a failed log entry in a tamper-evident
  run leaves the record unchanged and nothing logged; Activity Log with
  Continue keeps the change and reports it as not logged.
- **Access:** a viewer gets an empty timeline, and no export or verify, for a
  record they cannot read; values of a field they cannot read appear nowhere;
  an agent user cannot read or change records outside its own access, and
  refused attempts leave no entries.
- **Change detector and Check history in an installed org:** a person's own
  edit and delete during an agent's open run are not flagged; an agent's change
  outside AgentLedger (simulated through the detector's test hook, since only a
  real agent produces `INVOCABLE_ACTION`) is logged in its open run or as an
  unidentified agent, refused in a tamper-evident run if it cannot be logged,
  and bulk inserts log 20 entries plus one summary. An object added with its
  own detector trigger works as documented. Check history against real Field
  History lists a direct edit made during a run, open or sealed, and the run
  still verifies.
- Standard and Platform users cannot run anonymous Apex, so the user scenarios
  are Apex tests that impersonate the users.
- **Customer install with the new Agentforce Builder** (0.1.0-7, a fresh org,
  an Opportunity Qualification agent built from scratch in the new builder,
  which is based on Agent Script):
  - The agent appears only after **Commit Version**; **Save** keeps a draft.
    The Setup page now says so.
  - The new builder makes one planner per version, named `<agent>_v<n>`, so
    the agent version and instructions were not captured. 0.1.0-8 finds the
    planner through the agent's active version.
  - Subagent reasoning instructions live in the agent's script, which Apex
    cannot read (only the Metadata API can). The snapshot holds what is
    readable and states its coverage; the recorded version identifies the
    locked version in Builder.
  - Moving the Stage reset Probability to the stage default without a log
    entry. 0.1.0-8 logs every field an update changes, marking knock-on
    changes as automatic.
  - The new builder has no separate instruction box; the AgentLedger
    instructions are appended to the subagent's Reasoning Instructions, one
    line per rule so the rich-text editor keeps each rule together.
  - The log also showed the agent contradicting itself (a timeline check
    reported as failed, then "all three criteria passed"), which is the kind
    of inconsistency the log exists to surface.

### 6.7 Repository review fixes (0.1.0-9, November 2026)

An external review of the public repository found, and the code confirmed:

- **Steps on other records.** A run can touch several records, and the record
  page and Export checked access only to the record being viewed (or the run's
  related record). Now each step is checked against the record it is about
  (its target, else the run's record), in one batched UserRecordAccess query.
  A step on a record the viewer cannot read shows only that it happened; Export
  replaces its content and lists it under `salesforce.hiddenFields`; Check
  history leaves such records out and says how many.
- **"Never store" values in the request text.** Update and Create Record
  logged the agent's request verbatim. The request is now rebuilt from the
  parsed values with the privacy settings applied. The agent's free-text
  reasoning is stored as written; that is documented.
- **Automation changing other records during a recorded change** was
  suppressed with the action's own change. The guard now records which record
  the action writes; the detector collects changes to other watched records as
  side effects, and the action logs them in the same run and transaction, so
  the "If Logging Fails" rule covers them too. Asynchronous automation is out
  of scope and documented as such.
- **Displayed time and hashed time.** The hash covers the timestamp text; the
  time users see is a separate field. Verify now checks they agree (to the
  second, since date/time fields keep whole seconds).
- **Check history** counted a field as covered if the log had it once. Each
  Field History row now needs a logged change of its own, matched oldest first.

Standalone Merkle proofs were verified against the root carried in the proof.
Nothing in the package used them, so they were removed (6.9); selective
disclosure (6.4) will bring them back with a caller-supplied trusted root.

### 6.8 Salesforce Code Analyzer (v5, November 2026)

Run on `force-app` with PMD, the copy-paste detector, ESLint, RetireJS, Regex
and Salesforce Graph Engine (the Flow engine needs Python and was not run; the
package has no Flows).

- **Fixed:** the older `RecordAuditTrailController` (no longer used by a
  component, but callable by AgentLedger Users) returned the reasoning of
  steps on other records; it now applies the same per-record check as the
  record page. Three unused values in the Copy instructions handler.
- **No findings** for SOQL injection, XSS, open redirects, sharing
  declarations, or vulnerable JavaScript libraries.
- **CRUD/FLS (PMD ApexCRUDViolation, Graph Engine ApexFlsViolation and
  DatabaseOperationsMustUseWithSharing):** all on AgentLedger's own objects or
  Setup objects (agent definitions, UserRecordAccess). This is by design: runs
  are private and written only by AgentLedger code, so reads run without
  sharing after an explicit access check (`AgentLedgerAccess`), and protected
  run fields are written in system mode. Business records are read and written
  in USER_MODE.
- **Graph Engine on the Agent Activity page:** flagged a system-mode query in a
  `with sharing` class. System mode keeps the class's sharing; a test running
  as a Standard User with AgentLedger User confirms another user's runs are
  not listed.
- **Not real issues:** "hard-coded credentials" and "sensitive data" on hash
  constants and hash fields (fingerprints, not secrets) and on the anchor Named
  Credential *name* field; "global variables" on LWC class fields (PMD's older
  JavaScript parser); empty catch blocks that are intentional and commented;
  style rules (key order, ternaries, magic numbers).

### 6.9 Removed (0.1.0-11)

Code nothing used, removed to shrink what can go wrong:

- **Start AgentLedger Session** and **Verify AgentLedger Session** actions:
  runs start automatically on the first AgentLedger action, and people verify
  on the record page. Neither was linked to any agent in the test orgs.
- **RecordAuditTrailController**: the record page uses
  AgentLedgerTimelineController.
- **AgentAuditRecorder.getSession, getSessionRecords and generateProof**:
  AuraEnabled methods no component called, which returned a run or its
  entries by Id without an access check.
- **Merkle proof generation and verification** in MerkleTreeService (see 6.7).
- **package.json and jest.config.js** from the project template: there are no
  LWC Jest tests and no lint hooks set up.

New installs do not get the removed components. On an upgrade, Salesforce
deletes what it safely can and leaves the rest deprecated: in the hardening
org, RecordAuditTrailController was deleted, while the Start and Verify
actions and their classes (which reference each other) stayed. An admin can
delete them after removing them from any agent.

### 6.10 First run (0.1.0-12)

A fresh install was walked through as a new admin would. Changes:

- **Getting started checklist** on the Setup page: permission sets assigned,
  org settings saved, component added (not checkable from Apex, so marked as a
  manual step), an agent connected, a first agent run, auto-close on.
- **Sample run**: a sealed, tamper-evident run on an Account named
  "AgentLedger Sample Co" (lookup, decision, a real Rating change), so the
  timeline, Verify and Export can be tried before an agent is connected. The
  Account is read and written in USER_MODE like any business record; sample
  runs use the Agent Id `agentledger-sample`, are not counted as agent runs,
  and can be removed from the Setup page.
- **Tamper-Evident + Anchored hidden** until anchoring is built. A saved
  Anchored setting now records Tamper-Evident runs, so no run claims an anchor
  it does not have.
- **Permission sets on install:** considered assigning AgentLedger Admin to the
  installer in a post-install script, but unlocked packages do not support
  them. Not needed: installed for admins only, admins already have access to
  the app and its objects.
- A test that created users after a Case failed with mixed DML in a fresh
  scratch org; it now creates them in their own context.

## 7. Anchoring [Planned]

See section 15. Spike S5 (section 12) confirmed that an RFC 3161 request can be
built and sent from Apex; nothing of it ships in the package beyond two unused
settings fields.

## 8. Configuration [Built]

### 8.1 Storage [Built]

Custom metadata type `AgentLedger_Setting__mdt`: one `Org_Default` record plus
one record per agent (or subagent) that overrides it. Custom metadata deploys
between sandboxes and production like any other configuration. The Setup page
writes it through the Metadata API (an admin with Customize Application) and
reports whether each save applied.

### 8.2 AgentLedger Setup page [Built]

| Section | Contents |
| --- | --- |
| Getting started | Checklist: open the app, try the sample run, assign permission sets, add the component, save settings, connect agents, turn on auto-close |
| Health | Open, incomplete and tampered runs; snapshots; the auto-close job (on/off, run now); permission set counts, with Tamper Testing marked "should be 0 in production" |
| Org settings | Enabled; default mode; if a change cannot be logged (continue or roll back); auto-close minutes; store field values; fields never stored; policy reference |
| Agents | Every agent and subagent in the org, with its mode, policy reference and policy text, and the instructions to paste into it |

AgentLedger can be turned off only org-wide (the per-agent switch was removed
in 0.1.0-25, because the Agent Id comes from the agent). **Watched objects**
(limit detection to some objects) is a setting on `Org_Default`, not on the
page. A retention setting exists in the metadata, but nothing acts on it.

## 9. User interface [Built]

- **Agent Activity timeline** (record page): one card per run with agent, who
  started it, when, step count, what it acted under, and, in Tamper-Evident
  mode, the integrity badge with Verify and Export. Each entry shows an icon for
  its type, the summary, how it was captured, and expands to reasoning, inputs,
  outputs and a field-change table. Check history on every run. Paged ("Show
  older runs"), with a refresh button.
- **Field-level security in the log:** a field change is shown only if the
  viewer can read that field.
- **Record access:** a user sees a run only if they can read its related record
  (checked with `UserRecordAccess`); a step on a record they cannot read is
  shown without its content.
- **AgentLedger app:** Agent Activity page (recent runs, filters by status,
  integrity and agent), Agent Runs and Agent Run Entries tabs with read-only
  layouts, Setup page.

## 10. Permissions [Built]

| Permission set | For | Grants |
| --- | --- | --- |
| AgentLedger Admin | Admins | Setup page, every run (read-only) |
| AgentLedger User | Record owners, reviewers | Timeline, Verify, Export and Check history for records they can see; the actions |
| AgentLedger Agent | Agent users (service agents) | The actions; no direct object edit |
| AgentLedger Tamper Testing | Testing tamper detection only | Editing entries (6.3); never in production |

Run and entry objects are Private; access goes through AgentLedger's Apex,
which enforces record access and field-level security as described above.

## 11. Packaging and install [Built]

- One unlocked package (core, UI, actions, Setup page), no namespace. Beta
  versions are built with code coverage (latest 0.1.0-33, every class above
  75%) and install in Developer Edition orgs, sandboxes and scratch orgs.
  Installing from source with `scripts/deploy.mjs` remains for development.
- Action registrations (`GenAiFunction`) are inside the package (Spike S2),
  built in an Agentforce-shaped build org.
- **Scheduled jobs and upgrades.** Salesforce refuses to deploy Apex while a
  scheduled job referencing it is pending. The auto-close job schedules a
  dependency-free wrapper (`AgentLedgerScheduler`, which starts the batch by
  name), so package upgrades go through with auto-close on; `scripts/deploy.mjs`
  pauses and resumes the job for source deploys.
- Page layouts ship with the package; an upgrade keeps the layouts an org
  already has.
- Each version is installed or upgraded in clean scratch orgs and checked with
  the hardening suite (6.6) before release.

## 12. Spikes

Run on 2026-11-08 in the Dev Hub org (`agentledger-dev`); spike metadata removed
afterwards.

| # | Question | Result |
| --- | --- | --- |
| S1 | Can Apex tell that a transaction is running inside an agent run? | **Yes, by request type (November 2026).** A spy trigger on Case, with the agent driven by `sf agent preview start/send`: the agent's action ran with quiddity `INVOCABLE_ACTION` and no session Id; a person's change through the REST API, and a Flow called through the Actions REST API, ran as `SYNCHRONOUS`. All ran as the same user. A Flow action run by the agent (live test, 13 November) is **not** `INVOCABLE_ACTION` but `SYNCHRONOUS`, like a person's API call; what differs is the request: the agent runtime's `/services/data/vNN.N/support/functions/<action>`, readable through `URL.getCurrentRequestUrl()`. The detector accepts either. |
| S2 | Can an unlocked package contain `GenAiFunction`? | **Yes.** A package version containing one action installed and registered the action (`GenAiFunctionDefinition` present). Caveat: validated builds fail in a default build org ("not available for deploy"); a releasable version needs a build org with Agentforce, probably via org shape. |
| S3 | Agent Script hooks; billing; access to the final response | `before_reasoning`/`after_reasoning` run once per turn, deterministically; `@system_variables.user_input` is available; the agent's reply is **not** exposed. Decisions are therefore captured by gating: business actions are `available when` a decision has been recorded, and `after_reasoning` logs "no decision recorded" otherwise. Billing not documented: measure in the org. |
| S4 | Does a DateTime field keep milliseconds? | **No** (sent 123 ms, stored 0). `Timestamp_Text__c` is required. |
| S5 | RFC 3161 from Apex | **Works.** DER request built in Apex (59 bytes), DigiCert returned a granted 5,995-byte token in 145 ms. DigiCert and Sectigo tokens verify with `openssl ts -verify` against the standard CA bundle; FreeTSA needs its own CA file. Presets: DigiCert, Sectigo. |

Also observed: the Case Escalation agent, given the same Case twice, decided
"no escalation required" the first time (contradicting its instructions) and
escalated the second time. AgentLedger recorded both runs, including the wrong
reasoning, which is exactly what a record owner needs to see. Its "Update"
entry was written by the model and carries no before and after values, which
recorded actions fix.

## 13. Delivery

The original plan had three phases. What shipped by 0.1.0-33: all of phase 1
(bug fixes, data model, settings and Setup page, recorded actions, implicit
runs, auto-close, timeline, permission sets, record access and field-level
security); from phase 2, the change detector, the privacy settings and the
Agent Activity page; from phase 3, hash v2, Export, Check history and the
Health section. Everything else from the plan is in section 15. Version by
version changes are in [CHANGELOG.md](CHANGELOG.md).

## 14. Decisions taken

1. Settings in custom metadata, edited through the Setup page.
2. Implicit runs: any AgentLedger action opens a run.
3. If logging fails inside a recorded action: by default **roll back the
   change** in Tamper-Evident mode and **continue** in Activity Log mode;
   configurable.
4. The permission sets in section 10.

## 15. Planned (not built)

None of these is in the package. They are listed so the design is complete,
not as features.

| Item | What it would do | Notes |
| --- | --- | --- |
| **External anchoring** (Tamper-Evident + Anchored mode) | After a run closes, timestamp its root with an RFC 3161 authority (or a customer's own endpoint through a Named Credential) and store the token, so a rewrite inside the org is detectable without a saved export | Spike S5 worked from Apex with DigiCert and Sectigo; presets, Named Credential setup and a "Send test timestamp" button were designed |
| **Verification log** (`Agent_Run_Verification__c`) | Keep every check of a run (who, when, result, failing checks), so "was it ever found tampered" can be answered | Today only the latest result and its time are kept |
| **Agent Script template** (capture layer 2) | A ready-to-copy `.agent` snippet: `before_reasoning` opens a run, each business action logs through `run`, `after_reasoning` closes the turn | Spike S3 confirmed the hooks run once per turn |
| **Single-entry proofs** | Export one entry with its Merkle proof (and the anchor token), so an auditor can verify one decision without seeing the rest of the run | |
| **Salted commitments** | For fields whose values must not be stored, store a salted hash instead of "(not stored)", so the value can be proven later if disclosed | Today such values are simply not stored |
| **Retention and erasure** | A job that deletes runs older than a retention period, optionally after an export, and a way to handle erasure requests | Today nothing can be deleted; the README says not to log values that may have to be erased |
| **Snapshot of the policy text** | Keep the policy text once per distinct hash, as instructions are kept | Today only the policy's fingerprint is stored |
| **Tamper Testing banner** | A warning across the top of the Setup page while anyone holds the AgentLedger Tamper Testing permission set | Today the Health section shows the count with a warning icon |
| **Later ideas** | Server-side agent identity, conversation-keyed runs for service agents, a per-agent object and field allowlist, human override module, reconciliation with Agentforce session tracing, multi-agent run linking | |
