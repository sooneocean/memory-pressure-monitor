# Task 4.1-1 evidence report

## Status

Completed. Commit message: `fix: harden app service and dashboard state`.

## RED evidence

All required behavior was specified in tests before its corresponding production change.

- `NotificationControllerTests` initially ran 2 tests and failed with 4 issues: a granted suspended authorization changed the final state and defaults back to `true`, and a superseded authorization error replaced the newer disabled message with `無法開啟通知：測試授權失敗`.
- `LoginItemControllerTests` initially failed to compile because `LoginItemService` and `LoginItemController(service:)` did not exist. This was the expected missing injectable service boundary; the fake tests exercise controller state after throwing register and unregister calls rather than call counts.
- `DashboardWindowControllerTests` initially ran 3 tests and failed: the visibility sequence was `[true, false]`, not `[true, false, true, false]`; at both 900x640 and 760x540 no process-pane identifier existed. The tests create the actual dashboard view and assert frames, scroll regions, and text. In the headless test host, calling `NSWindow.miniaturize()` does not dispatch its delegate event, so the final test invokes the formal `NSWindowDelegate` lifecycle callbacks directly; no test-only production API was added.

## GREEN and verification

- `bash scripts/test.sh --filter MemoryGuardAppTests`: passed, 7 tests in 3 suites.
- `bash scripts/test.sh`: passed, 71 tests in 14 suites.
- `swift build -c release`: passed.
- `git diff --check`: passed.

The Swift Testing link step reports the existing macOS deployment warning that `Testing.framework` was built for macOS 14 while this package targets macOS 13; it does not fail the build or test run.

## Changed interfaces and behavior

- Added the `MemoryGuardAppTests` SwiftPM target, depending on `MemoryGuard` and `MemoryGuardCore`, using Swift Testing and `@testable import MemoryGuard`.
- `NotificationController` now tracks the desired toggle state and operation generation. Only the current off-to-on request can persist or publish a result.
- Added the injectable `LoginItemService` boundary and the production-only `MainAppLoginItemService`, which wraps `SMAppService.mainApp`. Errors now publish the freshly read service status together with their error message.
- Dashboard visibility is deduplicated across show, miniaturize, deminiaturize, close, visible, and occlusion events. The lower area now uses `NSSplitView`, with stable production identifiers for the process pane, event pane, and wired summary. The dashboard displays the wired-memory card.

## Safety confirmation

No Memory Guard executable was launched. Tests used a controllable notification adapter and fake login service, so no notification permission was requested and no real login registration/unregistration ran. No process signal was sent. Dashboard tests instantiate and lay out the controller's AppKit views only.

## Concerns

No functional concerns. The macOS 13/Testing.framework linker warning above remains an environment warning.

## Review follow-up: app-state gaps

### RED evidence

- Before the follow-up production change, the new notification tests failed with 6 issues: denied authorization, thrown authorization, and delivery failure each left `desiredEnabled` true, so the retry did not make authorization request number 2; a late delivery failure changed a newer enabled state, message, and defaults back to disabled.
- The order-out test calls `window.orderOut(nil)` before the formal `windowDidChangeOcclusionState` callback and verifies `window.isVisible == false`; the existing visible-state behavior passed. The unsupported `windowDidBecomeVisible:` Swift method was not Objective-C exposed, so the runtime selector-surface check also passed before removal. Its removal is API-surface cleanup, while the behavior tests protect the formal occlusion path, explicit show/deminiaturize true events, repeated-event deduplication, and close false.

### GREEN and verification

- Each new notification test was then run individually after replacing the fake's single continuation with numbered authorization and queued schedule continuations; denied retry, thrown retry, delivery retry, and late-delivery generation protection all passed without a pending continuation.
- `bash scripts/test.sh --filter MemoryGuardAppTests`: passed, 13 tests in 3 suites.
- `bash scripts/test.sh`: passed, 77 tests in 14 suites.
- `swift build -c release`: passed.
- `git diff --check`: passed.

### Follow-up behavior

- All current notification failure paths synchronise desired state, persisted defaults, and displayed status to disabled. Delivery captures its generation and ignores a late error after a newer toggle generation.
- The dashboard removes the unsupported method and determines occlusion visibility from both `window.isVisible` and the formal occlusion state. `show()` and deminiaturize still explicitly publish true; close and non-visible occlusion publish false through the deduplicating publisher.
- No product executable, real notification permission, login registration, or process signal was used during this follow-up.
