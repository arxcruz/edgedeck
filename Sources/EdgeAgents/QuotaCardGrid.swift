import CoreGraphics

/// How the Quota cards share a space: all at once, growing with it, or in pages when they don't fit.
public struct QuotaCardGrid: Equatable, Sendable {
    public static let gap: CGFloat = 8
    /// A card at normal size.
    public static let card = CGSize(width: 210, height: 112)
    /// The largest and, to fit one more row or column on a page, the smallest a card is drawn.
    static let scales: ClosedRange<CGFloat> = 0.85...2.5
    /// The pager's arrows and dots, with the space above them.
    static let pagerHeight: CGFloat = 44

    public let columns: Int
    public let rows: Int
    public let scale: CGFloat
    /// A card's size on screen. Where width limits the scale, cards take up to 60% more height.
    public let cardSize: CGSize
    public let isPaged: Bool

    public var perPage: Int { columns * rows }

    public init(count: Int, in size: CGSize) {
        let count = max(1, count)
        let all = (1...count).map { columns in
            let rows = (count + columns - 1) / columns
            return (columns, rows, Self.scale(columns, rows, in: size))
        }.max { $0.2 < $1.2 }!
        func fitting(_ length: CGFloat, _ card: CGFloat) -> Int {
            max(1, Int((length + Self.gap) / (card * Self.scales.lowerBound + Self.gap)))
        }
        let paged = CGSize(width: size.width, height: size.height - Self.pagerHeight)
        let page = (columns: min(count, fitting(paged.width, Self.card.width)), rows: fitting(paged.height, Self.card.height))
        isPaged = all.2 < Self.scales.lowerBound && page.columns * page.rows < count
        let area = isPaged ? paged : size
        (columns, rows) = isPaged ? page : (all.0, all.1)
        // Smaller than the smallest only when not even one card fits.
        scale = max(0.1, min(isPaged ? 1 : Self.scales.upperBound, Self.scale(columns, rows, in: area)))
        let cell = Self.cell(columns, rows, in: area)
        let height = Self.card.height * scale
        cardSize = CGSize(width: max(1, cell.width), height: min(height * 1.6, max(height, cell.height)))
    }

    private static func cell(_ columns: Int, _ rows: Int, in size: CGSize) -> CGSize {
        CGSize(width: (size.width - gap * CGFloat(columns - 1)) / CGFloat(columns),
               height: (size.height - gap * CGFloat(rows - 1)) / CGFloat(rows))
    }

    private static func scale(_ columns: Int, _ rows: Int, in size: CGSize) -> CGFloat {
        let cell = cell(columns, rows, in: size)
        return min(cell.width / card.width, cell.height / card.height)
    }
}
