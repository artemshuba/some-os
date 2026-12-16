import RasterText
import Screen
import someOS

/// The graphical console. The grid survives both presentation and a display restart.
public enum Terminal: DomainProgram {
    /// Domain name in scheduler diagnostics.
    public static let name: StaticString = "terminal"

    /// Owns the text state and lends the same rendered surface to each presentation.
    public static func run(_ grant: borrowing TerminalGrant) async {
        guard let view = Viewport(width: grant.mode.width, height: grant.mode.height) else { return }
        let font = RasterFont(height: view.fontHeight, rows: ConsoleBitmap.rows(height: view.fontHeight))
        var raster = TextRaster(view: view, font: font)
        var grid = TextGrid(columns: view.columns, rows: view.rows)
        var cursor = true
        var surface: Surface

        do throws(PageError) {
            surface = Surface(try grant.allowance.take(pages: grant.mode.pages), frame: 0)
        } catch {
            try? await grant.ready.send(false)
            return
        }

        do throws(ChannelError) {
            try await grant.ready.send(true)
            while true {
                let packet = try await grant.input.receive()
                switch packet.kind {
                case .blink: cursor.toggle()
                case .summary(let info):
                    cursor = true
                    BootPanel.write(info, to: &grid)
                case .prompt, .output:
                    let tone: TextGrid.Tone
                    if case .prompt = packet.kind { tone = .prompt } else { tone = .text }
                    if packet.count > 0 { cursor = true }
                    for index in 0..<packet.count {
                        grid.write(packet.bytes[index], tone: tone)
                    }
                }

                guard packet.present else { continue }
                surface.pages.withMutableBytes { pixels in
                    raster.draw(grid, cursor: cursor, into: &pixels)
                }
                surface.frame += 1
                try await grant.surfaces.send(surface)
                surface = try await grant.shown.receive()
            }
        } catch {
            return
        }
    }
}
