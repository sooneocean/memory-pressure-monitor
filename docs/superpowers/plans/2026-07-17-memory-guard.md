# Memory Guard Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build and install a low-overhead native macOS menu bar utility that diagnoses memory pressure and performs only user-confirmed safe termination.

**Architecture:** A dependency-free Swift package separates `MemoryGuardCore`
from the AppKit executable. Core adapters read Mach/libproc/sysctl directly,
pure services group process trees and analyse pressure, and AppKit presents a
popover plus 24-hour dashboard. The executable is packaged as an ad-hoc-signed
accessory app in `~/Applications`.

**Tech Stack:** Swift tools 5.10, AppKit, Foundation, Mach, libproc,
ServiceManagement, UserNotifications, Swift Testing, shell packaging scripts.

## Global Constraints

- Product name `Memory Guard`; bundle identifier `local.asd.memoryguard`.
- Minimum deployment target macOS 13; build arm64 on the installed SDK.
- No third-party dependencies, WebView/Electron, network calls, root helper,
  Accessibility, Automation, shell-based metric parsing, `purge`, or `SIGKILL`.
- System sampling intervals are 5 seconds background / 1 second detailed;
  process sampling intervals are 15 seconds background / 3 seconds detailed.
- Warning persists 60 seconds before alert; critical alerts immediately;
  equal-level notification cooldown is 15 minutes.
- History retention is 24 hours, with files older than 48 hours removed.
- Every termination is previewed and confirmed; PID, UID, and start time are
  revalidated immediately before normal termination or `SIGTERM`.
- Idle physical footprint target is below 80 MiB; closed-popover CPU average is
  below 1% over five minutes.
- Automated tests run through `bash scripts/test.sh`, which finds the active
  developer directory and exposes its test-only `Testing.framework` to SwiftPM.

---

### Task 1: Core models and native system sampling

**Files:**
- Create: `Package.swift`
- Create: `Sources/MemoryGuardCore/MemoryModels.swift`
- Create: `Sources/MemoryGuardCore/SystemMemorySampler.swift`
- Create: `Sources/MemoryGuardCore/ByteFormatting.swift`
- Create: `scripts/test.sh`
- Test: `Tests/MemoryGuardCoreTests/SystemMemorySamplerTests.swift`
- Test: `Tests/MemoryGuardCoreTests/ByteFormattingTests.swift`
- Test: `Tests/MemoryGuardCoreTests/LiveSystemSamplerTests.swift`

**Interfaces:**
- Produces:
  - `MemoryPressureLevel(rawKernelValue: Int32)`
  - `RawVMStatistics`
  - `SystemMemorySnapshot`
  - `SnapshotMath.make(raw:pageSize:totalBytes:swap:pressure:timestamp:)`
  - `SystemMemorySampling.sample(at:)`
  - `LiveSystemMemorySampler`
  - `ByteFormatting.memory(_:)`

- [ ] **Step 1: Add package and failing model/math tests**

Create a Swift package with library target `MemoryGuardCore`, executable target
`MemoryGuard`, and test target `MemoryGuardCoreTests`. Tests must assert:

Tests use `import Testing`, `@Test`, and `#expect`; they do not import XCTest:

```swift
#expect(MemoryPressureLevel(rawKernelValue: 1) == .normal)
#expect(MemoryPressureLevel(rawKernelValue: 2) == .warning)
#expect(MemoryPressureLevel(rawKernelValue: 4) == .critical)
#expect(MemoryPressureLevel(rawKernelValue: 99) == .unknown)

let snapshot = SnapshotMath.make(
    raw: .init(freePages: 2, activePages: 3, inactivePages: 4,
               wiredPages: 5, compressedPages: 6, purgeablePages: 1,
               fileBackedPages: 2),
    pageSize: 16_384, totalBytes: 16 * 1_024 * 1_024 * 1_024,
    swap: .init(totalBytes: 0, usedBytes: 0),
    pressure: .warning, timestamp: Date(timeIntervalSince1970: 100)
)
#expect(snapshot.compressedBytes == 98_304)
#expect(snapshot.pressure == .warning)
```

- [ ] **Step 2: Run the tests and verify RED**

Run `bash scripts/test.sh --filter SystemMemorySamplerTests`.
Expected: compile failure because the model and `SnapshotMath` types do not
exist.

- [ ] **Step 3: Implement models and saturating page conversion**

Define all snapshot values as `UInt64`, make value types
`Codable, Equatable, Sendable`, and use `multipliedReportingOverflow` so invalid
kernel counters saturate at `UInt64.max` rather than wrapping.

- [ ] **Step 4: Verify GREEN and add formatting RED/GREEN**

Run `bash scripts/test.sh --filter SystemMemorySamplerTests`, then add formatting cases
for bytes, MiB, and GiB using binary units and one decimal place. Run
`bash scripts/test.sh --filter ByteFormattingTests` before and after implementation.

- [ ] **Step 5: Add live sampler test first, then native adapter**

The test must assert that a live sample has total memory equal to
`ProcessInfo.processInfo.physicalMemory`, a nonzero page size, values not
exceeding a sane multiple of total memory, and a pressure enum value.
Implement with `host_statistics64`, `host_page_size`, and `sysctlbyname`; never
spawn or parse CLI tools.

- [ ] **Step 6: Run full tests and commit**

Run `bash scripts/test.sh`. Expected: all Task 1 tests pass.
Commit message: `feat: add native system memory sampling`.

---

### Task 2: Process sampling, application grouping, and safe plans

**Files:**
- Create: `Sources/MemoryGuardCore/ProcessModels.swift`
- Create: `Sources/MemoryGuardCore/ProcessSampler.swift`
- Create: `Sources/MemoryGuardCore/ProcessTreeGrouper.swift`
- Create: `Sources/MemoryGuardCore/SafeTerminationPlanner.swift`
- Test: `Tests/MemoryGuardCoreTests/ProcessTreeGrouperTests.swift`
- Test: `Tests/MemoryGuardCoreTests/SafeTerminationPlannerTests.swift`
- Test: `Tests/MemoryGuardCoreTests/LiveProcessSamplerTests.swift`

**Interfaces:**
- Consumes: `ByteFormatting`
- Produces:
  - `ProcessSample(pid:parentPID:userID:name:executablePath:footprintBytes:startTime:)`
  - `ApplicationIdentity(pid:name:bundleIdentifier:)`
  - `ProcessGroup`
  - `ProcessSampling.sampleCurrentUserProcesses()`
  - `ProcessTreeGrouper.group(processes:applications:)`
  - `TerminationTarget.application(ApplicationIdentity)`
  - `TerminationTarget.subtree(expectedRoot: ProcessSample)`
  - `SafeTerminationPlanner.planSubtree(expectedRoot:currentProcesses:currentPID:currentUID:)`
  - `TerminationPlan` with `eligibleLeafFirst` and `rejected`

- [ ] **Step 1: Write grouping tests and verify RED**

Use fixtures where Chrome PID 100 owns renderer PID 101 and helper PID 102,
ChatGPT PID 200 owns Codex PID 201 which owns Node PID 202, and orphan Node PID
300 has parent PID 1. Assert descendants aggregate under the GUI application,
the orphan forms a command group, unreadable footprint remains counted as
unavailable rather than zero, and a parent cycle terminates safely.

Run `bash scripts/test.sh --filter ProcessTreeGrouperTests`.
Expected: compile failure because the process types do not exist.

- [ ] **Step 2: Implement immutable process values and grouping**

Walk at most 64 ancestors with a visited set. Prefer the nearest known
`ApplicationIdentity`; otherwise group by the top user-owned root and normalized
executable name. Sum only known footprints with overflow protection and sort
groups by known footprint descending.

- [ ] **Step 3: Verify grouping GREEN**

Run `bash scripts/test.sh --filter ProcessTreeGrouperTests`.
Expected: all ancestry, orphan, unavailable, and cycle cases pass.

- [ ] **Step 4: Write safe-plan tests and verify RED**

Tests must prove that the planner rejects PID 0/1, the current process,
different UIDs, `/System/` and `/usr/libexec/` executables, and mismatched start
times. Eligible descendants must be ordered deepest-first with the selected root
last.

- [ ] **Step 5: Implement planner and verify GREEN**

The planner returns data only; it must not call `kill`. Run
`bash scripts/test.sh --filter SafeTerminationPlannerTests`.

- [ ] **Step 6: Add live libproc adapter RED/GREEN**

The live test asserts that the current process appears, matches `getuid()`, has
a start time, and has a nonzero `ri_phys_footprint`. Implement with
`proc_listallpids`, `proc_pidinfo`, `proc_pidpath`, and
`proc_pid_rusage(RUSAGE_INFO_V4)`.

- [ ] **Step 7: Run full tests and commit**

Run `bash scripts/test.sh`. Commit message:
`feat: group process trees and plan safe termination`.

---

### Task 3: Pressure events and resilient 24-hour history

**Files:**
- Create: `Sources/MemoryGuardCore/PressureAnalyzer.swift`
- Create: `Sources/MemoryGuardCore/HistoryModels.swift`
- Create: `Sources/MemoryGuardCore/JSONLHistoryStore.swift`
- Test: `Tests/MemoryGuardCoreTests/PressureAnalyzerTests.swift`
- Test: `Tests/MemoryGuardCoreTests/JSONLHistoryStoreTests.swift`

**Interfaces:**
- Consumes: `SystemMemorySnapshot`, `ProcessGroup`
- Produces:
  - `PressureAnalyzer.ingest(snapshot:groups:) -> PressureDecision`
  - `PressureEvent`
  - `HistoryPoint`
  - `HistoryRecord.point(HistoryPoint)` and
    `HistoryRecord.event(PressureEvent)`
  - `JSONLHistoryStore.append(_:)`
  - `JSONLHistoryStore.load(since:)`
  - `JSONLHistoryStore.prune(before:)`

- [ ] **Step 1: Add analyzer state-machine tests and verify RED**

Use injected timestamps. Assert warning at 0 and 59 seconds emits nothing,
warning at 60 seconds emits once, another warning inside 15 minutes is
suppressed, critical emits immediately, and escalation warning→critical bypasses
cooldown. Assert top-five groups and five-minute growth are captured.

- [ ] **Step 2: Implement minimal analyzer and verify GREEN**

Use elapsed `Date` durations rather than sample counts so foreground/background
interval changes do not alter semantics. Run
`bash scripts/test.sh --filter PressureAnalyzerTests`.

- [ ] **Step 3: Add history corruption/retention tests and verify RED**

Write valid JSONL, an invalid middle line, and another valid line in a temporary
directory. Loading must return both valid records. Records older than 24 hours
must be filtered; files older than 48 hours must be removed by prune.

- [ ] **Step 4: Implement append/load/prune and verify GREEN**

Use `FileHandle` append, one JSON object per line, ISO-8601-stable `JSONEncoder`
date strategies, and dependency-injected directory/calendar. Never rewrite a
whole day for a one-minute append.

- [ ] **Step 5: Run full tests and commit**

Run `bash scripts/test.sh`. Commit message:
`feat: record pressure events and local history`.

---

### Task 4: Native AppKit menu bar, dashboard, and confirmed actions

**Files:**
- Create: `Sources/MemoryGuard/main.swift`
- Create: `Sources/MemoryGuard/AppDelegate.swift`
- Create: `Sources/MemoryGuard/MonitorCoordinator.swift`
- Create: `Sources/MemoryGuard/MenuBarController.swift`
- Create: `Sources/MemoryGuard/PopoverViewController.swift`
- Create: `Sources/MemoryGuard/DashboardWindowController.swift`
- Create: `Sources/MemoryGuard/TrendChartView.swift`
- Create: `Sources/MemoryGuard/ProcessOutlineViewController.swift`
- Create: `Sources/MemoryGuard/ProcessActionController.swift`
- Create: `Sources/MemoryGuard/NotificationController.swift`
- Create: `Sources/MemoryGuard/LoginItemController.swift`
- Create: `Sources/MemoryGuard/AppViewState.swift`
- Test: `Tests/MemoryGuardCoreTests/AppViewStateTests.swift`

**Interfaces:**
- Consumes: every Task 1–3 interface
- Produces:
  - `AppViewState.make(snapshot:groups:history:events:isStale:)`
  - `MonitorCoordinator` current-state callback on the main queue
  - `ProcessActionController.confirmAndTerminate(target:from:)`
  - accessory application lifecycle with `NSStatusItem`, `NSPopover`, and
    `NSWindow`

- [ ] **Step 1: Add view-state tests and verify RED**

Assert pressure labels/colours, stale-state copy, top-five ordering, unavailable
footprint copy, and empty-state copy. Run
`bash scripts/test.sh --filter AppViewStateTests`.

- [ ] **Step 2: Implement view-state projection and verify GREEN**

Keep all display decisions outside AppKit views so they are deterministic and
unit-tested.

- [ ] **Step 3: Build the AppKit shell**

Create an accessory `NSApplication`; an `NSStatusItem` toggles a 340×480
popover. Programmatic AppKit only: SF Symbols, system colours, Auto Layout, no
storyboards/assets/WebView. The popover shows pressure, active/wired/compressed/
swap, top groups, refresh, dashboard, notification/login toggles, and quit.

- [ ] **Step 4: Add coordinator and dashboard**

Run system/process sampling off the main thread at the exact global intervals.
Coalesce UI delivery on the main queue. The 900×640 detail window contains
summary cards, a Core Graphics 24-hour trend, pressure events, and an outline of
group→subtree→process.

- [ ] **Step 5: Add notification and login services**

Request notification authorization only on the off→on transition. Use
`SMAppService.mainApp`; expose `.enabled`, `.requiresApproval`, and errors in the
popover without installing a LaunchAgent.

- [ ] **Step 6: Add confirmed termination**

Re-sample immediately, rebuild `TerminationPlan`, show a detailed `NSAlert`, and
act only on confirmation. GUI apps use `terminate()`. Development subtrees send
`SIGTERM` leaf-first, wait three seconds, and display survivors. Never call
`forceTerminate()` or `SIGKILL`.

- [ ] **Step 7: Compile, test, and commit**

Run `bash scripts/test.sh` and `swift build -c release`.
Commit message: `feat: add native memory guard interface`.

---

### Task 5: Bundle, install, smoke, and performance verification

**Files:**
- Create: `scripts/build-app.sh`
- Create: `scripts/install-app.sh`
- Create: `scripts/smoke-test.sh`
- Create: `README.md`
- Create: `LICENSE`

**Interfaces:**
- Consumes: release executable `MemoryGuard`
- Produces: `dist/MemoryGuard.app`,
  `~/Applications/MemoryGuard.app`, and repeatable verification commands.

- [ ] **Step 1: Write bundle smoke assertions before the builder**

The smoke script must fail until a bundle exists and must check:

```bash
test -x dist/MemoryGuard.app/Contents/MacOS/MemoryGuard
test \"$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' \
  dist/MemoryGuard.app/Contents/Info.plist)\" = \"local.asd.memoryguard\"
plutil -lint dist/MemoryGuard.app/Contents/Info.plist
codesign --verify --deep --strict dist/MemoryGuard.app
```

- [ ] **Step 2: Run smoke and verify RED**

Run `bash scripts/smoke-test.sh`.
Expected: fail because `dist/MemoryGuard.app` does not exist.

- [ ] **Step 3: Implement dependency-free bundle builder**

Build release arm64, create the bundle/plist with `LSUIElement=true` and
`LSMinimumSystemVersion=13.0`, copy the executable, and ad-hoc sign with
`codesign --force --deep --sign -`.

- [ ] **Step 4: Verify bundle GREEN and add installer**

Run `bash scripts/build-app.sh` then `bash scripts/smoke-test.sh`.
Create an installer that replaces only
`~/Applications/MemoryGuard.app`, preserving history and preferences.

- [ ] **Step 5: Install and runtime-smoke**

Run the installer, launch the app, confirm it remains alive for at least 60
seconds, read its physical footprint/CPU without exposing command-line secrets,
and terminate it normally. Record measured values in README.

- [ ] **Step 6: Final gates and commit**

Run:

```bash
bash scripts/test.sh
swift build -c release
bash scripts/build-app.sh
bash scripts/smoke-test.sh
```

Commit message: `build: package and install memory guard`.
