// Source/CardGrid.swift
// The grid that lays out session and request cards in Wall.swift, measuring every card each time.
// It replaces SwiftUI's LazyVGrid, which estimates the height of cards that are off screen: inside the
// scrolling list those estimates could keep changing and freeze HQ at 100% CPU (macOS reports of
// 16 and 17 December 2026). HQ shows a few dozen cards at most, so there is nothing to save by being lazy.
import SwiftUI

struct CardGrid: Layout {
    /// Fixed number of equal columns, or as many columns of at least this width as fit.
    enum Columns { case fixed(Int), atLeast(CGFloat) }
    let columns: Columns
    let columnGap: CGFloat
    let rowGap: CGFloat

    func count(in width: CGFloat) -> Int {
        switch columns {
        case .fixed(let n): return max(1, n)
        case .atLeast(let minimum): return max(1, Int((width + columnGap) / (minimum + columnGap)))
        }
    }

    /// Column width, and the height of each row (its tallest card).
    private func measure(_ width: CGFloat, _ subviews: Subviews) -> (column: CGFloat, count: Int, rows: [CGFloat]) {
        let n = count(in: width)
        let column = max(0, (width - columnGap * CGFloat(n - 1)) / CGFloat(n))
        let rows = stride(from: 0, to: subviews.count, by: n).map { start in
            subviews[start..<min(start + n, subviews.count)]
                .map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }.max() ?? 0
        }
        return (column, n, rows)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let offered = proposal.width ?? 408
        let width = offered.isFinite ? max(0, offered) : 10_000
        let rows = measure(width, subviews).rows
        return CGSize(width: width, height: rows.reduce(0, +) + rowGap * CGFloat(max(0, rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let grid = measure(bounds.width, subviews)
        var y = bounds.minY
        for (row, height) in grid.rows.enumerated() {
            for i in (row * grid.count)..<min((row + 1) * grid.count, subviews.count) {
                let x = bounds.minX + CGFloat(i - row * grid.count) * (grid.column + columnGap)
                subviews[i].place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                                  proposal: ProposedViewSize(width: grid.column, height: nil))
            }
            y += height + rowGap
        }
    }
}
