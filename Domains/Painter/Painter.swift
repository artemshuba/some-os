import Screen
import SwiftOS

/// A domain that draws what the screen shows while the system starts: the Swift bird in the middle
/// of a black screen, and under it a bar that fills over ``frameCount`` frames.
///
/// It draws into two surfaces of its own pages, the bird once into each, then frame after frame
/// only the bar: while the compositor shows one surface, it draws the next frame into the other.
/// It sends each surface to the compositor, uncopied, and draws the next frame into whichever comes
/// back. It never learns whether a display died meanwhile: the compositor gives a surface back only
/// once the screen showed it.
public enum Painter: DomainProgram {
    public static let name: StaticString = "painter"

    /// The pages of its allowance: its two surfaces, 300 pages each.
    public static let allowancePages = 600

    /// The frames it draws.
    public static let frameCount = 120

    /// The surfaces it draws into in turn.
    private static let surfaceCount = 2

    public static func run(_ grant: borrowing PainterGrant) async {
        var nextFrame = 1

        // Each surface starts with the bird and the first frames' bars.
        for _ in 0..<surfaceCount {
            guard await sendFirst(frame: nextFrame, grant) else {
                return
            }

            nextFrame += 1
        }

        var shownCount = 0
        var shownInOrder = true

        // Each surface back was shown; the next frame is drawn into it, until every frame was.
        while shownCount < nextFrame - 1 {
            var surface: Surface

            do throws(ChannelError) {
                surface = try await grant.shown.receive()
            } catch {
                await grant.console.write("lost its compositor after \(shownCount) frames were shown")
                return
            }

            shownCount += 1
            shownInOrder = shownInOrder && surface.frame == shownCount

            guard nextFrame <= frameCount else {
                continue
            }

            draw(frame: nextFrame, into: &surface)
            nextFrame += 1

            guard await send(surface, grant) else {
                return
            }
        }

        await grant.console.write(
            shownInOrder
                ? "drew \(frameCount) frames into \(surfaceCount) surfaces, and had each frame back in order, shown"
                : "had its frames back out of order")
    }

    /// Takes the pages of a surface, draws the bird and frame `frame` into them, and sends the
    /// surface; returns whether it did, after a line when it did not.
    private static func sendFirst(frame: Int, _ grant: borrowing PainterGrant) async -> Bool {
        var surface: Surface

        do throws(PageError) {
            surface = Surface(try grant.allowance.take(pages: Screen.framePages), frame: frame)
        } catch {
            await grant.console.write("could not take the pages of a surface")
            return false
        }

        surface.pages.withMutableBytes { bytes in
            SwiftLogo.draw(into: &bytes, width: Screen.width, height: Screen.height)
        }
        draw(frame: frame, into: &surface)
        return await send(surface, grant)
    }

    /// Draws frame `frame`'s bar into `surface`, which holds the bird already, and numbers it.
    private static func draw(frame: Int, into surface: inout Surface) {
        surface.frame = frame
        surface.pages.withMutableBytes { bytes in ProgressBar.draw(atFrame: frame, of: frameCount, into: &bytes) }
    }

    /// Sends `surface` to the compositor; returns whether it did, after a line when it did not.
    private static func send(_ surface: consuming Surface, _ grant: borrowing PainterGrant) async -> Bool {
        do throws(ChannelError) {
            try await grant.surfaces.send(surface)
            return true
        } catch {
            await grant.console.write("lost its compositor")
            return false
        }
    }
}
