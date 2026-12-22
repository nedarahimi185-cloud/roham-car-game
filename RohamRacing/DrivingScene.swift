import Combine
import Darwin
import OSLog
import RealityKit
import SwiftUI
import UIKit

struct DrivingSceneView: UIViewRepresentable {
    @ObservedObject var simulation: DrivingSimulation

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.environment.background = .color(UIColor(red: 0.012, green: 0.016, blue: 0.05, alpha: 1))
        context.coordinator.controller = DrivingSceneController(view: view, simulation: simulation)
        return view
    }

    func updateUIView(_ uiView: ARView, context: Context) {}

    final class Coordinator {
        var controller: DrivingSceneController?
    }
}

private struct MeshSizeKey: Hashable {
    let x: UInt32
    let y: UInt32
    let z: UInt32

    init(_ size: SIMD3<Float>) {
        x = size.x.bitPattern
        y = size.y.bitPattern
        z = size.z.bitPattern
    }
}

private struct MaterialCacheKey: Hashable {
    let red: UInt8
    let green: UInt8
    let blue: UInt8
    let alpha: UInt8
    let metallic: Bool
}

private struct CityChunk {
    let root: Entity
    let details: Entity
    let x: Float
    let z: Float
}

private struct GateVisual {
    let glows: [ModelEntity]
    let x: Float
    let z: Float
    let vertical: Bool
    let isFinish: Bool
}

private struct DroneVisual {
    let root: Entity
    let center: SIMD3<Float>
    let radius: Float
    let height: Float
    let speed: Float
    let phase: Float
}

private struct HologramVisual {
    let root: Entity
    let ring: Entity
    let phase: Float
}

final class DrivingSceneController {
    private let view: ARView
    private let simulation: DrivingSimulation
    private let anchor = AnchorEntity(world: .zero)
    private let world = Entity()
    private let car = Entity()
    private let camera = PerspectiveCamera()

    private var carPaintParts: [ModelEntity] = []
    private var wheels: [Entity] = []
    private var nitroFlames: [ModelEntity] = []
    private var underglow: ModelEntity?
    private var lastPaintIndex = -1
    private var rainDrops: [ModelEntity] = []
    private var speedLines: [ModelEntity] = []
    private var speedLineBase: [SIMD3<Float>] = []
    private var skidMarks: [ModelEntity] = []
    private var skidIndex = 0
    private var skidTimer: Float = 0
    private var cityChunks: [CityChunk] = []
    private var collisionBoxes: [CollisionBox] = []
    private var trafficVisuals: [Entity] = []
    private var propVisuals: [Entity] = []
    private var pedVisuals: [Entity] = []
    private var droneVisuals: [DroneVisual] = []
    private var hologramVisuals: [HologramVisual] = []
    private var gateVisuals: [GateVisual] = []
    private var gateBeacon: ModelEntity?
    private var lastHighlightedGate = -1
    private var lighthouseBeams: [Entity] = []
    private var updateSubscription: AnyCancellable?
    private var wheelAngle: Float = 0
    private var simulationAccumulator: Float = 0
    private var averageFrameTime: Float = 1 / 60
    private var frameSampleElapsed: Float = 0
    private var frameSampleCount = 0
    private var qualityCheckElapsed: Float = 0
    private var resolutionScale: CGFloat = 1
    private var elapsed: Float = 0
    private let fixedStep: Float = 1 / 60
    private let logger = Logger(subsystem: "com.roham.racing", category: "performance")

    private var boxMeshCache: [MeshSizeKey: MeshResource] = [:]
    private var sphereMeshCache: [String: MeshResource] = [:]
    private var cylinderMeshCache: [String: MeshResource] = [:]
    private var coneMeshCache: [String: MeshResource] = [:]
    private var simpleMaterialCache: [MaterialCacheKey: SimpleMaterial] = [:]
    private var unlitMaterialCache: [MaterialCacheKey: UnlitMaterial] = [:]

    private let containerColors: [UIColor] = [
        UIColor(red: 0.85, green: 0.35, blue: 0.08, alpha: 1),
        UIColor(red: 0.05, green: 0.5, blue: 0.55, alpha: 1),
        UIColor(red: 0.75, green: 0.12, blue: 0.5, alpha: 1),
        UIColor(red: 0.85, green: 0.7, blue: 0.12, alpha: 1),
        UIColor(red: 0.15, green: 0.35, blue: 0.85, alpha: 1),
        UIColor(red: 0.62, green: 0.66, blue: 0.72, alpha: 1)
    ]

    init(view: ARView, simulation: DrivingSimulation) {
        self.view = view
        self.simulation = simulation
        view.scene.addAnchor(anchor)
        anchor.addChild(world)

        buildSky()
        buildCity()
        buildBridge()
        buildHarbor()
        buildBarriers()
        buildRamps()
        buildCar()
        buildGates()
        buildTraffic()
        buildProps()
        buildPedestrians()
        buildAmbientActors()
        buildRain()
        buildEffects()

        camera.camera.fieldOfViewInDegrees = 68
        camera.position = SIMD3(0, 4.3, 8.4)
        camera.look(at: SIMD3(0, 1, -6), from: camera.position, relativeTo: nil)
        anchor.addChild(camera)

        simulation.collisionBoxes = collisionBoxes
        updateChunkVisibility()
        updateGateHighlight(force: true)
        applyPaintIfNeeded(force: true)

        updateSubscription = AnyCancellable(view.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            guard let self else { return }
            let frameDelta = Float(event.deltaTime)
            self.advance(frameDelta: frameDelta)
            self.render(deltaTime: frameDelta)
        })
    }

    // MARK: - Mesh and material helpers

    private func boxMesh(size: SIMD3<Float>) -> MeshResource {
        let key = MeshSizeKey(size)
        if let cached = boxMeshCache[key] { return cached }
        let mesh = MeshResource.generateBox(size: size)
        boxMeshCache[key] = mesh
        return mesh
    }

    private func sphereMesh(_ radius: Float) -> MeshResource {
        let key = "r\(radius)"
        if let cached = sphereMeshCache[key] { return cached }
        let mesh = MeshResource.generateSphere(radius: radius)
        sphereMeshCache[key] = mesh
        return mesh
    }

    private func cylinderMesh(radius: Float, height: Float) -> MeshResource {
        let key = "r\(radius)_h\(height)"
        if let cached = cylinderMeshCache[key] { return cached }
        let mesh = MeshResource.generateCylinder(height: height, radius: radius)
        cylinderMeshCache[key] = mesh
        return mesh
    }

    private func coneMesh(radius: Float, height: Float) -> MeshResource {
        let key = "r\(radius)_h\(height)"
        if let cached = coneMeshCache[key] { return cached }
        let mesh = MeshResource.generateCone(height: height, radius: radius)
        coneMeshCache[key] = mesh
        return mesh
    }

    private func simpleMaterial(color: UIColor, metallic: Bool) -> SimpleMaterial {
        let key = materialKey(color: color, metallic: metallic)
        if let cached = simpleMaterialCache[key] { return cached }
        let material = SimpleMaterial(color: color, isMetallic: metallic)
        simpleMaterialCache[key] = material
        return material
    }

    private func unlitMaterial(color: UIColor) -> UnlitMaterial {
        let key = materialKey(color: color, metallic: false)
        if let cached = unlitMaterialCache[key] { return cached }
        let material = UnlitMaterial(color: color)
        unlitMaterialCache[key] = material
        return material
    }

    private func materialKey(color: UIColor, metallic: Bool) -> MaterialCacheKey {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 1
        if !color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
            var white: CGFloat = 0
            color.getWhite(&white, alpha: &alpha)
            red = white
            green = white
            blue = white
        }
        func channel(_ value: CGFloat) -> UInt8 {
            UInt8((min(max(value, 0), 1) * 255).rounded())
        }
        return MaterialCacheKey(red: channel(red), green: channel(green), blue: channel(blue), alpha: channel(alpha), metallic: metallic)
    }

    @discardableResult
    private func addBox(size: SIMD3<Float>, position: SIMD3<Float>, color: UIColor, metallic: Bool = false, parent: Entity? = nil) -> ModelEntity {
        let entity = ModelEntity(mesh: boxMesh(size: size), materials: [simpleMaterial(color: color, metallic: metallic)])
        entity.position = position
        (parent ?? world).addChild(entity)
        return entity
    }

    @discardableResult
    private func addGlow(size: SIMD3<Float>, position: SIMD3<Float>, color: UIColor, parent: Entity? = nil) -> ModelEntity {
        let entity = ModelEntity(mesh: boxMesh(size: size), materials: [unlitMaterial(color: color)])
        entity.position = position
        (parent ?? world).addChild(entity)
        return entity
    }

    @discardableResult
    private func addGlowSphere(radius: Float, position: SIMD3<Float>, color: UIColor, parent: Entity) -> ModelEntity {
        let entity = ModelEntity(mesh: sphereMesh(radius), materials: [unlitMaterial(color: color)])
        entity.position = position
        parent.addChild(entity)
        return entity
    }

    private func addBeam(from a: SIMD3<Float>, to b: SIMD3<Float>, thickness: Float, color: UIColor, glow: Bool, parent: Entity) {
        let delta = b - a
        let length = simd_length(delta)
        guard length > 0.01 else { return }
        let mesh = boxMesh(size: SIMD3(thickness, length, thickness))
        let entity: ModelEntity
        if glow {
            entity = ModelEntity(mesh: mesh, materials: [unlitMaterial(color: color)])
        } else {
            entity = ModelEntity(mesh: mesh, materials: [simpleMaterial(color: color, metallic: true)])
        }
        entity.position = (a + b) / 2
        entity.orientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: delta / length)
        parent.addChild(entity)
    }

    private func makeChunk(x: Float, z: Float) -> CityChunk {
        let root = Entity()
        world.addChild(root)
        let details = Entity()
        root.addChild(details)
        let chunk = CityChunk(root: root, details: details, x: x, z: z)
        cityChunks.append(chunk)
        return chunk
    }

    private func accentForSeed(_ seed: Int) -> UIColor {
        let colors = [GameTheme.neonCyan, GameTheme.neonMagenta, GameTheme.neonAmber, GameTheme.neonViolet]
        return colors[abs(seed) % colors.count]
    }

    // MARK: - Sky and skyline

    private func buildSky() {
        var rng = SeededRandom(state: 0x57A527A2)
        let root = Entity()
        world.addChild(root)

        let starColors: [UIColor] = [
            UIColor(white: 0.95, alpha: 1),
            UIColor(red: 0.75, green: 0.88, blue: 1, alpha: 1),
            UIColor(red: 1, green: 0.8, blue: 0.85, alpha: 1),
            UIColor(red: 0.85, green: 0.9, blue: 1, alpha: 0.8)
        ]
        for _ in 0..<110 {
            let azimuth = rng.range(0, Float.pi * 2)
            let elevation = rng.range(0.16, 1.3)
            let radius: Float = 340
            let x = cos(elevation) * cos(azimuth) * radius
            let y = max(18, sin(elevation) * radius)
            let z = cos(elevation) * sin(azimuth) * radius
            let size = rng.range(0.7, 1.5)
            let color = starColors[rng.int(starColors.count)]
            addGlow(size: SIMD3(size, size, size), position: SIMD3(x, y, z), color: color, parent: root)
        }

        addGlowSphere(radius: 24, position: SIMD3(-130, 150, -300), color: UIColor(red: 0.45, green: 0.58, blue: 0.85, alpha: 0.16), parent: root)
        addGlowSphere(radius: 13, position: SIMD3(-130, 150, -300), color: UIColor(red: 0.86, green: 0.9, blue: 1, alpha: 1), parent: root)

        let horizonColors = [GameTheme.neonMagenta, GameTheme.neonCyan, GameTheme.neonViolet, GameTheme.neonAmber]
        for i in 0..<20 {
            let angle = Float(i) / 20 * Float.pi * 2
            let radius: Float = 300
            let x = cos(angle) * radius
            let z = sin(angle) * radius
            let color = horizonColors[i % horizonColors.count].withAlphaComponent(0.32)
            addGlow(size: SIMD3(60, 7, 4), position: SIMD3(x, 5, z), color: color, parent: root)
        }

        for i in 0..<22 {
            let angle = Float(i) / 22 * Float.pi * 2 + 0.08
            let radius = rng.range(215, 275)
            let x = cos(angle) * radius
            let z = sin(angle) * radius
            if z > 120 && abs(x) < 120 { continue }
            let height = rng.range(40, 140)
            let width = rng.range(14, 26)
            let depth = rng.range(14, 26)
            let bodyColor = UIColor(red: 0.02, green: 0.03, blue: 0.07, alpha: 1)
            addBox(size: SIMD3(width, height, depth), position: SIMD3(x, height / 2 - 1, z), color: bodyColor, metallic: true, parent: root)
            let accent = accentForSeed(i)
            addGlow(size: SIMD3(width + 0.4, 0.35, depth + 0.4), position: SIMD3(x, height * 0.78, z), color: accent, parent: root)
            addGlow(size: SIMD3(width + 0.4, 0.3, depth + 0.4), position: SIMD3(x, height * 0.5, z), color: accent.withAlphaComponent(0.8), parent: root)
            addGlow(size: SIMD3(0.3, height * 0.6, 0.3), position: SIMD3(x, height * 0.55, z), color: accent.withAlphaComponent(0.7), parent: root)
        }

        for i in 0..<6 {
            let x = -125 + Float(i) * 48
            let z: Float = 345 + rng.range(-15, 15)
            let height = rng.range(45, 110)
            let width = rng.range(16, 24)
            addBox(size: SIMD3(width, height, width), position: SIMD3(x, height / 2 - 1, z), color: UIColor(red: 0.02, green: 0.03, blue: 0.07, alpha: 1), metallic: true, parent: root)
            let accent = accentForSeed(i + 3)
            addGlow(size: SIMD3(width + 0.4, 0.35, width + 0.4), position: SIMD3(x, height * 0.76, z), color: accent, parent: root)
        }
    }

    // MARK: - City

    private func buildCity() {
        collisionBoxes.reserveCapacity(140)
        var rng = SeededRandom(state: 0xC17F10C5)
        let lot = WorldLayout.lotCenter

        for bx in WorldLayout.blocks {
            for bz in WorldLayout.blocks {
                let chunk = makeChunk(x: bx, z: bz)
                addBox(size: SIMD3(24, 0.06, 24), position: SIMD3(bx, 0.02, bz), color: UIColor(red: 0.08, green: 0.09, blue: 0.13, alpha: 1), metallic: false, parent: chunk.root)

                let isLot = abs(bx - lot.x) < 1 && abs(bz - lot.y) < 1
                if isLot {
                    buildStuntYard(bx: bx, bz: bz, root: chunk.root, details: chunk.details)
                } else {
                    let accentA = accentForSeed(nx(bx, bz))
                    let accentB = accentForSeed(nx(bx, bz) + 5)

                    let tallHeight = 34 + rng.next() * 54
                    addTower(x: bx - 5.4, z: bz - 5.4, width: 10.4, depth: 10.4, height: tallHeight, accent: accentA, seed: nx(bx, bz), root: chunk.root, details: chunk.details)
                    collisionBoxes.append(CollisionBox(x: bx - 5.4, z: bz - 5.4, halfWidth: 5.2, halfDepth: 5.2))

                    let midHeight = 16 + rng.next() * 24
                    addTower(x: bx + 5.4, z: bz + 5.4, width: 10.4, depth: 10.4, height: midHeight, accent: accentB, seed: nx(bx, bz) + 7, root: chunk.root, details: chunk.details)
                    collisionBoxes.append(CollisionBox(x: bx + 5.4, z: bz + 5.4, halfWidth: 5.2, halfDepth: 5.2))

                    let lowHeight = 6 + rng.next() * 6
                    addLowAnnex(x: bx + 5.4, z: bz - 5.4, width: 9.6, depth: 9.6, height: lowHeight, accent: accentA, root: chunk.root, details: chunk.details)
                    collisionBoxes.append(CollisionBox(x: bx + 5.4, z: bz - 5.4, halfWidth: 4.8, halfDepth: 4.8))

                    addTree(x: bx - 8.2, z: bz + 7.5, parent: chunk.root, details: chunk.details)
                    addTree(x: bx - 4.0, z: bz + 9.0, parent: chunk.root, details: chunk.details)
                    addGlow(size: SIMD3(5.2, 0.05, 0.14), position: SIMD3(bx - 5.4, 0.06, bz + 3.2), color: accentB.withAlphaComponent(0.8), parent: chunk.details)
                    addGlow(size: SIMD3(0.14, 0.05, 5.2), position: SIMD3(bx - 3.0, 0.06, bz + 6.2), color: accentB.withAlphaComponent(0.8), parent: chunk.details)
                }
            }
        }
        buildStreetDetails()
    }

    private func nx(_ bx: Float, _ bz: Float) -> Int {
        let ax = Int(abs(bx) / 36) % 2
        let az = Int(abs(bz) / 36) % 2
        return ax * 2 + az + (bx > 0 ? 1 : 0) + (bz > 0 ? 3 : 0)
    }

    private func addTower(x: Float, z: Float, width: Float, depth: Float, height: Float, accent: UIColor, seed: Int, root: Entity, details: Entity) {
        let dark = UIColor(red: 0.03 + CGFloat(seed % 3) * 0.008, green: 0.04, blue: 0.09 + CGFloat(seed % 4) * 0.012, alpha: 1)
        addBox(size: SIMD3(width, height, depth), position: SIMD3(x, height / 2, z), color: dark, metallic: true, parent: root)
        addBox(size: SIMD3(width + 1.1, 3.4, depth + 1.1), position: SIMD3(x, 1.7, z), color: UIColor(red: 0.025, green: 0.03, blue: 0.075, alpha: 1), metallic: true, parent: root)
        addBox(size: SIMD3(width + 0.8, 0.5, depth + 0.8), position: SIMD3(x, height + 0.25, z), color: dark, metallic: true, parent: root)

        let ringHeights: [Float] = [7.5, height * 0.52, height - 5.5]
        for (ringIndex, ringY) in ringHeights.enumerated() where ringY > 5 && ringY < height - 2 {
            let ringColor = ringIndex == 1 ? accent : accent.withAlphaComponent(0.75)
            addGlow(size: SIMD3(width + 0.16, 0.2, depth + 0.16), position: SIMD3(x, ringY, z), color: ringColor, parent: details)
        }
        for cx in [-width / 2, width / 2] {
            for cz in [-depth / 2, depth / 2] {
                addGlow(size: SIMD3(0.16, height * 0.82, 0.16), position: SIMD3(x + cx, height * 0.46, z + cz), color: accent.withAlphaComponent(0.8), parent: details)
            }
        }
        addGlow(size: SIMD3(width + 0.3, 0.45, depth + 0.3), position: SIMD3(x, 3.35, z), color: accent, parent: details)

        if height > 30 {
            let signColor = accentForSeed(seed + 2)
            addGlow(size: SIMD3(width * 0.62, 1.4, 0.22), position: SIMD3(x, height + 1.9, z - depth * 0.32), color: signColor, parent: details)
            addGlow(size: SIMD3(0.22, 1.4, depth * 0.62), position: SIMD3(x + width * 0.32, height + 1.9, z), color: signColor, parent: details)
        }
        addBox(size: SIMD3(0.12, 3.6, 0.12), position: SIMD3(x, height + 2.3, z), color: UIColor(white: 0.12, alpha: 1), metallic: true, parent: details)
        addGlowSphere(radius: 0.26, position: SIMD3(x, height + 4.3, z), color: UIColor(red: 1, green: 0.12, blue: 0.18, alpha: 1), parent: details)
    }

    private func addLowAnnex(x: Float, z: Float, width: Float, depth: Float, height: Float, accent: UIColor, root: Entity, details: Entity) {
        let dark = UIColor(red: 0.045, green: 0.055, blue: 0.1, alpha: 1)
        addBox(size: SIMD3(width, height, depth), position: SIMD3(x, height / 2, z), color: dark, metallic: true, parent: root)
        addBox(size: SIMD3(width + 0.6, 0.4, depth + 0.6), position: SIMD3(x, height + 0.2, z), color: dark, metallic: true, parent: root)
        addGlow(size: SIMD3(width + 0.25, 0.35, depth + 0.25), position: SIMD3(x, height - 0.9, z), color: accent, parent: details)
        addGlow(size: SIMD3(width * 0.7, 0.8, 0.16), position: SIMD3(x, height + 1.0, z - depth / 2 - 0.1), color: accent.withAlphaComponent(0.9), parent: details)
        addGlow(size: SIMD3(width * 0.3, 1.6, 0.12), position: SIMD3(x, 0.9, z - depth / 2 - 0.08), color: GameTheme.neonAmber, parent: details)
    }

    private func addTree(x: Float, z: Float, parent: Entity, details: Entity) {
        addBox(size: SIMD3(0.22, 2.2, 0.22), position: SIMD3(x, 1.1, z), color: UIColor(red: 0.12, green: 0.1, blue: 0.08, alpha: 1), metallic: false, parent: parent)
        let foliage = ModelEntity(mesh: sphereMesh(1.25), materials: [simpleMaterial(color: UIColor(red: 0.02, green: 0.22, blue: 0.12, alpha: 1), metallic: false)])
        foliage.position = SIMD3(x, 2.75, z)
        foliage.scale = SIMD3(1, 1.25, 1)
        parent.addChild(foliage)
        let leafGlow = ModelEntity(mesh: sphereMesh(0.5), materials: [unlitMaterial(color: UIColor(red: 0.1, green: 0.55, blue: 0.3, alpha: 0.55))])
        leafGlow.position = SIMD3(x + 0.4, 3.4, z - 0.3)
        details.addChild(leafGlow)
    }

    private func buildStuntYard(bx: Float, bz: Float, root: Entity, details: Entity) {
        addBox(size: SIMD3(23.4, 0.05, 23.4), position: SIMD3(bx, 0.03, bz), color: UIColor(red: 0.06, green: 0.06, blue: 0.1, alpha: 1), metallic: false, parent: root)
        let amber = GameTheme.neonAmber
        addGlow(size: SIMD3(23.6, 0.09, 0.25), position: SIMD3(bx, 0.09, bz - 11.6), color: amber, parent: details)
        addGlow(size: SIMD3(23.6, 0.09, 0.25), position: SIMD3(bx, 0.09, bz + 11.6), color: amber, parent: details)
        addGlow(size: SIMD3(0.25, 0.09, 23.6), position: SIMD3(bx - 11.6, 0.09, bz), color: amber, parent: details)
        addGlow(size: SIMD3(0.25, 0.09, 23.6), position: SIMD3(bx + 11.6, 0.09, bz), color: amber, parent: details)

        addBox(size: SIMD3(6.4, 2.6, 0.35), position: SIMD3(bx - 6, 5.2, bz - 10.5), color: UIColor(red: 0.03, green: 0.04, blue: 0.08, alpha: 1), metallic: true, parent: root)
        addGlow(size: SIMD3(6.0, 2.2, 0.12), position: SIMD3(bx - 6, 5.2, bz - 10.3), color: GameTheme.neonMagenta, parent: details)
        addBox(size: SIMD3(0.22, 3.9, 0.22), position: SIMD3(bx - 8.4, 1.95, bz - 10.5), color: UIColor(white: 0.1, alpha: 1), metallic: true, parent: root)
        addBox(size: SIMD3(0.22, 3.9, 0.22), position: SIMD3(bx - 3.6, 1.95, bz - 10.5), color: UIColor(white: 0.1, alpha: 1), metallic: true, parent: root)

        // neon chevrons pointing at the ramps
        for z in [bz - 8.6, bz + 8.4] {
            for i in 0..<3 {
                addGlow(size: SIMD3(3.0 - Float(i) * 0.7, 0.03, 0.32), position: SIMD3(bx, 0.07, z + Float(i) * 0.9), color: amber.withAlphaComponent(0.85), parent: details)
            }
        }
    }

    private func buildStreetDetails() {
        let dashColor = UIColor(red: 0.55, green: 0.48, blue: 0.18, alpha: 0.65)
        let crosswalk = UIColor(red: 0.72, green: 0.82, blue: 0.92, alpha: 0.36)
        let roads = WorldLayout.roads

        for rx in roads {
            for z in stride(from: Float(-80), through: 80, by: 10) {
                if roads.contains(where: { abs($0 - z) < 8 }) { continue }
                addGlow(size: SIMD3(0.16, 0.02, 3.4), position: SIMD3(rx, 0.012, z), color: dashColor)
            }
        }
        for rz in roads {
            for x in stride(from: Float(-80), through: 80, by: 10) {
                if roads.contains(where: { abs($0 - x) < 8 }) { continue }
                addGlow(size: SIMD3(3.4, 0.02, 0.16), position: SIMD3(x, 0.012, rz), color: dashColor)
            }
        }
        for rx in [-36 as Float, 0, 36] {
            for rz in [-36 as Float, 0, 36] {
                for side in [-7.8 as Float, 7.8] {
                    addGlow(size: SIMD3(11.2, 0.02, 0.5), position: SIMD3(rx, 0.014, rz + side), color: crosswalk)
                    addGlow(size: SIMD3(0.5, 0.02, 11.2), position: SIMD3(rx + side, 0.014, rz), color: crosswalk)
                }
            }
        }
    }

    // MARK: - Bridge

    private func buildBridge() {
        let chunk = makeChunk(x: 0, z: 110)
        let root = chunk.root
        let details = chunk.details
        let centerZ = (WorldLayout.bridgeStartZ + WorldLayout.bridgeEndZ) / 2
        let length = WorldLayout.bridgeEndZ - WorldLayout.bridgeStartZ
        addBox(size: SIMD3(WorldLayout.bridgeHalfWidth * 2, 0.28, length), position: SIMD3(0, -0.16, centerZ), color: UIColor(red: 0.05, green: 0.06, blue: 0.1, alpha: 1), metallic: true, parent: root)
        addBox(size: SIMD3(13.2, 0.08, length), position: SIMD3(0, -0.03, centerZ), color: UIColor(red: 0.055, green: 0.065, blue: 0.105, alpha: 1), metallic: true, parent: root)

        for x in [-WorldLayout.bridgeHalfWidth, WorldLayout.bridgeHalfWidth] {
            addGlow(size: SIMD3(0.22, 0.5, length), position: SIMD3(x, 0.45, centerZ), color: GameTheme.neonCyan, parent: root)
            addBox(size: SIMD3(0.45, 0.9, length), position: SIMD3(x + (x < 0 ? -0.3 : 0.3), 0.36, centerZ), color: UIColor(red: 0.06, green: 0.07, blue: 0.12, alpha: 1), metallic: true, parent: root)
        }

        for z in [Float(98), Float(120)] {
            for x in [-5.8 as Float, 5.8] {
                addBox(size: SIMD3(1.1, 26, 1.1), position: SIMD3(x, 12.6, z), color: UIColor(red: 0.045, green: 0.055, blue: 0.1, alpha: 1), metallic: true, parent: root)
                addGlow(size: SIMD3(0.9, 0.3, 0.9), position: SIMD3(x, 17.5, z), color: GameTheme.neonMagenta, parent: details)
            }
            addBox(size: SIMD3(13.6, 1.0, 1.1), position: SIMD3(0, 25.2, z), color: UIColor(red: 0.045, green: 0.055, blue: 0.1, alpha: 1), metallic: true, parent: root)
            addGlow(size: SIMD3(13.8, 0.22, 1.25), position: SIMD3(0, 25.9, z), color: GameTheme.neonCyan, parent: details)
            for side in [-1 as Float, 1] {
                for step in 1...4 {
                    let offset = Float(step) * 2.6
                    let deckZ = z + side * offset
                    addBeam(from: SIMD3(side * 5.8, 25.0, z), to: SIMD3(side * 6.9, 0.4, deckZ), thickness: 0.12, color: GameTheme.neonCyan.withAlphaComponent(0.75), glow: true, parent: details)
                }
            }
        }

        for z in stride(from: Float(88), through: 130, by: 7) {
            addGlow(size: SIMD3(0.14, 0.02, 2.6), position: SIMD3(0, 0.02, z), color: UIColor(red: 0.55, green: 0.48, blue: 0.18, alpha: 0.6), parent: root)
        }
    }

    // MARK: - Harbor

    private func buildHarbor() {
        addBox(size: SIMD3(700, 0.04, 520), position: SIMD3(0, WorldLayout.waterY, 200), color: UIColor(red: 0.012, green: 0.035, blue: 0.09, alpha: 1), metallic: false)
        addBox(size: SIMD3(176, 0.22, 104), position: SIMD3(0, -0.14, 186), color: UIColor(red: 0.06, green: 0.07, blue: 0.105, alpha: 1), metallic: false)
        addBox(size: SIMD3(168, 0.08, 12), position: SIMD3(0, -0.04, WorldLayout.boulevardZ), color: UIColor(red: 0.055, green: 0.065, blue: 0.105, alpha: 1), metallic: true)
        addBox(size: SIMD3(12, 0.08, 90), position: SIMD3(0, -0.04, 187), color: UIColor(red: 0.055, green: 0.065, blue: 0.105, alpha: 1), metallic: true)

        let dashColor = UIColor(red: 0.55, green: 0.48, blue: 0.18, alpha: 0.6)
        for x in stride(from: Float(-75), through: 75, by: 9) {
            if abs(x) < 9 { continue }
            addGlow(size: SIMD3(3.2, 0.02, 0.16), position: SIMD3(x, 0.012, WorldLayout.boulevardZ), color: dashColor)
        }
        for z in stride(from: Float(156), through: 226, by: 9) {
            addGlow(size: SIMD3(0.16, 0.02, 3.2), position: SIMD3(0, 0.012, z), color: dashColor)
        }

        let entryChunk = makeChunk(x: 0, z: 138)
        let leftChunk = makeChunk(x: -40, z: 180)
        let rightChunk = makeChunk(x: 40, z: 180)
        let leftSouthChunk = makeChunk(x: -40, z: 222)
        let rightSouthChunk = makeChunk(x: 40, z: 222)
        let shipChunk = makeChunk(x: 0, z: 252)

        // Harbor gate arch
        for x in [-9.2 as Float, 9.2] {
            addBox(size: SIMD3(1.3, 10, 1.3), position: SIMD3(x, 5, 138), color: UIColor(red: 0.045, green: 0.055, blue: 0.1, alpha: 1), metallic: true, parent: entryChunk.root)
            addGlow(size: SIMD3(0.5, 8.2, 0.5), position: SIMD3(x, 5, 138.75), color: GameTheme.neonCyan, parent: entryChunk.details)
        }
        addBox(size: SIMD3(20.4, 1.3, 1.4), position: SIMD3(0, 10.3, 138), color: UIColor(red: 0.045, green: 0.055, blue: 0.1, alpha: 1), metallic: true, parent: entryChunk.root)
        addGlow(size: SIMD3(18.6, 0.34, 1.6), position: SIMD3(0, 10.9, 138), color: GameTheme.neonMagenta, parent: entryChunk.details)
        for i in 0..<7 {
            let color = i % 2 == 0 ? GameTheme.neonCyan : GameTheme.neonMagenta
            addGlow(size: SIMD3(1.7, 1.4, 0.3), position: SIMD3(-6.3 + Float(i) * 2.1, 8.7, 137.2), color: color, parent: entryChunk.details)
        }

        buildWarehouse(x: -62, z: 160, width: 24, depth: 20, height: 9, chunk: leftChunk, accent: GameTheme.neonAmber)
        buildWarehouse(x: 62, z: 160, width: 24, depth: 20, height: 9, chunk: rightChunk, accent: GameTheme.neonCyan)
        buildWarehouse(x: -62, z: 214, width: 22, depth: 14, height: 7, chunk: leftSouthChunk, accent: GameTheme.neonMagenta)

        addContainerColumns(chunk: leftChunk, x: -20, zStart: 160, zEnd: 186, seed: 3)
        addContainerColumns(chunk: leftChunk, x: -44, zStart: 166, zEnd: 186, seed: 5)
        addContainerColumns(chunk: leftSouthChunk, x: -20, zStart: 199, zEnd: 225, seed: 7)
        addContainerColumns(chunk: leftSouthChunk, x: -44, zStart: 199, zEnd: 225, seed: 9)
        addContainerColumns(chunk: rightChunk, x: 20, zStart: 160, zEnd: 186, seed: 4)
        addContainerColumns(chunk: rightChunk, x: 44, zStart: 166, zEnd: 186, seed: 6)
        addContainerColumns(chunk: rightSouthChunk, x: 20, zStart: 199, zEnd: 225, seed: 8)
        addContainerColumns(chunk: rightSouthChunk, x: 44, zStart: 199, zEnd: 225, seed: 10)

        buildTank(x: 64, z: 184, chunk: rightChunk)
        buildTank(x: 64, z: 198, chunk: rightSouthChunk)
        buildTank(x: 76, z: 191, chunk: rightSouthChunk)

        buildCrane(x: -52, z: 228, chunk: leftSouthChunk)
        buildCrane(x: 52, z: 228, chunk: rightSouthChunk)

        buildLighthouse(x: -79, z: 228, chunk: leftSouthChunk)

        buildShip(chunk: shipChunk)
    }

    private func buildWarehouse(x: Float, z: Float, width: Float, depth: Float, height: Float, chunk: CityChunk, accent: UIColor) {
        let dark = UIColor(red: 0.045, green: 0.055, blue: 0.1, alpha: 1)
        addBox(size: SIMD3(width, height, depth), position: SIMD3(x, height / 2, z), color: dark, metallic: true, parent: chunk.root)
        addBox(size: SIMD3(width + 0.8, 0.45, depth + 0.8), position: SIMD3(x, height + 0.22, z), color: dark, metallic: true, parent: chunk.root)
        let frontZ = z - depth / 2 - 0.12
        for i in 0..<5 {
            addGlow(size: SIMD3(0.14, height * 0.7, 0.14), position: SIMD3(x - width * 0.36 + Float(i) * width * 0.18, height * 0.44, frontZ), color: accent.withAlphaComponent(0.55), parent: chunk.details)
        }
        addGlow(size: SIMD3(width * 0.34, height * 0.56, 0.14), position: SIMD3(x, height * 0.42, frontZ), color: GameTheme.neonAmber, parent: chunk.details)
        addGlow(size: SIMD3(width * 0.7, 0.6, 0.18), position: SIMD3(x, height - 1.1, frontZ), color: accent, parent: chunk.details)
        collisionBoxes.append(CollisionBox(x: x, z: z, halfWidth: width / 2, halfDepth: depth / 2))
    }

    private func addContainerColumns(chunk: CityChunk, x: Float, zStart: Float, zEnd: Float, seed: Int) {
        var rng = SeededRandom(state: UInt32(0xC047A100) &+ UInt32(seed * 97))
        var z = zStart
        while z <= zEnd {
            let stack = 1 + rng.int(3)
            for level in 0..<stack {
                let color = containerColors[rng.int(containerColors.count)]
                let y = 1.35 + Float(level) * 2.65
                addBox(size: SIMD3(2.5, 2.55, 12.4), position: SIMD3(x, y, z), color: color, metallic: false, parent: chunk.root)
                if level == stack - 1 {
                    addGlow(size: SIMD3(2.56, 0.16, 12.46), position: SIMD3(x, y + 1.2, z), color: color.withAlphaComponent(0.75), parent: chunk.details)
                }
            }
            collisionBoxes.append(CollisionBox(x: x, z: z, halfWidth: 1.3, halfDepth: 6.3))
            z += 13
        }
    }

    private func buildTank(x: Float, z: Float, chunk: CityChunk) {
        let shell = ModelEntity(mesh: cylinderMesh(radius: 4.3, height: 8.0), materials: [simpleMaterial(color: UIColor(red: 0.2, green: 0.23, blue: 0.3, alpha: 1), metallic: true)])
        shell.position = SIMD3(x, 4.0, z)
        chunk.root.addChild(shell)
        let top = ModelEntity(mesh: cylinderMesh(radius: 3.4, height: 0.5), materials: [simpleMaterial(color: UIColor(red: 0.16, green: 0.18, blue: 0.24, alpha: 1), metallic: true)])
        top.position = SIMD3(x, 8.15, z)
        chunk.root.addChild(top)
        for y in [3.0 as Float, 6.0] {
            let ring = ModelEntity(mesh: cylinderMesh(radius: 4.45, height: 0.22), materials: [unlitMaterial(color: GameTheme.neonAmber)])
            ring.position = SIMD3(x, y, z)
            chunk.details.addChild(ring)
        }
        collisionBoxes.append(CollisionBox(x: x, z: z, halfWidth: 4.2, halfDepth: 4.2))
    }

    private func buildCrane(x: Float, z: Float, chunk: CityChunk) {
        let dark = UIColor(red: 0.08, green: 0.35, blue: 0.42, alpha: 1)
        let legPositions: [SIMD2<Float>] = [SIMD2(-3.4, -3), SIMD2(3.4, -3), SIMD2(-3.4, 3), SIMD2(3.4, 3)]
        for leg in legPositions {
            addBox(size: SIMD3(0.8, 22, 0.8), position: SIMD3(x + leg.x, 11, z + leg.y), color: dark, metallic: true, parent: chunk.root)
        }
        for dz in [-3 as Float, 3] {
            addBox(size: SIMD3(8.2, 0.75, 0.75), position: SIMD3(x, 22.2, z + dz), color: dark, metallic: true, parent: chunk.root)
        }
        for dx in [-3.4 as Float, 3.4] {
            addBox(size: SIMD3(0.75, 0.75, 7.0), position: SIMD3(x + dx, 22.2, z), color: dark, metallic: true, parent: chunk.root)
        }
        addBox(size: SIMD3(1.6, 1.0, 26), position: SIMD3(x, 22.6, z + 11.5), color: dark, metallic: true, parent: chunk.root)
        addGlow(size: SIMD3(0.3, 0.25, 24), position: SIMD3(x, 23.3, z + 11.5), color: GameTheme.neonAmber, parent: chunk.details)
        addBox(size: SIMD3(2.6, 0.5, 2.6), position: SIMD3(x, 11.5, z + 16), color: UIColor(white: 0.15, alpha: 1), metallic: true, parent: chunk.details)
        addBeam(from: SIMD3(x - 0.9, 22.2, z + 16), to: SIMD3(x - 1.0, 11.8, z + 16), thickness: 0.12, color: GameTheme.neonCyan.withAlphaComponent(0.8), glow: true, parent: chunk.details)
        addBeam(from: SIMD3(x + 0.9, 22.2, z + 16), to: SIMD3(x + 1.0, 11.8, z + 16), thickness: 0.12, color: GameTheme.neonCyan.withAlphaComponent(0.8), glow: true, parent: chunk.details)
        addGlowSphere(radius: 0.34, position: SIMD3(x, 23.7, z + 24.2), color: UIColor(red: 1, green: 0.15, blue: 0.2, alpha: 1), parent: chunk.details)
        addGlowSphere(radius: 0.3, position: SIMD3(x, 23.4, z - 0.5), color: UIColor(red: 1, green: 0.15, blue: 0.2, alpha: 1), parent: chunk.details)
    }

    private func buildLighthouse(x: Float, z: Float, chunk: CityChunk) {
        let base = ModelEntity(mesh: cylinderMesh(radius: 3.6, height: 1.2), materials: [simpleMaterial(color: UIColor(red: 0.14, green: 0.16, blue: 0.22, alpha: 1), metallic: true)])
        base.position = SIMD3(x, 0.6, z)
        chunk.root.addChild(base)
        let body = ModelEntity(mesh: cylinderMesh(radius: 2.7, height: 13.4), materials: [simpleMaterial(color: UIColor(red: 0.72, green: 0.74, blue: 0.8, alpha: 1), metallic: false)])
        body.position = SIMD3(x, 7.7, z)
        chunk.root.addChild(body)
        for y in [4.0 as Float, 7.5, 11.0] {
            let band = ModelEntity(mesh: cylinderMesh(radius: 2.82, height: 1.1), materials: [unlitMaterial(color: GameTheme.neonMagenta)])
            band.position = SIMD3(x, y, z)
            chunk.details.addChild(band)
        }
        let gallery = ModelEntity(mesh: cylinderMesh(radius: 3.3, height: 0.45), materials: [simpleMaterial(color: UIColor(red: 0.1, green: 0.12, blue: 0.18, alpha: 1), metallic: true)])
        gallery.position = SIMD3(x, 14.6, z)
        chunk.root.addChild(gallery)
        let lamp = ModelEntity(mesh: sphereMesh(1.55), materials: [unlitMaterial(color: UIColor(red: 1, green: 0.95, blue: 0.7, alpha: 1))])
        lamp.position = SIMD3(x, 15.9, z)
        chunk.details.addChild(lamp)
        let roof = ModelEntity(mesh: coneMesh(radius: 2.0, height: 2.0), materials: [simpleMaterial(color: UIColor(red: 0.1, green: 0.12, blue: 0.18, alpha: 1), metallic: true)])
        roof.position = SIMD3(x, 17.9, z)
        chunk.root.addChild(roof)

        let beamRoot = Entity()
        beamRoot.position = SIMD3(x, 15.9, z)
        let beamGeo = boxMesh(size: SIMD3(26, 0.5, 1.0))
        let beamMat = unlitMaterial(color: UIColor(red: 1, green: 0.95, blue: 0.7, alpha: 0.30))
        for sign in [-1 as Float, 1] {
            let beam = ModelEntity(mesh: beamGeo, materials: [beamMat])
            beam.position = SIMD3(sign * 13, 0, 0)
            beamRoot.addChild(beam)
        }
        chunk.details.addChild(beamRoot)
        lighthouseBeams.append(beamRoot)
        collisionBoxes.append(CollisionBox(x: x, z: z, halfWidth: 3.4, halfDepth: 3.4))
    }

    private func buildShip(chunk: CityChunk) {
        let cx: Float = 4
        let cz: Float = 252
        let hullColor = UIColor(red: 0.06, green: 0.08, blue: 0.14, alpha: 1)
        addBox(size: SIMD3(56, 5.0, 11.6), position: SIMD3(cx, 0.1, cz), color: hullColor, metallic: true, parent: chunk.root)
        let bow = addBox(size: SIMD3(10, 4.4, 9.4), position: SIMD3(cx - 31, 0.2, cz), color: hullColor, metallic: true, parent: chunk.root)
        bow.orientation = simd_quatf(angle: 0.5, axis: SIMD3(0, 1, 0))
        addBox(size: SIMD3(54, 0.35, 11.2), position: SIMD3(cx, 2.75, cz), color: UIColor(red: 0.1, green: 0.11, blue: 0.15, alpha: 1), metallic: true, parent: chunk.root)

        let frontZ = cz - 5.9
        addGlow(size: SIMD3(46, 0.3, 0.14), position: SIMD3(cx, 1.5, frontZ), color: GameTheme.neonCyan.withAlphaComponent(0.8), parent: chunk.details)
        addGlow(size: SIMD3(46, 0.18, 0.14), position: SIMD3(cx, 2.05, frontZ), color: GameTheme.neonMagenta.withAlphaComponent(0.7), parent: chunk.details)

        var rng = SeededRandom(state: 0x5419F00D)
        for i in 0..<9 {
            let rowX = cx - 24 + Float(i % 5) * 8.2
            let rowZ = cz + Float(i % 3 - 1) * 3.3
            let stack = 1 + (i % 2) + (rng.next() < 0.4 ? 1 : 0)
            for level in 0..<stack {
                let color = containerColors[rng.int(containerColors.count)]
                addBox(size: SIMD3(7.0, 2.3, 2.6), position: SIMD3(rowX, 4.15 + Float(level) * 2.4, rowZ), color: color, metallic: false, parent: chunk.root)
            }
        }

        addBox(size: SIMD3(8, 9.5, 9.0), position: SIMD3(cx + 22, 7.0, cz), color: UIColor(red: 0.72, green: 0.74, blue: 0.8, alpha: 1), metallic: false, parent: chunk.root)
        for level in 0..<3 {
            addGlow(size: SIMD3(0.18, 0.5, 7.6), position: SIMD3(cx + 17.92, 4.4 + Float(level) * 2.4, cz), color: UIColor(red: 1, green: 0.85, blue: 0.5, alpha: 1), parent: chunk.details)
        }
        addBox(size: SIMD3(5.6, 0.4, 8.4), position: SIMD3(cx + 22, 11.9, cz), color: UIColor(red: 0.1, green: 0.11, blue: 0.15, alpha: 1), metallic: true, parent: chunk.root)
        let funnel = ModelEntity(mesh: cylinderMesh(radius: 1.3, height: 4.2), materials: [simpleMaterial(color: UIColor(red: 0.7, green: 0.25, blue: 0.15, alpha: 1), metallic: true)])
        funnel.position = SIMD3(cx + 24, 13.5, cz)
        chunk.root.addChild(funnel)
        let funnelBand = ModelEntity(mesh: cylinderMesh(radius: 1.34, height: 0.5), materials: [unlitMaterial(color: GameTheme.neonCyan)])
        funnelBand.position = SIMD3(cx + 24, 14.2, cz)
        chunk.details.addChild(funnelBand)
        addBox(size: SIMD3(0.12, 6, 0.12), position: SIMD3(cx + 21, 15, cz), color: UIColor(white: 0.2, alpha: 1), metallic: true, parent: chunk.details)
        addGlowSphere(radius: 0.3, position: SIMD3(cx + 21, 18.2, cz), color: UIColor(red: 1, green: 0.2, blue: 0.22, alpha: 1), parent: chunk.details)
        addGlow(size: SIMD3(1.6, 0.16, 0.2), position: SIMD3(cx - 36.6, 2.6, cz), color: GameTheme.neonAmber, parent: chunk.details)

        let reflectionColors = [GameTheme.neonCyan, GameTheme.neonMagenta, GameTheme.neonAmber, UIColor(red: 1, green: 0.9, blue: 0.6, alpha: 0.7)]
        for i in 0..<12 {
            let x = cx - 28 + Float(i) * 5.2
            let len = rng.range(2.5, 6.0)
            let color = reflectionColors[i % reflectionColors.count].withAlphaComponent(0.42)
            addGlow(size: SIMD3(1.0 + rng.next() * 0.6, 0.02, len), position: SIMD3(x, WorldLayout.waterY + 0.035, cz - 9 - len * 0.5), color: color, parent: chunk.details)
        }
        for i in 0..<10 {
            let x = -70 + Float(i) * 15
            let len = rng.range(2.0, 5.0)
            let color = reflectionColors[i % reflectionColors.count].withAlphaComponent(0.3)
            addGlow(size: SIMD3(0.9, 0.02, len), position: SIMD3(x, WorldLayout.waterY + 0.035, 241 + len * 0.5), color: color, parent: chunk.details)
        }
    }

    // MARK: - Barriers and ramps

    private func buildBarriers() {
        let railColor = GameTheme.neonViolet
        let limit = WorldLayout.cityLimit
        let lip = WorldLayout.bridgeDriveLimit + 0.6
        let harborEnd = WorldLayout.harborDriveEndZ + 0.7
        let hLimit = WorldLayout.harborLimitX
        addBarrier(from: SIMD3(-limit, 0, -limit), to: SIMD3(limit, 0, -limit), color: railColor)
        addBarrier(from: SIMD3(-limit, 0, -limit), to: SIMD3(-limit, 0, WorldLayout.bridgeStartZ), color: railColor)
        addBarrier(from: SIMD3(limit, 0, -limit), to: SIMD3(limit, 0, WorldLayout.bridgeStartZ), color: railColor)
        addBarrier(from: SIMD3(lip, 0, WorldLayout.bridgeStartZ), to: SIMD3(limit, 0, WorldLayout.bridgeStartZ), color: railColor)
        addBarrier(from: SIMD3(-limit, 0, WorldLayout.bridgeStartZ), to: SIMD3(-lip, 0, WorldLayout.bridgeStartZ), color: railColor)
        addBarrier(from: SIMD3(-hLimit, 0, WorldLayout.harborStartZ), to: SIMD3(-lip, 0, WorldLayout.harborStartZ), color: railColor)
        addBarrier(from: SIMD3(lip, 0, WorldLayout.harborStartZ), to: SIMD3(hLimit, 0, WorldLayout.harborStartZ), color: railColor)
        addBarrier(from: SIMD3(-hLimit, 0, WorldLayout.harborStartZ), to: SIMD3(-hLimit, 0, harborEnd), color: railColor)
        addBarrier(from: SIMD3(hLimit, 0, WorldLayout.harborStartZ), to: SIMD3(hLimit, 0, harborEnd), color: railColor)
        addBarrier(from: SIMD3(-hLimit, 0, harborEnd), to: SIMD3(hLimit, 0, harborEnd), color: railColor)
    }

    private func addBarrier(from a: SIMD3<Float>, to b: SIMD3<Float>, color: UIColor) {
        let delta = b - a
        guard simd_length(delta) > 0.1 else { return }
        let mid = (a + b) / 2
        addBox(size: SIMD3(abs(delta.x) + 0.5, 0.8, abs(delta.z) + 0.5), position: SIMD3(mid.x, 0.32, mid.z), color: UIColor(red: 0.05, green: 0.055, blue: 0.1, alpha: 1), metallic: true)
        addGlow(size: SIMD3(max(abs(delta.x), 0.25), 0.16, max(abs(delta.z), 0.25)), position: SIMD3(mid.x, 0.78, mid.z), color: color.withAlphaComponent(0.85))
    }

    private func buildRamps() {
        let angle: Float = 0.27
        for ramp in WorldLayout.ramps {
            let rampRoot = Entity()
            rampRoot.position = SIMD3(ramp.x, 0, ramp.y)
            world.addChild(rampRoot)
            let surface = ModelEntity(mesh: boxMesh(size: SIMD3(5.4, 0.22, 9.0)), materials: [simpleMaterial(color: UIColor(red: 0.12, green: 0.14, blue: 0.2, alpha: 1), metallic: true)])
            surface.position = SIMD3(0, 1.15, 0)
            surface.orientation = simd_quatf(angle: angle, axis: SIMD3(1, 0, 0))
            rampRoot.addChild(surface)
            let topGlow = ModelEntity(mesh: boxMesh(size: SIMD3(5.6, 0.08, 0.28)), materials: [unlitMaterial(color: GameTheme.neonAmber)])
            topGlow.position = SIMD3(0, 2.36, -4.24)
            rampRoot.addChild(topGlow)
            let midGlow = ModelEntity(mesh: boxMesh(size: SIMD3(5.6, 0.08, 0.28)), materials: [unlitMaterial(color: GameTheme.neonAmber.withAlphaComponent(0.8))])
            midGlow.position = SIMD3(0, 1.5, -1.7)
            midGlow.orientation = simd_quatf(angle: angle, axis: SIMD3(1, 0, 0))
            rampRoot.addChild(midGlow)
            for side in [-2.75 as Float, 2.75] {
                let rail = Entity()
                rail.position = SIMD3(side, 0, 0)
                let bar = ModelEntity(mesh: boxMesh(size: SIMD3(0.14, 0.14, 9.0)), materials: [unlitMaterial(color: GameTheme.neonCyan.withAlphaComponent(0.8))])
                bar.position = SIMD3(0, 1.2, 0)
                bar.orientation = simd_quatf(angle: angle, axis: SIMD3(1, 0, 0))
                rail.addChild(bar)
                rampRoot.addChild(rail)
            }
        }
    }

    // MARK: - Hero car

    private func buildCar() {
        let carbon = UIColor(red: 0.06, green: 0.07, blue: 0.1, alpha: 1)
        let glass = UIColor(red: 0.02, green: 0.035, blue: 0.06, alpha: 1)
        let paint = GameTheme.paints[0]

        addBox(size: SIMD3(1.92, 0.24, 4.4), position: SIMD3(0, 0.36, 0), color: carbon, metallic: true, parent: car)
        addBox(size: SIMD3(1.9, 0.3, 4.2), position: SIMD3(0, 0.56, 0), color: carbon, metallic: true, parent: car)
        carPaintParts.append(addBox(size: SIMD3(1.86, 0.42, 3.75), position: SIMD3(0, 0.84, 0), color: paint, metallic: true, parent: car))
        carPaintParts.append(addBox(size: SIMD3(1.7, 0.14, 1.05), position: SIMD3(0, 1.06, -1.3), color: paint, metallic: true, parent: car))
        carPaintParts.append(addBox(size: SIMD3(1.52, 0.5, 1.85), position: SIMD3(0, 1.28, 0.2), color: paint, metallic: true, parent: car))
        addBox(size: SIMD3(1.4, 0.42, 0.06), position: SIMD3(0, 1.28, -0.76), color: glass, metallic: true, parent: car)
        addBox(size: SIMD3(1.38, 0.4, 0.06), position: SIMD3(0, 1.28, 1.16), color: glass, metallic: true, parent: car)
        for sx in [-0.77 as Float, 0.77] {
            addBox(size: SIMD3(0.06, 0.36, 1.45), position: SIMD3(sx, 1.3, 0.2), color: glass, metallic: true, parent: car)
        }
        carPaintParts.append(addBox(size: SIMD3(1.42, 0.07, 1.5), position: SIMD3(0, 1.56, 0.25), color: paint, metallic: true, parent: car))
        addGlow(size: SIMD3(1.12, 0.035, 0.9), position: SIMD3(0, 1.6, 0.3), color: GameTheme.neonCyan.withAlphaComponent(0.9), parent: car)

        addBox(size: SIMD3(1.92, 0.22, 0.4), position: SIMD3(0, 0.5, -2.08), color: carbon, metallic: true, parent: car)
        addBox(size: SIMD3(1.98, 0.07, 0.5), position: SIMD3(0, 0.3, -2.12), color: carbon, metallic: true, parent: car)
        addBox(size: SIMD3(1.05, 0.2, 0.07), position: SIMD3(0, 0.62, -2.16), color: carbon, metallic: true, parent: car)
        addBox(size: SIMD3(1.9, 0.22, 0.36), position: SIMD3(0, 0.42, 2.05), color: carbon, metallic: true, parent: car)
        for sx in [-0.96 as Float, 0.96] {
            addBox(size: SIMD3(0.1, 0.2, 2.5), position: SIMD3(sx, 0.34, 0), color: carbon, metallic: true, parent: car)
        }

        for sx in [-0.62 as Float, 0.62] {
            addGlow(size: SIMD3(0.5, 0.08, 0.06), position: SIMD3(sx, 0.86, -2.13), color: UIColor(red: 0.72, green: 0.94, blue: 1, alpha: 1), parent: car)
            addGlow(size: SIMD3(0.5, 0.08, 0.06), position: SIMD3(sx, 0.88, 2.1), color: UIColor(red: 1, green: 0.08, blue: 0.14, alpha: 1), parent: car)
            let mirror = addBox(size: SIMD3(0.22, 0.1, 0.14), position: SIMD3(sx < 0 ? -1.04 : 1.04, 1.12, -0.78), color: paint, metallic: true, parent: car)
            carPaintParts.append(mirror)
            addBox(size: SIMD3(0.08, 0.34, 0.18), position: SIMD3(sx, 1.14, 2.0), color: carbon, metallic: true, parent: car)
        }
        addGlow(size: SIMD3(1.3, 0.03, 0.04), position: SIMD3(0, 0.76, -2.15), color: UIColor(red: 0.6, green: 0.9, blue: 1, alpha: 0.8), parent: car)
        addGlow(size: SIMD3(1.3, 0.05, 0.05), position: SIMD3(0, 0.86, 2.12), color: UIColor(red: 1, green: 0.08, blue: 0.14, alpha: 0.9), parent: car)
        carPaintParts.append(addBox(size: SIMD3(1.78, 0.07, 0.44), position: SIMD3(0, 1.34, 2.02), color: paint, metallic: true, parent: car))

        // exhaust pipes and nitro flames
        for sx in [-0.45 as Float, 0.45] {
            let pipe = ModelEntity(mesh: cylinderMesh(radius: 0.075, height: 0.34), materials: [simpleMaterial(color: UIColor(white: 0.22, alpha: 1), metallic: true)])
            pipe.position = SIMD3(sx, 0.42, 2.22)
            pipe.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3(1, 0, 0))
            car.addChild(pipe)
            let flame = ModelEntity(mesh: coneMesh(radius: 0.17, height: 1.6), materials: [unlitMaterial(color: UIColor(red: 0.4, green: 0.75, blue: 1, alpha: 0.85))])
            flame.position = SIMD3(sx, 0.42, 3.1)
            flame.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3(1, 0, 0))
            flame.isEnabled = false
            car.addChild(flame)
            nitroFlames.append(flame)
        }

        let glow = addGlow(size: SIMD3(1.6, 0.03, 3.5), position: SIMD3(0, 0.09, 0), color: paint.withAlphaComponent(0.5), parent: car)
        underglow = glow

        for wx in [-0.9 as Float, 0.9] {
            for wz in [-1.42 as Float, 1.42] {
                let wheelRoot = Entity()
                wheelRoot.position = SIMD3(wx, 0.38, wz)
                let tire = ModelEntity(mesh: cylinderMesh(radius: 0.37, height: 0.3), materials: [simpleMaterial(color: UIColor(white: 0.03, alpha: 1), metallic: true)])
                tire.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3(0, 0, 1))
                wheelRoot.addChild(tire)
                let rim = ModelEntity(mesh: cylinderMesh(radius: 0.23, height: 0.315), materials: [unlitMaterial(color: GameTheme.neonCyan.withAlphaComponent(0.85))])
                rim.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3(0, 0, 1))
                wheelRoot.addChild(rim)
                let hub = ModelEntity(mesh: boxMesh(size: SIMD3(0.4, 0.46, 0.05)), materials: [simpleMaterial(color: UIColor(white: 0.55, alpha: 1), metallic: true)])
                wheelRoot.addChild(hub)
                car.addChild(wheelRoot)
                wheels.append(wheelRoot)
            }
        }

        world.addChild(car)
    }

    private func applyPaintIfNeeded(force: Bool = false) {
        guard force || lastPaintIndex != simulation.paintIndex else { return }
        lastPaintIndex = simulation.paintIndex
        let paint = GameTheme.paints[min(max(simulation.paintIndex, 0), GameTheme.paints.count - 1)]
        let material = simpleMaterial(color: paint, metallic: true)
        for part in carPaintParts {
            part.model?.materials = [material]
        }
        underglow?.model?.materials = [unlitMaterial(color: paint.withAlphaComponent(0.5))]
    }

    // MARK: - Race gates

    private func buildGates() {
        let dim = GameTheme.neonViolet.withAlphaComponent(0.5)
        for (index, gate) in WorldLayout.raceGates.enumerated() {
            var glows: [ModelEntity] = []
            let postPositions: [SIMD3<Float>]
            if gate.vertical {
                postPositions = [SIMD3(gate.x - 7.3, 0, gate.z), SIMD3(gate.x + 7.3, 0, gate.z)]
            } else {
                postPositions = [SIMD3(gate.x, 0, gate.z - 7.3), SIMD3(gate.x, 0, gate.z + 7.3)]
            }
            for pos in postPositions {
                addBox(size: SIMD3(0.5, 7.2, 0.5), position: SIMD3(pos.x, 3.6, pos.z), color: UIColor(red: 0.05, green: 0.06, blue: 0.1, alpha: 1), metallic: true)
                glows.append(addGlow(size: SIMD3(0.16, 6.4, 0.16), position: SIMD3(pos.x, 3.6, pos.z), color: dim))
            }
            let beam = addGlow(size: gate.vertical ? SIMD3(15.4, 0.5, 0.5) : SIMD3(0.5, 0.5, 15.4), position: SIMD3(gate.x, 7.4, gate.z), color: dim)
            glows.append(beam)
            let underline = addGlow(size: gate.vertical ? SIMD3(14.6, 0.16, 0.2) : SIMD3(0.2, 0.16, 14.6), position: SIMD3(gate.x, 6.9, gate.z), color: dim)
            glows.append(underline)
            gateVisuals.append(GateVisual(glows: glows, x: gate.x, z: gate.z, vertical: gate.vertical, isFinish: index == 0))
        }
        let beacon = addGlow(size: SIMD3(0.9, 12, 0.9), position: SIMD3(0, 6, 0), color: GameTheme.neonCyan.withAlphaComponent(0.2))
        beacon.isEnabled = false
        gateBeacon = beacon
    }

    private func updateGateHighlight(force: Bool = false) {
        let active = simulation.isRacing ? simulation.nextGateNumber : -1
        guard force || active != lastHighlightedGate else { return }
        lastHighlightedGate = active
        for (index, gate) in gateVisuals.enumerated() {
            let isNext = index == active
            let color: UIColor
            if isNext {
                color = gate.isFinish ? GameTheme.neonAmber : GameTheme.neonCyan
            } else {
                color = GameTheme.neonViolet.withAlphaComponent(0.5)
            }
            let material = unlitMaterial(color: color)
            for glow in gate.glows {
                glow.model?.materials = [material]
            }
        }
        if let gateBeacon {
            if active >= 0 && active < gateVisuals.count {
                let gate = gateVisuals[active]
                gateBeacon.isEnabled = true
                gateBeacon.position = SIMD3(gate.x, 6, gate.z)
                gateBeacon.model?.materials = [unlitMaterial(color: (gate.isFinish ? GameTheme.neonAmber : GameTheme.neonCyan).withAlphaComponent(0.2))]
            } else {
                gateBeacon.isEnabled = false
            }
        }
    }

    // MARK: - Traffic

    private func buildTraffic() {
        for state in simulation.traffic {
            let color: UIColor
            if state.kind == 1 {
                color = GameTheme.taxiYellow
            } else {
                color = GameTheme.trafficColors[state.colorIndex % GameTheme.trafficColors.count]
            }
            let root = buildTrafficCar(kind: state.kind, color: color)
            root.isEnabled = false
            world.addChild(root)
            trafficVisuals.append(root)
        }
    }

    private func buildTrafficCar(kind: Int, color: UIColor) -> Entity {
        let root = Entity()
        let darkGlass = UIColor(red: 0.03, green: 0.045, blue: 0.07, alpha: 1)
        let spec = WorldLayout.trafficKinds[kind]
        let length = spec.length
        let width = spec.width
        let halfL = length / 2

        switch kind {
        case 0:
            addBox(size: SIMD3(width, 0.42, length), position: SIMD3(0, 0.55, 0), color: color, metallic: true, parent: root)
            addBox(size: SIMD3(width * 0.82, 0.34, length * 0.45), position: SIMD3(0, 0.9, 0.1), color: darkGlass, metallic: true, parent: root)
            addBox(size: SIMD3(width * 0.9, 0.08, 0.34), position: SIMD3(0, 0.98, halfL - 0.2), color: color, metallic: true, parent: root)
        case 1:
            addBox(size: SIMD3(width, 0.5, length), position: SIMD3(0, 0.6, 0), color: color, metallic: true, parent: root)
            addBox(size: SIMD3(width * 0.8, 0.44, length * 0.45), position: SIMD3(0, 1.0, 0.1), color: darkGlass, metallic: true, parent: root)
            addBox(size: SIMD3(width * 0.74, 0.07, length * 0.4), position: SIMD3(0, 1.26, 0.14), color: color, metallic: true, parent: root)
            addGlow(size: SIMD3(0.5, 0.2, 0.26), position: SIMD3(0, 1.4, 0.1), color: GameTheme.neonAmber, parent: root)
        case 2:
            addBox(size: SIMD3(width, 0.7, length), position: SIMD3(0, 0.7, 0), color: color, metallic: true, parent: root)
            addBox(size: SIMD3(width, 0.72, length * 0.74), position: SIMD3(0, 1.36, 0.3), color: color, metallic: true, parent: root)
            addBox(size: SIMD3(width * 0.92, 0.42, length * 0.3), position: SIMD3(0, 1.3, -length * 0.2), color: darkGlass, metallic: true, parent: root)
            addBox(size: SIMD3(width * 0.86, 0.36, 0.06), position: SIMD3(0, 1.3, -halfL + 0.05), color: darkGlass, metallic: true, parent: root)
        case 3:
            addBox(size: SIMD3(width, 0.55, length), position: SIMD3(0, 0.62, 0), color: color, metallic: true, parent: root)
            addBox(size: SIMD3(width * 0.86, 0.56, length * 0.38), position: SIMD3(0, 1.12, -length * 0.12), color: color, metallic: true, parent: root)
            addBox(size: SIMD3(width * 0.78, 0.34, length * 0.18), position: SIMD3(0, 1.2, -length * 0.2), color: darkGlass, metallic: true, parent: root)
            addBox(size: SIMD3(width * 0.86, 0.1, length * 0.36), position: SIMD3(0, 0.95, length * 0.28), color: darkGlass, metallic: true, parent: root)
        case 4:
            addBox(size: SIMD3(width, 2.2, length), position: SIMD3(0, 1.4, 0), color: color, metallic: true, parent: root)
            addBox(size: SIMD3(width * 0.94, 0.6, length * 0.92), position: SIMD3(0, 2.0, 0), color: darkGlass, metallic: true, parent: root)
            addGlow(size: SIMD3(width * 0.8, 0.18, length * 0.9), position: SIMD3(0, 2.32, 0), color: color.withAlphaComponent(0.85), parent: root)
        default:
            addBox(size: SIMD3(width, 1.6, length * 0.3), position: SIMD3(0, 1.25, -length * 0.35), color: color, metallic: true, parent: root)
            addBox(size: SIMD3(width * 0.9, 0.5, length * 0.2), position: SIMD3(0, 1.55, -length * 0.42), color: darkGlass, metallic: true, parent: root)
            addBox(size: SIMD3(width, 2.6, length * 0.66), position: SIMD3(0, 1.75, length * 0.17), color: UIColor(red: 0.75, green: 0.78, blue: 0.84, alpha: 1), metallic: false, parent: root)
            addGlow(size: SIMD3(0.16, 0.18, length * 0.6), position: SIMD3(0, 2.3, length * 0.17), color: GameTheme.neonAmber.withAlphaComponent(0.8), parent: root)
        }

        let lightY: Float = (kind == 4 || kind == 5) ? 0.95 : 0.74
        addGlow(size: SIMD3(width * 0.72, 0.1, 0.08), position: SIMD3(0, lightY, -halfL - 0.02), color: UIColor(red: 0.72, green: 0.92, blue: 1, alpha: 1), parent: root)
        addGlow(size: SIMD3(width * 0.72, 0.1, 0.08), position: SIMD3(0, lightY + 0.04, halfL + 0.02), color: UIColor(red: 1, green: 0.1, blue: 0.14, alpha: 1), parent: root)
        for wz in [-halfL * 0.55, halfL * 0.55] {
            addBox(size: SIMD3(width * 1.0, 0.58, 0.55), position: SIMD3(0, 0.32, wz), color: UIColor(white: 0.02, alpha: 1), metallic: true, parent: root)
        }
        return root
    }

    // MARK: - Props and pedestrians

    private func buildProps() {
        for state in simulation.props {
            let root = buildProp(kind: state.kind, yaw: state.homeYaw)
            root.isEnabled = false
            world.addChild(root)
            propVisuals.append(root)
        }
    }

    private func buildProp(kind: Int, yaw: Float) -> Entity {
        let root = Entity()
        switch PropKind(rawValue: kind) ?? .cone {
        case .lamp:
            addBox(size: SIMD3(0.16, 4.6, 0.16), position: SIMD3(0, 2.3, 0), color: UIColor(red: 0.09, green: 0.1, blue: 0.14, alpha: 1), metallic: true, parent: root)
            addBox(size: SIMD3(0.16, 0.16, 1.2), position: SIMD3(0, 4.6, -0.5), color: UIColor(red: 0.09, green: 0.1, blue: 0.14, alpha: 1), metallic: true, parent: root)
            addGlow(size: SIMD3(0.5, 0.16, 0.7), position: SIMD3(0, 4.48, -1.0), color: GameTheme.neonAmber, parent: root)
            addGlow(size: SIMD3(0.1, 1.2, 0.1), position: SIMD3(0, 1.2, 0), color: GameTheme.neonCyan.withAlphaComponent(0.6), parent: root)
        case .cone:
            let cone = ModelEntity(mesh: coneMesh(radius: 0.32, height: 0.85), materials: [simpleMaterial(color: UIColor(red: 0.95, green: 0.35, blue: 0.08, alpha: 1), metallic: false)])
            cone.position = SIMD3(0, 0.45, 0)
            root.addChild(cone)
            addGlow(size: SIMD3(0.38, 0.08, 0.38), position: SIMD3(0, 0.5, 0), color: UIColor(white: 0.9, alpha: 0.85), parent: root)
        case .bin:
            addBox(size: SIMD3(0.62, 0.95, 0.62), position: SIMD3(0, 0.48, 0), color: UIColor(red: 0.1, green: 0.16, blue: 0.14, alpha: 1), metallic: true, parent: root)
            addBox(size: SIMD3(0.7, 0.1, 0.7), position: SIMD3(0, 0.99, 0), color: UIColor(red: 0.08, green: 0.12, blue: 0.11, alpha: 1), metallic: true, parent: root)
            addGlow(size: SIMD3(0.4, 0.08, 0.4), position: SIMD3(0, 1.05, 0), color: GameTheme.neonGreen.withAlphaComponent(0.8), parent: root)
        case .sign:
            addBox(size: SIMD3(0.09, 2.6, 0.09), position: SIMD3(0, 1.3, 0), color: UIColor(white: 0.15, alpha: 1), metallic: true, parent: root)
            addBox(size: SIMD3(1.1, 0.62, 0.08), position: SIMD3(0.2, 2.55, 0), color: UIColor(red: 0.85, green: 0.88, blue: 0.95, alpha: 1), metallic: false, parent: root)
            addGlow(size: SIMD3(0.9, 0.14, 0.1), position: SIMD3(0.2, 2.55, 0), color: GameTheme.neonBlue, parent: root)
        }
        root.orientation = simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0))
        return root
    }

    private func buildPedestrians() {
        let jacketColors: [UIColor] = [
            UIColor(red: 0.95, green: 0.2, blue: 0.55, alpha: 1),
            UIColor(red: 0.15, green: 0.75, blue: 0.95, alpha: 1),
            UIColor(red: 0.95, green: 0.7, blue: 0.15, alpha: 1),
            UIColor(red: 0.4, green: 0.9, blue: 0.4, alpha: 1),
            UIColor(red: 0.75, green: 0.35, blue: 0.95, alpha: 1)
        ]
        for state in simulation.pedestrians {
            let root = Entity()
            let color = jacketColors[state.colorIndex % jacketColors.count]
            addBox(size: SIMD3(0.46, 0.6, 0.28), position: SIMD3(0, 1.05, 0), color: color, metallic: false, parent: root)
            addBox(size: SIMD3(0.4, 0.7, 0.26), position: SIMD3(0, 0.5, 0), color: UIColor(red: 0.07, green: 0.08, blue: 0.14, alpha: 1), metallic: false, parent: root)
            let head = ModelEntity(mesh: sphereMesh(0.21), materials: [simpleMaterial(color: UIColor(red: 0.85, green: 0.7, blue: 0.58, alpha: 1), metallic: false)])
            head.position = SIMD3(0, 1.52, 0)
            root.addChild(head)
            root.isEnabled = false
            world.addChild(root)
            pedVisuals.append(root)
        }
    }

    private func buildAmbientActors() {
        var rng = SeededRandom(state: 0xD40E5EED)
        let droneCenters: [SIMD3<Float>] = [
            SIMD3(0, 0, 0), SIMD3(-36, 0, 36), SIMD3(36, 0, -36), SIMD3(0, 0, 54), SIMD3(-72, 0, -36),
            SIMD3(54, 0, 36), SIMD3(0, 0, 142), SIMD3(-40, 0, 190), SIMD3(40, 0, 200), SIMD3(0, 0, 250)
        ]
        let droneColors = [GameTheme.neonCyan, GameTheme.neonMagenta, GameTheme.neonAmber]
        for (i, center) in droneCenters.enumerated() {
            let root = Entity()
            let accent = droneColors[i % droneColors.count]
            addBox(size: SIMD3(0.9, 0.18, 0.9), position: .zero, color: UIColor(red: 0.08, green: 0.09, blue: 0.13, alpha: 1), metallic: true, parent: root)
            addGlowSphere(radius: 0.18, position: SIMD3(0, -0.16, 0), color: accent, parent: root)
            addGlow(size: SIMD3(1.5, 0.04, 0.16), position: SIMD3(0, 0.14, 0), color: accent.withAlphaComponent(0.7), parent: root)
            addGlow(size: SIMD3(0.16, 0.04, 1.5), position: SIMD3(0, 0.14, 0), color: accent.withAlphaComponent(0.7), parent: root)
            world.addChild(root)
            droneVisuals.append(DroneVisual(root: root, center: center, radius: rng.range(10, 22), height: rng.range(16, 30), speed: rng.range(0.25, 0.55), phase: rng.range(0, 6.28)))
        }

        let hologramSpots: [SIMD3<Float>] = [
            SIMD3(-54, 62, -54), SIMD3(18, 66, 30), SIMD3(54, 54, 54), SIMD3(-18, 44, 54),
            SIMD3(0, 30, 180), SIMD3(-45, 26, 240), SIMD3(45, 30, 244)
        ]
        let holoColors = [GameTheme.neonCyan, GameTheme.neonMagenta, GameTheme.neonAmber, GameTheme.neonViolet]
        for (i, spot) in hologramSpots.enumerated() {
            let root = Entity()
            root.position = spot
            let accent = holoColors[i % holoColors.count]
            addGlow(size: SIMD3(0.3, 10, 0.3), position: SIMD3(0, -9, 0), color: accent.withAlphaComponent(0.22), parent: root)
            let ring = Entity()
            root.addChild(ring)
            let d1 = ModelEntity(mesh: boxMesh(size: SIMD3(4.6, 0.35, 0.35)), materials: [unlitMaterial(color: accent)])
            d1.orientation = simd_quatf(angle: Float.pi / 4, axis: SIMD3(0, 0, 1))
            ring.addChild(d1)
            let d2 = ModelEntity(mesh: boxMesh(size: SIMD3(4.6, 0.35, 0.35)), materials: [unlitMaterial(color: accent.withAlphaComponent(0.85))])
            d2.orientation = simd_quatf(angle: -Float.pi / 4, axis: SIMD3(0, 0, 1))
            ring.addChild(d2)
            let bar = ModelEntity(mesh: boxMesh(size: SIMD3(3.0, 0.25, 0.25)), materials: [unlitMaterial(color: accent.withAlphaComponent(0.75))])
            ring.addChild(bar)
            world.addChild(root)
            hologramVisuals.append(HologramVisual(root: root, ring: ring, phase: rng.range(0, 6.28)))
        }
    }

    // MARK: - Weather and effects

    private func buildRain() {
        rainDrops.reserveCapacity(120)
        let rainMaterial = unlitMaterial(color: UIColor(red: 0.45, green: 0.77, blue: 1, alpha: 0.62))
        let rainMesh = boxMesh(size: SIMD3(0.025, 0.025, 0.52))
        for index in 0..<120 {
            let drop = ModelEntity(mesh: rainMesh, materials: [rainMaterial])
            let seed = Float(index)
            drop.position = SIMD3((seed.truncatingRemainder(dividingBy: 17) - 8) * 1.9, 2 + seed.truncatingRemainder(dividingBy: 13), (seed.truncatingRemainder(dividingBy: 19) - 9) * 1.7)
            world.addChild(drop)
            rainDrops.append(drop)
        }
    }

    private func buildEffects() {
        let lineMesh = boxMesh(size: SIMD3(0.022, 0.022, 1.6))
        let lineMaterial = unlitMaterial(color: UIColor(red: 0.65, green: 0.9, blue: 1, alpha: 0.55))
        var rng = SeededRandom(state: 0x5BEED11E)
        for _ in 0..<22 {
            let line = ModelEntity(mesh: lineMesh, materials: [lineMaterial])
            line.isEnabled = false
            camera.addChild(line)
            speedLines.append(line)
            speedLineBase.append(SIMD3(rng.range(-3.6, 3.6), rng.range(-2.0, 2.0), rng.range(-10, -3)))
        }

        let skidMesh = boxMesh(size: SIMD3(0.28, 0.01, 0.7))
        let skidMaterial = unlitMaterial(color: UIColor(white: 0.01, alpha: 0.78))
        for _ in 0..<90 {
            let mark = ModelEntity(mesh: skidMesh, materials: [skidMaterial])
            mark.isEnabled = false
            world.addChild(mark)
            skidMarks.append(mark)
        }
    }

    // MARK: - Frame update

    private func advance(frameDelta: Float) {
        let delta = min(max(frameDelta, 0), 0.12)
        guard delta > 0 else { return }

        averageFrameTime = averageFrameTime * 0.92 + delta * 0.08
        simulationAccumulator += delta
        var steps = 0
        while simulationAccumulator >= fixedStep && steps < 3 {
            simulation.step(deltaTime: TimeInterval(fixedStep))
            simulationAccumulator -= fixedStep
            steps += 1
        }
        if steps == 3 {
            simulationAccumulator = min(simulationAccumulator, fixedStep)
        }

        qualityCheckElapsed += delta
        if qualityCheckElapsed >= 1 {
            qualityCheckElapsed = 0
            updateQualityAndCulling()
        }

        frameSampleElapsed += delta
        frameSampleCount += 1
        if frameSampleElapsed >= 5 {
            logPerformanceSample()
            frameSampleElapsed = 0
            frameSampleCount = 0
        }
    }

    private func render(deltaTime: Float) {
        elapsed += min(max(deltaTime, 0), 0.05)
        let dt = min(max(deltaTime, 0), 0.05)

        let carPosition = SIMD3<Float>(simulation.carX, simulation.carY, simulation.carZ)
        let yaw = simulation.yaw
        let forward = SIMD2<Float>(-sin(yaw), -cos(yaw))
        let right = SIMD2<Float>(cos(yaw), -sin(yaw))

        car.position = carPosition
        let yawQ = simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0))
        if simulation.carY > 0.02 || abs(simulation.verticalVelocity) > 0.1 {
            let pitch = max(-0.3, min(0.3, simulation.verticalVelocity * 0.035))
            car.orientation = yawQ * simd_quatf(angle: pitch, axis: SIMD3(1, 0, 0))
        } else {
            car.orientation = yawQ
        }

        wheelAngle += simulation.speed * dt / 0.37
        for wheel in wheels {
            wheel.orientation = simd_quatf(angle: wheelAngle, axis: SIMD3(1, 0, 0))
        }

        applyPaintIfNeeded()

        // Nitro flames
        for (index, flame) in nitroFlames.enumerated() {
            if simulation.isNitroActive {
                flame.isEnabled = true
                let flicker = 0.82 + 0.36 * abs(sin(elapsed * 43 + Float(index) * 3.1))
                flame.scale = SIMD3(flicker, 0.9 + flicker * 0.9, flicker)
            } else {
                flame.isEnabled = false
            }
        }

        // Camera
        let forward3 = SIMD3<Float>(forward.x, 0, forward.y)
        let desiredCamera: SIMD3<Float>
        switch simulation.cameraMode {
        case .chase:
            desiredCamera = carPosition - forward3 * 8.4 + SIMD3(0, 4.3, 0)
        case .cockpit:
            desiredCamera = carPosition + forward3 * 0.45 + SIMD3(0, 1.42, 0)
        case .bumper:
            desiredCamera = carPosition + forward3 * 2.1 + SIMD3(0, 0.95, 0)
        }
        let target = carPosition + forward3 * 8 + SIMD3(0, 1.0, 0)
        if simulation.cameraMode == .chase {
            let blend = min(max(deltaTime * 5, 0), 1)
            camera.position += (desiredCamera - camera.position) * blend
        } else {
            camera.position = desiredCamera
        }
        if simulation.crashPulse > 0 {
            let shake = simulation.crashPulse * 0.16
            camera.position += SIMD3(sin(elapsed * 71) * shake, cos(elapsed * 63) * shake * 0.6, sin(elapsed * 57) * shake)
        }
        camera.look(at: target, from: camera.position, relativeTo: nil)
        let targetFov: Float = simulation.isNitroActive ? 80 : 68
        let fov = camera.camera.fieldOfViewInDegrees + (targetFov - camera.camera.fieldOfViewInDegrees) * min(max(deltaTime * 6, 0), 1)
        camera.camera.fieldOfViewInDegrees = fov

        // Speed lines
        if simulation.isNitroActive {
            for (index, line) in speedLines.enumerated() {
                line.isEnabled = true
                var base = speedLineBase[index]
                base.z += dt * (36 + abs(simulation.speed) * 0.5)
                if base.z > -0.7 {
                    base = SIMD3(base.x * 0.92, base.y * 0.92, -11)
                }
                speedLineBase[index] = base
                line.position = base
            }
        } else if let first = speedLines.first, first.isEnabled {
            for line in speedLines {
                line.isEnabled = false
            }
        }

        // Skid marks
        if simulation.drifting && simulation.carY < 0.05 && abs(simulation.speed) > 6 {
            skidTimer += dt
            if skidTimer >= 0.035 {
                skidTimer = 0
                for side in [-1 as Float, 1] {
                    let mark = skidMarks[skidIndex]
                    skidIndex = (skidIndex + 1) % skidMarks.count
                    let wx = simulation.carX + right.x * side * 0.9 - forward.x * 1.4
                    let wz = simulation.carZ + right.y * side * 0.9 - forward.y * 1.4
                    mark.isEnabled = true
                    mark.position = SIMD3(wx, 0.016, wz)
                    mark.orientation = yawQ
                }
            }
        } else {
            skidTimer = 0
        }

        // Traffic
        let trafficOn = simulation.trafficOn
        for (index, root) in trafficVisuals.enumerated() where index < simulation.traffic.count {
            let t = simulation.traffic[index]
            let route = WorldLayout.trafficRoutes[t.routeIndex]
            let pos = route.start + route.dir * t.dist
            let dx = pos.x - simulation.carX
            let dz = pos.y - simulation.carZ
            let visible = trafficOn && dx * dx + dz * dz < 150 * 150
            if root.isEnabled != visible { root.isEnabled = visible }
            if visible {
                let lift: Float = t.kind == 4 || t.kind == 5 ? 0 : 0
                root.position = SIMD3(pos.x, lift, pos.y)
                root.orientation = simd_quatf(angle: route.yaw, axis: SIMD3(0, 1, 0))
            }
        }

        // Props
        for (index, root) in propVisuals.enumerated() where index < simulation.props.count {
            let p = simulation.props[index]
            let dx = p.x - simulation.carX
            let dz = p.z - simulation.carZ
            let visible = p.knocked || dx * dx + dz * dz < 115 * 115
            if root.isEnabled != visible { root.isEnabled = visible }
            if visible {
                root.position = SIMD3(p.x, 0.02 + p.y, p.z)
                let propYaw = simd_quatf(angle: p.yaw, axis: SIMD3(0, 1, 0))
                if p.knocked {
                    root.orientation = propYaw * simd_quatf(angle: p.tiltX, axis: SIMD3(1, 0, 0)) * simd_quatf(angle: p.tiltZ, axis: SIMD3(0, 0, 1))
                } else {
                    root.orientation = propYaw
                }
            }
        }

        // Pedestrians
        for (index, root) in pedVisuals.enumerated() where index < simulation.pedestrians.count {
            let p = simulation.pedestrians[index]
            let dx = p.x - simulation.carX
            let dz = p.z - simulation.carZ
            let visible = dx * dx + dz * dz < 105 * 105
            if root.isEnabled != visible { root.isEnabled = visible }
            if visible {
                if p.diveRemaining > 0 {
                    let diveLen = sqrt(p.diveX * p.diveX + p.diveZ * p.diveZ)
                    let diveYaw: Float = diveLen > 0.4 ? atan2(-p.diveX, -p.diveZ) : 0
                    root.position = SIMD3(p.x, 0.34, p.z)
                    root.orientation = simd_quatf(angle: diveYaw, axis: SIMD3(0, 1, 0)) * simd_quatf(angle: 1.15, axis: SIMD3(1, 0, 0))
                } else {
                    let yawAngle: Float
                    if p.horizontal {
                        yawAngle = p.dir > 0 ? -Float.pi / 2 : Float.pi / 2
                    } else {
                        yawAngle = p.dir > 0 ? Float.pi : 0
                    }
                    let bob = abs(sin(p.phase)) * 0.06
                    root.position = SIMD3(p.x, bob, p.z)
                    root.orientation = simd_quatf(angle: yawAngle, axis: SIMD3(0, 1, 0))
                }
            }
        }

        // Drones
        for drone in droneVisuals {
            let angle = elapsed * drone.speed + drone.phase
            let x = drone.center.x + cos(angle) * drone.radius
            let z = drone.center.z + sin(angle) * drone.radius
            let y = drone.height + sin(elapsed * 2.1 + drone.phase) * 1.2
            let dx = x - simulation.carX
            let dz = z - simulation.carZ
            let visible = dx * dx + dz * dz < 170 * 170
            if drone.root.isEnabled != visible { drone.root.isEnabled = visible }
            if visible {
                drone.root.position = SIMD3(x, y, z)
                drone.root.orientation = simd_quatf(angle: -angle + Float.pi, axis: SIMD3(0, 1, 0))
            }
        }

        // Holograms
        for holo in hologramVisuals {
            holo.ring.orientation = simd_quatf(angle: elapsed * 0.7 + holo.phase, axis: SIMD3(0, 1, 0))
            holo.ring.position = SIMD3(0, sin(elapsed * 1.3 + holo.phase) * 0.4, 0)
            let pulse: Float = 1 + 0.08 * sin(elapsed * 2.5 + holo.phase)
            holo.ring.scale = SIMD3(pulse, pulse, pulse)
        }

        // Lighthouse beams
        for beam in lighthouseBeams {
            beam.orientation = simd_quatf(angle: elapsed * 0.9, axis: SIMD3(0, 1, 0))
        }

        // Race gate highlight
        updateGateHighlight()

        // Rain
        let isRaining = simulation.isRaining
        for (index, drop) in rainDrops.enumerated() {
            if drop.isEnabled != isRaining {
                drop.isEnabled = isRaining
            }
            guard isRaining else { continue }
            var point = drop.position
            point.y -= 17 * dt
            if point.y < 0.15 {
                let seed = Float(index)
                point.y = 10 + seed.truncatingRemainder(dividingBy: 9)
            }
            let seed = Float(index)
            point.x = simulation.carX + (seed.truncatingRemainder(dividingBy: 17) - 8) * 1.9
            point.z = simulation.carZ + (seed.truncatingRemainder(dividingBy: 19) - 9) * 1.7
            drop.position = point
        }
    }

    // MARK: - Quality and culling

    private func updateQualityAndCulling() {
        let thermalState = ProcessInfo.processInfo.thermalState
        var targetScale: CGFloat
        if thermalState == .critical {
            targetScale = 0.68
        } else if thermalState == .serious || averageFrameTime > 0.021 {
            targetScale = 0.74
        } else if thermalState == .fair || averageFrameTime > 0.018 {
            targetScale = 0.86
        } else if averageFrameTime < 0.015 {
            targetScale = 1
        } else {
            targetScale = resolutionScale
        }
        targetScale = min(max(targetScale, 0.68), 1)
        let difference = targetScale - resolutionScale
        if abs(difference) >= 0.01 {
            resolutionScale += min(max(difference, -0.08), 0.08)
            applyResolutionScale()
        }
        updateChunkVisibility()
    }

    private func applyResolutionScale() {
        let nativeScale = max(view.traitCollection.displayScale, 1)
        let renderScale = nativeScale * resolutionScale
        view.contentScaleFactor = renderScale
        view.layer.contentsScale = renderScale
    }

    private func updateChunkVisibility() {
        let carX = simulation.carX
        let carZ = simulation.carZ
        let detailDistance: Float = resolutionScale < 0.82 ? 52 : 72
        for chunk in cityChunks {
            let dx = chunk.x - carX
            let dz = chunk.z - carZ
            let distanceSquared = dx * dx + dz * dz
            chunk.root.isEnabled = distanceSquared < 150 * 150
            chunk.details.isEnabled = distanceSquared < detailDistance * detailDistance && resolutionScale >= 0.76
        }
    }

    private func logPerformanceSample() {
        let fps = Float(frameSampleCount) / max(frameSampleElapsed, 0.001)
        let footprint = residentMemoryFootprintMB().map { String(format: "%.1fMB", $0) } ?? "unavailable"
        let thermal = String(describing: ProcessInfo.processInfo.thermalState)
        let message = String(format: "fps=%.1f frame=%.1fms footprint=%@ thermal=%@ scale=%.2f", fps, averageFrameTime * 1000, footprint, thermal, Double(resolutionScale))
        logger.info("\(message, privacy: .public)")
    }

    private func residentMemoryFootprintMB() -> Double? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { reboundPointer in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), reboundPointer, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return Double(info.phys_footprint) / (1024 * 1024)
    }
}
