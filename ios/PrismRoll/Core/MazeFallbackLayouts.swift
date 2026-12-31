enum MazeFallbackLayouts {
    static func variantCount(size: Int) -> Int { MazeFallbackCatalog.layouts(size: size).count }

    static func make(size: Int, orientation: Int, variant: Int = 0) -> MazeLayout {
        let choices = MazeFallbackCatalog.layouts(size: size)
        let index = variant % choices.count
        let base = choices[index < 0 ? index + choices.count : index]
        let rotation = orientation & 3
        let reflect = orientation & 4 != 0
        if !reflect, rotation == 0 { return base }

        func transform(_ cell: GridCell) -> GridCell {
            var row = cell.row
            var column = reflect ? size - 1 - cell.column : cell.column
            for _ in 0..<rotation { (row, column) = (column, size - 1 - row) }
            return GridCell(row: row, column: column)
        }

        let compass: [MoveDirection] = [.up, .right, .down, .left]
        let right = reflect ? 3 : 1
        let route = base.route.map { direction in
            switch direction {
            case .up: compass[rotation]
            case .right: compass[(rotation + right) % 4]
            case .down: compass[(rotation + 2) % 4]
            case .left: compass[(rotation + right + 2) % 4]
            }
        }
        return MazeLayout(cells: Set(base.cells.map(transform)), start: transform(base.start),
                          route: route, topology: base.topology)
    }
}
