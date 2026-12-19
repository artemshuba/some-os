import Screen
import SomeGraphics
import someOS

/// Only the compositor task can replace these buffers or advance the pending configurations.
struct DesktopState: ~Copyable {
    let font = ConsoleBitmap.rows(height: 16)
    var manager: WindowManager
    var cadence: FrameCadence?
    private var back: Surface?
    private var front: Surface?
    private var queues: [[UInt8]] = [[], []]
    private var closing = [false, false]
    private var held = [Bool](repeating: false, count: 256)
    private var stall = false
    private var stalled = false

    init(_ mode: ScreenMode) { manager = WindowManager(size: mode.size) }

    func withImage(_ owner: LayerID.Owner, _ use: (Span<UInt8>) -> Bool) -> Bool {
        if owner == .front { return Self.read(front, use) }
        return Self.read(back, use)
    }

    private static func read(_ image: borrowing Surface?, _ use: (Span<UInt8>) -> Bool) -> Bool {
        switch image {
        case .some(let surface): return surface.pages.withBytes(use)
        case .none:
            let empty: [UInt8] = []
            return use(empty.span)
        }
    }

    mutating func receive(
        _ owner: LayerID.Owner, _ config: WindowPaint?, _ request: consuming LayerRequest?
    ) {
        guard !manager[owner].closed else { return }
        guard let config, let request, let surface = request.image, config.serial == surface.frame,
            manager[owner].commit(
                config.serial, config.width, config.height, bytes: surface.pages.byteCount,
                pageSize: PageBuffer.pageByteCount)
        else {
            manager.close(owner)
            return
        }
        if owner == .front {
            front = consume surface
        } else {
            back = consume surface
        }
    }

    /// Keep processing the other client even when a painter never returns.
    mutating func request(_ owner: LayerID.Owner, _ grant: borrowing DesktopGrant) async -> Bool {
        let i = owner.rawValue
        if !manager[owner].closed && !manager[owner].busy {
            let block = stall && owner == .back
            guard manager[owner].needsPaint || !queues[i].isEmpty || block else { return true }
            guard let serial = manager[owner].begin() else { return false }
            if block {
                stall = false
                stalled = true
            }
            let box = manager[owner].desired
            let byte = queues[i].isEmpty ? nil : queues[i].removeFirst()
            let next = WindowPaint(
                serial, width: box.contentWidth, height: box.contentHeight, byte: byte, stall: block)
            let sent = owner == .back ? next.offer(to: grant.requests.first) : next.offer(to: grant.requests.second)
            if !sent { manager.close(owner) }
        }

        if manager[owner].closed && !closing[i] {
            closing[i] = true
            if owner == .front { front = nil } else { back = nil }
            guard (try? await grant.control.send(.retire(i, stalled: stalled && owner == .back))) != nil else {
                return false
            }
            await grant.console.write("window closed \(i)")
        }
        return true
    }

    /// Physical shortcuts never turn into text. The focused client alone receives printable bytes.
    mutating func input(_ packet: SeatPacket, _ output: LayerOutput?, _ grant: borrowing DesktopGrant) async -> Bool {
        switch packet {
        case .reset(let source, _):
            if source == .keyboard {
                resetKeys()
            } else {
                manager.resetPointer()
            }
            await grant.console.write("desktop input \(source.rawValue)")
            return true
        case .pointer(_, let sample, _):
            let time = Double(grant.now()) / Double(grant.frequency)
            manager.point(sample, hit: output?.hit(sample.pixel), at: time)
            return true
        case .key(let code, let value, let text, _, _):
            let index = Int(code)
            guard held.indices.contains(index), value == 1 || held[index] else { return false }
            held[index] = value != 0
            guard value != 0 else { return false }

            // Linux input-event-codes.h. The recovery and blocked-client probes are test-only.
            let replace: UInt16 = 64
            let block: UInt16 = 66
            let enter: UInt16 = 28
            let backspace: UInt16 = 14
            if grant.testing && code == replace && value == 1 {
                try? await grant.control.send(.replaceDisplay)
                return false
            }
            guard let owner = manager.focus else { return false }
            if code == InputCode.escape {
                manager.close(owner)
                return true
            }
            if grant.testing && code == block && owner == .back {
                stall = true
                return false
            }
            let byte: UInt8? = code == enter ? 13 : (code == backspace ? 8 : text)
            if let byte {
                if queues[owner.rawValue].count < 64 {
                    queues[owner.rawValue].append(byte)
                } else {
                    manager.close(owner)
                    return true
                }
            }
            return false
        }
    }

    mutating func resetKeys() { held = [Bool](repeating: false, count: held.count) }
}
