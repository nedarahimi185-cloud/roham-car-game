import SwiftUI

struct ContentView: View {
    @StateObject private var game = DrivingSimulation()
    @State private var showResetConfirm = false

    private var nitroTint: Color { Color(red: 0.35, green: 0.72, blue: 1.0) }
    private var gasTint: Color { Color(red: 0.25, green: 0.95, blue: 0.55) }

    var body: some View {
        ZStack {
            DrivingSceneView(simulation: game)
                .ignoresSafeArea()

            if game.crashFlash > 0 {
                Color.white.opacity(Double(game.crashFlash) * 0.28)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            if game.screen == .playing && game.isNitroActive {
                RadialGradient(colors: [Color.clear, Color(red: 0.3, green: 0.75, blue: 1).opacity(0.22)], center: .center, startRadius: 100, endRadius: 430)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            if game.screen == .menu {
                MenuOverlay(game: game, showResetConfirm: $showResetConfirm)
            } else {
                drivingHUD
                if game.isPaused { pauseOverlay }
            }

            if game.screen == .playing && !game.countdownText.isEmpty {
                Text(game.countdownText)
                    .font(.system(size: 120, weight: .black, design: .rounded))
                    .foregroundStyle(game.countdownText == "GO!" ? Color.green : Color.white)
                    .shadow(color: Color.cyan.opacity(0.85), radius: 22)
                    .allowsHitTesting(false)
            }

            if game.screen == .playing && !game.banner.isEmpty {
                VStack {
                    Spacer()
                    Text(game.banner)
                        .font(.system(size: 17, weight: .black, design: .monospaced))
                        .tracking(1.4)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.7), in: Capsule())
                        .overlay(Capsule().stroke(Color.orange.opacity(0.8), lineWidth: 1.4))
                    Spacer()
                }
                .allowsHitTesting(false)
            }
        }
        .background(Color.black)
        .ignoresSafeArea()
        .confirmationDialog("RESET ALL RECORDS?", isPresented: $showResetConfirm, titleVisibility: .visible) {
            Button("RESET RECORDS", role: .destructive) { game.resetRecords() }
            Button("CANCEL", role: .cancel) {}
        } message: {
            Text("Best lap, best drift and total score will be cleared.")
        }
    }

    // MARK: - HUD

    private var drivingHUD: some View {
        VStack(spacing: 0) {
            header
            Spacer(minLength: 0)
            controls
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("ROHAM RACING")
                    .font(.system(size: 16, weight: .black, design: .rounded))
                    .tracking(2.2)
                    .foregroundStyle(.white)
                HStack(spacing: 5) {
                    Text("NIGHT DRIVE 4.0")
                    Text("•")
                    Text(game.district)
                        .foregroundStyle(game.district == "HARBOR" ? Color.orange : Color.cyan)
                }
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .tracking(1.0)
                .foregroundStyle(Color.cyan.opacity(0.85))
            }
            .padding(.top, 2)

            Spacer(minLength: 4)

            raceCenterView

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                iconButton("cloud.rain.fill", active: game.isRaining, tint: .cyan) { game.toggleRain() }
                iconButton("car.fill", active: game.trafficOn, tint: .orange) { game.toggleTraffic() }
                iconButton(game.soundOn ? "speaker.wave.2.fill" : "speaker.slash.fill", active: game.soundOn, tint: .green) { game.toggleSound() }
                Button { game.cycleCamera() } label: {
                    VStack(spacing: 1) {
                        Image(systemName: "viewfinder").font(.system(size: 11, weight: .semibold))
                        Text(game.cameraMode.title).font(.system(size: 5.2, weight: .black, design: .monospaced))
                    }
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 34)
                    .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.purple.opacity(0.55), lineWidth: 1))
                }
                .buttonStyle(.plain)
                iconButton(game.isPaused ? "play.fill" : "pause.fill", active: game.isPaused, tint: .pink) { game.togglePause() }
            }
        }
    }

    @ViewBuilder
    private var raceCenterView: some View {
        if game.isRacing {
            VStack(spacing: 0) {
                Text(WorldLayout.formatTime(game.raceTime))
                    .font(.system(size: 21, weight: .black, design: .monospaced).monospacedDigit())
                    .foregroundStyle(.white)
                Text(raceSubtitle)
                    .font(.system(size: 7, weight: .bold, design: .monospaced))
                    .tracking(0.6)
                    .foregroundStyle(Color.orange.opacity(0.95))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.orange.opacity(0.55), lineWidth: 1))
        } else {
            Button {
                game.startRace()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "flag.checkered")
                    Text("START RACE")
                }
                .font(.system(size: 10, weight: .black, design: .monospaced))
                .tracking(1.0)
                .foregroundStyle(Color.black)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.orange, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private var raceSubtitle: String {
        let total = WorldLayout.raceGates.count - 1
        let gateText: String
        if game.nextGateNumber == 0 {
            gateText = "FINISH"
        } else {
            gateText = "CP \(game.nextGateNumber)/\(total)"
        }
        let bestText = game.bestLap > 0 ? WorldLayout.formatTime(game.bestLap) : "--:--"
        return "LAP \(game.currentLap)  •  \(gateText)  •  BEST \(bestText)"
    }

    private func iconButton(_ system: String, active: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(active ? Color.black : tint)
                .frame(width: 34, height: 34)
                .background(active ? tint : Color.black.opacity(0.45), in: Circle())
                .overlay(Circle().stroke(tint.opacity(0.55), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var controls: some View {
        HStack(alignment: .bottom, spacing: 6) {
            HStack(spacing: 7) {
                HoldControl(title: "LEFT", symbol: "arrow.left", tint: .cyan) { held in
                    game.setSteeringButton(left: true, pressed: held)
                }
                HoldControl(title: "RIGHT", symbol: "arrow.right", tint: .cyan) { held in
                    game.setSteeringButton(left: false, pressed: held)
                }
            }

            Spacer(minLength: 4)

            VStack(spacing: 1) {
                if game.driftScore > 0 {
                    Text("DRIFT \(game.driftScore)  ×\(String(format: "%.1f", game.driftCombo))")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .foregroundStyle(Color.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.5), in: Capsule())
                }
                Text("\(game.speedKmh)")
                    .font(.system(size: 36, weight: .black, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                HStack(spacing: 7) {
                    Text("KM/H")
                    Text("•")
                    Text("GEAR \(game.gear)")
                }
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .tracking(1.2)
                .foregroundStyle(Color.cyan.opacity(0.95))
                Text("SCORE \(game.totalScore)  •  BEST DRIFT \(game.bestDrift)")
                    .font(.system(size: 7, weight: .bold, design: .monospaced))
                    .tracking(0.8)
                    .foregroundStyle(Color.white.opacity(0.7))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.48), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.18), lineWidth: 1))

            Spacer(minLength: 4)

            HStack(spacing: 7) {
                HoldControl(title: "BRAKE", symbol: "arrow.down", tint: .pink) { held in
                    game.setBrake(held ? 1 : 0)
                }
                HoldControl(title: "NITRO ∞", symbol: "flame.fill", tint: nitroTint, prominent: true, active: game.isNitroActive) { held in
                    game.setNitro(held)
                }
                HoldControl(title: "GAS", symbol: "bolt.fill", tint: gasTint, prominent: true) { held in
                    game.setThrottle(held ? 1 : 0)
                }
                HoldControl(title: "E-BRAKE", symbol: "hand.raised.fill", tint: .purple, compact: true) { held in
                    game.setHandbrake(held)
                }
            }
        }
    }

    // MARK: - Pause

    private var pauseOverlay: some View {
        ZStack {
            Color.black.opacity(0.74).ignoresSafeArea()
            VStack(spacing: 12) {
                Text("PAUSED")
                    .font(.system(size: 28, weight: .black, design: .rounded))
                    .tracking(4)
                    .foregroundStyle(.white)
                HStack(spacing: 10) {
                    Button("RESUME") { game.togglePause() }
                        .buttonStyle(NeonMenuButton(tint: .cyan))
                    Button("RESET DRIVE") { game.resetDrive() }
                        .buttonStyle(NeonMenuButton(tint: .pink))
                    if game.isRacing {
                        Button("END RACE") { game.endRace() }
                            .buttonStyle(NeonMenuButton(tint: .orange))
                    }
                    Button("MENU") { game.returnToMenu() }
                        .buttonStyle(NeonMenuButton(tint: .purple))
                }
                HStack(spacing: 16) {
                    recordChip("BEST LAP", game.bestLap > 0 ? WorldLayout.formatTime(game.bestLap) : "--:--.--", tint: .orange)
                    recordChip("BEST DRIFT", "\(game.bestDrift)", tint: .cyan)
                    recordChip("SCORE", "\(game.totalScore)", tint: .green)
                }
                Button("RESET RECORDS") { showResetConfirm = true }
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.6))
                    .buttonStyle(.plain)
            }
        }
    }

    private func recordChip(_ title: String, _ value: String, tint: Color) -> some View {
        VStack(spacing: 1) {
            Text(title)
                .font(.system(size: 6.5, weight: .bold, design: .monospaced))
                .foregroundStyle(tint)
            Text(value)
                .font(.system(size: 13, weight: .black, design: .monospaced))
                .foregroundStyle(.white)
        }
    }
}

private struct MenuOverlay: View {
    @ObservedObject var game: DrivingSimulation
    @Binding var showResetConfirm: Bool

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color.black.opacity(0.72), Color(red: 0.02, green: 0.03, blue: 0.09).opacity(0.84)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(spacing: 10) {
                VStack(spacing: 2) {
                    Text("ROHAM RACING")
                        .font(.system(size: 26, weight: .black, design: .rounded))
                        .tracking(4.5)
                        .foregroundStyle(.white)
                        .shadow(color: Color.cyan.opacity(0.8), radius: 12)
                    Text("ULTRA EDITION  /  HARBOR NIGHTS  /  V4.0")
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .tracking(1.4)
                        .foregroundStyle(Color.cyan.opacity(0.85))
                }
                HStack(spacing: 10) {
                    ForEach(GameMode.allCases) { mode in
                        modeButton(mode)
                    }
                }
                HStack(spacing: 12) {
                    HStack(spacing: 6) {
                        Text("PAINT")
                            .font(.system(size: 7, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.7))
                        ForEach(0..<GameTheme.paints.count, id: \.self) { index in
                            Button { game.setPaint(index) } label: {
                                Circle()
                                    .fill(Color(uiColor: GameTheme.paints[index]))
                                    .frame(width: 22, height: 22)
                                    .overlay(Circle().stroke(index == game.paintIndex ? Color.white : Color.white.opacity(0.2), lineWidth: index == game.paintIndex ? 2.2 : 1))
                                    .shadow(color: index == game.paintIndex ? Color(uiColor: GameTheme.paints[index]).opacity(0.9) : Color.clear, radius: 6)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    togglePill("RAIN", on: game.isRaining, tint: .cyan) { game.toggleRain() }
                    togglePill("TRAFFIC", on: game.trafficOn, tint: .orange) { game.toggleTraffic() }
                    togglePill("SOUND", on: game.soundOn, tint: .green) { game.toggleSound() }
                    togglePill("STEER \(steeringLabel)", on: game.steeringSensitivity != 1, tint: .purple) { game.cycleSteeringSensitivity() }
                }
                HStack(spacing: 16) {
                    statBlock("BEST LAP", game.bestLap > 0 ? WorldLayout.formatTime(game.bestLap) : "--:--.--", tint: .orange)
                    statBlock("BEST DRIFT", "\(game.bestDrift)", tint: .cyan)
                    statBlock("SCORE", "\(game.totalScore)", tint: .green)
                    Button("RESET RECORDS") { showResetConfirm = true }
                        .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.pink.opacity(0.85))
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
        }
    }

    private var steeringLabel: String {
        switch game.steeringSensitivity {
        case 0: return "LOW"
        case 2: return "HIGH"
        default: return "MED"
        }
    }

    private func modeButton(_ mode: GameMode) -> some View {
        Button { game.startMode(mode) } label: {
            VStack(spacing: 2) {
                Image(systemName: mode.icon).font(.system(size: 17, weight: .bold))
                Text(mode.title).font(.system(size: 10, weight: .black, design: .monospaced)).tracking(0.8)
                Text(mode.subtitle).font(.system(size: 6, weight: .bold, design: .monospaced)).opacity(0.7)
            }
            .foregroundStyle(.white)
            .frame(width: 148, height: 58)
            .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.cyan.opacity(0.6), lineWidth: 1.2))
        }
        .buttonStyle(.plain)
    }

    private func togglePill(_ title: String, on: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Circle().fill(on ? tint : Color.white.opacity(0.25)).frame(width: 6, height: 6)
                Text(title).font(.system(size: 7.5, weight: .bold, design: .monospaced))
            }
            .foregroundStyle(on ? tint : Color.white.opacity(0.6))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.45), in: Capsule())
            .overlay(Capsule().stroke(tint.opacity(on ? 0.65 : 0.25), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func statBlock(_ title: String, _ value: String, tint: Color) -> some View {
        VStack(spacing: 1) {
            Text(title).font(.system(size: 6.5, weight: .bold, design: .monospaced)).foregroundStyle(tint.opacity(0.9))
            Text(value).font(.system(size: 13, weight: .black, design: .monospaced)).foregroundStyle(.white)
        }
    }
}

private struct HoldControl: View {
    let title: String
    let symbol: String
    let tint: Color
    var prominent = false
    var compact = false
    var active = false
    let onChange: (Bool) -> Void
    @State private var isHeld = false

    private var lit: Bool { isHeld || active }
    private var size: CGFloat { compact ? 50 : (prominent ? 62 : 56) }

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: compact ? 13 : 17, weight: .bold))
            Text(title)
                .font(.system(size: compact ? 6.2 : 7.4, weight: .black, design: .monospaced))
                .tracking(0.4)
                .minimumScaleFactor(0.55)
                .lineLimit(1)
        }
        .foregroundStyle(lit ? Color.black : tint)
        .frame(width: size, height: size)
        .background(lit ? tint : Color.black.opacity(prominent ? 0.66 : 0.48), in: Circle())
        .overlay(Circle().stroke(tint.opacity(prominent ? 0.95 : 0.58), lineWidth: prominent ? 2 : 1))
        .shadow(color: tint.opacity(lit ? 0.6 : 0.15), radius: lit ? 12 : 5)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !isHeld else { return }
                    isHeld = true
                    onChange(true)
                }
                .onEnded { _ in
                    isHeld = false
                    onChange(false)
                }
        )
    }
}

private struct NeonMenuButton: ButtonStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .black, design: .monospaced))
            .tracking(1.2)
            .foregroundStyle(configuration.isPressed ? Color.black : tint)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(configuration.isPressed ? tint : Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(tint, lineWidth: 1.5))
    }
}
