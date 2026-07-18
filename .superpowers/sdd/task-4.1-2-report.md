# Task 4.1-2 evidence report

## Status

Completed. Commit message: `fix: restore monitoring state across launches`.

## RED evidence

All new behavior was specified before its corresponding production change.

- The first Core focused run failed to compile as expected. Swift reported
  `extra arguments at positions #1, #2 in call` for the seeded
  `WallClockMinuteDeduplicator`, `cannot find 'WallClockDailyGate' in scope`,
  and `PressureAnalyzer has no member 'restoreCooldown'`.
- The first `MonitorWorkerTests` run failed to compile as expected. Swift
  reported `cannot find type 'MonitorWorker' in scope` and
  `cannot find type 'HistoryStoring' in scope`, proving the worker and history
  dependencies did not yet expose the required production-shaped injection
  boundary.
- The transient-state restoration regression ran one test and failed with two
  issues. A pre-restoration warning baseline emitted immediately after
  restoration, with `footprintGrowthBytes: Optional(100)`, and the following
  critical event reported growth `200` instead of `nil`. This proved warning
  duration and footprint baseline state were not being reset.
- The prune-error persistence regression ran one test and failed with one
  issue. After a prune failure, the next same-day successful append produced
  freshness text exactly `資料為最新`, hiding
  `無法清理歷史資料：測試清理失敗` even though pruning was not retried.

## GREEN and verification

- `bash scripts/test.sh --filter 'MonitoringPolicyTests|PressureAnalyzerTests|MonitorWorkerTests'`:
  passed, 28 tests in 3 suites.
- `bash scripts/test.sh`: passed, 91 tests in 15 suites.
- `swift build -c release`: passed.
- `git diff --check`: passed.

One focused link step printed the existing environment warning that
`Testing.framework` was built for macOS 14 while the package targets macOS 13.
It did not fail the test or release build.

## Changed interfaces and behavior

- Added public `HistoryStoring: Sendable` with `append`, `load`, and `prune`;
  `JSONLHistoryStore` remains the production implementation.
- Added a seeded `WallClockMinuteDeduplicator` initializer that rejects a
  future seed, plus `WallClockDailyGate` for monotonic at-most-once-per-day
  attempts.
- Added `PressureAnalyzer.restoreCooldown(from:at:)`. It ignores future events,
  retains the latest timestamp per level, restores the level of the most
  recent accepted event, and resets warning duration, accepted-sample ordering,
  and footprint baseline state.
- Made `MonitorWorker` and `WorkerResult` internal for
  `MemoryGuardAppTests`. The worker now consumes `SystemMemorySampling`,
  `ProcessSampling`, and `HistoryStoring` existentials; production defaults
  remain the live samplers and `JSONLHistoryStore`.
- Bootstrap loads the 24-hour window, discards future records, seeds the minute
  gate, restores analyzer cooldown, and independently attempts
  `prune(before: now - 48h)`. A prune failure cannot discard loaded history.
- Coherent successful system sampling attempts one additional 48-hour prune
  on each later wall-clock day. The gate records attempts before I/O, so
  failures are not retried repeatedly on the same day.
- History errors are scoped to load, append, or prune operations. A successful
  append no longer hides an unresolved prune failure; monitoring snapshots and
  process groups remain valid and fresh.

## Test coverage

- Same-minute suppression and next-minute acceptance from the latest loaded
  point.
- Future history points do not poison minute deduplication.
- Restored critical cooldown suppresses `T+1s` and permits `T+15m`.
- Restoration selects the latest event per level and the most-recent emitted
  level, ignores future events, and does not retain warning or footprint
  transient state.
- Bootstrap load state and initial 48-hour prune cutoff.
- Same-day prune deduplication, one additional later-day cutoff, and appended
  record timestamps.
- Bootstrap and long-running prune failures preserve loaded/current state,
  expose the prune error, and remain at-most-once for that day.

## Safety confirmation

The Memory Guard executable was not launched. Tests used fake system,
process, and history adapters for the new worker behavior. No notification
permission or delivery was requested, no login item registration or
unregistration ran, and no process signal was sent.

## Concerns

No functional concerns. The macOS 13/Testing.framework warning above remains
an environment warning.

## Review follow-up: independent history errors

### RED evidence

The review identified that the original operation-tagged tuple could retain
only one history error. The expanded `MonitorWorkerTests` suite ran 11 tests
and failed 4 new tests with one issue each:

- prune failure followed by append failure and append recovery ended with
  freshness text exactly `資料為最新`, so the unresolved prune failure vanished;
- simultaneous load and prune failures displayed only the prune failure;
- simultaneous append and prune failures displayed only the prune failure;
- after a later successful prune, the unresolved load and append scenario
  displayed only the append failure.

These assertions use only worker presentations, successful appended records,
and load/prune cutoffs. The fake implements the production `HistoryStoring`
surface and injects numbered load, append, and prune failures.

### GREEN and verification

- `bash scripts/test.sh --filter 'MonitoringPolicyTests|PressureAnalyzerTests|MonitorWorkerTests'`:
  passed, 32 tests in 3 suites.
- `bash scripts/test.sh`: passed, 95 tests in 15 suites.
- `swift build -c release`: passed.
- `git diff --check`: passed.

### Follow-up behavior

- Unresolved history errors are stored independently by operation.
- A success removes only the matching load, append, or prune error.
- Presentation text renders all unresolved messages in the fixed order
  load, append, then prune; dictionary iteration order cannot affect UI text.
- Tests cover all three failures being visible together and a next-day prune
  success clearing only prune while load and append remain visible.
- The safety confirmation above remains unchanged.
