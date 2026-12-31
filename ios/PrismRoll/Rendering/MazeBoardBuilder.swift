import SceneKit
import UIKit

@MainActor
enum MazeBoardBuilder {
    struct Board {
        let level: MazeLevel
        let theme: BoardTheme
        let root: SCNNode
        let paint: SCNPlane
        let walls: SCNMaterial
        let paintTiles, coins: [GridCell: SCNNode]

        func matches(_ other: MazeLevel) -> Bool {
            level.number == other.number && level.mode == other.mode && level.coinCells == other.coinCells
                && level.width == other.width && level.height == other.height && level.openCells == other.openCells
        }
    }

    static func build(level: MazeLevel, tint: UIColor, theme: BoardTheme) -> Board {
        let root = SCNNode()
        root.name = "maze-board"
        let colors = theme.palette
        let topMaterial = matte(BallMaterialFactory.color(hex: colors.top))
        topMaterial.lightingModel = .blinn
        topMaterial.specular.contents = UIColor.white
        topMaterial.specular.intensity = theme == .midnight ? 0.5 : 0.18
        topMaterial.shininess = 0.65
        let sideMaterial = matte(BallMaterialFactory.color(hex: colors.side))
        let edgeMaterial = matte(BallMaterialFactory.color(hex: colors.edge))
        edgeMaterial.emission.contents = edgeMaterial.diffuse.contents
        edgeMaterial.emission.intensity = 0.22

        // Only playable cells have a floor. There is no rectangular tray behind
        // the contour: exterior notches and interior islands show the backdrop.
        let paths = MazePathGeometry(level: level)
        paths.floor.materials = [matte(BallMaterialFactory.color(hex: colors.path))]
        let floor = SCNNode(geometry: paths.floor)
        floor.name = "path-floor"
        floor.castsShadow = false
        root.addChildNode(floor)

        let sculpture = MazeWallGeometry.make(level: level)
        sculpture.materials = [topMaterial, sideMaterial, edgeMaterial]
        let walls = SCNNode(geometry: sculpture)
        walls.name = "sculpted-walls"
        root.addChildNode(walls)

        var tiles = Dictionary<GridCell, SCNNode>(minimumCapacity: level.openCells.count)
        let paintGeometry = SCNPlane(width: 0.92, height: 0.92)
        paintGeometry.cornerRadius = 0.06
        paintGeometry.cornerSegmentCount = 6
        paintGeometry.materials = [BallMaterialFactory.paintTile(tint)]
        for cell in level.openCells {
            let center = position(of: cell, in: level)
            // A narrow gutter separates the soft paint edges. Every tile shares
            // the prepared surface; painting only reveals its existing node.
            let paint = SCNNode(geometry: paintGeometry)
            paint.eulerAngles.x = -.pi / 2
            paint.position = SCNVector3(center.x, 0.018, center.z)
            paint.opacity = 0
            paint.castsShadow = false
            root.addChildNode(paint)
            tiles[cell] = paint
        }
        func overlay(_ geometry: SCNGeometry, name: String, color: UIColor) {
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.diffuse.contents = color
            material.writesToDepthBuffer = false
            geometry.materials = [material]
            let node = SCNNode(geometry: geometry)
            node.name = name
            node.castsShadow = false
            root.addChildNode(node)
        }
        overlay(paths.grid, name: "path-grid", color: BallMaterialFactory.color(hex: colors.grid).withAlphaComponent(0.3))
        overlay(paths.occlusion, name: "channel-occlusion", color: UIColor.black.withAlphaComponent(0.22))

        var coins: [GridCell: SCNNode] = [:]
        lazy var template = MazeCoinBuilder.make()
        for cell in level.coinCells {
            let coin = template.clone()
            let center = position(of: cell, in: level)
            coin.position = SCNVector3(center.x, 0.39, center.z)
            root.addChildNode(coin)
            coins[cell] = coin
        }
        return Board(level: level, theme: theme, root: root, paint: paintGeometry,
                     walls: topMaterial, paintTiles: tiles, coins: coins)
    }

    static func position(of cell: GridCell, in level: MazeLevel) -> SCNVector3 {
        SCNVector3(Float(cell.column) - Float(level.width - 1) / 2, 0,
                   Float(cell.row) - Float(level.height - 1) / 2)
    }

    static func matte(_ color: UIColor) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .lambert
        material.diffuse.contents = color
        material.locksAmbientWithDiffuse = true
        return material
    }
}
