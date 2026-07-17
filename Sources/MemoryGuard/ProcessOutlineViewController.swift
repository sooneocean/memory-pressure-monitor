import AppKit
import MemoryGuardCore

@MainActor
final class ProcessOutlineViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {
    private final class Node: NSObject {
        let title: String
        let detail: String
        let target: TerminationTarget?
        var children: [Node]

        init(title: String, detail: String, target: TerminationTarget?, children: [Node] = []) {
            self.title = title
            self.detail = detail
            self.target = target
            self.children = children
        }
    }

    private let outline = NSOutlineView()
    private let scrollView = NSScrollView()
    private var roots: [Node] = []

    var selectedTerminationTarget: TerminationTarget? {
        guard outline.selectedRow >= 0,
              let node = outline.item(atRow: outline.selectedRow) as? Node else {
            return nil
        }
        return node.target
    }

    override func loadView() {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false
        view = root

        let processColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("process"))
        processColumn.title = "程序樹"
        processColumn.width = 260
        let detailColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("detail"))
        detailColumn.title = "記憶體"
        detailColumn.width = 120
        outline.addTableColumn(processColumn)
        outline.addTableColumn(detailColumn)
        outline.outlineTableColumn = processColumn
        outline.headerView = NSTableHeaderView()
        outline.usesAlternatingRowBackgroundColors = true
        outline.dataSource = self
        outline.delegate = self

        scrollView.documentView = outline
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
    }

    func update(groups: [ProcessGroup]?) {
        roots = (groups ?? []).map(makeGroupNode).sorted { $0.title < $1.title }
        guard isViewLoaded else {
            return
        }
        outline.reloadData()
        for row in 0..<outline.numberOfRows {
            outline.expandItem(outline.item(atRow: row), expandChildren: false)
        }
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? Node)?.children.count ?? roots.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? Node)?.children[index] ?? roots[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? Node else {
            return false
        }
        return !node.children.isEmpty
    }

    func outlineView(
        _ outlineView: NSOutlineView,
        viewFor tableColumn: NSTableColumn?,
        item: Any
    ) -> NSView? {
        guard let node = item as? Node else {
            return nil
        }
        let identifier = tableColumn?.identifier ?? NSUserInterfaceItemIdentifier("process")
        let cell = outlineView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView
            ?? NSTableCellView()
        cell.identifier = identifier
        let label: NSTextField
        if let existing = cell.textField {
            label = existing
        } else {
            label = NSTextField(labelWithString: "")
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            cell.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }
        label.stringValue = identifier.rawValue == "detail" ? node.detail : node.title
        return cell
    }

    private func makeGroupNode(_ group: ProcessGroup) -> Node {
        let target = terminationTarget(for: group)
        let title = groupName(group.identity)
        let groupNode = Node(
            title: title,
            detail: ByteFormatting.memory(group.knownFootprintBytes),
            target: target
        )
        let byParent = Dictionary(grouping: group.processes, by: \.parentPID)
        let pids = Set(group.processes.map(\.pid))
        var usedPIDs: Set<Int32> = []

        func build(_ process: ProcessSample) -> Node? {
            guard usedPIDs.insert(process.pid).inserted else {
                return nil
            }
            let node = Node(
                title: "\(process.name)（PID \(process.pid)）",
                detail: process.footprintBytes.map(ByteFormatting.memory) ?? "無法讀取",
                target: target
            )
            node.children = byParent[process.pid, default: []]
                .sorted { $0.pid < $1.pid }
                .compactMap(build)
            return node
        }

        let naturalRoots = group.processes
            .filter { !pids.contains($0.parentPID) }
            .sorted { $0.pid < $1.pid }
        groupNode.children = naturalRoots.compactMap(build)
        for process in group.processes.sorted(by: { $0.pid < $1.pid }) where !usedPIDs.contains(process.pid) {
            if let node = build(process) {
                groupNode.children.append(node)
            }
        }
        return groupNode
    }

    private func terminationTarget(for group: ProcessGroup) -> TerminationTarget? {
        switch group.identity {
        case let .application(application):
            guard let root = group.processes.first(where: { $0.pid == application.pid }) else {
                return nil
            }
            return .application(expectedApplication: application, expectedRoot: root)
        case let .command(rootPID, _):
            guard let root = group.processes.first(where: { $0.pid == rootPID }) else {
                return nil
            }
            return .subtree(expectedRoot: root)
        }
    }

    private func groupName(_ identity: ProcessGroupIdentity) -> String {
        switch identity {
        case let .application(application): return application.name
        case let .command(_, name): return name
        }
    }
}
