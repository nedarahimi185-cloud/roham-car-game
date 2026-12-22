import Combine
import Foundation
import GameController
import simd

struct CollisionBox {
    let x: Float
    let z: Float
    let halfWidth: Float
    let halfDepth: Float
}

enum CameraMode: CaseIterable {
    case chase
    case cockpit
    case bumper

    var title: String {
        switch self {
        case .chase: return "CHASE"
        case .cockpit: return "COCKPIT"
        case .bumper: return "BUMPER"
        }
    }

    var next: CameraMode {
        switch self {
        case .chase: return .cockpit
        case .cockpit: return .bumper
        case .bumper: return .chase
        }
    }
}

final class DrivingSimulation: ObservableObject {
    @Published private(set) var speedKmh = 0
    @Published private(set) var gear = "N"
    @Published var isPaused = false
    @Published var cameraMode: CameraMode = .chase
    @Published var isRaining = true

    private(set) var carX: Float = 0
    private(set) var carZ: Float = 0
    private(set) var yaw: Float = 0
    private(set) var speed: Float = 0
    var collisionBoxes: [CollisionBox] = []

    private var touchLeft = false
    private var touchRight = false
    private var touchThrottle: Float = 0
    private var touchBrake: Float = 0
    private var touchHandbrake = false
    private var cameraButtonWasPressed = false
    private var pauseButtonWasPressed = false
    private var hudRefreshAccumulator: Float = 0

    func setSteeringButton(left: Bool, pressed: Bool) {
        if left {
            touchLeft = pressed
        } else {
            touchRight = pressed
        }
    }

    func setThrottle(_ value: Float) {
        touchThrottle = min(max(value, 0), 1)
    }

    func setBrake(_ value: Float) {
        touchBrake = min(max(value, 0), 1)
    }

    func setHandbrake(_ pressed: Bool) {
        touchHandbrake = pressed
    }

    func cycleCamera() {
        cameraMode = cameraMode.next
    }

    func togglePause() {
        isPaused.toggle()
    }

    func reset() {
        carX = 0
        carZ = 0
        yaw = 0
        speed = 0
        speedKmh = 0
        gear = "N"
        isPaused = false
        touchLeft = false
        touchRight = false
        touchThrottle = 0
        touchBrake = 0
        touchHandbrake = false
        hudRefreshAccumulator = 0
    }

    func step(deltaTime: TimeInterval) {
        let pad = pollController()
        guard !isPaused else { return }

        let dt = min(max(Float(deltaTime), 0), 0.05)
        guard dt > 0 else { return }
        let padSteer = pad?.leftThumbstick.xAxis.value ?? 0
        let steering = abs(padSteer) > 0.08 ? padSteer : (touchRight ? 1 : 0) - (touchLeft ? 1 : 0)
        let throttle = max(touchThrottle, pad?.rightTrigger.value ?? 0)
        let brake = max(touchBrake, pad?.leftTrigger.value ?? 0)
        let handbrake = touchHandbrake || (pad?.buttonB.isPressed ?? false)

        let oldX = carX
        let oldZ = carZ
        let wetGrip: Float = isRaining ? 0.78 : 1.0
        speed += (throttle * 13 - brake * 19) * dt
        speed -= speed * (0.12 + (handbrake ? 0.85 : 0)) * dt
        speed = min(max(speed, -8), 42)

        let steeringAuthority = min(abs(speed) / 7, 1)
        let reverseSign: Float = speed < 0 ? -1 : 1
        yaw += steering * (0.22 + steeringAuthority * 0.95) * wetGrip * (handbrake ? 1.45 : 1) * reverseSign * dt

        let forward = SIMD2<Float>(-sin(yaw), -cos(yaw))
        carX += forward.x * speed * dt
        carZ += forward.y * speed * dt

        if collisionBoxes.contains(where: { box in
            abs(carX - box.x) < box.halfWidth + 1.1 && abs(carZ - box.z) < box.halfDepth + 2.2
        }) {
            carX = oldX
            carZ = oldZ
            speed *= -0.12
        }

        hudRefreshAccumulator += dt
        guard hudRefreshAccumulator >= 0.1 else { return }
        hudRefreshAccumulator.formTruncatingRemainder(dividingBy: 0.1)
        speedKmh = Int(abs(speed) * 3.6)
        if speed < -0.5 {
            gear = "R"
        } else if abs(speed) < 0.5 {
            gear = "N"
        } else {
            gear = "\(min(6, max(1, Int(speed / 8) + 1)))"
        }
    }

    private func pollController() -> GCExtendedGamepad? {
        guard let pad = GCController.controllers().first(where: { $0.extendedGamepad != nil })?.extendedGamepad else {
            cameraButtonWasPressed = false
            pauseButtonWasPressed = false
            return nil
        }

        let cameraPressed = pad.buttonX.isPressed
        if cameraPressed && !cameraButtonWasPressed {
            cycleCamera()
        }
        cameraButtonWasPressed = cameraPressed

        let pausePressed = pad.buttonMenu.isPressed
        if pausePressed && !pauseButtonWasPressed {
            togglePause()
        }
        pauseButtonWasPressed = pausePressed
        return pad
    }
}
