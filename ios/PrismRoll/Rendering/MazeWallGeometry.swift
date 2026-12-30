import SceneKit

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
        let columns = xs.count - 1
        let rows = zs.count - 1
        // The rim is narrower than half a tile. Only the four cells sharing
        // the nearest grid corner can affect occupancy or bevel height.
        let stride = level.width + 2
        var open = [Bool](repeating: false, count: stride * (level.height + 2))
        for cell in level.openCells where (-1...level.height).contains(cell.row)
            && (-1...level.width).contains(cell.column) {
            open[(cell.row + 1) * stride + cell.column + 1] = true
        }

        func distance(x: Double, z: Double) -> Double {
            let column = Int(x.rounded())
            let row = Int(z.rounded())
            let base = row * stride + column
            let dx = x - Double(column)
            let dz = z - Double(row)
            // Chebyshev distance preserves the square, mitered silhouette.
            var nearest = Double.infinity
            if open[base] { nearest = max(0, dx, dz) }
            if open[base + 1] { nearest = min(nearest, max(0, -dx, dz)) }
            if open[base + stride] { nearest = min(nearest, max(0, dx, -dz)) }
            if open[base + stride + 1] { nearest = min(nearest, max(0, -dx, -dz)) }
            return nearest
        }

        // Positive center heights mark occupied patches and also supply
        // the center of each bevel fan without a second distance query.
        var centers = [Float](repeating: 0, count: columns * rows)
        var patchCount = 0
        var heights = [Float](repeating: 0, count: xs.count * zs.count)
        for row in 0..<rows {
            for column in 0..<columns {
                let d = distance(x: (xs[column] + xs[column + 1]) / 2,
                                 z: (zs[row] + zs[row + 1]) / 2)
                if d > 0 && d < Double(rimWidth) {
                    patchCount += 1
                    centers[row * columns + column] = height(distance: d)
                }
            }
        }
        for row in zs.indices {
            for column in xs.indices {
                heights[row * xs.count + column] = height(distance: distance(x: xs[column], z: zs[row]))
            }
        }

        var vertices: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var textureCoordinates: [CGPoint] = []
        var topIndices: [Int32] = []
        var sideIndices: [Int32] = []
        var bevelIndices: [Int32] = []

        // Typical straight rims use three patches across the width, with
        // two top triangles, eight bevel triangles and four side triangles.
        let capacity = patchCount * 14
        vertices.reserveCapacity(capacity)
        normals.reserveCapacity(capacity)
        textureCoordinates.reserveCapacity(capacity)
        topIndices.reserveCapacity(patchCount * 2)
        sideIndices.reserveCapacity(patchCount * 4)
        bevelIndices.reserveCapacity(patchCount * 8)

        func triangle(_ first: SCNVector3, _ second: SCNVector3, _ third: SCNVector3,
                      outward: SCNVector3, indices: inout [Int32]) {
            var b = second
            var c = third
            var normal = cross(subtract(b, first), subtract(c, first))
            if normal.x * outward.x + normal.y * outward.y + normal.z * outward.z < 0 {
                swap(&b, &c)
                normal = SCNVector3(-normal.x, -normal.y, -normal.z)
            }
            let length = sqrt(normal.x * normal.x + normal.y * normal.y + normal.z * normal.z)
            guard length > 0 else { return }
            normal = SCNVector3(normal.x / length, normal.y / length, normal.z / length)
            let start = Int32(vertices.count)
            func vertex(_ point: SCNVector3) {
                vertices.append(point)
                normals.append(normal)
                textureCoordinates.append(CGPoint(
                    x: CGFloat((Float(point.x) + Float(level.width) / 2 + rimWidth) / (Float(level.width) + 2 * rimWidth)),
                    y: CGFloat((Float(point.z) + Float(level.height) / 2 + rimWidth) / (Float(level.height) + 2 * rimWidth))
                ))
            }
            vertex(first)
            vertex(b)
            vertex(c)
            indices.append(start)
            indices.append(start + 1)
            indices.append(start + 2)
        }

        func side(_ a: SCNVector3, _ b: SCNVector3, normal: SCNVector3) {
            let lowA = SCNVector3(Float(a.x), bottomHeight, Float(a.z))
            let lowB = SCNVector3(Float(b.x), bottomHeight, Float(b.z))
            triangle(lowA, lowB, b, outward: normal, indices: &sideIndices)
            triangle(lowA, b, a, outward: normal, indices: &sideIndices)
        }

        func contains(row: Int, column: Int) -> Bool {
            row >= 0 && row < rows && column >= 0 && column < columns && centers[row * columns + column] > 0
        }

        for row in 0..<rows {
            for column in 0..<columns where centers[row * columns + column] > 0 {
                let x0 = Float(xs[column]) - Float(level.width) / 2
                let x1 = Float(xs[column + 1]) - Float(level.width) / 2
                let z0 = Float(zs[row]) - Float(level.height) / 2
                let z1 = Float(zs[row + 1]) - Float(level.height) / 2
                let backLeft = SCNVector3(x0, heights[row * xs.count + column], z0)
                let backRight = SCNVector3(x1, heights[row * xs.count + column + 1], z0)
                let frontRight = SCNVector3(x1, heights[(row + 1) * xs.count + column + 1], z1)
                let frontLeft = SCNVector3(x0, heights[(row + 1) * xs.count + column], z1)
                let up = SCNVector3(0, 1, 0)
                if Float(backLeft.y) == topHeight && Float(backRight.y) == topHeight &&
                   Float(frontLeft.y) == topHeight && Float(frontRight.y) == topHeight {
                    triangle(backLeft, backRight, frontRight, outward: up, indices: &topIndices)
                    triangle(backLeft, frontRight, frontLeft, outward: up, indices: &topIndices)
                } else {
                    // Shared corner heights and a center fan avoid tessellator
                    // ambiguity and cracks where diagonal maze cells touch.
                    let center = SCNVector3((x0 + x1) / 2, centers[row * columns + column], (z0 + z1) / 2)
                    triangle(backLeft, backRight, center, outward: up, indices: &bevelIndices)
                    triangle(backRight, frontRight, center, outward: up, indices: &bevelIndices)
                    triangle(frontRight, frontLeft, center, outward: up, indices: &bevelIndices)
                    triangle(frontLeft, backLeft, center, outward: up, indices: &bevelIndices)
                }
                if !contains(row: row - 1, column: column) {
                    side(backLeft, backRight, normal: SCNVector3(0, 0, -1))
                }
                if !contains(row: row + 1, column: column) {
                    side(frontRight, frontLeft, normal: SCNVector3(0, 0, 1))
                }
                if !contains(row: row, column: column - 1) {
                    side(frontLeft, backLeft, normal: SCNVector3(-1, 0, 0))
                }
                if !contains(row: row, column: column + 1) {
                    side(backRight, frontRight, normal: SCNVector3(1, 0, 0))
                }
            }
        }
        return SCNGeometry(
            sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals),
                      SCNGeometrySource(textureCoordinates: textureCoordinates)],
            elements: [SCNGeometryElement(indices: topIndices, primitiveType: .triangles),
                       SCNGeometryElement(indices: sideIndices, primitiveType: .triangles),
                       SCNGeometryElement(indices: bevelIndices, primitiveType: .triangles)]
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

    private static func subtract(_ a: SCNVector3, _ b: SCNVector3) -> SCNVector3 {
        SCNVector3(a.x - b.x, a.y - b.y, a.z - b.z)
    }

    private static func cross(_ a: SCNVector3, _ b: SCNVector3) -> SCNVector3 {
        SCNVector3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }
}
