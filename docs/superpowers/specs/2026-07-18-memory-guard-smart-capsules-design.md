# Memory Guard Smart Protection and Workspace Capsules Design

## Summary

Memory Guard will evolve from a reactive pressure monitor into an explainable,
local-only memory stability tool for a 16 GiB Apple Silicon Mac. It will:

- detect rising memory risk before the kernel reaches critical pressure;
- attribute growth only when current process evidence is complete;
- reduce its own idle sampling and in-memory history cost;
- preserve reconstructable application work as on-disk workspace capsules;
- normally terminate a confirmed application to release its real process
  footprint; and
- restore a capsule on demand, optionally replacing other inactive capsules to
  meet a measured footprint target.

This is not a process-memory snapshot system and does not claim that arbitrary
unsaved application state can be reconstructed. Exact in-memory process images
cannot be safely externalized and restored through public macOS APIs. Memory
Guard therefore stores only explicit, verifiable reconstruction inputs and
relies on an application's own normal save and restoration behavior where
necessary.

## Goals

1. Make memory risk understandable before the machine becomes disruptive.
2. Keep the kernel pressure level authoritative; statistical inference may
   raise an early warning but may never hide kernel warning or critical state.
3. Allow the user to cold-store an eligible GUI application's reconstructable
   workspace, normally quit the application, and recover the measured process
   footprint.
4. Restore cold workspaces from durable local manifests after Memory Guard or
   macOS restarts.
5. When resuming a known workspace, produce an explainable replacement plan
   that uses the fewest reliable inactive candidates needed to offset the
   incoming workspace's learned footprint.
6. Keep every termination user-confirmed. A pressure event may propose a plan
   but may never execute one.
7. Keep Memory Guard itself bounded below the existing 80 MiB idle footprint
   and 1% closed-popover CPU gates.

## Non-Goals and Truthful Limits

- No fake RAM cleaning, `purge`, force quit, `SIGKILL`, or fabricated
  "available RAM" percentage.
- No `SIGSTOP`/`SIGCONT` hibernation. Stopping execution does not guarantee that
  resident memory is reclaimed and can freeze I/O or save workflows.
- No Mach task-port process snapshots, injection, privileged helper, root
  access, Accessibility permission, Automation permission, or private API.
- No automatic termination, including allowlists. Every cold-store or
  replacement transaction requires an explicit confirmation sheet.
- No capture or replay of arbitrary command lines, environment variables,
  terminal sessions, credentials, or secrets.
- No guarantee that an arbitrary application's unsaved buffers will survive.
  Normal termination gives the application an opportunity to save or refuse to
  quit; Memory Guard reports the result without overriding it.
- Development subtrees retain their existing user-confirmed safe termination
  behavior. They are not restorable capsules in this version.

## Architecture

The existing dependency-free `MemoryGuardCore` and AppKit executable remain.
The new design adds four bounded domains.

### 1. Coherent Observation

`CoherentMemoryObservation` contains:

- one `SystemMemorySnapshot`;
- the process groups derived from one completed process scan;
- per-group five-minute growth;
- total known user-process footprint;
- a common observation timestamp; and
- explicit system/process freshness flags.

`ObservationAssembler` produces an observation only after both native samplers
complete for the same request generation. A new system value is never paired
with an arbitrarily old group list for attribution or baseline learning.
Kernel-only pressure can still escalate the health level when the process scan
fails, but the result has no named culprit or application-specific advice.

### 2. Memory Intelligence

`MemoryHealthEngine` is a pure, deterministic `MemoryGuardCore` state machine.
It consumes coherent observations and a compact baseline profile and produces:

```text
MemoryHealthAssessment
  level: stable | elevated | atRisk | critical | unknown
  confidence: learning | medium | high
  reasons: ordered MemoryHealthReason values
  dominantContributor: optional current ProcessGroupIdentity
  recommendation: optional Recommendation
  observedAt: Date
```

`RecommendationEngine` is separate from risk classification. It converts an
assessment plus current safe capsule candidates into user-facing advice. It
cannot change health state or execute an action.

### 3. Workspace Capsules

`WorkspaceCapsule` is a durable description of reconstructable work:

```text
WorkspaceCapsule
  id: UUID
  name: String
  application: bundle identifier + application bookmark
  resources: explicit file/directory bookmarks
  restoreReliability
  lastKnownFootprintBytes
  lastActiveAt
  lastColdStoredAt
  lastRestoreResult
  state
```

Supported capsule resources are local application, file, project, or directory
URLs selected by the user. They are stored as macOS bookmark data and resolved
only when needed. Capsule files never contain command arguments, environment
variables, document contents, or credentials.

`CapsuleCoordinator` owns creation, cold-store, restore, identity validation,
and state reconciliation. AppKit and `NSWorkspace` behavior is behind injected
adapters.

### 4. Targeted Replacement

`ReplacementPlanner` is a pure Core service. It consumes:

- the requested incoming capsule;
- its learned footprint estimate;
- current health and system memory size;
- currently active capsule candidates;
- frontmost and recent-activation state; and
- restoration reliability.

It returns an ordered, explainable `ReplacementPlan`. It has no process or UI
side effects.

`ReplacementTransactionCoordinator` executes one confirmed plan at a time and
persists a crash-recoverable journal before each externally visible step.

## Memory Health Algorithm

### Input Trends

The engine calculates elapsed-time deltas rather than sample-count deltas:

- swap used-byte change over five minutes;
- compressed-byte change over five minutes;
- total known user-process footprint change over five minutes; and
- the current group that contributes the largest positive footprint change.

The dominant group is attribution evidence, not a fourth independent system
signal. If group data is stale, incomplete, or has an unreadable footprint, the
engine may report system risk but must omit the culprit.

### Static Guardrails

Thresholds scale with physical memory so the policy remains meaningful outside
the current 16 GiB Mac.

| Signal | Learning-mode elevated | Personalized floor | High threshold |
| --- | ---: | ---: | ---: |
| Swap growth / 5 min | 2% of RAM | 0.5% of RAM | 4% of RAM |
| Compression growth / 5 min | 3% of RAM | 1% of RAM | 6% of RAM |
| User footprint growth / 5 min | 4% of RAM | 2% of RAM | 8% of RAM |

For the current 16 GiB machine, 0.5% is approximately 82 MiB and 8% is
approximately 1.28 GiB. Values use overflow-safe integer math.

### Personal Baseline

Each valid five-minute window contributes one compact `BaselineSample` for the
three trend metrics. The store retains at most seven days, or 2,016 samples.

- Personalized thresholds activate after 72 valid samples, representing six
  hours of observations.
- For each signal, the threshold is:
  `max(personalized floor, median + 3 × 1.4826 × MAD)`.
- Until 72 samples exist, learning-mode static thresholds apply and confidence
  is `learning`.
- Confidence is `medium` from 72 through 287 samples and `high` from 288 valid
  samples onward.
- Future, out-of-order, stale, or incoherent samples are ignored for baseline
  learning.

### State Transitions

- `critical`: the current verified kernel pressure is critical. This transition
  is immediate.
- `atRisk`: the kernel pressure is warning, or at least two of the three signals
  exceed their high thresholds continuously for two minutes.
- `elevated`: while the kernel remains normal, at least two signals exceed
  their current elevated thresholds continuously for one minute, or one signal
  exceeds its high threshold continuously for two minutes.
- `stable`: kernel pressure is normal and no elevated or at-risk condition is
  active.
- `unknown`: no valid current kernel pressure exists.

Escalation is immediate once its duration gate is satisfied. De-escalation
requires kernel pressure to be normal and all signals to remain below the next
lower state's thresholds for five minutes. This hysteresis prevents UI and
notification flapping.

### Notifications

- `elevated` appears in the UI but does not notify by default.
- `atRisk` notifies once after its duration gate.
- `critical` notifies immediately.
- The existing 15-minute equal-level cooldown remains.
- Escalation, a changed dominant contributor, or a changed primary reason
  bypasses the equal-reason cooldown.
- Notifications open the analysis or replacement preview. They never execute
  a capsule transaction.

## Adaptive Sampling and Event Wake-Up

`MonitoringPolicy` becomes assessment-aware:

| State | System interval | Process interval |
| --- | ---: | ---: |
| Stable | 10 s | 30 s |
| Elevated | 5 s | 15 s |
| At risk | 2 s | 5 s |
| Critical | 1 s | 3 s |
| Dashboard visibly active | 1 s | 3 s |

A native `DispatchSourceMemoryPressure` observes system-wide normal, warning,
and critical transitions. The source is a wake-up hint, not authoritative
evidence: it requests an immediate coherent observation, which confirms the
state through the existing native sampler.

Wake-ups are coalesced. Existing lifecycle, cadence, request-in-flight, and
delivery-generation guarantees remain. If the event source cannot start or
fails, interval sampling continues without losing monitoring.

## Bounded Data and Lazy Loading

The closed-popover runtime keeps only:

- the latest coherent observation;
- a 30-minute trend window needed by the intelligence engine;
- compact baseline statistics;
- the current assessment and recommendation;
- capsule summaries, not resolved bookmark resources; and
- current transaction state, if any.

Detailed 24-hour history is no longer retained permanently in the worker just
to support a closed dashboard. `HistoryQuerying` exposes bounded time-window
and paginated reads. The dashboard loads history and event pages when shown and
releases them when closed or miniaturized.

The seven-day baseline file stores only fixed-size numeric samples. It is read
in a temporary buffer to rebuild robust statistics, then the buffer is
released. No PID history is persisted.

Startup uses bounded queries for the most recent history point and the latest
pressure event per level. These seed minute deduplication and notification
cooldown without loading the full dashboard history.

Hard bounds:

- detailed points: 1,440 for a 24-hour dashboard window;
- baseline samples: 2,016 for seven days;
- event rows rendered at once: 100;
- stored capsules: 100, with lazy detail resolution;
- explicit resources per capsule: 64;
- encoded bookmark data per resource: 64 KiB;
- one capsule manifest: 4 MiB; and
- one replacement transaction at a time.

Creating or importing data beyond a hard bound fails before any existing
capsule is modified.

## Capsule Restoration Contracts

Every capsule displays one of these reliability levels:

- `observedRoundTrip`: the same capsule has previously cold-stored and restored
  successfully with all explicit resources.
- `explicitResources`: every resource has an explicit bookmark and can be
  reopened, but the complete round trip has not yet been observed.
- `appManaged`: Memory Guard can relaunch the application, but window, tab, or
  unsaved-state restoration depends on the application.
- `unsupported`: application identity or resources cannot be safely resolved;
  cold-store is disabled.

An application's native session restore may improve practical recovery, but
Memory Guard labels it `appManaged` until a successful round trip is observed.
Even `observedRoundTrip` does not claim that future unsaved buffers are
guaranteed; the confirmation sheet continues to state that the application
owns its save workflow.

## Capsule Creation

The user creates or updates a capsule from an eligible current GUI application.
Memory Guard records:

- the current application bundle identifier;
- a bookmark to the current `.app` bundle;
- explicit files, projects, or directories selected through `NSOpenPanel`;
- current known application-group footprint;
- current time and last activation time; and
- the initial restoration reliability.

System applications, Memory Guard itself, applications without stable bundle
identity, another user's processes, and rejected termination targets cannot
become capsules.

Capsule creation validates the capsule, resource, bookmark, and manifest limits
before it writes the manifest. The manifest is durable before any termination
is offered.

## Cold-Store Transaction

1. Load the durable capsule and resolve all required bookmarks.
2. Verify the application URL is still an application bundle and its current
   bundle identifier matches the stored identifier.
3. Re-sample the current application group and validate every confirmed PID,
   UID, and start time.
4. Persist a journal entry in `preparing` state.
5. Show one confirmation sheet with affected processes, known footprint,
   explicit resources, reliability, and the unsaved-content limitation.
6. On confirmation, persist `terminating` and call only
   `NSRunningApplication.terminate()`.
7. Observe application termination and verify all confirmed root, renderer, and
   helper identities. A 120-second soft timeout reports that the application
   did not finish exiting; it never escalates to force quit.
8. Mark the capsule `cold` only after every confirmed identity is gone.
9. Capture 15-second and 60-second follow-up observations. Store actual group
   footprint reduction and health change without claiming that all bytes
   became immediately free.

If the application refuses to exit, the user cancels its save flow, an identity
changes, or a helper survives, the capsule remains active and the failure is
recorded exactly.

## Restore Transaction

1. Resolve the application and resource bookmarks.
2. Revalidate the application bundle identifier before launch.
3. Persist `restoring`.
4. Launch the application through public asynchronous `NSWorkspace` APIs.
5. After launch succeeds, reopen explicit resource URLs with that application.
6. Verify the application becomes a current running application within 30
   seconds.
7. Mark every resource success or failure independently.
8. Mark the capsule active only when the application is running; a partial
   resource failure remains visible and retryable.
9. Preserve the capsule after success so it can be cold-stored again and can
   retain learned footprint results.

Bookmark failure, application replacement, launch failure, or partial resource
failure never deletes the capsule.

## Targeted Replacement Planning

### Incoming Target

When the user requests a cold capsule:

- if it has a last measured running footprint, required replacement bytes are
  `ceil(lastKnownFootprintBytes × 1.15)`;
- the 15% margin covers normal launch variance;
- if no measurement exists, Memory Guard labels the launch cost unknown and
  does not fabricate a replacement target. The user may still restore it, and
  the first run teaches the estimate.

### Candidate Eligibility

A running capsule can be selected only when it:

- belongs to the current user;
- is not Memory Guard, a protected system process, or the frontmost app;
- has not been active in the last 15 minutes;
- has a complete current process identity set;
- has known positive footprint; and
- has `observedRoundTrip`, `explicitResources`, or acknowledged `appManaged`
  restoration.

Unsafe and unsupported candidates cannot be overridden. A recently used
candidate may be explicitly included by the user from the preview after an
additional warning.

### Candidate Selection

The planner selects the smallest candidate count whose total known footprint
meets the target. Within the same count it prefers, in order:

1. higher restoration reliability;
2. lower overshoot;
3. longer inactivity; and
4. deterministic capsule UUID order.

The exact subset search is bounded to the 24 highest-footprint eligible
candidates. This is well above the expected number of GUI workspaces while
preventing unbounded work. The implementation uses a meet-in-the-middle search
over two sets of at most 12 candidates, then applies the tie-break rules above;
it does not enumerate all `2^24` subsets. If more than 24 candidates exist, the
remaining candidates stay visible for manual inclusion but do not enter the
automatic proposal.

### Replacement Execution

One confirmation authorizes the displayed ordered plan. The transaction:

1. cold-stores candidates one at a time;
2. measures verified process-footprint reduction after each exit;
3. stops early when the target is reached;
4. restores the requested capsule; and
5. records the actual incoming footprint for future plans.

If a candidate refuses to exit, the transaction stops and returns to preview.
If the requested capsule fails to restore after candidates were cold-stored,
the recovery view offers one-click restoration of those candidates in reverse
order. No rollback action is automatic.

## Crash Recovery and Persistence

Capsules live under:

`~/Library/Application Support/MemoryGuard/Capsules/`

The current transaction journal lives separately from capsule manifests.
Writes use a symlink-safe, atomic local store: write a same-directory temporary
file, flush the file, rename it over the destination, flush the parent
directory, and reject symbolic links or non-regular files. Directories use
owner-only `0700` permissions and files use owner-only `0600` permissions.

On startup, `CapsuleReconciler` compares every nonterminal journal and capsule
state with current running application identities:

- preparing + application running → active;
- terminating + all confirmed identities gone → cold;
- terminating + any confirmed identity alive → active with interruption error;
- restoring + matching application running → active or partial resource error;
- restoring + no matching application → cold with restore error.

Reconciliation is idempotent and never sends a termination or launch request.

## User Experience

### Popover

The popover adds:

- health level and confidence;
- one plain-language primary reason;
- the dominant contributor only when evidence is current;
- one top recommendation;
- a compact cold-capsule shelf; and
- an action to open the full replacement preview.

It does not show invented free-memory percentages.

### Dashboard

The dashboard adds two bounded sections:

1. **Smart Protection**
   - current health and reason chain;
   - swap, compression, and user-footprint trend;
   - baseline status and confidence;
   - current recommendation and measured prior outcomes.
2. **Workspace Capsules**
   - running and cold capsule rows;
   - footprint, inactivity, explicit resource count, and reliability;
   - create/update, cold-store, restore, and preview-replacement actions;
   - per-transaction progress and exact partial failures.

The layout remains programmatic AppKit, scrollable, accessible, and
non-overlapping at 900×640 and 760×540.

### Copy Rules

- Say "estimated process footprint reduction", not "RAM cleaned".
- Say "application-managed restoration", not "content guaranteed".
- Show which resources are explicit and which state depends on the app.
- After a transaction, show before/after observations and exact PID outcomes.

## Error Handling

- Stale system data: assessment becomes unknown; no replacement recommendation.
- Stale process data: kernel risk remains visible, but no culprit or capsule
  action is enabled.
- Baseline corruption: quarantine or reset only the baseline file; current
  monitoring and capsules continue.
- History query failure: keep current health and show dashboard history error.
- Capsule corruption: isolate that capsule and keep all others available.
- Stale bookmark: preserve the capsule and ask the user to relink the item.
- Bundle identifier mismatch: stop restore and require explicit relink.
- App refuses termination or helper survives: remain active and report exact
  identities.
- Partial restore: keep retryable item failures and never delete the capsule.
- Transaction collision: reject the second transaction with current progress.
- Memory-pressure event-source failure: remain on interval sampling.

## Security and Privacy

- All data stays local. There are no network calls or analytics.
- Bookmark, capsule, journal, baseline, and history paths are private to the
  current user's Application Support directory.
- Stored manifests exclude arbitrary arguments, environment variables,
  document contents, shell commands, and secrets.
- Capsule names, resource counts, bookmark sizes, and total manifest sizes are
  validated before decoding or persistence.
- File resolution rejects symbolic-link substitution at the store boundary.
- Application resume validates the current bundle identifier against the
  stored identity.
- Existing current-user, start-time, self, system-process, and PID-reuse safety
  rules remain mandatory.
- There is no root helper, Accessibility, Automation, WebView, shell-based
  production sampling, private API, force terminate, or signal escalation.

## Performance Targets

Hard acceptance gates:

- physical footprint below 80 MiB after 15 idle minutes;
- closed-popover CPU below 1% average over five minutes;
- fixed 1,440-point dashboard window;
- fixed 2,016-sample baseline;
- at most one replacement transaction;
- no loaded resource bookmarks for off-screen capsule details; and
- no unbounded task, continuation, event, history, or capsule arrays.

Stretch targets are below 60 MiB idle footprint and below 0.5% closed-popover
CPU. Failure to meet a stretch target is reported honestly; failure to meet a
hard gate blocks release.

## Test Strategy

### Core Tests

- elapsed-time trend and overflow-safe percentage math;
- baseline median, MAD, warm-up, retention, and corrupt-input recovery;
- every health transition, duration gate, kernel override, and hysteresis path;
- stale or incomplete evidence removing culprit attribution;
- notification reason and contributor cooldown semantics;
- cadence selection for visibility and every health level;
- capsule model round trip and state-machine transitions;
- replacement eligibility, exact target math, minimal candidate count,
  reliability ordering, overshoot, inactivity, meet-in-the-middle search, and
  24-candidate bound;
- capsule count, resource count, bookmark size, manifest size, file mode, and
  pre-write rejection limits;
- unknown incoming footprint producing no fabricated plan; and
- crash reconciliation for every nonterminal state.

### App Adapter Tests

All adapters are injectable:

- memory-pressure event source;
- system/process samplers;
- capsule and journal stores;
- bookmark resolver;
- application terminator and launcher;
- workspace URL opener;
- activation tracker;
- clock and transaction sleeper; and
- post-action measurement collector.

Tests cover late callbacks, generation invalidation, stop behavior, application
identity changes, refusal to exit, helper survivors, launch failure, partial
resource restore, rollback offer, and concurrent transaction rejection.

### Fixture Runtime Tests

A dedicated local fixture application, never a real user application, provides:

- one explicit document with a known checksum;
- normal save and termination behavior;
- optional refusal to quit;
- optional helper survival;
- application-native restoration; and
- deterministic launch failure and partial-resource modes.

Runtime smoke proves:

- manifest durability across Memory Guard restart;
- document checksum unchanged after cold-store and restore;
- every confirmed fixture PID gone before a capsule becomes cold;
- application and explicit resources reopened after restore;
- exact failure state for refusal, surviving helper, replaced app, and partial
  restore; and
- interrupted journal reconciliation without duplicate termination or launch.

### Final Verification

- all existing tests remain green;
- new Core, App, store, transaction, and fixture tests pass;
- release build succeeds without downloaded dependencies;
- forbidden-operation scan is clean;
- bundle and ad-hoc signature verification pass;
- installed accessory-app smoke passes;
- 15-minute footprint and five-minute CPU gates pass;
- 760×540 and 900×640 visual/layout smoke passes;
- no real user application is terminated by automated verification; and
- an independent whole-branch code and safety review approves the result.

## Compatibility and Migration

- Existing history remains readable.
- New baseline, capsule, and transaction files are separate from existing
  JSONL history, so a corrupt or newer capsule record cannot prevent current
  monitoring.
- Existing notification and login-item preferences remain unchanged.
- Existing safe termination remains available for non-capsule manual actions.
- On first launch after upgrade, the baseline starts in learning mode and no
  capsule exists until the user explicitly creates one.

## Delivery Phases

1. Pure intelligence models, baseline policy, lazy history query, and tests.
2. Native memory-pressure wake-up and adaptive coordinator cadence.
3. Capsule models, safe local store, bookmarks, and crash reconciliation.
4. Confirmed cold-store and restore adapters with fixture tests.
5. Targeted replacement planner, transaction coordinator, and recovery.
6. AppKit health, capsule, and replacement UI.
7. Bundle, installation, runtime fixture smoke, resource measurements, and
   independent review.

Each phase must preserve existing safety invariants and pass the full suite
before the next phase is accepted.
