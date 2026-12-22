import Foundation
import simd

enum GameMode: String, CaseIterable, Identifiable {
    case freeDrive
    case timeAttack
    case trafficRun

    var id: String { rawValue }

    var title: String {
        switch self {
        case .freeDrive: return "FREE DRIVE"
        case .timeAttack: return "TIME ATTACK"
        case .trafficRun: return "TRAFFIC RUN"
        }
    }

    var subtitle: String {
        switch self {
        case .freeDrive: return "CRUISE THE CITY"
        case .timeAttack: return "RACE THE CLOCK"
        case .trafficRun: return "RACE IN TRAFFIC"
        }
    }

    var icon: String {
        switch self {
        case .freeDrive: return "car.fill"
        case .timeAttack: return "stopwatch"
        case .trafficRun: return "car.2.fill"
        }
    }
}

enum GameScreen {
    case menu
    case playing
}

struct RaceGate {
    let x: Float
    let z: Float
    let vertical: Bool
}

struct TrafficKind {
    let length: Float
    let width: Float
    let speedMin: Float
    let speedMax: Float
}

struct TrafficRoute {
    let start: SIMD2<Float>
    let end: SIMD2<Float>

    var delta: SIMD2<Float> { end - start }
    var length: Float { simd_length(delta) }
    var dir: SIMD2<Float> {
        let d = delta
        return d / max(simd_length(d), 0.001)
    }
    var yaw: Float {
        let d = dir
        return atan2(-d.x, -d.y)
    }
}

struct SeededRandom {
    var state: UInt32

    mutating func next() -> Float {
        state = state &* 1664525 &+ 1013904223
        return Float((state >> 8) & 0xFFFF) / 65535.0
    }

    mutating func range(_ low: Float, _ high: Float) -> Float {
        low + next() * (high - low)
    }

    mutating func int(_ count: Int) -> Int {
        guard count > 1 else { return 0 }
        return min(count - 1, Int(next() * Float(count)))
    }
}

enum WorldLayout {
    static let roads: [Float] = [-72, -36, 0, 36, 72]
    static let blocks: [Float] = [-54, -18, 18, 54]
    static let cityLimit: Float = 86
    static let bridgeStartZ: Float = 84
    static let bridgeEndZ: Float = 134
    static let bridgeDriveLimit: Float = 6.4
    static let bridgeHalfWidth: Float = 7.6
    static let harborStartZ: Float = 134
    static let harborDriveEndZ: Float = 232
    static let harborLimitX: Float = 84
    static let boulevardZ: Float = 142
    static let harborRoadEndZ: Float = 228
    static let waterY: Float = -0.30
    static let laneOffset: Float = 2.7
    static let lotCenter = SIMD2<Float>(18, 54)
    static let rampRadius: Float = 3.1

    static let raceGates: [RaceGate] = [
        RaceGate(x: 0, z: 0, vertical: true),
        RaceGate(x: 0, z: -18, vertical: true),
        RaceGate(x: 0, z: -54, vertical: true),
        RaceGate(x: -18, z: -72, vertical: false),
        RaceGate(x: -54, z: -72, vertical: false),
        RaceGate(x: -72, z: -18, vertical: true),
        RaceGate(x: -72, z: 18, vertical: true),
        RaceGate(x: -72, z: 54, vertical: true),
        RaceGate(x: -54, z: 72, vertical: false),
        RaceGate(x: -18, z: 72, vertical: false),
        RaceGate(x: 0, z: 54, vertical: true),
        RaceGate(x: 0, z: 18, vertical: true)
    ]

    static let ramps: [SIMD2<Float>] = [
        SIMD2<Float>(18, 47.5),
        SIMD2<Float>(18, 61.5),
        SIMD2<Float>(-31, 196),
        SIMD2<Float>(31, 212)
    ]

    static let trafficKinds: [TrafficKind] = [
        TrafficKind(length: 4.3, width: 1.9, speedMin: 14, speedMax: 19),
        TrafficKind(length: 4.7, width: 1.9, speedMin: 11, speedMax: 14),
        TrafficKind(length: 5.0, width: 2.0, speedMin: 10, speedMax: 13),
        TrafficKind(length: 5.3, width: 2.0, speedMin: 10, speedMax: 13),
        TrafficKind(length: 9.0, width: 2.5, speedMin: 8, speedMax: 10),
        TrafficKind(length: 10.5, width: 2.6, speedMin: 7, speedMax: 9)
    ]

    static let trafficRoutes: [TrafficRoute] = {
        var routes: [TrafficRoute] = []
        let lane = laneOffset
        for x in roads {
            if x == 0 {
                routes.append(TrafficRoute(start: SIMD2(x + lane, 222), end: SIMD2(x + lane, -84)))
                routes.append(TrafficRoute(start: SIMD2(x - lane, -84), end: SIMD2(x - lane, 222)))
            } else {
                routes.append(TrafficRoute(start: SIMD2(x + lane, 84), end: SIMD2(x + lane, -84)))
                routes.append(TrafficRoute(start: SIMD2(x - lane, -84), end: SIMD2(x - lane, 84)))
            }
        }
        for z in roads {
            routes.append(TrafficRoute(start: SIMD2(-84, z + lane), end: SIMD2(84, z + lane)))
            routes.append(TrafficRoute(start: SIMD2(84, z - lane), end: SIMD2(-84, z - lane)))
        }
        routes.append(TrafficRoute(start: SIMD2(-78, boulevardZ + lane), end: SIMD2(78, boulevardZ + lane)))
        routes.append(TrafficRoute(start: SIMD2(78, boulevardZ - lane), end: SIMD2(-78, boulevardZ - lane)))
        return routes
    }()

    static func district(forZ z: Float) -> String {
        z > harborStartZ ? "HARBOR" : "CITY"
    }

    static func formatTime(_ t: Double) -> String {
        if t <= 0 { return "--:--.--" }
        let minutes = Int(t) / 60
        let seconds = t - Double(minutes * 60)
        return String(format: "%d:%05.2f", minutes, seconds)
    }
}
