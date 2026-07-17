import Foundation

public enum AppColorToken: String, Equatable, Sendable {
    case normal
    case warning
    case critical
    case unknown
}

public struct ProcessGroupViewState: Equatable, Sendable {
    public let identity: ProcessGroupIdentity
    public let name: String
    public let footprintText: String
    public let growthText: String
    public let knownFootprintBytes: UInt64
    public let processCount: Int

    public init(
        identity: ProcessGroupIdentity,
        name: String,
        footprintText: String,
        growthText: String,
        knownFootprintBytes: UInt64,
        processCount: Int
    ) {
        self.identity = identity
        self.name = name
        self.footprintText = footprintText
        self.growthText = growthText
        self.knownFootprintBytes = knownFootprintBytes
        self.processCount = processCount
    }
}

public struct AppViewState: Equatable, Sendable {
    public let pressureLabel: String
    public let pressureColor: AppColorToken
    public let freshnessText: String
    public let activeText: String
    public let wiredText: String
    public let compressedText: String
    public let swapText: String
    public let topGroups: [ProcessGroupViewState]
    public let allGroups: [ProcessGroupViewState]
    public let processEmptyText: String?
    public let history: [HistoryPoint]
    public let events: [PressureEvent]

    public init(
        pressureLabel: String,
        pressureColor: AppColorToken,
        freshnessText: String,
        activeText: String,
        wiredText: String,
        compressedText: String,
        swapText: String,
        topGroups: [ProcessGroupViewState],
        allGroups: [ProcessGroupViewState],
        processEmptyText: String?,
        history: [HistoryPoint],
        events: [PressureEvent]
    ) {
        self.pressureLabel = pressureLabel
        self.pressureColor = pressureColor
        self.freshnessText = freshnessText
        self.activeText = activeText
        self.wiredText = wiredText
        self.compressedText = compressedText
        self.swapText = swapText
        self.topGroups = topGroups
        self.allGroups = allGroups
        self.processEmptyText = processEmptyText
        self.history = history
        self.events = events
    }

    public static func make(
        snapshot: SystemMemorySnapshot?,
        groups: [ProcessGroup]?,
        history: [HistoryPoint],
        events: [PressureEvent],
        isStale: Bool,
        growthByGroup: [ProcessGroupIdentity: GroupGrowth]
    ) -> AppViewState {
        let pressure = pressurePresentation(for: snapshot?.pressure)
        let rows = (groups ?? [])
            .map { group in
                ProcessGroupViewState(
                    identity: group.identity,
                    name: groupName(for: group.identity),
                    footprintText: footprintText(for: group),
                    growthText: growthText(for: growthByGroup[group.identity] ?? .unavailable),
                    knownFootprintBytes: group.knownFootprintBytes,
                    processCount: group.processes.count
                )
            }
            .sorted { lhs, rhs in
                if lhs.knownFootprintBytes != rhs.knownFootprintBytes {
                    return lhs.knownFootprintBytes > rhs.knownFootprintBytes
                }
                if lhs.name != rhs.name {
                    return lhs.name < rhs.name
                }
                return identitySortKey(lhs.identity) < identitySortKey(rhs.identity)
            }

        let processEmptyText: String?
        switch groups {
        case nil:
            processEmptyText = "尚未完成程序掃描"
        case let groups? where groups.isEmpty:
            processEmptyText = "目前沒有可顯示的使用者程序"
        case .some:
            processEmptyText = nil
        }

        return AppViewState(
            pressureLabel: pressure.label,
            pressureColor: pressure.color,
            freshnessText: isStale ? "資料可能已過期" : "資料為最新",
            activeText: snapshot.map { ByteFormatting.memory($0.activeBytes) } ?? "—",
            wiredText: snapshot.map { ByteFormatting.memory($0.wiredBytes) } ?? "—",
            compressedText: snapshot.map { ByteFormatting.memory($0.compressedBytes) } ?? "—",
            swapText: snapshot.map { ByteFormatting.memory($0.swap.usedBytes) } ?? "—",
            topGroups: Array(rows.prefix(5)),
            allGroups: rows,
            processEmptyText: processEmptyText,
            history: history,
            events: events
        )
    }

    private static func pressurePresentation(
        for pressure: MemoryPressureLevel?
    ) -> (label: String, color: AppColorToken) {
        switch pressure {
        case .normal:
            return ("正常", .normal)
        case .warning:
            return ("警告", .warning)
        case .critical:
            return ("嚴重", .critical)
        case .unknown:
            return ("未知", .unknown)
        case nil:
            return ("尚無資料", .unknown)
        }
    }

    private static func groupName(for identity: ProcessGroupIdentity) -> String {
        switch identity {
        case let .application(application):
            return application.name
        case let .command(_, name):
            return name
        }
    }

    private static func footprintText(for group: ProcessGroup) -> String {
        let known = ByteFormatting.memory(group.knownFootprintBytes)
        guard group.unavailableFootprintCount > 0 else {
            return known
        }
        return "\(known) + \(group.unavailableFootprintCount) 筆無法讀取"
    }

    private static func growthText(for growth: GroupGrowth) -> String {
        switch growth {
        case let .available(bytes):
            let prefix = bytes >= 0 ? "+" : "−"
            return "\(prefix)\(ByteFormatting.memory(bytes.magnitude)) / 5 分鐘"
        case .unavailable:
            return "尚無 5 分鐘基準"
        }
    }

    private static func identitySortKey(_ identity: ProcessGroupIdentity) -> String {
        switch identity {
        case let .application(application):
            return "application:\(application.pid)"
        case let .command(rootPID, name):
            return "command:\(rootPID):\(name)"
        }
    }
}
