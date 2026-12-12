# Security policy

AgentLedger is a security tool, so reports of weaknesses in it are very
welcome.

## Reporting a vulnerability

Please report it privately, not in a public issue: on this repository's
**Security** tab, click **Report a vulnerability** (GitHub private
vulnerability reporting). Include the package version (Setup → Installed
Packages), what you did, what you expected, and what happened.

You will get a reply within a few days. Once a fix is released, the report can
be credited in the [changelog](CHANGELOG.md) if you wish.

## What counts

Anything that lets someone, without it being detected:

- change, delete or add a log entry or run, or hide one from verification;
- make a tampered run verify, in Salesforce or with the open-source verifiers;
- see run content, field values or instructions they should not have access
  to;
- get an agent's change made without it being logged, through the AgentLedger
  actions;
- get around the settings that keep field values out of the log.

Known limits are listed in the README under "What it does and does not
prove" (for example, someone who can deploy code or deactivate triggers can
change the ledger; export and anchoring address that). Reports that go
beyond those limits are still welcome.

## Supported versions

The latest version linked in the README.
