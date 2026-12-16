/// The foreground program's first and only grant is its console writer.
enum StandardOutput {
    private static let handle = 1

    /// Writes a literal synchronously. A refusal or a short write fails the command.
    static func write(_ text: StaticString) -> Bool {
        text.withUTF8Buffer { bytes in
            // The literal's bytes stay live for the call. The kernel copies them before returning.
            unsafe trap_write(handle, bytes.baseAddress, UInt(bytes.count)) == bytes.count
        }
    }
}
