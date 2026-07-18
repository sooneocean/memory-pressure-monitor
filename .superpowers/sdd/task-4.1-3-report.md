# Task 4.1-3 — Exact subtree selection and complete termination reporting

## Status

Complete. Commit: `fix: harden confirmed process termination` (this commit).

## RED evidence

1. `TerminationSafetyTests/selectingDevelopmentChildTargetsThatExactSubtree`
   failed before the builder change: selecting PID 11 returned
   `.subtree(expectedRoot: PID 10)`.
2. The complete-identity test failed to compile before the validation change:
   `TerminationValidation` had neither `affectedIdentities` nor
   `hasSameConfirmedIdentities(as:)`.
3. Dispatcher tests failed to compile before the adapter extraction because
   `SignalSending`, `ApplicationTerminating`, `TerminationDispatcher`, and
   `TerminationResultFormatter` did not exist.
4. Survivor-tracking selection failed to compile before
   `identitiesToVerifyAfterDispatch()` was added.

## Safety behavior

- `ProcessOutlineBuilder` assigns each development row a subtree rooted at its
  exact `ProcessSample`; application rows retain the validated application
  target. Its cycle guard emits each PID at most once.
- `TerminationValidation` stores every confirmed affected execution identity
  (PID, UID, start time). Confirmation compares the complete, duplicate-free
  eligible and affected identity sets; changed, missing, or added identities
  abort before dispatch.
- Application termination verifies all confirmed group members after normal
  application termination. Development termination verifies every intended
  SIGTERM target, including request failures.
- `SignalSending` exposes only `sendSIGTERM(to:)`; `ApplicationTerminating`
  wraps `NSRunningApplication.terminate()`. Production has no force or SIGKILL
  path.
- Dispatch always proceeds to survivor verification. The formatter separately
  reports failed normal requests and still-live PIDs, and never returns the
  success presentation when either section remains.

## Changed interfaces

- Added `ProcessOutlineBuilder` and `ProcessOutlineNode`.
- Added `ProcessExecutionIdentity: Hashable`,
  `TerminationValidation.affectedIdentities`,
  `hasSameConfirmedIdentities(as:)`, and
  `identitiesToVerifyAfterDispatch()`.
- Added `SignalSending`, `ApplicationTerminating`, `DarwinSignalSender`,
  `RunningApplicationTerminator`, `TerminationDispatcher`, and
  `TerminationResultFormatter`.
- `ProcessActionController` accepts an injected dispatcher and uses the
  validation/formatter contracts for its second sample and final report.

## Verification

- Focused: `bash scripts/test.sh --filter 'TerminationSafetyTests'` — 11/11
  passed.
- Full: `bash scripts/test.sh` — 106 tests in 16 suites passed.
- Release: `swift build -c release` — passed.
- Safety scan:
  `rg -n 'forceTerminate|SIGKILL|SMLoginItemSetEnabled|LaunchAgent|NSTask|Process\(' Sources`
  — 0 hits.
- `git diff --check` — passed.

## Concerns

No real application was launched and no real process was signalled. All
dispatcher and terminator tests use fakes; process validation uses a fake
sampler. The existing test-link warning remains: Testing.framework was built
for macOS 14 while the package deployment target is macOS 13.
