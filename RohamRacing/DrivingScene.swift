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
        view.environment.background = .color(UIColor(red: 0.015, green: 0.018, blue: 0.055, alpha: 1))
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

final class DrivingSceneController {
    private let view: ARView
    private let simulation: DrivingSimulation
    private let anchor = AnchorEntity(world: .zero)
    private let world = Entity()
    private let car = Entity()
    private let camera = PerspectiveCamera()
    private var carWheels: [ModelEntity] = []
    private var rainDrops: [ModelEntity] = []
    private var collisionBoxes: [CollisionBox] = []
    private var cityChunks: [CityChunk] = []
    private var boxMeshCache: [MeshSizeKey: MeshResource] = [:]
    private var simpleMaterialCache: [MaterialCacheKey: SimpleMaterial] = [:]
    private var unlitMaterialCache: [MaterialCacheKey: UnlitMaterial] = [:]
    private lazy var wheelMesh = MeshResource.generateSphere(radius: 0.37)
    private var updateSubscription: AnyCancellable?
    private var wheelAngle: Float = 0
    private var simulationAccumulator: Float = 0
    private var averageFrameTime: Float = 1 / 60
    private var frameSampleElapsed: Float = 0
    private var frameSampleCount = 0
    private var qualityCheckElapsed: Float = 0
    private var resolutionScale: CGFloat = 1
    private let fixedStep: Float = 1 / 60
    private let logger = Logger(subsystem: "com.roham.racing", category: "performance")

    init(view: ARView, simulation: DrivingSimulation) {
        self.view = view
        self.simulation = simulation
        view.scene.addAnchor(anchor)
        anchor.addChild(world)
        buildCity()
        buildCar()
        camera.camera.fieldOfViewInDegrees = 68
        anchor.addChild(camera)
        buildRain()
        simulation.collisionBoxes = collisionBoxes
        updateSubscription = AnyCancellable(view.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            guard let self else { return }
            let frameDelta = Float(event.deltaTime)
            self.advance(frameDelta: frameDelta)
            self.render(deltaTime: frameDelta)
        })
    }

    private func buildCity() {
        collisionBoxes.reserveCapacity(16)
        cityChunks.reserveCapacity(16)
        addBox(size: SIMD3(200, 0.2, 200), position: SIMD3(0, -0.18, 0), color: UIColor(red: 0.025, green: 0.035, blue: 0.075, alpha: 1), metallic: true)

        let roadColor = UIColor(red: 0.055, green: 0.065, blue: 0.105, alpha: 1)
        for coordinate in stride(from: -72, through: 72, by: 36) {
            addBox(size: SIMD3(12, 0.08, 190), position: SIMD3(Float(coordinate), -0.04, 0), color: roadColor, metallic: true)
            addBox(size: SIMD3(190, 0.08, 12), position: SIMD3(0, -0.035, Float(coordinate)), color: roadColor, metallic: true)

            for offset in stride(from: -84, through: 84, by: 14) {
                addGlowBox(size: SIMD3(0.16, 0.025, 4.0), position: SIMD3(Float(coordinate), 0.015, Float(offset)), color: UIColor(red: 0.9, green: 0.75, blue: 0.32, alpha: 1))
                addGlowBox(size: SIMD3(4.0, 0.025, 0.16), position: SIMD3(Float(offset), 0.015, Float(coordinate)), color: UIColor(red: 0.9, green: 0.75, blue: 0.32, alpha: 1))
            }
        }

        let blockCenters: [Float] = [-54, -18, 18, 54]
        var buildingIndex = 0
        for x in blockCenters {
            for z in blockCenters {
                let height = Float(20 + ((buildingIndex * 7) % 5) * 6)
                let width = Float(17 + (buildingIndex % 2))
                let depth = Float(17 + ((buildingIndex + 1) % 2))
                let bodyColor = UIColor(red: 0.035 + CGFloat(buildingIndex % 3) * 0.008, green: 0.045, blue: 0.105 + CGFloat(buildingIndex % 4) * 0.012, alpha: 1)
                let chunkRoot = Entity()
                chunkRoot.position = SIMD3(x, 0, z)
                let detailRoot = Entity()
                world.addChild(chunkRoot)
                chunkRoot.addChild(detailRoot)
                addBox(size: SIMD3(width, height, depth), position: SIMD3(0, height / 2, 0), color: bodyColor, metallic: true, parent: chunkRoot)
                collisionBoxes.append(CollisionBox(x: x, z: z, halfWidth: width / 2, halfDepth: depth / 2))

                let neon = buildingIndex % 2 == 0
                    ? UIColor(red: 0.1, green: 0.78, blue: 1, alpha: 1)
                    : UIColor(red: 0.95, green: 0.12, blue: 0.72, alpha: 1)
                for floor in 1...max(2, Int(height / 6)) {
                    let y = Float(floor) * 5.4
                    for column in -1...1 {
                        let windowX = Float(column) * 5.2
                        addGlowBox(size: SIMD3(1.25, 1.8, 0.12), position: SIMD3(windowX, y, -depth / 2 - 0.08), color: neon, parent: detailRoot)
                    }
                }
                addGlowBox(size: SIMD3(width + 0.4, 0.25, 0.2), position: SIMD3(0, height * 0.72, -depth / 2 - 0.12), color: neon, parent: detailRoot)
                cityChunks.append(CityChunk(root: chunkRoot, details: detailRoot, x: x, z: z))
                buildingIndex += 1
            }
        }

        for point in [SIMD2<Float>(-36, -36), SIMD2<Float>(36, -36), SIMD2<Float>(-36, 36), SIMD2<Float>(36, 36), SIMD2<Float>(0, 54)] {
            addGlowBox(size: SIMD3(5.5, 0.018, 2.2), position: SIMD3(point.x, 0.012, point.y), color: UIColor(red: 0.08, green: 0.22, blue: 0.34, alpha: 1))
        }
        simulation.collisionBoxes = collisionBoxes
        updateCityVisibility()
    }

    private func buildCar() {
        let bodyColor = UIColor(red: 0.025, green: 0.18, blue: 0.27, alpha: 1)
        let body = ModelEntity(mesh: boxMesh(size: SIMD3(1.95, 0.58, 4.25)), materials: [simpleMaterial(color: bodyColor, metallic: true)])
        body.position = SIMD3(0, 0.68, 0)
        car.addChild(body)

        let hood = ModelEntity(mesh: boxMesh(size: SIMD3(1.75, 0.2, 1.15)), materials: [simpleMaterial(color: UIColor(red: 0.03, green: 0.28, blue: 0.36, alpha: 1), metallic: true)])
        hood.position = SIMD3(0, 0.98, -1.28)
        car.addChild(hood)

        let cabin = ModelEntity(mesh: boxMesh(size: SIMD3(1.48, 0.65, 1.78)), materials: [simpleMaterial(color: UIColor(red: 0.035, green: 0.12, blue: 0.19, alpha: 1), metallic: true)])
        cabin.position = SIMD3(0, 1.21, 0.25)
        car.addChild(cabin)

        let roofGlow = ModelEntity(mesh: boxMesh(size: SIMD3(1.28, 0.035, 1.25)), materials: [unlitMaterial(color: UIColor(red: 0.08, green: 0.72, blue: 0.95, alpha: 1))])
        roofGlow.position = SIMD3(0, 1.55, 0.3)
        car.addChild(roofGlow)

        for x in [-0.68 as Float, 0.68] {
            let headlight = ModelEntity(mesh: boxMesh(size: SIMD3(0.42, 0.1, 0.12)), materials: [unlitMaterial(color: UIColor(red: 0.42, green: 0.88, blue: 1, alpha: 1))])
            headlight.position = SIMD3(x, 0.86, -2.15)
            car.addChild(headlight)
            let taillight = ModelEntity(mesh: boxMesh(size: SIMD3(0.45, 0.1, 0.12)), materials: [unlitMaterial(color: UIColor(red: 1, green: 0.035, blue: 0.18, alpha: 1))])
            taillight.position = SIMD3(x, 0.83, 2.15)
            car.addChild(taillight)
        }

        carWheels.reserveCapacity(4)
        for x in [-0.98 as Float, 0.98] {
            for z in [-1.38 as Float, 1.38] {
                let wheel = ModelEntity(mesh: wheelMesh, materials: [simpleMaterial(color: UIColor(white: 0.035, alpha: 1), metallic: true)])
                wheel.position = SIMD3(x, 0.38, z)
                wheel.scale = SIMD3(0.66, 1, 1)
                wheel.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3(0, 0, 1))
                car.addChild(wheel)
                carWheels.append(wheel)
            }
        }
        world.addChild(car)
    }

    private func buildRain() {
        rainDrops.reserveCapacity(110)
        let rainMaterial = unlitMaterial(color: UIColor(red: 0.45, green: 0.77, blue: 1, alpha: 0.72))
        let rainMesh = boxMesh(size: SIMD3(0.025, 0.025, 0.42))
        for index in 0..<110 {
            let drop = ModelEntity(mesh: rainMesh, materials: [rainMaterial])
            let seed = Float(index)
            drop.position = SIMD3((seed.truncatingRemainder(dividingBy: 17) - 8) * 1.7, 2 + seed.truncatingRemainder(dividingBy: 13), (seed.truncatingRemainder(dividingBy: 19) - 9) * 1.5)
            world.addChild(drop)
            rainDrops.append(drop)
        }
    }

    private func boxMesh(size: SIMD3<Float>) -> MeshResource {
        let key = MeshSizeKey(size)
        if let cached = boxMeshCache[key] {
            return cached
        }
        let mesh = MeshResource.generateBox(size: size)
        boxMeshCache[key] = mesh
        return mesh
    }

    private func addBox(size: SIMD3<Float>, position: SIMD3<Float>, color: UIColor, metallic: Bool = false, parent: Entity? = nil) {
        let entity = ModelEntity(mesh: boxMesh(size: size), materials: [simpleMaterial(color: color, metallic: metallic)])
        entity.position = position
        (parent ?? world).addChild(entity)
    }

    private func addGlowBox(size: SIMD3<Float>, position: SIMD3<Float>, color: UIColor, parent: Entity? = nil) {
        let entity = ModelEntity(mesh: boxMesh(size: size), materials: [unlitMaterial(color: color)])
        entity.position = position
        (parent ?? world).addChild(entity)
    }

    private func simpleMaterial(color: UIColor, metallic: Bool) -> SimpleMaterial {
        let key = materialKey(color: color, metallic: metallic)
        if let cached = simpleMaterialCache[key] {
            return cached
        }
        let material = SimpleMaterial(color: color, isMetallic: metallic)
        simpleMaterialCache[key] = material
        return material
    }

    private func unlitMaterial(color: UIColor) -> UnlitMaterial {
        let key = materialKey(color: color, metallic: false)
        if let cached = unlitMaterialCache[key] {
            return cached
        }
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
        updateCityVisibility()
    }

    private func applyResolutionScale() {
        let nativeScale = max(view.traitCollection.displayScale, 1)
        let renderScale = nativeScale * resolutionScale
        view.contentScaleFactor = renderScale
        view.layer.contentsScale = renderScale
    }

    private func updateCityVisibility() {
        let carX = simulation.carX
        let carZ = simulation.carZ
        let detailDistance: Float = resolutionScale < 0.82 ? 42 : 58
        for chunk in cityChunks {
            let dx = chunk.x - carX
            let dz = chunk.z - carZ
            let distanceSquared = dx * dx + dz * dz
            chunk.root.isEnabled = distanceSquared < 125 * 125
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

    private func render(deltaTime: Float) {
        let position = SIMD3(simulation.carX, 0, simulation.carZ)
        car.position = position
        car.orientation = simd_quatf(angle: simulation.yaw, axis: SIMD3(0, 1, 0))
        wheelAngle += simulation.speed * min(max(deltaTime, 0), 0.05) / 0.37
        for wheel in carWheels {
            wheel.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3(0, 0, 1)) * simd_quatf(angle: wheelAngle, axis: SIMD3(1, 0, 0))
        }

        let forward = SIMD3(-sin(simulation.yaw), 0, -cos(simulation.yaw))
        let desiredCamera: SIMD3<Float>
        switch simulation.cameraMode {
        case .chase:
            desiredCamera = position - forward * 8 + SIMD3(0, 4.2, 0)
        case .cockpit:
            desiredCamera = position + forward * 0.45 + SIMD3(0, 1.38, 0)
        case .bumper:
            desiredCamera = position + forward * 2.05 + SIMD3(0, 0.92, 0)
        }
        let target = position + forward * 8 + SIMD3(0, 1.0, 0)
        if simulation.cameraMode == .chase {
            let blend = min(max(deltaTime * 5, 0), 1)
            camera.position += (desiredCamera - camera.position) * blend
        } else {
            camera.position = desiredCamera
        }
        camera.look(at: target, from: camera.position, relativeTo: nil)

        let dt = min(max(deltaTime, 0), 0.05)
        for (index, drop) in rainDrops.enumerated() {
            if drop.isEnabled != simulation.isRaining {
                drop.isEnabled = simulation.isRaining
            }
            guard simulation.isRaining else { continue }
            var point = drop.position
            point.y -= 17 * dt
            if point.y < 0.15 {
                let seed = Float(index)
                point.y = 10 + seed.truncatingRemainder(dividingBy: 9)
            }
            let seed = Float(index)
            point.x = simulation.carX + (seed.truncatingRemainder(dividingBy: 17) - 8) * 1.7
            point.z = simulation.carZ + (seed.truncatingRemainder(dividingBy: 19) - 9) * 1.5
            drop.position = point
        }
    }
}
