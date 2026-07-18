# Task 4.1 integration review fixes — evidence report

## Status

Completed. Commit message: `fix: close lifecycle integration races`.

## RED evidence

All production changes followed observable focused RED tests.

- Coordinator RED: `bash scripts/test.sh --filter MonitorCoordinatorTests`
  exited 1 before the production boundary existed. Swift reported
  `cannot find type 'MonitorWorking' in scope`,
  `cannot find type 'PresentationYielding' in scope`, and
  `argument passed to call that takes no arguments` for the injected
  `MonitorCoordinator` initializer. The four tests already exercised the
  required paused system sample/cadence switch, stopped pending delivery,
  old-versus-new delivery interleave, and visibility-after-stop behavior.
- Notification/Popover RED:
  `bash scripts/test.sh --filter NotificationControllerTests` exited 1 before
  desired state existed. Swift reported five instances of
  `NotificationStatus has no member 'isDesiredEnabled'`. Both new tests already
  loaded the real `PopoverViewController`, found the actual checkbox by its
  production identifier, clicked it through `NSButton.performClick`, and wired
  the production target/action callback to a suspended notification adapter.

## Changed production interfaces and behavior

- Added the production-shaped `MonitorWorking` protocol. `MonitorWorker`
  remains the production actor and now conforms to it; the coordinator accepts
  any conforming worker through its internal initializer.
- Added `PresentationYielding` and production `TaskPresentationYielder` so
  presentation delivery can be paused without adding test-only coordinator
  methods.
- `MonitorCoordinator` now tracks lifecycle, cadence, and presentation-delivery
  generations independently. Cadence restarts cancel only loop cadence and
  stale queued presentation delivery; a system request already in flight is
  still accepted for the active lifecycle and delivers its event once.
- `stop()` invalidates bootstrap, sample, and delivery callbacks, clears loops,
  and prevents later dashboard visibility changes from restarting sampling.
- Pending presentations carry a delivery token. A cancelled old delivery task
  cannot publish, clear, or overwrite a newer pending delivery. Existing
  request-in-flight guards and latest-presentation coalescing remain intact.
- `NotificationStatus.isEnabled` remains effective notification delivery state;
  new `isDesiredEnabled` is the checkbox intent. Pending authorization is
  effective off and desired on. Grant is on/on; denial, authorization error,
  explicit off, and delivery failure are off/off. Existing operation-generation
  checks remain authoritative for late authorization and delivery results.
- The real notification checkbox now has stable identifier
  `popover.toggle.notifications` and renders its state from desired state, so a
  second click while permission is pending sends `false` immediately.

## Verification

- Coordinator focused: `bash scripts/test.sh --filter MonitorCoordinatorTests`
  — 4 tests in 1 suite passed.
- Notification and real Popover binding focused:
  `bash scripts/test.sh --filter NotificationControllerTests` — 8 tests in
  1 suite passed.
- Combined integration focus:
  `bash scripts/test.sh --filter 'MonitorCoordinatorTests|NotificationControllerTests|MonitorWorkerTests'`
  — 23 tests in 3 suites passed.
- Full: `bash scripts/test.sh` — 112 tests in 17 suites passed.
- Release: `swift build -c release` — passed.
- Forbidden-operation scan:
  `rg -n 'forceTerminate|SIGKILL|SMLoginItemSetEnabled|LaunchAgent|NSTask|Process\(' Sources`
  — zero hits (the expected `rg` exit status was 1).
- `git diff --check` — passed.

## Safety confirmation

The Memory Guard application was not launched. Notification tests used the
fake scheduling adapter and did not request real authorization or deliver a
real notification. No login item registration or unregistration ran. No
process signal or termination request was sent.

## Concerns

No functional concerns. Test linking still prints the existing environment
warning that `Testing.framework` was built for macOS 14 while the package
targets macOS 13; it does not fail tests or the release build.

## Re-review follow-up: deterministic coordinator harness

### Flaky RED evidence

The integration re-review found that the original fake worker did not model
the production `MonitorWorker` actor's non-reentrant synchronous state commit.
While its fake system request was suspended, a reentrant process request could
return the old bootstrap presentation. The test also assumed the critical
delivery was always yield number 2.

Before the harness change, a repeated whole-suite command failed on iteration
2:

`for i in $(seq 1 50); do bash scripts/test.sh --filter MonitorCoordinatorTests; done`

The pressure event callback had fired, but
`cadenceSwitchKeepsInFlightSystemEventAndPresentation` reported
`critical presentation count 0`, failing at
`MonitorCoordinatorTests.swift:43`.

### Harness correction

- A process request now waits behind a suspended fake system commit. Releasing
  the system request first updates `latestResult`, then releases every blocked
  process request with that committed result. The fake can no longer expose an
  impossible old bootstrap value during the commit.
- A main-actor barrier records the critical event callback. Because production
  enqueues the presentation immediately before invoking that callback, the
  barrier proves the critical enqueue has happened.
- The controlled yielder now waits for any pending delivery and releases all
  currently pending deliveries. The test no longer hard-codes yield number 2.
- No production file or interface changed in this follow-up.

### Stability verification

- Repeated whole coordinator suite: 50 consecutive iterations passed,
  4 tests per iteration, for 200 test executions with zero failures.
- The focused combined, full, release, and diff checks below were rerun before
  the follow-up commit.
