import ShellSession
import SomeGraphics
import someOS

/// Terminal transcript and line wrapping belong to the client. Editing and parsing belong to Shell.
struct WindowTerminal {
    private var bytes: [UInt8] = []
    private var greeted = false

    mutating func update(_ byte: UInt8?, _ port: borrowing CommandPort, _ console: borrowing Console) async -> Bool {
        if let byte {
            var batch = ShellBytes()
            guard batch.append(byte), (try? await port.shell.first.send(.bytes(batch))) != nil else { return false }
        } else if greeted {
            return true
        }

        while let output = try? await port.shell.second.receive() {
            switch output {
            case .ready: greeted = true
            case .text(let run): append(run)
            case .lineBreak: bytes.append(10)
            case .erase:
                if bytes.last != 10 { _ = bytes.popLast() }
            case .prompt: bytes.append(contentsOf: "someOS> ".utf8)
            case .request(let operation):
                var result = ShellResult.refused
                if case .launch(let id) = operation {
                    guard (try? await port.launch.first.send(id)) != nil,
                        let reply = try? await port.launch.second.receive()
                    else { return false }
                    if case .text(let run) = reply {
                        append(run)
                        result = .done
                        await console.write("foreground output \(run.count) bytes")
                    }
                }
                guard (try? await port.shell.first.send(.completion(result))) != nil else { return false }
            case .batchComplete:
                if bytes.count > 2048 { bytes.removeFirst(bytes.count - 2048) }
                return greeted
            }
        }
        return false
    }

    private mutating func append(_ run: ShellBytes) {
        for i in 0..<run.count { bytes.append(run[i]) }
    }

    func draw(_ c: WindowCanvas, _ pixels: inout MutableSpan<UInt8>) {
        let columns = (c.width - 24) / 8
        let rows = (c.height - 20) / 18
        var lines = [[UInt8]()]
        for byte in bytes {
            if byte == 10 {
                lines.append([])
            } else {
                if lines[lines.count - 1].count == columns { lines.append([]) }
                lines[lines.count - 1].append(byte)
            }
        }
        if lines.last?.count == columns { lines.append([]) }
        c.fill(0, 0, c.width, c.height, 0x132339, &pixels)
        var y = 10
        for line in lines.suffix(rows) {
            var x = 12
            let prompt = line.starts(with: "someOS> ".utf8)
            for (index, byte) in line.enumerated() {
                let color: UInt32 = prompt && index < 8 ? 0x76E3C0 : 0xE2EDF5
                c.glyph(byte, x, y, color, &pixels)
                x += 8
            }
            y += 18
        }
        c.fill(12 + (lines.last?.count ?? 0) * 8, y - 17, 7, 14, 0x76E3C0, &pixels)
    }
}
