/// The status line and fields of a response from a static site, which always closes its connection
/// after one response (RFC 9112, section 9.6).
public struct ResponseHead: Equatable, Sendable {
    /// The line ending of the status line and the fields.
    private static let lineEnding = "\r\n"

    /// The version of every status line: the highest the server conforms to (RFC 9110, section 2.5).
    private static let version = "HTTP/1.1 "

    /// The status of the response.
    public let status: HTTPStatus

    /// The media type of the content, such as `text/html; charset=utf-8`; empty for none.
    public let contentType: String

    /// The bytes of the content, which a response to `HEAD` gives without sending them.
    public let contentLength: Int

    /// How long and by whom the response may be kept, such as `no-cache`; empty to say nothing of it.
    public let cacheControl: String

    /// A head with `status`, describing content of `contentType` and `contentLength` bytes, which may be kept as
    /// `cacheControl` says.
    public init(status: HTTPStatus, contentType: String, contentLength: Int, cacheControl: String = "") {
        self.status = status
        self.contentType = contentType
        self.contentLength = contentLength
        self.cacheControl = cacheControl
    }

    /// The head's bytes, through the empty line that ends it.
    public func encoded() -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.append(contentsOf: Self.version.utf8)
        Self.appendDecimal(Int(status.rawValue), to: &bytes)
        bytes.append(HTTPSyntax.space)
        bytes.append(contentsOf: status.reason.utf8)
        bytes.append(contentsOf: Self.lineEnding.utf8)

        // A 405 names the methods the target allows (RFC 9110, section 15.5.6).
        if status == .methodNotAllowed { Self.appendField("Allow: GET, HEAD", to: &bytes) }
        if !contentType.isEmpty { Self.appendField("Content-Type: " + contentType, to: &bytes) }
        if !cacheControl.isEmpty { Self.appendField("Cache-Control: " + cacheControl, to: &bytes) }

        bytes.append(contentsOf: "Content-Length: ".utf8)
        Self.appendDecimal(contentLength, to: &bytes)
        bytes.append(contentsOf: Self.lineEnding.utf8)
        Self.appendField("Connection: close", to: &bytes)

        bytes.append(contentsOf: Self.lineEnding.utf8)
        return bytes
    }

    /// Appends the field line `field` and its ending to `bytes`.
    private static func appendField(_ field: String, to bytes: inout [UInt8]) {
        bytes.append(contentsOf: field.utf8)
        bytes.append(contentsOf: lineEnding.utf8)
    }

    /// Appends the decimal digits of `value`, which is not negative, to `bytes`.
    private static func appendDecimal(_ value: Int, to bytes: inout [UInt8]) {
        var digits: [UInt8] = []
        var rest = value
        repeat {
            digits.append(UInt8(truncatingIfNeeded: rest % 10) + 0x30)
            rest /= 10
        } while rest > 0

        bytes.append(contentsOf: digits.reversed())
    }
}
