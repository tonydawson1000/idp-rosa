# 0013 Support macOS, Linux and Windows via WSL2

- **Status:** Accepted
- **Date:** 2026-11-30
- **Deciders:** platform engineering

## Context and problem statement

Engineers will run this repo from macOS, Linux and Windows machines. All automation (`Makefile`, `scripts/*.sh`,
runbook snippets) is bash. How do we support all three without maintaining parallel tooling?

## Considered options

1. **bash everywhere: native on macOS/Linux, WSL2 (Ubuntu) on Windows**
2. Also maintain PowerShell equivalents of every script and runbook command
3. A dev container image for everyone

## Decision outcome

Chosen option: **1**. One set of scripts and docs. Windows users work in WSL2 and follow the Linux instructions
([Workstation setup](../getting-started/workstation-setup.md)).

- Scripts stay compatible with bash 3.2 (macOS default) and with both BSD and GNU userland.
- `.gitattributes` forces LF line endings so scripts work when a Windows checkout is used.
- Provider lock files include `darwin_arm64`, `darwin_amd64`, `linux_amd64` and `linux_arm64`.
- Browser-based logins use device-code flows in WSL (`rosa login --use-device-code`, `aws sso login --use-device-code`).

### Consequences

- Good: a single code path to test; CI runners (Linux) behave like workstations.
- Bad: Windows users need WSL2 installed, and must clone inside the Linux filesystem.
- Revisit: option 3 (dev container) if tool-version drift between workstations becomes a problem.
