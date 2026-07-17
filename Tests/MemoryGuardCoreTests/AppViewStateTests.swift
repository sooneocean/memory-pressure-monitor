import Foundation
import MemoryGuardCore
import Testing

struct AppViewStateTests {
    @Test(
        arguments: [
            (MemoryPressureLevel.normal, "正常", AppColorToken.normal),
            (.warning, "警告", .warning),
            (.critical, "嚴重", .critical),
            (.unknown, "未知", .unknown),
        ]
    )
    func pressurePresentationUsesDeterministicLabelsAndColours(
        level: MemoryPressureLevel,
        label: String,
        colour: AppColorToken
    ) {
        let state = AppViewState.make(
            snapshot: snapshot(pressure: level),
            groups: [],
            history: [],
            events: [],
            isStale: false,
            growthByGroup: [:]
        )

        #expect(state.pressureLabel == label)
        #expect(state.pressureColor == colour)
    }

    @Test func staleStateHasVisibleCopy() {
        let state = AppViewState.make(
            snapshot: snapshot(pressure: .normal),
            groups: [],
            history: [],
            events: [],
            isStale: true,
            growthByGroup: [:]
        )

        #expect(state.freshnessText == "資料可能已過期")
    }

    @Test func groupsAreLimitedToFiveByFootprintThenName() {
        let groups = [
            group(name: "Zulu", rootPID: 1, footprint: 500),
            group(name: "Alpha", rootPID: 2, footprint: 500),
            group(name: "Six", rootPID: 3, footprint: 100),
            group(name: "Four", rootPID: 4, footprint: 300),
            group(name: "Three", rootPID: 5, footprint: 400),
            group(name: "Five", rootPID: 6, footprint: 200),
        ]

        let state = AppViewState.make(
            snapshot: snapshot(pressure: .normal),
            groups: groups,
            history: [],
            events: [],
            isStale: false,
            growthByGroup: [:]
        )

        #expect(state.topGroups.map(\.name) == ["Alpha", "Zulu", "Three", "Four", "Five"])
    }

    @Test func growthCopyCoversPositiveNegativeAndUnavailableValues() throws {
        let positive = group(name: "Positive", rootPID: 10, footprint: 900)
        let negative = group(name: "Negative", rootPID: 11, footprint: 800)
        let unavailable = group(name: "Unavailable", rootPID: 12, footprint: 700)

        let state = AppViewState.make(
            snapshot: snapshot(pressure: .normal),
            groups: [positive, negative, unavailable],
            history: [],
            events: [],
            isStale: false,
            growthByGroup: [
                positive.identity: .available(bytes: 256),
                negative.identity: .available(bytes: -128),
                unavailable.identity: .unavailable,
            ]
        )

        #expect(try #require(state.topGroups.first { $0.name == "Positive" }).growthText == "+256 B / 5 分鐘")
        #expect(try #require(state.topGroups.first { $0.name == "Negative" }).growthText == "−128 B / 5 分鐘")
        #expect(try #require(state.topGroups.first { $0.name == "Unavailable" }).growthText == "尚無 5 分鐘基準")
    }

    @Test func unreadableFootprintsAreNotPresentedAsZero() throws {
        let unreadable = ProcessGroup(
            identity: .command(rootPID: 20, name: "worker"),
            processes: [
                sample(pid: 20, parentPID: 1, name: "worker", footprint: 400),
                sample(pid: 21, parentPID: 20, name: "worker-child", footprint: nil),
            ],
            knownFootprintBytes: 400,
            unavailableFootprintCount: 1
        )

        let state = AppViewState.make(
            snapshot: snapshot(pressure: .normal),
            groups: [unreadable],
            history: [],
            events: [],
            isStale: false,
            growthByGroup: [:]
        )

        #expect(try #require(state.topGroups.first).footprintText == "400 B + 1 筆無法讀取")
    }

    @Test func nilSystemSnapshotHasHonestEmptyState() {
        let state = AppViewState.make(
            snapshot: nil,
            groups: nil,
            history: [],
            events: [],
            isStale: true,
            growthByGroup: [:]
        )

        #expect(state.pressureLabel == "尚無資料")
        #expect(state.pressureColor == .unknown)
        #expect(state.activeText == "—")
        #expect(state.wiredText == "—")
        #expect(state.compressedText == "—")
        #expect(state.swapText == "—")
        #expect(state.processEmptyText == "尚未完成程序掃描")
    }

    @Test func successfulEmptyProcessScanIsNotReportedAsFailure() {
        let state = AppViewState.make(
            snapshot: snapshot(pressure: .normal),
            groups: [],
            history: [],
            events: [],
            isStale: false,
            growthByGroup: [:]
        )

        #expect(state.topGroups.isEmpty)
        #expect(state.processEmptyText == "目前沒有可顯示的使用者程序")
    }

    private func snapshot(pressure: MemoryPressureLevel) -> SystemMemorySnapshot {
        SystemMemorySnapshot(
            timestamp: Date(timeIntervalSince1970: 1_000),
            totalBytes: 16 * 1_024 * 1_024 * 1_024,
            pageSize: 16_384,
            freeBytes: 1_024,
            activeBytes: 2_048,
            inactiveBytes: 3_072,
            wiredBytes: 4_096,
            compressedBytes: 5_120,
            purgeableBytes: 0,
            fileBackedBytes: 0,
            swap: SwapUsage(totalBytes: 8_192, usedBytes: 6_144),
            pressure: pressure
        )
    }

    private func group(name: String, rootPID: Int32, footprint: UInt64) -> ProcessGroup {
        let process = sample(pid: rootPID, parentPID: 1, name: name, footprint: footprint)
        return ProcessGroup(
            identity: .command(rootPID: rootPID, name: name),
            processes: [process],
            knownFootprintBytes: footprint,
            unavailableFootprintCount: 0
        )
    }

    private func sample(
        pid: Int32,
        parentPID: Int32,
        name: String,
        footprint: UInt64?,
        startTime: Date = Date(timeIntervalSince1970: 100)
    ) -> ProcessSample {
        ProcessSample(
            pid: pid,
            parentPID: parentPID,
            userID: 501,
            name: name,
            executablePath: "/opt/bin/\(name)",
            footprintBytes: footprint,
            startTime: startTime
        )
    }
}
