# Security Policy

Memory Guard interacts with local process metadata and can send normal process
termination requests. Treat security reports seriously.

## Supported versions

Only the latest `main` branch is currently maintained. There are no packaged
release versions yet.

## Reporting a vulnerability

Do not open a public issue for an undisclosed vulnerability. Once this project
is enabled on GitHub, use a private GitHub Security Advisory. Until then,
report only through a private channel agreed with the maintainers; do not post
process histories, crash logs, credentials, or private paths publicly.

Include a minimal reproduction, affected macOS version, commit, impact, and
whether the issue can cause an unintended process action or data disclosure.

## Security boundaries

- The application is intended to run without root privileges.
- It uses normal termination requests only; it must not escalate to force quit.
- Process actions require fresh identity validation and explicit confirmation.
- History and measurements remain local to the user's Application Support
  directory.
- Application-managed restoration is not a guarantee of unsaved-content
  recovery.
