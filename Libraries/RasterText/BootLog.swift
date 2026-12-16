/// Keeps the serial log intact while fitting long diagnostics to the display at field boundaries.
public struct BootLog {
    private let prefix: [UInt8]
    private var line: [UInt8] = []

    /// Remove the common system prefix only from kernel diagnostics.
    public init(prefix: [UInt8]) {
        self.prefix = prefix
    }

    /// The fixed boot transcript can end mid-line. Bound each line independently as well.
    public mutating func receive(_ byte: UInt8, into grid: inout TextGrid) {
        if byte == 10 {
            flush(into: &grid)
        } else {
            line.append(byte)
            if line.count == 256 { flush(into: &grid) }
        }
    }

    /// Continue long lines at the next indentation level. Keep even an unbroken field.
    public mutating func flush(into grid: inout TextGrid) {
        var rest = line.dropFirst(line.starts(with: prefix) ? prefix.count : 0)
        var indent = 0

        while !rest.isEmpty {
            let room = max(1, grid.columns - indent)
            var count = min(rest.count, room)
            if rest.count > room {
                let fit = rest.prefix(room)
                if let split = fit.lastIndex(of: 44) ?? fit.lastIndex(of: 32) {
                    count = split - rest.startIndex + 1
                }
            }

            for _ in 0..<indent { grid.write(32, tone: .log) }
            for byte in rest.prefix(count) { grid.write(byte, tone: .log) }
            grid.write(10, tone: .log)
            rest = rest.dropFirst(count)
            if rest.first == 32 { rest = rest.dropFirst() }
            indent = 4
        }
        line.removeAll(keepingCapacity: true)
    }
}
