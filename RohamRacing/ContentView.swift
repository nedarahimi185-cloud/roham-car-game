import SwiftUI

struct ContentView: View {
    @StateObject private var game = DrivingSimulation()

    var body: some View {
        ZStack {
            DrivingSceneView(simulation: game)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                header
                Spacer(minLength: 0)
                drivingControls
            }
            .padding(.horizontal, 28)
            .padding(.top, 16)
            .padding(.bottom, 18)

            if game.isPaused {
                pauseOverlay
            }
        }
        .background(Color.black)
        .ignoresSafeArea()
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text("ROHAM RACING")
                    .font(.system(size: 18, weight: .black, design: .rounded))
                    .tracking(2.5)
                    .foregroundStyle(.white)
                Text("ULTRA EDITION  /  NIGHT DRIVE")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .tracking(1.2)
                    .foregroundStyle(Color.cyan.opacity(0.85))
            }
            .padding(.top, 4)

            Spacer()

            HStack(spacing: 18) {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(game.isRaining ? "RAIN  /  ON" : "RAIN  /  OFF")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(game.isRaining ? Color.cyan : Color.white.opacity(0.55))
                    Text("WET GRIP  \(game.isRaining ? "78%" : "100%")")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.65))
                }
                Button {
                    game.isRaining.toggle()
                } label: {
                    Image(systemName: "cloud.rain.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(game.isRaining ? Color.cyan : .white)
                        .frame(width: 40, height: 40)
                        .background(.black.opacity(0.42), in: Circle())
                        .overlay(Circle().stroke(Color.cyan.opacity(0.35), lineWidth: 1))
                }
                .buttonStyle(.plain)

                Button {
                    game.cycleCamera()
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "viewfinder")
                            .font(.system(size: 16, weight: .semibold))
                        Text(game.cameraMode.title)
                            .font(.system(size: 7, weight: .bold, design: .monospaced))
                    }
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 40)
                    .background(.black.opacity(0.42), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.purple.opacity(0.55), lineWidth: 1))
                }
                .buttonStyle(.plain)

                Button {
                    game.togglePause()
                } label: {
                    Image(systemName: game.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(.black.opacity(0.42), in: Circle())
                        .overlay(Circle().stroke(Color.pink.opacity(0.5), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var drivingControls: some View {
        HStack(alignment: .bottom) {
            HStack(spacing: 10) {
                HoldControl(title: "LEFT", symbol: "arrow.left", tint: .cyan) { held in
                    game.setSteeringButton(left: true, pressed: held)
                }
                HoldControl(title: "RIGHT", symbol: "arrow.right", tint: .cyan) { held in
                    game.setSteeringButton(left: false, pressed: held)
                }
            }

            Spacer(minLength: 8)

            VStack(spacing: 1) {
                Text("\(game.speedKmh)")
                    .font(.system(size: 42, weight: .black, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                HStack(spacing: 8) {
                    Text("KM/H")
                    Text("•")
                    Text("GEAR \(game.gear)")
                }
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .tracking(1.3)
                .foregroundStyle(Color.cyan.opacity(0.95))
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 9)
            .background(.black.opacity(0.48), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.18), lineWidth: 1))

            Spacer(minLength: 8)

            HStack(spacing: 10) {
                HoldControl(title: "BRAKE", symbol: "arrow.down", tint: .pink) { held in
                    game.setBrake(held ? 1 : 0)
                }
                HoldControl(title: "GAS", symbol: "bolt.fill", tint: .cyan, prominent: true) { held in
                    game.setThrottle(held ? 1 : 0)
                }
                HoldControl(title: "E-BRAKE", symbol: "hand.raised.fill", tint: .purple, compact: true) { held in
                    game.setHandbrake(held)
                }
            }
        }
    }

    private var pauseOverlay: some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(spacing: 18) {
                Text("PAUSED")
                    .font(.system(size: 30, weight: .black, design: .rounded))
                    .tracking(5)
                    .foregroundStyle(.white)
                HStack(spacing: 14) {
                    Button("RESUME") { game.togglePause() }
                        .buttonStyle(NeonMenuButton(tint: .cyan))
                    Button("RESET DRIVE") { game.reset() }
                        .buttonStyle(NeonMenuButton(tint: .pink))
                }
            }
        }
    }
}

private struct HoldControl: View {
    let title: String
    let symbol: String
    let tint: Color
    var prominent = false
    var compact = false
    let onChange: (Bool) -> Void
    @State private var isHeld = false

    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: compact ? 15 : 19, weight: .bold))
            Text(title)
                .font(.system(size: compact ? 7 : 8, weight: .black, design: .monospaced))
                .tracking(0.7)
        }
        .foregroundStyle(isHeld ? Color.black : tint)
        .frame(width: compact ? 58 : 70, height: compact ? 58 : 70)
        .background(isHeld ? tint : Color.black.opacity(prominent ? 0.66 : 0.48), in: Circle())
        .overlay(Circle().stroke(tint.opacity(prominent ? 0.95 : 0.58), lineWidth: prominent ? 2 : 1))
        .shadow(color: tint.opacity(isHeld ? 0.55 : 0.15), radius: isHeld ? 12 : 5)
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
            .font(.system(size: 12, weight: .black, design: .monospaced))
            .tracking(1.4)
            .foregroundStyle(configuration.isPressed ? Color.black : tint)
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
            .background(configuration.isPressed ? tint : Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(tint, lineWidth: 1.5))
    }
}
