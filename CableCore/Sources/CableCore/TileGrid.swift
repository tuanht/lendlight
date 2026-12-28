import Foundation

public struct PixelRect: Equatable, Sendable {
    public let x, y, width, height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// Numbers the tiles of a picture row by row, from the top left. The numbers are the wire format.
public struct TileGrid: Sendable {
    public let width, height, tileSize: Int
    private let columns, rows: Int

    public init(width: Int, height: Int, tileSize: Int = 64) {
        self.width = width
        self.height = height
        self.tileSize = tileSize
        columns = (width + tileSize - 1) / tileSize
        rows = (height + tileSize - 1) / tileSize
    }

    public var count: Int { columns * rows }

    /// Tiles in the last column and row are smaller when the picture is not a multiple of the tile size.
    public func rect(_ index: Int) -> PixelRect {
        precondition(index >= 0 && index < count, "tile index outside the grid")
        let x = index % columns * tileSize
        let y = index / columns * tileSize
        return PixelRect(x: x, y: y, width: min(tileSize, width - x), height: min(tileSize, height - y))
    }

    public func tiles(touching rects: [PixelRect]) -> IndexSet {
        var tiles = IndexSet()
        for rect in rects where rect.width > 0 && rect.height > 0 {
            let left = max(rect.x, 0), right = min(rect.x + rect.width, width)
            let top = max(rect.y, 0), bottom = min(rect.y + rect.height, height)
            guard left < right, top < bottom else { continue }
            let firstColumn = left / tileSize, lastColumn = (right - 1) / tileSize
            for row in top / tileSize ... (bottom - 1) / tileSize {
                tiles.insert(integersIn: row * columns + firstColumn ... row * columns + lastColumn)
            }
        }
        return tiles
    }
}
