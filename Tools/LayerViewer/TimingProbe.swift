import AppKit
import QuartzCore
import SomeGraphics

/// Measures the common software path before color conversion. Report display callbacks separately.
@MainActor
final class TimingProbe: NSObject {
    private static let frequency: UInt64 = 1_000_000_000

    private let canvas: Canvas
    private var lines = ""
    private var event: UInt64 = 0
    private var previousTarget: UInt64?
    private var finished = false
    private var failed = false

    private init(canvas: Canvas) {
        self.canvas = canvas
    }

    /// The two controlled budgets run even on a build host without a screen.
    static func verify(at directory: URL) throws {
        var measurements = ""

        for rate: UInt64 in [60, 120] {
            let probe = try make()
            try probe.timed(rate)
            measurements += probe.lines
        }

        if let screen = NSScreen.main {
            let probe = try make()
            let source = screen.displayLink(target: probe, selector: #selector(frame(_:)))
            source.add(to: .main, forMode: .common)
            defer { source.invalidate() }

            let limit = CACurrentMediaTime() + 3
            while !probe.finished && CACurrentMediaTime() < limit {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            }

            guard !probe.failed else { throw GraphicsError.invalidGeometry }
            if probe.finished { measurements += probe.lines }
        }

        try measurements.write(to: directory.appendingPathComponent("timing.txt"), atomically: true, encoding: .utf8)
    }

    private static func make() throws -> TimingProbe {
        let canvas = try Canvas(width: 640, height: 480, scale: 1)
        try canvas.open()
        return TimingProbe(canvas: canvas)
    }

    private static func ticks(_ seconds: Double = CACurrentMediaTime()) -> UInt64 {
        UInt64(seconds * Double(frequency))
    }

    private func begin() throws {
        event = Self.ticks()
        try canvas.move(to: true, at: Double(event) / Double(Self.frequency), reduced: false)
    }

    private func timed(_ rate: UInt64) throws {
        try begin()
        var cadence = try FrameCadence(start: event, frequency: Self.frequency, rate: rate)

        while !finished {
            let now = Self.ticks()
            guard now - event <= 10 * Self.frequency else { throw GraphicsError.invalidGeometry }

            if now < cadence.wake {
                Thread.sleep(forTimeInterval: Double(cadence.wake - now) / Double(Self.frequency))
                continue
            }

            finished = try !canvas.sample(at: Double(now) / Double(Self.frequency))
            let ready = Self.ticks()
            let wake = cadence.wake
            let target = cadence.target
            let skipped = try cadence.advance(after: ready)
            record(rate, wake, now, target, ready, skipped)
        }
    }

    /// The link reports the previous refresh and the predicted next refresh. Neither confirms presentation.
    @objc private func frame(_ link: CADisplayLink) {
        guard !finished else { return }

        do {
            if event == 0 { try begin() }
            let start = Self.ticks()
            let wake = Self.ticks(link.timestamp)
            let target = Self.ticks(link.targetTimestamp)
            guard target > wake else { return }
            let gap = wake - min(previousTarget ?? wake, wake)
            let skipped = (gap + (target - wake) / 2) / (target - wake)
            previousTarget = target
            finished = try !canvas.sample(at: Double(start) / Double(Self.frequency))
            record(0, wake, start, target, Self.ticks(), skipped)
        } catch {
            failed = true
            finished = true
        }
    }

    private func record(
        _ rate: UInt64, _ wake: UInt64, _ start: UInt64, _ target: UInt64, _ ready: UInt64, _ skipped: UInt64
    ) {
        lines += "sample \(rate) \(Self.frequency) \(event) \(wake) \(start) \(target) \(ready) \(ready) \(skipped)\n"
    }
}
