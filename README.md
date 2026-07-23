# Memory Guard

Memory Guard is a local macOS menu-bar utility for observing memory pressure,
tracking bounded history, and reviewing process groups before sending a normal
termination request.

> Experimental software. It can end processes and unsaved application state
> may be lost. It never escalates to force-quit or sends `SIGKILL`.

## Current scope

- macOS 13 or later
- system memory and memory-pressure sampling
- bounded JSONL history under the user's Application Support directory
- adaptive sampling when the dashboard is visible or hidden
- process-tree grouping and identity checks using PID, UID, and start time
- explicit confirmation before a normal process termination request
- optional notifications and login-item registration

Smart Capsules is currently a design and implementation plan under
`docs/superpowers/`; it is not part of the shipped product yet.

The project is local-only: it has no analytics, network service, root helper,
or remote data upload. It is not a replacement for Activity Monitor and does
not promise that every application can restore unsaved state.

## Requirements

- macOS 13+
- Xcode Command Line Tools with `Testing.framework`
- Swift toolchain compatible with `Package.swift`

## Build and test

```bash
swift build -c release
bash scripts/test.sh
```

### Personal-test installation

For your own Mac, install the current personal-test release from Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/sooneocean/memory-pressure-monitor/v0.1.2/scripts/install-local.sh | bash
```

The installer downloads only from this repository's `v0.1.2` release, verifies
the package SHA-256 checksum, and asks macOS for an administrator password to
install the app into `/Applications`. It removes quarantine metadata only from
the temporary package it downloaded; it does not disable Gatekeeper, SIP, or
other system-wide security controls. Use `--dry-run` to verify the release
without installing.

This is for personal testing only. It is not Apple-notarized and must not be
treated as a trusted public distribution method.

### Build local artifacts

To create a local macOS application bundle and installer image:

```bash
bash scripts/package-macos.sh 0.1.2
```

This writes a `.app`, `.pkg` installer, `.zip`, installer `.dmg`, and
`SHA256SUMS.txt` manifest under `dist/`. The artifacts are ad-hoc signed for
local testing; Apple Developer signing and notarization are required before
distributing them as a trusted public macOS release.

The test wrapper adds the macOS `Testing.framework` search path required by
the current SwiftPM test targets. The AppKit executable is developed as a
SwiftPM executable; personal-test packaging is automated, but Developer ID
signing, notarization, and public distribution are not.

## Development launch

```bash
swift run MemoryGuard
```

Run it only on a development machine. The application can inspect local
processes, request notification permission, register a login item, and send a
user-confirmed normal termination request.

## Data and privacy

History is stored locally at:

`~/Library/Application Support/MemoryGuard/History`

The application does not intentionally collect document contents, command
arguments, environment variables, credentials, or telemetry. Process names,
paths, identities, and memory measurements can still be sensitive on a shared
machine; treat local history files accordingly.

## Repository layout

- `Sources/MemoryGuardCore/` — platform-facing models, samplers, policies, and
  pure logic
- `Sources/MemoryGuard/` — AppKit menu-bar application and native adapters
- `Tests/MemoryGuardCoreTests/` — core tests
- `Tests/MemoryGuardAppTests/` — AppKit and process-safety tests
- `docs/superpowers/` — design history and future implementation plans

## Roadmap

1. Make native AppKit/workspace boundaries fully injectable for deterministic
   community tests.
2. Add signed app packaging, installation, update, and notarization guidance.
3. Add the Smart Capsules feature only after its specification and security
   review are complete.

## License

MIT. See [LICENSE](LICENSE).
