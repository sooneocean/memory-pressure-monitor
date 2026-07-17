# Memory Guard Design

## Summary

Memory Guard is a personal, local-only macOS menu bar utility for a 16 GiB
Apple Silicon Mac. It explains memory pressure by grouping every user process
under its owning GUI application or development-process tree, keeps a rolling
24-hour history, alerts on sustained pressure, and offers user-confirmed safe
termination. It never claims that unused RAM is inherently good and never
implements fake “RAM cleaning”.

The product name is **Memory Guard**, the bundle identifier is
`local.asd.memoryguard`, and the repository is
`/Users/asd/YOLO/memory-pressure-monitor`.

## User Experience

### Menu bar

- A native `NSStatusItem` shows a memory-chip symbol plus a green, amber, or red
  pressure indicator.
- Clicking it opens a compact `NSPopover` with the current kernel pressure
  state, active/wired/compressed/swap values, the five largest process groups,
  and their recent growth.
- Buttons open the detailed analysis window, refresh immediately, toggle
  notifications, toggle launch at login, or quit Memory Guard.
- Memory is shown as byte values and pressure states. The app does not invent a
  percentage that pretends to equal Activity Monitor’s proprietary pressure
  graph.

### Analysis window

- A native AppKit window shows summary cards, a 24-hour line chart, pressure
  events, and a process-group outline.
- GUI application rows aggregate every descendant process. This makes Chrome,
  ChatGPT/Codex, Hermes, and their renderer/tool processes understandable as a
  single group.
- Non-GUI development processes are grouped by their top user-owned process
  tree. Expanding a group shows individual subtrees and PIDs.
- A pressure event records the pressure state, system memory categories, the
  five largest groups, and five-minute growth where available.

### Safe actions

- No process is ever terminated automatically.
- A GUI application uses `NSRunningApplication.terminate()`.
- A selected user-owned development subtree receives `SIGTERM`, leaf-first.
- Every action first displays the target, current footprint, process count, and
  affected process names in an `NSAlert`.
- The process list is sampled again immediately before execution. PID, user ID,
  and start time must still match, preventing PID-reuse mistakes.
- Memory Guard refuses to target itself, PID 0/1, another user’s process, or an
  Apple system process. It never escalates to `SIGKILL`.

## Architecture

Memory Guard is one arm64 macOS process built with Swift 5.10 language mode,
AppKit, Foundation, Mach, libproc, ServiceManagement, and UserNotifications.
There are no third-party packages, WebViews, helper daemons, shell-based
sampling, root privileges, Accessibility permission, Automation permission, or
network calls.

The Swift package has two targets:

- `MemoryGuardCore`: platform adapters, value types, process grouping, pressure
  analysis, safe-action planning, and JSONL history.
- `MemoryGuard`: AppKit lifecycle, menu bar/popover/window views, notifications,
  launch-at-login, and confirmed action execution.

System sampling uses `host_statistics64(HOST_VM_INFO64)`, `host_page_size`,
`sysctlbyname("vm.swapusage")`, and
`sysctlbyname("kern.memorystatus_vm_pressure_level")`. Per-process sampling uses
`proc_listallpids`, `proc_pidinfo`, `proc_pidpath`, and
`proc_pid_rusage(RUSAGE_INFO_V4)` with `ri_phys_footprint`.

The coordinator samples system memory every 5 seconds when only the menu item is
active and every 1 second while the analysis window is visible. Process trees
are scanned every 15 seconds in the background and every 3 seconds while the
analysis window is visible. One aggregate history point is persisted each
minute.

## Analysis and Notifications

- Kernel values map as `1 = normal`, `2 = warning`, `4 = critical`; any other or
  unreadable value is `unknown`.
- Warning must remain present for 60 seconds before generating an event or
  notification.
- Critical pressure generates an event on the first observed critical sample.
- Equal-level notifications have a 15-minute cooldown; escalation bypasses the
  cooldown.
- Notifications are opt-in. The app requests notification permission only when
  the user enables the setting.
- No suggested action executes from a notification.

## Local Data and Failure Handling

- History is newline-delimited JSON under
  `~/Library/Application Support/MemoryGuard/History/`.
- Loading keeps only records newer than 24 hours. Files older than 48 hours are
  deleted.
- A corrupt/truncated JSON line is skipped without discarding the rest of the
  history.
- An unreadable process is labelled unavailable and is not counted as zero.
- A failed sampler preserves the last valid UI snapshot, marks it stale, and
  retries at the next interval.
- Failed termination reports the surviving PIDs; no force-quit fallback is
  offered.
- Launch at login is opt-in through `SMAppService.mainApp`. Registration errors
  are shown and never replaced with a hidden LaunchAgent.

## Packaging and Performance

- Minimum deployment target: macOS 13.
- Build environment: the installed Apple Swift 6.2.3 compiler and macOS 26.2
  SDK, using Swift tools/language compatibility 5.10.
- Tests use the Command Line Tools `Testing.framework` through
  `scripts/test.sh`; the wrapper derives the framework path from
  `xcode-select -p` and does not link Testing into production targets.
- A build script creates `dist/MemoryGuard.app`, writes the required
  `Info.plist`, and applies an ad-hoc signature.
- Installation copies the app to `~/Applications/MemoryGuard.app`; it does not
  require administrator privileges.
- Idle physical footprint target: below 80 MiB after 15 minutes.
- Popover-closed CPU target: below 1% average over five minutes.
- The package must build without downloading dependencies.

## Test and Acceptance Criteria

- Unit tests cover VM-page conversion, pressure mapping, process ancestry and
  cycles, application aggregation, growth calculation, notification
  debouncing, history recovery/pruning, and safe termination planning.
- Live adapter tests verify total RAM, page size, current-process discovery, and
  nonzero physical footprint on this Mac.
- Packaging checks verify the executable, plist, bundle identifier, minimum OS,
  and code signature.
- Runtime smoke verifies that the installed app launches as an accessory app,
  stays running with no Dock icon, produces current metrics, and exits cleanly.
- Final verification includes `bash scripts/test.sh`, release build, bundle
  verification, runtime smoke, and an independent code review.
