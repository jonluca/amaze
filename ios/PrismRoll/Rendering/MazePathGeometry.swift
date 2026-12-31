import SceneKit

/// Build the three path surfaces in the same cell order. Blocked cells stay open.
@MainActor
struct MazePathGeometry {
    let floor: SCNGeometry
    let grid: SCNGeometry
    let occlusion: SCNGeometry

    init(level: MazeLevel) {
        let count = level.openCells.count
        var floor = Surface(height: 0, capacity: count)
        var grid = Surface(height: 0.021, capacity: count * 4)
        var shade = Surface(height: 0.023, capacity: count * 2)
        let inset: Float = 0.028
        let line: Float = 0.02
        let sides: [(direction: MoveDirection, dx: Float, dz: Float)] = [
            (.left, 0.06, 0.5), (.right, 0.06, 0.5), (.up, 0.5, 0.06), (.down, 0.5, 0.06)
        ]
        for cell in level.openCells.sorted() {
            let center = MazeBoardBuilder.position(of: cell, in: level)
            let x = center.x - 0.5
            let z = center.z - 0.5
            floor.quad(x, x + 1, z, z + 1)

            // Inset outlines meet without overlapping at their corners.
            let left = x + inset, right = x + 1 - inset
            let back = z + inset, front = z + 1 - inset
            grid.quad(left, right, back, back + line)
            grid.quad(left, right, front - line, front)
            grid.quad(left, left + line, back + line, front - line)
            grid.quad(right - line, right, back + line, front - line)

            for (direction, dx, dz) in sides where !level.openCells.contains(cell.neighbor(in: direction)) {
                let edgeX = center.x + Float(direction.columnDelta) * 0.44
                let edgeZ = center.z + Float(direction.rowDelta) * 0.44
                shade.quad(edgeX - dx, edgeX + dx, edgeZ - dz, edgeZ + dz)
            }
        }
        self.floor = floor.geometry
        self.grid = grid.geometry
        occlusion = shade.geometry
    }

    private struct Surface {
        let height: Float
        var vertices: [SCNVector3] = []
        var indices: [Int32] = []

        init(height: Float, capacity: Int) {
            self.height = height
            vertices.reserveCapacity(capacity * 4)
            indices.reserveCapacity(capacity * 6)
        }

        mutating func quad(_ x0: Float, _ x1: Float, _ z0: Float, _ z1: Float) {
            let first = Int32(vertices.count)
            vertices.append(contentsOf: [SCNVector3(x0, height, z0), SCNVector3(x0, height, z1),
                                         SCNVector3(x1, height, z1), SCNVector3(x1, height, z0)])
            indices.append(contentsOf: [first, first + 1, first + 2, first, first + 2, first + 3])
        }

        var geometry: SCNGeometry {
            SCNGeometry(
                sources: [SCNGeometrySource(vertices: vertices),
                          SCNGeometrySource(normals: Array(repeating: SCNVector3(0, 1, 0), count: vertices.count))],
                elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)]
            )
        }
    }
}
