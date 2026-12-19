/// Only complete, in-bounds ASCII lines reach the parser.
public enum Command: Equatable {
    case empty
    case unknown
    case help
    case about
    case version
    case shutdown

    /// A command must match every byte, including case and whitespace.
    public static func parse(_ bytes: [UInt8]) -> Command {
        if bytes.isEmpty { return .empty }
        if bytes.elementsEqual("help".utf8) { return .help }
        if bytes.elementsEqual("about".utf8) { return .about }
        if bytes.elementsEqual("version".utf8) { return .version }
        if bytes.elementsEqual("shutdown".utf8) { return .shutdown }
        return .unknown
    }
}
