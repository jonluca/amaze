import SceneKit
import simd

/// A thin raised contour around the union of playable squares. The blocked
/// regions remain open to the background, including islands inside the maze.
@MainActor
enum MazeWallGeometry {
    static let rimWidth: Float = 0.11
    static let topHeight: Float = 0.34
    static let bevelWidth: Float = 0.025
    static let bottomHeight: Float = -0.22

    static func make(level: MazeLevel) -> SCNGeometry {
        // Every contour and bevel breakpoint lies on this adaptive lattice.
        let xs = coordinates(size: level.width)
        let zs = level.height == level.width ? xs : coordinates(size: level.height)
        // The rim is narrower than half a tile. Only the four cells sharing
        // the nearest grid corner can affect occupancy or bevel height.
        let stride = level.width + 2
        var costs = [Double](repeating: .infinity, count: stride * (level.height + 2))
        for cell in level.openCells where (-1...level.height).contains(cell.row)
            && (-1...level.width).contains(cell.column) {
            costs[(cell.row + 1) * stride + cell.column + 1] = 0
        }

        func distance(x: Double, z: Double) -> Double {
            let column = Int(x.rounded())
            let row = Int(z.rounded())
            let base = row * stride + column
            let dx = x - Double(column)
            let dz = z - Double(row)
            // Chebyshev distance to the nearest open cell. Closed cells cost infinity.
            let cells = SIMD4(costs[base], costs[base + 1], costs[base + stride], costs[base + stride + 1])
            let offsets = simd_max(SIMD4(dx, -dx, dx, -dx), SIMD4(dz, dz, -dz, -dz))
            return simd_reduce_min(simd_max(cells, offsets))
        }

        // A zero border makes every patch's four neighbors addressable.
        let pitch = xs.count + 1
        var centers = [Float](repeating: 0, count: pitch * (zs.count + 1))
        var patches: [Int] = []
        for row in 1..<zs.count {
            for column in 1..<xs.count {
                let d = distance(x: (xs[column - 1] + xs[column]) / 2, z: (zs[row - 1] + zs[row]) / 2)
                guard d > 0, d < Double(rimWidth) else { continue }
                let index = row * pitch + column
                centers[index] = height(distance: d)
                patches.append(index)
            }
        }

        typealias Point = SIMD3<Float>
        let width = Float(level.width), depth = Float(level.height)
        func corner(_ column: Int, _ row: Int) -> Point {
            let x = xs[column], z = zs[row]
            return Point(Float(x) - width / 2, height(distance: distance(x: x, z: z)), Float(z) - depth / 2)
        }

        var vertices: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var textureCoordinates: [CGPoint] = []
        var top: [Int32] = [], sides: [Int32] = [], bevel: [Int32] = []
        vertices.reserveCapacity(patches.count * 14)
        normals.reserveCapacity(patches.count * 14)
        textureCoordinates.reserveCapacity(patches.count * 14)
        top.reserveCapacity(patches.count * 2)
        sides.reserveCapacity(patches.count * 4)
        bevel.reserveCapacity(patches.count * 8)

        // Winding is fixed by the ordered corners. Each face has one outward normal.
        func triangle(_ a: Point, _ b: Point, _ c: Point, _ indices: inout [Int32]) {
            let first = Int32(vertices.count)
            let cross = simd_cross(b - a, c - a)
            let normal = SCNVector3(cross / simd_length(cross))
            func vertex(_ point: Point) {
                vertices.append(SCNVector3(point))
                normals.append(normal)
                textureCoordinates.append(CGPoint(
                    x: CGFloat((point.x + width / 2 + rimWidth) / (width + 2 * rimWidth)),
                    y: CGFloat((point.z + depth / 2 + rimWidth) / (depth + 2 * rimWidth))
                ))
            }
            vertex(a)
            vertex(b)
            vertex(c)
            indices.append(first)
            indices.append(first + 1)
            indices.append(first + 2)
        }

        // Keep the two triangle writes shared across all four sides.
        @inline(never) func side(_ a: Point, _ b: Point, neighbor: Int) {
            guard centers[neighbor] == 0 else { return }
            let lowA = Point(a.x, bottomHeight, a.z), lowB = Point(b.x, bottomHeight, b.z)
            triangle(lowA, b, lowB, &sides)
            triangle(lowA, a, b, &sides)
        }

        for index in patches {
            let row = index / pitch, column = index % pitch
            let a = corner(column - 1, row - 1), b = corner(column, row - 1)
            let c = corner(column, row), d = corner(column - 1, row)
            if SIMD4(a.y, b.y, c.y, d.y) == SIMD4(repeating: topHeight) {
                triangle(a, c, b, &top)
                triangle(a, d, c, &top)
            } else {
                // A center fan seals bevels where diagonal maze cells touch.
                let center = Point((a.x + c.x) / 2, centers[index], (a.z + c.z) / 2)
                triangle(a, center, b, &bevel)
                triangle(b, center, c, &bevel)
                triangle(c, center, d, &bevel)
                triangle(d, center, a, &bevel)
            }
            side(a, b, neighbor: index - pitch)
            side(c, d, neighbor: index + pitch)
            side(d, a, neighbor: index - 1)
            side(b, c, neighbor: index + 1)
        }
        return SCNGeometry(
            sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals),
                      SCNGeometrySource(textureCoordinates: textureCoordinates)],
            elements: [top, sides, bevel].map { SCNGeometryElement(indices: $0, primitiveType: .triangles) }
        )
    }

    private static func coordinates(size: Int) -> [Double] {
        let width = Double(rimWidth)
        let bevel = Double(bevelWidth)
        let offsets = [-width, -width + bevel, -bevel, 0, bevel, width - bevel, width]
        // Each ordered band is narrower than one cell, so adjacent bands never overlap.
        return (0...size).flatMap { boundary in offsets.map { Double(boundary) + $0 } }
    }

    private static func height(distance: Double) -> Float {
        let rise = min(Double(bevelWidth), max(0, min(distance, Double(rimWidth) - distance)))
        return min(topHeight, topHeight - bevelWidth + Float(rise))
    }
}
