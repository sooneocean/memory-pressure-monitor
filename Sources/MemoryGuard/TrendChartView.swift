import AppKit
import CoreGraphics
import MemoryGuardCore

@MainActor
final class TrendChartView: NSView {
    var points: [HistoryPoint] = [] {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext else {
            return
        }
        NSColor.controlBackgroundColor.setFill()
        bounds.fill()

        let inset = bounds.insetBy(dx: 26, dy: 20)
        NSColor.separatorColor.setStroke()
        context.setLineWidth(1)
        context.stroke(inset)

        let now = Date()
        let start = now.addingTimeInterval(-24 * 60 * 60)
        let visible = points.filter { $0.timestamp >= start && $0.timestamp <= now }
        drawLabels(in: inset, context: context)
        guard !visible.isEmpty else {
            let text = "尚無 24 小時趨勢資料"
            text.draw(
                at: NSPoint(x: inset.midX - 60, y: inset.midY - 8),
                withAttributes: [.foregroundColor: NSColor.secondaryLabelColor]
            )
            return
        }

        let path = CGMutablePath()
        for (index, point) in visible.enumerated() {
            let elapsed = max(0, min(24 * 60 * 60, point.timestamp.timeIntervalSince(start)))
            let x = inset.minX + CGFloat(elapsed / (24 * 60 * 60)) * inset.width
            let y = inset.maxY - CGFloat(severity(point.pressure)) / 3 * inset.height
            if index == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        context.addPath(path)
        context.setStrokeColor(NSColor.systemBlue.cgColor)
        context.setLineWidth(2)
        context.strokePath()

        for point in visible where point.pressure == .warning || point.pressure == .critical {
            let elapsed = max(0, min(24 * 60 * 60, point.timestamp.timeIntervalSince(start)))
            let x = inset.minX + CGFloat(elapsed / (24 * 60 * 60)) * inset.width
            let y = inset.maxY - CGFloat(severity(point.pressure)) / 3 * inset.height
            let colour: NSColor = point.pressure == .critical ? .systemRed : .systemOrange
            context.setFillColor(colour.cgColor)
            context.fillEllipse(in: CGRect(x: x - 3, y: y - 3, width: 6, height: 6))
        }
    }

    private func drawLabels(in rect: NSRect, context: CGContext) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        ["嚴重", "警告", "正常", "未知"].enumerated().forEach { index, label in
            let y = rect.minY + CGFloat(index) / 3 * rect.height - 6
            label.draw(at: NSPoint(x: 2, y: y), withAttributes: attributes)
        }
        "24 小時前".draw(at: NSPoint(x: rect.minX, y: rect.maxY + 4), withAttributes: attributes)
        "現在".draw(at: NSPoint(x: rect.maxX - 20, y: rect.maxY + 4), withAttributes: attributes)
    }

    private func severity(_ level: MemoryPressureLevel) -> Double {
        switch level {
        case .normal: return 1
        case .warning: return 2
        case .critical: return 3
        case .unknown: return 0
        }
    }
}
