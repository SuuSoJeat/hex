import Foundation

/// Key faces are inset inside these frames. The whole pitch, including the gaps, takes input.
struct WatchKeyLayout {
    struct Cell: Identifiable, Equatable {
        let id: Int
        let key: WatchKeyboard.Key
        let frame: CGRect
    }

    let cells: [Cell]

    init(rows: [[WatchKeyboard.Key]], size: CGSize) {
        let height = size.height / CGFloat(rows.count)
        var cells = [Cell]()
        for (index, row) in rows.enumerated() {
            let footer = index == rows.count - 1
            // Pull the two end keys away from the rounded bottom corners.
            let inset = footer ? size.width * 0.055 : 0
            let width = size.width - 2 * inset
            let weights: [CGFloat] = row.map { key in
                switch key {
                case .space: return footer && row.count == 4 ? 3.2 : 2.1
                case .globe, .returnKey: return 1.3
                case .page: return 1.65
                case .shift, .delete: return row.count == 11 ? 1.15 : 1.5
                case .character: return 1
                }
            }
            let unit = width / weights.reduce(0, +)
            var x = inset
            for (key, weight) in zip(row, weights) {
                let frame = CGRect(x: x, y: CGFloat(index) * height, width: weight * unit, height: height)
                cells.append(Cell(id: cells.count, key: key, frame: frame))
                x = frame.maxX
            }
        }
        self.cells = cells
    }

    func cell(at point: CGPoint) -> Cell? {
        cells.first { $0.frame.contains(point) }
    }
}
