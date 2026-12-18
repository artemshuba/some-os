import Screen
import someOS

/// A domain that brings the painter's frames to the screen through the display, and outlives the
/// display's lives.
///
/// For each surface the painter sends, it copies the surface into the display's frame, the one
/// copy, gives the frame to the display to be shown, and once the display hands the frame back
/// gives the surface back to the painter. When the display's life ends, its channels close: the
/// compositor waits for the link to its next life, which the kernel gives it, takes that life's
/// frame, and shows the same surface again. The painter only waits a little longer.
///
/// After the last frame it lets the display's frame go, says so, and waits until the kernel lets it
/// end, so that the screen can be checked meanwhile.
public enum Compositor: DomainProgram {
    public static let name: StaticString = "compositor"

    public static func run(_ grant: borrowing CompositorGrant) async {
        guard var connection = await connect(after: 0, grant) else {
            await grant.console.write("found no display")
            return
        }

        var runs: [ShownRun] = []

        // Each surface goes back once shown; the painter closes its channel after its last.
        while true {
            let surface: Surface

            do throws(ChannelError) {
                surface = try await grant.surfaces.receive()
            } catch {
                break
            }

            guard await show(surface, through: &connection, grant) else {
                await grant.console.write("lost its display for good")
                return
            }

            if grant.lastShown != nil {
                record(surface.frame, shownBy: connection.life, in: &runs)
            }

            guard await giveBack(surface, grant) else {
                return
            }
        }

        // The device keeps the frame's pages until its reset; the screen shows what it was given.
        guard grant.lastShown != nil, !runs.isEmpty else { return }
        connection.frame = nil
        await grant.console.write("showed frames \(describe(runs)), each run through one life of the display")
        try? await grant.lastShown?.send(true)
        _ = try? await grant.hold?.receive()
    }

    /// Waits for the link to the next life of the display after life `life`, and for that life's
    /// frame; nil when the kernel gives no more links.
    private static func connect(after life: Int, _ grant: borrowing CompositorGrant) async -> DisplayConnection? {
        var life = life

        // A life may end before it hands its frame over: the next is waited for then.
        while true {
            let link: DisplayLink

            do throws(ChannelError) {
                link = try await grant.displays.receive()
            } catch {
                return nil
            }

            life += 1

            do throws(ChannelError) {
                let frame = try await link.frames.receive()
                return DisplayConnection(life: life, link: link, frame: frame)
            } catch {
                continue
            }
        }
    }

    /// Copies `surface` into the display's frame and has the display show it, through the next
    /// life when this one ends; returns whether a life showed it, false when no life is left.
    private static func show(
        _ surface: borrowing Surface,
        through connection: inout DisplayConnection,
        _ grant: borrowing CompositorGrant
    ) async -> Bool {
        while true {
            guard var frame = connection.frame.take() else {
                preconditionFailure("the compositor held no frame between two")
            }

            surface.pages.withBytes { source in
                frame.withMutableBytes { target in copy(source, into: &target) }
            }

            do throws(ChannelError) {
                try await connection.link.drawn.send(frame)
                connection.frame = try await connection.link.frames.receive()
                return true
            } catch {
                guard let next = await connect(after: connection.life, grant) else {
                    return false
                }

                connection = next
            }
        }
    }

    /// Gives `surface` back to the painter; returns whether it did, after a line when it did not.
    private static func giveBack(_ surface: consuming Surface, _ grant: borrowing CompositorGrant) async -> Bool {
        do throws(ChannelError) {
            try await grant.shown.send(surface)
            return true
        } catch {
            await grant.console.write("lost its painter")
            return false
        }
    }

    /// Copies the bytes of `source` into `target`, as many as the shorter holds.
    private static func copy(_ source: Span<UInt8>, into target: inout MutableSpan<UInt8>) {
        for index in 0..<min(source.count, target.count) {
            target[index] = source[index]
        }
    }

    /// Adds frame `frame`, shown by life `life` of the display, to `runs`.
    private static func record(_ frame: Int, shownBy life: Int, in runs: inout [ShownRun]) {
        guard let last = runs.indices.last, runs[last].life == life else {
            runs.append(ShownRun(life: life, first: frame, last: frame))
            return
        }

        runs[last].last = frame
    }

    /// `runs` in words: each run's first and last frame, joined by "and".
    private static func describe(_ runs: [ShownRun]) -> String {
        var words = ""

        for run in runs {
            words += words.isEmpty ? "" : " and "
            words += "\(run.first) to \(run.last)"
        }

        return words
    }
}
