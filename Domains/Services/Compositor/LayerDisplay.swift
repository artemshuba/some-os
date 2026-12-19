import Screen
import SomeGraphics
import someOS

/// One attached output at a time, with its own history until the next display life.
struct LayerDisplay: ~Copyable {
    /// Number of successfully presented frames.
    private(set) var count = 0

    /// Includes lives that ended before attaching.
    private(set) var life = 0

    /// End of composition and observed return of the fenced frame, in hardware counts.
    private(set) var ready: UInt64 = 0
    private(set) var completed: UInt64 = 0

    private let size: DesktopSize
    private let links: Receiver<DisplayLink?>
    private var connection: DisplayConnection?
    private(set) var output: LayerOutput?
    var cursor: Point?
    private var recoveryReported = false

    init(_ links: consuming Receiver<DisplayLink?>, size: DesktopSize = .demo) {
        self.size = size
        self.links = links
    }

    /// A life can close before its first frame. The relay sends nil at the end of supervision.
    mutating func connect() async -> Bool {
        connection = nil
        output = nil

        while true {
            do throws(ChannelError) {
                guard let link = try await links.receive() else { return false }
                life += 1
                guard let frame = try? await link.frames.receive() else { continue }
                connection = DisplayConnection(life: life, link: link, frame: consume frame)
                output = try? LayerOutput(width: size.width, height: size.height, logicalSize: size)
                return output != nil
            } catch {
                return false
            }
        }
    }

    /// Never acknowledge an interrupted pass. Retry from the retained images on a fresh output.
    mutating func present(
        _ scene: LayerScene, _ back: borrowing PageBuffer, _ front: borrowing PageBuffer,
        copied: Int, _ grant: borrowing LayerGrant, intermediate: Bool = false
    ) async -> Bool {
        while var current = connection.take() {
            guard var frame = current.frame.take() else { return false }
            let work = back.withBytes { base in
                front.withBytes { top in
                    frame.withMutableBytes { bytes in
                        try? output?.draw(scene, back: base, front: top, into: &bytes, cursor: cursor)
                    }
                }
            }
            guard let work else { return false }
            ready = grant.now()

            do throws(ChannelError) {
                try await current.link.drawn.send(frame)
                current.frame = try await current.link.frames.receive()
            } catch {
                guard await connect() else { return false }
                continue
            }

            completed = grant.now()
            connection = consume current
            // A cursor or animation frame can be the first completed retry on a new life.
            if life > 1 && !recoveryReported {
                recoveryReported = true
                try? await grant.recovered.send(true)
            }

            if intermediate { return true }

            count += 1
            guard let hash = connection?.frame?.withBytes(Postcards.checksum) else { return false }
            await grant.console.write(
                "pass \(count) \(work.cleared) \(work.sampled) \(hash) copy \(copied) transfer \(Screen.frameByteCount) life \(life)"
            )

            return true
        }

        return false
    }

    /// A desktop repaint uses the same link, fence and retry rule as the retained scene.
    mutating func desktop(_ state: borrowing DesktopState, _ root: borrowing PageBuffer) async -> Bool {
        while var current = connection.take() {
            guard var frame = current.frame.take() else { return false }
            let painted = root.withBytes { wallpaper in
                state.withImage(.back) { back in
                    state.withImage(.front) { front in
                        frame.withMutableBytes { bytes in
                            (try? output?.desktop(
                                state.manager, wallpaper: wallpaper, back: back, front: front,
                                font: state.font, into: &bytes)) != nil
                        }
                    }
                }
            }
            guard painted else { return false }
            do throws(ChannelError) {
                try await current.link.drawn.send(frame)
                current.frame = try await current.link.frames.receive()
            } catch {
                guard await connect() else { return false }
                continue
            }
            connection = consume current
            count += 1
            return true
        }
        return false
    }
}
