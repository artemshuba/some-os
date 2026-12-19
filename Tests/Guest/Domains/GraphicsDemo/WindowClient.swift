import Screen
import ShellSession
import SomeGraphics
import someOS

/// Private channels for the terminal. The inspector receives neither.
public struct CommandPort: ~Copyable, Sendable {
    public typealias Effects = Pair<Sender<ShellOperation>, Receiver<ShellInput>>

    let shell: Pair<Sender<ShellInput>, Receiver<ShellOutput>>
    let effects: Effects

    public init(
        shell: consuming Pair<Sender<ShellInput>, Receiver<ShellOutput>>,
        effects: consuming Effects
    ) {
        self.shell = shell
        self.effects = effects
    }
}

public struct WindowClientGrant: ~Copyable, Sendable {
    let console: Console
    let allowance: PageAllowance
    let port: WindowPaint.Client
    let commands: CommandPort?
    let mode: ScreenMode
    let memoryMiB: UInt64

    public init(
        console: consuming Console, allowance: consuming PageAllowance, port: consuming WindowPaint.Client,
        mode: ScreenMode, memoryMiB: UInt64, commands: consuming CommandPort?
    ) {
        self.console = console
        self.allowance = allowance
        self.port = port
        self.mode = mode
        self.memoryMiB = memoryMiB
        self.commands = consume commands
    }
}

/// Each instance owns its own pages and state. No shared mutable view tree.
public enum WindowClient: DomainProgram {
    public static let name: StaticString = "window"

    public static func run(_ grant: borrowing WindowClientGrant) async {
        var terminal = WindowTerminal()
        let font = ConsoleBitmap.rows(height: 16)

        while let request = try? await grant.port.first.receive() {
            if request.stall {
                // A client still holding a page and never observing the next request.
                guard let page = try? grant.allowance.take(pages: 1) else { return }
                await grant.console.write("inspector stalled with \(page.byteCount) bytes")
                _ = try? await grant.port.first.receive()
                await grant.console.write("unexpected resume \(page.byteCount)")
                return
            }
            let work = grant.mode.size.workArea
            guard (224...work.contentWidth).contains(request.width), (120...work.contentHeight).contains(request.height)
            else { return }
            let bytes = request.width * request.height * 4
            let count = (bytes + PageBuffer.pageByteCount - 1) / PageBuffer.pageByteCount
            guard var page = try? grant.allowance.take(pages: count) else { return }
            let canvas = WindowCanvas(width: request.width, height: request.height, font: font)

            switch grant.commands {
            case .some(let commands):
                guard await terminal.update(request.byte, commands, grant.console) else { return }
                page.withMutableBytes { pixels in terminal.draw(canvas, &pixels) }
            case .none:
                if let byte = request.byte { await grant.console.write("system input \(byte)") }
                page.withMutableBytes { pixels in inspector(canvas, grant.mode, grant.memoryMiB, &pixels) }
            }

            let image = Surface(page, frame: request.serial)
            guard (try? await grant.port.second.send(Pair(request, image))) != nil else { return }
        }
    }

    private static func inspector(
        _ c: WindowCanvas, _ mode: ScreenMode, _ memory: UInt64, _ bytes: inout MutableSpan<UInt8>
    ) {
        c.fill(0, 0, c.width, c.height, DesktopPalette.panel, &bytes)
        c.fill(16, 16, 32, 32, DesktopPalette.accent, &bytes)
        c.text("OS", 24, 24, DesktopPalette.ink, &bytes)
        c.text("\(SystemIdentity.name)", 60, 16, DesktopPalette.ink, &bytes)
        c.text("\(SystemIdentity.version)", 60, 33, DesktopPalette.detail, &bytes)
        c.fill(16, 60, c.width - 32, 1, 0xE1D9D0, &bytes)
        let rows = [
            ("CPU", "AArch64"), ("Memory", "\(memory) MiB"),
            ("Display", "\(mode.width) x \(mode.height)"), ("GPU", "VirtIO"),
        ]
        var y = 73
        for (label, value) in rows where y + 18 < c.height {
            c.text(label, 16, y, DesktopPalette.secondary, &bytes)
            c.text(value, 112, y, DesktopPalette.ink, &bytes)
            y += 25
        }
        if c.height > 202 {
            c.fill(16, c.height - 34, c.width - 32, 1, 0xE1D9D0, &bytes)
            c.text("Embedded Swift", 16, c.height - 26, DesktopPalette.detail, &bytes)
        }
    }
}
