import Combine
import Foundation
import GameController
import UIKit
import simd

struct CollisionBox {
    let x: Float
    let z: Float
    let halfWidth: Float
    let halfDepth: Float
}

enum CameraMode: String, CaseIterable {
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

enum PropKind: Int {
    case lamp = 0
    case cone = 1
    case bin = 2
    case sign = 3
}

struct PropState {
    var x: Float
    var z: Float
    var kind: Int
    var homeX: Float
    var homeZ: Float
    var homeYaw: Float = 0
    var y: Float = 0
    var yaw: Float = 0
    var vx: Float = 0
    var vy: Float = 0
    var vz: Float = 0
    var tiltX: Float = 0
    var tiltZ: Float = 0
    var spinX: Float = 0
    var spinZ: Float = 0
    var spinYaw: Float = 0
    var knocked: Bool = false
    var resetTimer: Float = 0
}

struct PedState {
    var x: Float
    var z: Float
    var centerX: Float
    var centerZ: Float
    var range: Float
    var horizontal: Bool
    var dir: Float
    var speed: Float
    var phase: Float
    var colorIndex: Int
    var diveRemaining: Float = 0
    var diveX: Float = 0
    var diveZ: Float = 0
}

struct TrafficState {
    var dist: Float
    var routeIndex: Int
    var kind: Int
    var colorIndex: Int
    var speed: Float
    var halfLength: Float
    var halfWidth: Float
}

final class DrivingSimulation: ObservableObject {
    @Published private(set) var speedKmh = 0
    @Published private(set) var gear = "N"
    @Published private(set) var isPaused = false
    @Published private(set) var cameraMode: CameraMode = .chase
    @Published private(set) var isRaining = true
    @Published private(set) var trafficOn = true
    @Published private(set) var soundOn = true
    @Published private(set) var paintIndex = 0
    @Published private(set) var steeringSensitivity: Int = 1
    @Published private(set) var screen: GameScreen = .menu
    @Published private(set) var district = "CITY"
    @Published private(set) var crashFlash: Float = 0
    @Published private(set) var countdownText = ""
    @Published private(set) var banner = ""
    @Published private(set) var isRacing = false
    @Published private(set) var currentLap = 1
    @Published private(set) var raceTime: Double = 0
    @Published private(set) var nextGateNumber = 1
    @Published private(set) var bestLap: Double = 0
    @Published private(set) var driftScore = 0
    @Published private(set) var driftCombo: Float = 1
    @Published private(set) var totalScore = 0
    @Published private(set) var bestDrift = 0
    @Published private(set) var isNitroActive = false

    private(set) var carX: Float = 0
    private(set) var carY: Float = 0
    private(set) var carZ: Float = 0
    private(set) var yaw: Float = 0
    private(set) var speed: Float = 0
    private(set) var drifting = false
    private(set) var verticalVelocity: Float = 0
    private(set) var crashPulse: Float = 0
    private(set) var props: [PropState] = []
    private(set) var pedestrians: [PedState] = []
    private(set) var traffic: [TrafficState] = []
    var collisionBoxes: [CollisionBox] = []

    let sound = SoundEngine()

    private var touchLeft = false
    private var touchRight = false
    private var touchThrottle: Float = 0
    private var touchBrake: Float = 0
    private var touchHandbrake = false
    private var touchNitro = false
    private var cameraButtonWasPressed = false
    private var pauseButtonWasPressed = false
    private var hudRefreshAccumulator: Float = 0

    private var countdownRemaining: Float = 0
    private var goRemaining: Float = 0
    private var bannerTimer: Float = 0
    private var lapElapsed: Double = 0
    private var nextGateIndex = 1
    private var driftTime: Float = 0
    private var driftScoreAcc: Float = 0
    private var driftComboValue: Float = 1
    private var rampCooldown: Float = 0

    init() {
        loadStored()
        buildTraffic()
        buildProps()
        buildPedestrians()
        sound.enabled = soundOn
    }

    // MARK: - Inputs and controls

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

    func setNitro(_ pressed: Bool) {
        touchNitro = pressed
    }

    func cycleCamera() {
        cameraMode = cameraMode.next
        saveStored()
    }

    func togglePause() {
        guard screen == .playing else { return }
        isPaused.toggle()
    }

    func toggleRain() {
        isRaining.toggle()
        saveStored()
    }

    func toggleTraffic() {
        trafficOn.toggle()
        saveStored()
    }

    func toggleSound() {
        soundOn.toggle()
        sound.enabled = soundOn
        saveStored()
    }

    func setPaint(_ index: Int) {
        paintIndex = min(max(index, 0), GameTheme.paints.count - 1)
        saveStored()
    }

    func cycleSteeringSensitivity() {
        steeringSensitivity = (steeringSensitivity + 1) % 3
        saveStored()
    }

    func resetDrive() {
        resetDriveState()
        isPaused = false
        if isRacing {
            currentLap = 1
            nextGateNumber = 1
        }
    }

    func resetRecords() {
        bestLap = 0
        bestDrift = 0
        totalScore = 0
        driftScore = 0
        driftScoreAcc = 0
        saveStored()
    }

    // MARK: - Menu and race flow

    func startMode(_ mode: GameMode) {
        resetDriveState()
        screen = .playing
        isPaused = false
        crashFlash = 0
        banner = ""
        bannerTimer = 0
        switch mode {
        case .freeDrive:
            trafficOn = true
            isRacing = false
        case .timeAttack:
            trafficOn = false
            isRacing = true
        case .trafficRun:
            trafficOn = true
            isRacing = true
        }
        if isRacing {
            prepareRaceStart()
        }
        beginCountdown(3.0)
        saveStored()
    }

    func startRace() {
        guard screen == .playing, !isRacing else { return }
        isRacing = true
        prepareRaceStart()
        beginCountdown(3.0)
        banner = ""
        bannerTimer = 0
    }

    func endRace() {
        isRacing = false
        nextGateIndex = 1
        nextGateNumber = 1
        lapElapsed = 0
        raceTime = 0
        countdownRemaining = 0
        goRemaining = 0
        countdownText = ""
        banner = ""
        bannerTimer = 0
    }

    func returnToMenu() {
        resetDriveState()
        isPaused = false
        isRacing = false
        screen = .menu
        saveStored()
    }

    private func prepareRaceStart() {
        currentLap = 1
        lapElapsed = 0
        nextGateIndex = 1
        nextGateNumber = 1
        raceTime = 0
        carX = 0
        carZ = 0
        yaw = 0
        speed = 0
        speedKmh = 0
        carY = 0
        verticalVelocity = 0
        drifting = false
        driftScoreAcc = 0
        driftTime = 0
        driftComboValue = 1
    }

    private func beginCountdown(_ seconds: Float) {
        countdownRemaining = seconds
        goRemaining = 0
        countdownText = "\(Int(seconds))"
    }

    private func resetDriveState() {
        carX = 0
        carZ = 0
        carY = 0
        yaw = 0
        speed = 0
        speedKmh = 0
        gear = "N"
        verticalVelocity = 0
        rampCooldown = 0
        drifting = false
        driftScoreAcc = 0
        driftTime = 0
        driftComboValue = 1
        driftScore = 0
        driftCombo = 1
        touchLeft = false
        touchRight = false
        touchThrottle = 0
        touchBrake = 0
        touchHandbrake = false
        touchNitro = false
        isNitroActive = false
        hudRefreshAccumulator = 0
        crashFlash = 0
        crashPulse = 0
        lapElapsed = 0
        nextGateIndex = 1
        raceTime = 0
        countdownRemaining = 0
        goRemaining = 0
        countdownText = ""
    }

    // MARK: - Simulation step

    func step(deltaTime: TimeInterval) {
        let pad = pollController()

        guard screen == .playing else {
            sound.setIdle()
            return
        }
        guard !isPaused else {
            sound.setIdle()
            return
        }

        let dt = min(max(Float(deltaTime), 0), 0.05)
        guard dt > 0 else { return }

        if crashFlash > 0 {
            crashFlash = max(0, crashFlash - dt * 2.6)
            if crashFlash < 0.02 { crashFlash = 0 }
        }
        if crashPulse > 0 { crashPulse = max(0, crashPulse - dt * 2.8) }
        if bannerTimer > 0 {
            bannerTimer -= dt
            if bannerTimer <= 0 { banner = "" }
        }

        if countdownRemaining > 0 {
            countdownRemaining -= dt
            if countdownRemaining <= 0 {
                countdownText = "GO!"
                goRemaining = 0.9
            } else {
                countdownText = "\(max(1, Int(countdownRemaining.rounded(.up))))"
            }
            sound.setIdle()
            return
        }
        if goRemaining > 0 {
            goRemaining -= dt
            if goRemaining <= 0 { countdownText = "" }
        }

        let padSteer: Float = pad?.leftThumbstick.xAxis.value ?? 0
        let touchSteer: Float = (touchRight ? 1 : 0) - (touchLeft ? 1 : 0)
        let steering: Float = abs(padSteer) > 0.08 ? padSteer : touchSteer
        let throttle: Float = max(touchThrottle, pad?.rightTrigger.value ?? 0)
        let brake: Float = max(touchBrake, pad?.leftTrigger.value ?? 0)
        let handbrake: Bool = touchHandbrake || (pad?.buttonB.isPressed ?? false)
        let nitroHeld: Bool = touchNitro || (pad?.rightShoulder.isPressed ?? false)
        if isNitroActive != nitroHeld {
            isNitroActive = nitroHeld
        }

        let oldX = carX
        let oldZ = carZ
        let wetGrip: Float = isRaining ? 0.78 : 1.0
        let maxForward: Float = isNitroActive ? 62 : 42

        speed += (throttle * 13 - brake * 19) * dt
        if isNitroActive { speed += 24 * dt }
        if speed > maxForward { speed -= min(speed - maxForward, 34 * dt) }
        speed -= speed * (0.12 + (handbrake ? 0.85 : 0)) * dt
        speed = min(max(speed, -8), 62)

        let steeringAuthority = min(abs(speed) / 7, 1)
        let reverseSign: Float = speed < 0 ? -1 : 1
        let sensitivityScale: Float = steeringSensitivity == 0 ? 0.78 : (steeringSensitivity == 2 ? 1.26 : 1.0)
        let steerGain: Float = (isNitroActive ? 0.82 : 1.0) * sensitivityScale
        yaw += steering * (0.22 + steeringAuthority * 0.95) * wetGrip * (handbrake ? 1.45 : 1) * reverseSign * steerGain * dt

        let forward = SIMD2<Float>(-sin(yaw), -cos(yaw))
        carX += forward.x * speed * dt
        carZ += forward.y * speed * dt

        let driftIntensity = min(abs(steering) * 1.5, 1) * min(abs(speed) / 16, 1) * (handbrake ? 1.0 : 0.55)
        if carY < 0.3 && abs(speed) > 8 && driftIntensity > 0.2 {
            drifting = true
            driftTime += dt
            let combo = 1 + min(4, driftTime * 0.9)
            driftComboValue = combo
            driftScoreAcc += (driftIntensity * abs(speed) + 6) * (1 + combo * 0.45) * dt
        } else if drifting {
            drifting = false
            if driftScoreAcc >= 1 {
                bankDrift()
            } else {
                driftScoreAcc = 0
            }
            driftTime = 0
            driftComboValue = 1
        }

        if rampCooldown > 0 { rampCooldown -= dt }
        if carY <= 0.01 && verticalVelocity <= 0 && rampCooldown <= 0 && abs(speed) > 11 {
            for ramp in WorldLayout.ramps {
                if abs(carX - ramp.x) < WorldLayout.rampRadius && abs(carZ - ramp.y) < WorldLayout.rampRadius {
                    verticalVelocity = min(4 + abs(speed) * 0.22, 13) + (isNitroActive ? 2 : 0)
                    carY = 0.02
                    rampCooldown = 0.35
                    break
                }
            }
        }
        if carY > 0 || verticalVelocity > 0 {
            verticalVelocity -= 24 * dt
            carY += verticalVelocity * dt
            if carY <= 0 {
                carY = 0
                verticalVelocity = 0
                rampCooldown = 0.5
            }
        }

        var wallHit = false
        if oldZ <= WorldLayout.bridgeStartZ {
            if carZ > WorldLayout.bridgeStartZ && abs(carX) > WorldLayout.bridgeDriveLimit {
                carZ = WorldLayout.bridgeStartZ
                wallHit = true
            }
            if carZ < -WorldLayout.cityLimit {
                carZ = -WorldLayout.cityLimit
                wallHit = true
            }
            if abs(carX) > WorldLayout.cityLimit {
                carX = WorldLayout.cityLimit * (carX < 0 ? -1 : 1)
                wallHit = true
            }
        } else if oldZ < WorldLayout.bridgeEndZ {
            if abs(carX) > WorldLayout.bridgeDriveLimit {
                carX = WorldLayout.bridgeDriveLimit * (carX < 0 ? -1 : 1)
                wallHit = true
            }
        } else {
            if carZ < WorldLayout.harborStartZ && abs(carX) > WorldLayout.bridgeDriveLimit {
                carZ = WorldLayout.harborStartZ
                wallHit = true
            }
            if abs(carX) > WorldLayout.harborLimitX {
                carX = WorldLayout.harborLimitX * (carX < 0 ? -1 : 1)
                wallHit = true
            }
            if carZ > WorldLayout.harborDriveEndZ {
                carZ = WorldLayout.harborDriveEndZ
                wallHit = true
            }
        }
        if wallHit {
            let before = abs(speed)
            speed *= -0.22
            if before > 7 {
                crashFlash = 1
                crashPulse = 1
                sound.crash()
                breakDrift()
            }
        }

        var collided = false
        if carY < 0.4 {
            if collisionBoxes.contains(where: { box in
                abs(carX - box.x) < box.halfWidth + 1.1 && abs(carZ - box.z) < box.halfDepth + 2.2
            }) {
                carX = oldX
                carZ = oldZ
                speed *= -0.12
                collided = true
            } else if trafficOn {
                for t in traffic {
                    let route = WorldLayout.trafficRoutes[t.routeIndex]
                    let position = route.start + route.dir * t.dist
                    if abs(route.dir.x) < 0.5 {
                        if abs(carX - position.x) < t.halfWidth + 1.05 && abs(carZ - position.y) < t.halfLength + 2.3 {
                            collided = true
                            break
                        }
                    } else {
                        if abs(carZ - position.y) < t.halfWidth + 1.05 && abs(carX - position.x) < t.halfLength + 2.3 {
                            collided = true
                            break
                        }
                    }
                }
                if collided {
                    carX = oldX
                    carZ = oldZ
                    speed *= -0.22
                }
            }
        }
        if collided {
            crashFlash = 1
            crashPulse = 1
            sound.crash()
            breakDrift()
        }

        if trafficOn {
            for i in traffic.indices {
                var t = traffic[i]
                let route = WorldLayout.trafficRoutes[t.routeIndex]
                t.dist += t.speed * dt
                if t.dist > route.length { t.dist -= route.length }
                traffic[i] = t
            }
        }

        stepProps(dt: dt, forward: forward)
        stepPedestrians(dt: dt)

        if isRacing {
            lapElapsed += Double(dt)
            let gate = WorldLayout.raceGates[nextGateIndex]
            let hit: Bool
            if gate.vertical {
                hit = abs(carX - gate.x) < 6.6 && abs(carZ - gate.z) < 2.7
            } else {
                hit = abs(carZ - gate.z) < 6.6 && abs(carX - gate.x) < 2.7
            }
            if hit {
                if nextGateIndex == 0 {
                    finishLap()
                } else {
                    nextGateIndex += 1
                    if nextGateIndex >= WorldLayout.raceGates.count { nextGateIndex = 0 }
                }
            }
        }

        hudRefreshAccumulator += dt
        if hudRefreshAccumulator >= 0.1 {
            hudRefreshAccumulator.formTruncatingRemainder(dividingBy: 0.1)
            speedKmh = Int(abs(speed) * 3.6)
            if speed < -0.5 {
                gear = "R"
            } else if abs(speed) < 0.5 {
                gear = "N"
            } else {
                gear = "\(min(6, max(1, Int(speed / 8) + 1)))"
            }
            driftScore = Int(driftScoreAcc)
            driftCombo = driftComboValue
            if isRacing { raceTime = lapElapsed }
            nextGateNumber = nextGateIndex
            let newDistrict = WorldLayout.district(forZ: carZ)
            if district != newDistrict { district = newDistrict }
        }

        sound.enabled = soundOn
        sound.rpm = min(abs(speed) / 55, 1) * 0.75 + throttle * 0.25
        sound.throttle = throttle
        sound.screech = drifting ? driftIntensity : 0
        sound.rain = isRaining ? 0.55 : 0
        sound.boost = isNitroActive ? 1 : 0
    }

    private func bankDrift() {
        let points = Int(driftScoreAcc)
        driftScoreAcc = 0
        guard points > 0 else { return }
        totalScore += points
        if points > bestDrift { bestDrift = points }
        saveStored()
    }

    private func breakDrift() {
        drifting = false
        driftScoreAcc = 0
        driftTime = 0
        driftComboValue = 1
    }

    private func finishLap() {
        let time = lapElapsed
        if bestLap == 0 || time < bestLap {
            bestLap = time
            banner = "NEW BEST LAP  \(WorldLayout.formatTime(time))"
        } else {
            banner = "LAP \(currentLap)  \(WorldLayout.formatTime(time))"
        }
        bannerTimer = 2.6
        currentLap += 1
        lapElapsed = 0
        nextGateIndex = 1
        nextGateNumber = 1
        raceTime = 0
        carX = 0
        carZ = 0
        yaw = 0
        speed = 0
        speedKmh = 0
        carY = 0
        verticalVelocity = 0
        drifting = false
        driftScoreAcc = 0
        driftTime = 0
        driftComboValue = 1
        saveStored()
    }

    private func stepProps(dt: Float, forward: SIMD2<Float>) {
        for i in props.indices {
            var p = props[i]
            if p.knocked {
                p.resetTimer += dt
                p.x += p.vx * dt
                p.z += p.vz * dt
                p.y += p.vy * dt
                p.yaw += p.spinYaw * dt
                p.tiltX += p.spinX * dt
                p.tiltZ += p.spinZ * dt
                let grounded = p.y <= 0.02
                if !grounded { p.vy -= 20 * dt }
                let drag: Float = grounded ? max(0, 1 - 2.8 * dt) : max(0, 1 - 0.15 * dt)
                p.vx *= drag
                p.vz *= drag
                if grounded {
                    p.spinX *= max(0, 1 - 3.0 * dt)
                    p.spinZ *= max(0, 1 - 3.0 * dt)
                    p.spinYaw *= max(0, 1 - 2.2 * dt)
                }
                if p.y < 0 {
                    p.y = 0
                    if p.vy < -1.0 {
                        p.vy = -p.vy * 0.32
                    } else {
                        p.vy = 0
                    }
                }
                if p.resetTimer > 7.0 {
                    p.x = p.homeX
                    p.z = p.homeZ
                    p.y = 0
                    p.yaw = p.homeYaw
                    p.tiltX = 0
                    p.tiltZ = 0
                    p.vx = 0
                    p.vy = 0
                    p.vz = 0
                    p.spinX = 0
                    p.spinZ = 0
                    p.spinYaw = 0
                    p.knocked = false
                    p.resetTimer = 0
                }
            } else {
                let dx = carX - p.x
                let dz = carZ - p.z
                let isLamp = p.kind == PropKind.lamp.rawValue
                let reach: Float = isLamp ? 1.7 : 1.4
                if abs(dx) < reach && abs(dz) < reach && abs(speed) > 3.5 && carY < 0.4 {
                    p.knocked = true
                    p.resetTimer = 0
                    let pushScale: Float = isLamp ? 0.34 : 0.78
                    let impulse = speed * pushScale
                    let sideways: Float = dsign(dx) * (isLamp ? 0.35 : 0.7)
                    p.vx = forward.x * impulse - forward.y * sideways
                    p.vz = forward.y * impulse + forward.x * sideways
                    p.vy = isLamp ? 1.4 : min(7, 2.2 + abs(speed) * 0.14)
                    p.spinX = (dz > 0 ? -1 : 1) * (isLamp ? 5.5 : 9.0)
                    p.spinZ = (dx > 0 ? 1 : -1) * (isLamp ? 4.0 : 7.0)
                    p.spinYaw = isLamp ? 0 : (dx > 0 ? 5 : -5)
                    p.y = 0.01
                }
            }
            props[i] = p
        }
    }

    private func stepPedestrians(dt: Float) {
        for i in pedestrians.indices {
            var p = pedestrians[i]
            if p.diveRemaining > 0 {
                p.diveRemaining -= dt
                p.x += p.diveX * dt
                p.z += p.diveZ * dt
                let damp = max(0, 1 - 5.0 * dt)
                p.diveX *= damp
                p.diveZ *= damp
                p.phase += dt * 6
            } else {
                if p.horizontal {
                    p.x += p.dir * p.speed * dt
                    if p.x > p.centerX + p.range { p.x = p.centerX + p.range; p.dir = -1 }
                    if p.x < p.centerX - p.range { p.x = p.centerX - p.range; p.dir = 1 }
                } else {
                    p.z += p.dir * p.speed * dt
                    if p.z > p.centerZ + p.range { p.z = p.centerZ + p.range; p.dir = -1 }
                    if p.z < p.centerZ - p.range { p.z = p.centerZ - p.range; p.dir = 1 }
                }
                p.phase += dt * p.speed * 2.2
                let dx = p.x - carX
                let dz = p.z - carZ
                if dx * dx + dz * dz < 40 && abs(speed) > 3.5 && carY < 0.4 {
                    let length = max(sqrt(dx * dx + dz * dz), 0.1)
                    p.diveRemaining = 1.4
                    p.diveX = (dx / length) * 7
                    p.diveZ = (dz / length) * 7
                }
            }
            pedestrians[i] = p
        }
    }

    // MARK: - Controller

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
            if screen == .playing { togglePause() }
        }
        pauseButtonWasPressed = pausePressed
        return pad
    }

    // MARK: - World data

    private func buildTraffic() {
        traffic.removeAll()
        let routes = WorldLayout.trafficRoutes
        let kinds = WorldLayout.trafficKinds
        var rng = SeededRandom(state: 0x51A7C0DE)
        for (routeIndex, route) in routes.enumerated() {
            let carsOnRoute = 2
            let spacing = route.length / Float(carsOnRoute)
            for slot in 0..<carsOnRoute {
                let roll = rng.next()
                let kindIndex: Int
                if roll < 0.30 {
                    kindIndex = 0
                } else if roll < 0.52 {
                    kindIndex = 1
                } else if roll < 0.68 {
                    kindIndex = 2
                } else if roll < 0.84 {
                    kindIndex = 3
                } else if roll < 0.93 {
                    kindIndex = 4
                } else {
                    kindIndex = 5
                }
                let kind = kinds[kindIndex]
                let carSpeed = rng.range(kind.speedMin, kind.speedMax)
                let colorIndex = rng.int(GameTheme.trafficColors.count)
                let dist = spacing * Float(slot) + rng.range(0, 0.55) * spacing
                traffic.append(TrafficState(dist: dist, routeIndex: routeIndex, kind: kindIndex, colorIndex: colorIndex, speed: carSpeed, halfLength: kind.length / 2, halfWidth: kind.width / 2))
            }
        }
    }

    private func buildProps() {
        props.removeAll()
        var rng = SeededRandom(state: 0x0BADC0DE)
        let lot = WorldLayout.lotCenter

        for bx in WorldLayout.blocks {
            for bz in WorldLayout.blocks {
                if abs(bx - lot.x) < 1 && abs(bz - lot.y) < 1 { continue }
                for cx in [-11.4 as Float, 11.4] {
                    for cz in [-11.4 as Float, 11.4] {
                        let px = bx + cx
                        let pz = bz + cz
                        props.append(PropState(x: px, z: pz, kind: PropKind.lamp.rawValue, homeX: px, homeZ: pz))
                    }
                }
            }
        }

        var blockIndex = 0
        for bx in WorldLayout.blocks {
            for bz in WorldLayout.blocks {
                if abs(bx - lot.x) < 1 && abs(bz - lot.y) < 1 { continue }
                let side: Float = blockIndex % 2 == 0 ? 11.2 : -11.2
                let px = bx + side
                let pz = bz + (blockIndex % 4 < 2 ? 8.4 : -8.4)
                props.append(PropState(x: px, z: pz, kind: PropKind.bin.rawValue, homeX: px, homeZ: pz))
                blockIndex += 1
            }
        }

        let lotCones: [SIMD2<Float>] = [
            SIMD2(11, 49), SIMD2(25, 49), SIMD2(11, 59), SIMD2(25, 59), SIMD2(14, 55), SIMD2(22, 55)
        ]
        for point in lotCones {
            props.append(PropState(x: point.x, z: point.y, kind: PropKind.cone.rawValue, homeX: point.x, homeZ: point.y))
        }

        var harborZ: Float = 160
        while harborZ <= 222 {
            for x in [-8.3 as Float, 8.3] {
                props.append(PropState(x: x, z: harborZ, kind: PropKind.cone.rawValue, homeX: x, homeZ: harborZ))
            }
            harborZ += 16
        }

        let intersectionSpots: [SIMD2<Float>] = [
            SIMD2(-36, 0), SIMD2(36, 0), SIMD2(0, 36), SIMD2(0, -36)
        ]
        for spot in intersectionSpots {
            props.append(PropState(x: spot.x - 7.6, z: spot.y - 7.6, kind: PropKind.cone.rawValue, homeX: spot.x - 7.6, homeZ: spot.y - 7.6))
            props.append(PropState(x: spot.x + 7.6, z: spot.y + 7.6, kind: PropKind.cone.rawValue, homeX: spot.x + 7.6, homeZ: spot.y + 7.6))
        }

        let signSpots: [SIMD2<Float>] = [
            SIMD2(-43.6, -28.4), SIMD2(-28.4, 28.4), SIMD2(43.6, -43.6), SIMD2(28.4, 43.6),
            SIMD2(-64.4, -7.6), SIMD2(-79.6, 7.6), SIMD2(79.6, 7.6), SIMD2(64.4, -7.6),
            SIMD2(7.6, -79.6), SIMD2(-7.6, 79.6), SIMD2(71, 150.5), SIMD2(-58, 149)
        ]
        for point in signSpots {
            let signYaw = rng.range(0, Float.pi * 2)
            props.append(PropState(x: point.x, z: point.y, kind: PropKind.sign.rawValue, homeX: point.x, homeZ: point.y, homeYaw: signYaw, yaw: signYaw))
        }
    }

    private func buildPedestrians() {
        pedestrians.removeAll()
        var rng = SeededRandom(state: 0x7E57AB1E)
        let lot = WorldLayout.lotCenter
        var index = 0
        for bx in WorldLayout.blocks {
            for bz in WorldLayout.blocks {
                if abs(bx - lot.x) < 1 && abs(bz - lot.y) < 1 { continue }
                let horizontal = index % 2 == 0
                let offset: Float = index % 4 < 2 ? 12.4 : -12.4
                let range: Float = 8.5
                let pedSpeed = rng.range(1.0, 1.6)
                let startOffset = rng.range(-range, range)
                let dir: Float = rng.next() < 0.5 ? -1 : 1
                let colorIndex = rng.int(5)
                if horizontal {
                    pedestrians.append(PedState(x: bx + startOffset, z: bz + offset, centerX: bx, centerZ: bz, range: range, horizontal: true, dir: dir, speed: pedSpeed, phase: rng.range(0, 40), colorIndex: colorIndex))
                } else {
                    pedestrians.append(PedState(x: bx + offset, z: bz + startOffset, centerX: bx, centerZ: bz, range: range, horizontal: false, dir: dir, speed: pedSpeed, phase: rng.range(0, 40), colorIndex: colorIndex))
                }
                index += 1
            }
        }
        for i in 0..<4 {
            let cx: Float = i < 2 ? -40 : 40
            let z: Float = 150 + Float(i % 2) * 0.8
            let pedSpeed = rng.range(1.0, 1.5)
            pedestrians.append(PedState(x: cx + rng.range(-20, 20), z: z, centerX: cx, centerZ: z, range: 26, horizontal: true, dir: rng.next() < 0.5 ? -1 : 1, speed: pedSpeed, phase: rng.range(0, 40), colorIndex: rng.int(5)))
        }
    }

    // MARK: - Persistence

    private func loadStored() {
        let defaults = UserDefaults.standard
        if let value = defaults.object(forKey: "roham.bestLap") as? Double { bestLap = value }
        if let value = defaults.object(forKey: "roham.bestDrift") as? Int { bestDrift = value }
        if let value = defaults.object(forKey: "roham.totalScore") as? Int { totalScore = value }
        if let value = defaults.object(forKey: "roham.paint") as? Int { paintIndex = min(max(value, 0), GameTheme.paints.count - 1) }
        if let value = defaults.object(forKey: "roham.steer") as? Int { steeringSensitivity = min(max(value, 0), 2) }
        if let value = defaults.object(forKey: "roham.rain") as? Bool { isRaining = value }
        if let value = defaults.object(forKey: "roham.traffic") as? Bool { trafficOn = value }
        if let value = defaults.object(forKey: "roham.sound") as? Bool { soundOn = value }
        if let raw = defaults.string(forKey: "roham.camera"), let mode = CameraMode(rawValue: raw) { cameraMode = mode }
    }

    private func saveStored() {
        let defaults = UserDefaults.standard
        defaults.set(bestLap, forKey: "roham.bestLap")
        defaults.set(bestDrift, forKey: "roham.bestDrift")
        defaults.set(totalScore, forKey: "roham.totalScore")
        defaults.set(paintIndex, forKey: "roham.paint")
        defaults.set(steeringSensitivity, forKey: "roham.steer")
        defaults.set(isRaining, forKey: "roham.rain")
        defaults.set(trafficOn, forKey: "roham.traffic")
        defaults.set(soundOn, forKey: "roham.sound")
        defaults.set(cameraMode.rawValue, forKey: "roham.camera")
    }
}

private func dsign(_ value: Float) -> Float {
    if value > 0 { return 1 }
    if value < 0 { return -1 }
    return 0
}
