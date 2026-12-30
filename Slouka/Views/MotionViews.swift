import SwiftUI
import CoreMotion

struct AuthHeaderPattern: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var offset = CGPoint.zero

    @State private var appeared = false

    var symbols = ["key.horizontal.fill", "lock.fill", "person.fill"]
    private let spacing: CGFloat = 56
    private var moving: Bool { !reduceMotion && phase == .active }

    var body: some View {
        Canvas { context, size in
            let icons = symbols.indices.compactMap { context.resolveSymbol(id: $0) }
            guard icons.count == symbols.count else { return }
            let firstColumn = Int(floor(-offset.x / spacing)) - 1
            let firstRow = Int(floor(-offset.y / spacing)) - 1
            for column in firstColumn...(firstColumn + Int(ceil(size.width / spacing)) + 2) {
                for row in firstRow...(firstRow + Int(ceil(size.height / spacing)) + 2) {
                    let index = ((column + row) % icons.count + icons.count) % icons.count
                    let stagger = column.isMultiple(of: 2) ? 0 : spacing / 2
                    context.draw(icons[index], at: CGPoint(x: CGFloat(column) * spacing + offset.x,
                                                           y: CGFloat(row) * spacing + stagger + offset.y))
                }
            }
        } symbols: {
            ForEach(symbols.indices, id: \.self) { index in
                Image(systemName: symbols[index]).resizable().scaledToFit()
                    .frame(width: 44, height: 44).foregroundStyle(.primary).tag(index)
            }
        }
        .opacity(appeared || reduceMotion ? 0.07 : 0)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: moving) {
            guard moving else { return }
            if !appeared {
                do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
                withAnimation(.easeOut(duration: 0.5)) { appeared = true }
            }
            await drift()
        }
    }

    @MainActor private func drift() async {
        var sensor: CMMotionManager?
        #if !targetEnvironment(simulator)
        if !ProcessInfo.processInfo.isiOSAppOnMac {
            let motion = CMMotionManager()
            if motion.isDeviceMotionAvailable {
                motion.deviceMotionUpdateInterval = 1.0 / 30
                motion.startDeviceMotionUpdates()
                sensor = motion
            }
        }
        #endif
        defer { sensor?.stopDeviceMotionUpdates() }

        var origin: CGVector?
        var orientation = UIDeviceOrientation.portrait
        var velocity = CGVector(dx: 0, dy: -1)
        var lastTick = CACurrentMediaTime()
        let period = spacing * CGFloat(symbols.count * 2)

        while !Task.isCancelled {
            do { try await Task.sleep(for: .milliseconds(33)) } catch { return }
            let now = CACurrentMediaTime()
            let elapsed = min(now - lastTick, 0.1)
            lastTick = now
            var target = CGVector(dx: 1, dy: -1)
            var speed = spacing / 6
            if let gravity = sensor?.deviceMotion?.gravity {
                let deviceOrientation = UIDevice.current.orientation
                if deviceOrientation.isValidInterfaceOrientation, deviceOrientation != orientation {
                    orientation = deviceOrientation
                    origin = nil
                }
                let direction: CGVector
                switch orientation {
                case .landscapeLeft: direction = CGVector(dx: -gravity.y, dy: -gravity.x)
                case .landscapeRight: direction = CGVector(dx: gravity.y, dy: gravity.x)
                case .portraitUpsideDown: direction = CGVector(dx: -gravity.x, dy: gravity.y)
                default: direction = CGVector(dx: gravity.x, dy: -gravity.y)
                }
                let neutral = origin ?? direction
                origin = neutral
                target = CGVector(dx: steering(direction.dx - neutral.dx),
                                  dy: -1 + steering(direction.dy - neutral.dy))
                let limit = max(1, hypot(target.dx, target.dy) / 3)
                target.dx /= limit
                target.dy /= limit
                speed = spacing / 4.5
            }
            let blend = 1 - exp(-elapsed / 0.09)
            velocity.dx += (target.dx - velocity.dx) * blend
            velocity.dy += (target.dy - velocity.dy) * blend
            offset = CGPoint(x: (offset.x + velocity.dx * elapsed * speed).truncatingRemainder(dividingBy: period),
                             y: (offset.y + velocity.dy * elapsed * speed).truncatingRemainder(dividingBy: period))
        }
    }

    private func steering(_ gravityDelta: CGFloat) -> CGFloat {
        let magnitude = min(1, max(0, (abs(gravityDelta) * 2 - 0.06) / 0.94))
        return (gravityDelta < 0 ? -2.8 : 2.8) * magnitude
    }
}

struct TiltPattern: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var sensor = CMMotionManager()
    @State private var tilt = CGSize.zero

    var body: some View {
        Image(systemName: "character.book.closed.fill")
            .font(.system(size: 130, weight: .light)).foregroundStyle(Color.accentColor.opacity(0.09))
            .rotationEffect(.degrees(-14)).offset(tilt).padding()
            .accessibilityHidden(true)
            .onAppear { update() }
            .onChange(of: reduceMotion) { _, _ in update() }
            .onChange(of: phase) { _, _ in update() }
            .onDisappear { sensor.stopDeviceMotionUpdates() }
    }

    private func update() {
        sensor.stopDeviceMotionUpdates()
        tilt = .zero
        guard !reduceMotion, phase == .active, sensor.isDeviceMotionAvailable else { return }
        sensor.deviceMotionUpdateInterval = 1 / 24
        sensor.startDeviceMotionUpdates(to: .main) { sample, _ in
            guard let gravity = sample?.gravity else { return }
            let offset = CGSize(width: gravity.x * 11, height: gravity.y * 8)
            Task { @MainActor in tilt = offset }
        }
    }
}

struct FlameView: View {
    let mode: String
    let transitions: Bool
    let reduceMotion: Bool
    var body: some View {
        Image(systemName: mode == "off" ? "flame" : "flame.fill")
            .foregroundStyle(mode == "off" ? Color.secondary : .orange)
            .symbolEffect(.pulse, options: .repeating, isActive: mode == "dynamic" && !reduceMotion)
            .contentTransition(.symbolEffect(.replace))
            .animation(transitions && !reduceMotion ? .easeInOut(duration: 0.3) : nil, value: mode)
            .accessibilityHidden(true)
    }
}

struct FlipCard: View {
    let front: String
    let back: String
    let revealed: Bool
    let reduceMotion: Bool

    var body: some View {
        ZStack {
            face("Згадайце адказ", text: front)
                .modifier(CardFace(angle: reduceMotion ? 0 : (revealed ? -180 : 0)))
                .opacity(reduceMotion && revealed ? 0 : 1)
                .accessibilityHidden(revealed)
            face("Адказ", text: back)
                .modifier(CardFace(angle: reduceMotion ? 0 : (revealed ? 0 : 180)))
                .opacity(reduceMotion && !revealed ? 0 : 1)
                .accessibilityHidden(!revealed)
        }
        .animation(reduceMotion ? .easeOut(duration: 0.12) : .easeInOut(duration: 0.42), value: revealed)
    }

    private func face(_ label: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(label.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(text).font(.system(.title2, design: .serif)).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(24).frame(maxWidth: .infinity, minHeight: 190)
        .background(Color.accentColor.opacity(0.11), in: RoundedRectangle(cornerRadius: 22))
    }
}

private struct CardFace: AnimatableModifier {
    nonisolated var angle: Double
    nonisolated var animatableData: Double { get { angle } set { angle = newValue } }
    func body(content: Content) -> some View {
        content.opacity(abs(angle) < 90 ? 1 : 0)
            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0))
    }
}
