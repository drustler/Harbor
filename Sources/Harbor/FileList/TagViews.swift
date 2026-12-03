import AppKit
import HarborCore
import SwiftUI

extension TagColor {
    var nsColor: NSColor {
        switch self {
        case .none: .clear
        case .gray: .systemGray
        case .green: .systemGreen
        case .purple: .systemPurple
        case .blue: .systemBlue
        case .yellow: .systemYellow
        case .red: .systemRed
        case .orange: .systemOrange
        }
    }
}

extension GitFileStatus {
    /// Name colors like code editors use: changed orange, new green, conflicts red, ignored dimmed.
    var nsColor: NSColor {
        switch self {
        case .ignored: .tertiaryLabelColor
        case .untracked, .added: .systemGreen
        case .modified: .systemOrange
        case .conflicted: .systemRed
        }
    }
}

extension FileItem {
    /// Colors to show as dots, like Finder: colored tags only, at most three.
    var dotColors: [TagColor] {
        var seen: [TagColor] = []
        for tag in tags where tag.color != .none && !seen.contains(tag.color) { seen.append(tag.color) }
        return Array(seen.prefix(3))
    }
}

/// Finder-style overlapping tag dots after a file name.
final class TagDotsView: NSView {
    static let dot: CGFloat = 10, step: CGFloat = 6

    var colors: [TagColor] = [] {
        didSet { if colors != oldValue { invalidateIntrinsicContentSize(); needsDisplay = true } }
    }

    static func width(for count: Int) -> CGFloat { count == 0 ? 0 : dot + CGFloat(count - 1) * step }

    override var intrinsicContentSize: NSSize { NSSize(width: Self.width(for: colors.count), height: Self.dot) }

    override func draw(_ dirtyRect: NSRect) {
        let y = (bounds.height - Self.dot) / 2
        for (i, color) in colors.enumerated().reversed() {
            let rect = NSRect(x: CGFloat(i) * Self.step, y: y, width: Self.dot, height: Self.dot)
            let path = NSBezierPath(ovalIn: rect)
            color.nsColor.setFill()
            path.fill()
            NSColor.windowBackgroundColor.setStroke()   // a thin ring keeps overlapping dots apart
            path.lineWidth = 1
            path.stroke()
        }
    }
}

/// The same dots for SwiftUI (icon view).
struct TagDots: View {
    let colors: [TagColor]

    var body: some View {
        if !colors.isEmpty {
            ZStack(alignment: .leading) {
                ForEach(Array(colors.enumerated().reversed()), id: \.offset) { i, color in
                    Circle()
                        .fill(Color(nsColor: color.nsColor))
                        .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1))
                        .frame(width: TagDotsView.dot, height: TagDotsView.dot)
                        .offset(x: CGFloat(i) * TagDotsView.step)
                }
            }
            .frame(width: TagDotsView.width(for: colors.count), height: TagDotsView.dot, alignment: .leading)
            .accessibilityLabel(colors.map(\.standardName).joined(separator: ", "))
        }
    }
}
