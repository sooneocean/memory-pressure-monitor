# Contributing to Memory Guard

Thanks for improving Memory Guard. Keep changes small, testable, and explicit
about macOS behaviour.

## Before opening a pull request

```bash
bash scripts/test.sh
swift build -c release
git diff --check
```

Include the macOS version, Swift/Xcode version, reproduction steps, and the
exact test command when reporting a failure. Do not attach private history
files, process dumps, credentials, or screenshots containing sensitive data.

## Safety rules

- Never add `SIGKILL`, `SIGSTOP`, force-quit escalation, root helpers, or
  privileged installation without a separate security review.
- Keep process actions behind explicit user confirmation and fresh PID/UID/
  start-time validation.
- Do not add telemetry, network upload, command capture, environment capture,
  or document-content capture without a documented consent and privacy design.
- Native AppKit and process APIs must be wrapped behind injectable seams so
  tests do not require a user's real applications or processes.

## Pull requests

Describe the user-visible effect, safety impact, persistence changes, and test
coverage. If a change is macOS-version-specific, state the minimum version and
the API availability behaviour. Keep generated build output out of commits.
