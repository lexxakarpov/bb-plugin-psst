import CoreGraphics

/// A list whose rows are put into another order by hand.
public enum Rows {
    /// Where the row at `index` belongs once it was dragged by `way`: it takes the place of every row whose middle its own has passed.
    public static func place(of index: Int, draggedBy way: CGFloat, heights: [CGFloat]) -> Int {
        guard heights.indices.contains(index) else { return index }
        var at = index, left = abs(way)
        let step = way < 0 ? -1 : 1
        while heights.indices.contains(at + step), left > heights[at + step] / 2 {
            at += step
            left -= heights[at]
        }
        return at
    }
    /// The same rows after that.
    public static func moved<Row>(_ rows: [Row], from index: Int, to place: Int) -> [Row] {
        guard rows.indices.contains(index), rows.indices.contains(place) else { return rows }
        var rows = rows
        rows.insert(rows.remove(at: index), at: place)
        return rows
    }
}
