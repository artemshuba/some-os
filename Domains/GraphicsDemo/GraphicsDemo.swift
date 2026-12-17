import Screen
import SomeGraphics
import someOS

/// A two-frame client. The second frame reuses the only buffer after presentation.
public enum GraphicsDemo: DomainProgram {
    /// Serial diagnostics for this client.
    public static let name: StaticString = "graphics"

    /// Records and presents in order, waiting for ownership between draws.
    public static func run(_ grant: borrowing GraphicsGrant) async {
        var surface: Surface

        do throws(PageError) {
            surface = Surface(try grant.allowance.take(pages: Screen.framePages), frame: 1)
        } catch {
            await grant.console.write(error == .allowanceExhausted ? "surface quota exhausted" : "allocation failed")
            return
        }

        let target = RasterTarget(
            width: Screen.width, height: Screen.height, rowBytes: Screen.width * Screen.pixelByteCount, format: .bgrx8)
        var renderer = SoftwareRenderer()
        let specimen = Specimen()

        for frame in 1...2 {
            surface.frame = frame
            let start = grant.now()
            let drawing: DrawList

            do throws(GraphicsError) {
                drawing = try specimen.drawing(frame: frame)
            } catch {
                await grant.console.write("recording refused")
                return
            }

            let recorded = grant.now()

            do throws(GraphicsError) {
                try surface.pages.withMutableBytes { bytes throws(GraphicsError) in
                    try renderer.draw(drawing, target: target, into: &bytes)
                }
            } catch {
                await grant.console.write("drawing refused")
                return
            }

            let drawn = grant.now()

            guard hasZeroFiller(surface.pages) else {
                await grant.console.write("invalid screen padding")
                return
            }

            if frame == 1 && !surface.pages.withBytes(Specimen.hasFirstMarker) {
                await grant.console.write("missing initial marker")
                return
            }

            let sent = grant.now()

            do throws(ChannelError) {
                try await grant.surfaces.send(surface)
                surface = try await grant.shown.receive()
            } catch {
                await grant.console.write("presentation closed before acknowledgement")
                return
            }

            let shown = grant.now()

            guard surface.frame == frame else {
                await grant.console.write("unexpected frame number")
                return
            }

            await grant.console.write(
                "frame \(frame) counts record \(recorded - start) raster \(drawn - recorded) present \(shown - sent)")
        }

        await grant.console.write("two frames acknowledged on one surface")
    }

    private static func hasZeroFiller(_ pages: borrowing PageBuffer) -> Bool {
        pages.withBytes { bytes in
            var offset = Screen.pixelByteCount - 1

            while offset < bytes.count {
                if bytes[offset] != 0 { return false }
                offset += Screen.pixelByteCount
            }

            return true
        }
    }
}
