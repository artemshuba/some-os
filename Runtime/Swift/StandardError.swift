/// The program's diagnostics, apart from its output: `print("…", to: &diagnostics)` writes there.
///
/// Every text is handed over at once and nothing waits. A refusal or a short write is remembered, as one
/// of the output is, and the program cannot exit with 0.
public struct StandardError: TextOutputStream {
    public init() {}

    public mutating func write(_ string: String) {
        var string = string

        string.withUTF8 { bytes in
            // The call copies the bytes before it returns.
            let accepted = unsafe diagnostics_write(bytes.baseAddress, UInt(bytes.count))

            if accepted != bytes.count {
                output_lose()
            }
        }
    }
}
