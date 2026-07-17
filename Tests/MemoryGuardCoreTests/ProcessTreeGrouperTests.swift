import Foundation
import MemoryGuardCore
import Testing

struct ProcessTreeGrouperTests {
    @Test func descendantsAggregateUnderNearestApplication() throws {
        let processes = [
            sample(pid: 100, parentPID: 1, name: "Google Chrome", path: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", footprint: 1_000),
            sample(pid: 101, parentPID: 100, name: "Google Chrome Helper (Renderer)", path: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper", footprint: 400),
            sample(pid: 102, parentPID: 100, name: "Google Chrome Helper", path: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper", footprint: 200),
            sample(pid: 200, parentPID: 1, name: "ChatGPT", path: "/Applications/ChatGPT.app/Contents/MacOS/ChatGPT", footprint: 800),
            sample(pid: 201, parentPID: 200, name: "Codex", path: "/Applications/ChatGPT.app/Contents/Resources/codex", footprint: 300),
            sample(pid: 202, parentPID: 201, name: "node", path: "/usr/local/bin/node", footprint: 100),
        ]
        let chrome = ApplicationIdentity(pid: 100, name: "Google Chrome", bundleIdentifier: "com.google.Chrome")
        let chatGPT = ApplicationIdentity(pid: 200, name: "ChatGPT", bundleIdentifier: "com.openai.chat")

        let groups = ProcessTreeGrouper.group(processes: processes, applications: [chrome, chatGPT])

        let chromeGroup = try #require(groups.first { $0.identity == .application(chrome) })
        let chatGPTGroup = try #require(groups.first { $0.identity == .application(chatGPT) })
        #expect(chromeGroup.processes.map(\.pid).sorted() == [100, 101, 102])
        #expect(chromeGroup.knownFootprintBytes == 1_600)
        #expect(chatGPTGroup.processes.map(\.pid).sorted() == [200, 201, 202])
        #expect(chatGPTGroup.knownFootprintBytes == 1_200)
        #expect(groups.map(\.knownFootprintBytes) == [1_600, 1_200])
    }

    @Test func orphanFormsCommandGroupFromTopUserOwnedRoot() throws {
        let orphan = sample(pid: 300, parentPID: 1, name: "Node", path: "/usr/local/bin/node", footprint: 250)

        let groups = ProcessTreeGrouper.group(processes: [orphan], applications: [])

        let group = try #require(groups.first)
        #expect(group.identity == .command(rootPID: 300, name: "node"))
        #expect(group.processes == [orphan])
    }

    @Test func unreadableFootprintsRemainUnavailable() throws {
        let root = sample(pid: 400, parentPID: 1, name: "worker", path: "/opt/bin/worker", footprint: 500)
        let child = sample(pid: 401, parentPID: 400, name: "worker-child", path: "/opt/bin/worker-child", footprint: nil)

        let group = try #require(ProcessTreeGrouper.group(processes: [root, child], applications: []).first)

        #expect(group.knownFootprintBytes == 500)
        #expect(group.unavailableFootprintCount == 1)
    }

    @Test func footprintAggregationSaturatesOnOverflow() throws {
        let root = sample(pid: 500, parentPID: 1, name: "large", path: "/opt/bin/large", footprint: .max)
        let child = sample(pid: 501, parentPID: 500, name: "large-child", path: "/opt/bin/large-child", footprint: 1)

        let group = try #require(ProcessTreeGrouper.group(processes: [root, child], applications: []).first)

        #expect(group.knownFootprintBytes == .max)
    }

    @Test func parentCycleTerminatesAndKeepsEveryProcess() throws {
        let first = sample(pid: 600, parentPID: 601, name: "cycle-a", path: "/opt/bin/cycle-a", footprint: 10)
        let second = sample(pid: 601, parentPID: 600, name: "cycle-b", path: "/opt/bin/cycle-b", footprint: 20)

        let groups = ProcessTreeGrouper.group(processes: [first, second], applications: [])

        #expect(groups.flatMap(\.processes).map(\.pid).sorted() == [600, 601])
    }

    @Test func cappedAncestryUsesHighestReachedAncestorInsteadOfLowestPID() throws {
        let rootPID: Int32 = 9_000
        let processes = (0...65).map { depth in
            let pid = rootPID - Int32(depth)
            return sample(
                pid: pid,
                parentPID: depth == 0 ? 1 : pid + 1,
                name: "worker-\(pid)",
                path: "/opt/bin/worker-\(pid)",
                footprint: 1
            )
        }
        let leaf = try #require(processes.last)

        let group = try #require(
            ProcessTreeGrouper.group(processes: processes, applications: [])
                .first { $0.processes.contains(leaf) }
        )

        #expect(group.identity == .command(rootPID: 8_999, name: "worker-8999"))
    }

    private func sample(
        pid: Int32,
        parentPID: Int32,
        userID: UInt32 = 501,
        name: String,
        path: String,
        footprint: UInt64?,
        startTime: Date? = Date(timeIntervalSince1970: 1)
    ) -> ProcessSample {
        ProcessSample(
            pid: pid,
            parentPID: parentPID,
            userID: userID,
            name: name,
            executablePath: path,
            footprintBytes: footprint,
            startTime: startTime
        )
    }
}
