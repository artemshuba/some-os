/// The first line of a request: method, target and version, each separated by one space
/// (RFC 9112, section 3).
struct RequestLine {
    /// The schemes an absolute-form target may name, which a server must accept (RFC 9112, section 3.2.2).
    private static let plainScheme = "http://"
    private static let secureScheme = "https://"

    /// The bytes of a version, such as `HTTP/1.1`.
    private static let versionByteCount = 8

    /// The name before the digits of a version.
    private static let versionName = "HTTP/"

    let method: HTTPMethod
    let path: [UInt8]
    let version: HTTPVersion

    /// The request line `line`, without its ending.
    ///
    /// - Throws: 505 for a major version other than 1, and 400 for anything malformed.
    init(_ line: ArraySlice<UInt8>) throws(RequestRejection) {
        let parts = line.split(separator: HTTPSyntax.space, omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty }) else {
            throw RequestRejection(status: .badRequest)
        }

        // The version decides first: another major version may frame its request line differently.
        version = try Self.version(parts[2])
        method = try Self.method(parts[0])
        path = try Self.path(parts[1])
    }

    /// The method `token` names.
    private static func method(_ token: ArraySlice<UInt8>) throws(RequestRejection) -> HTTPMethod {
        guard token.allSatisfy(HTTPSyntax.isToken) else { throw RequestRejection(status: .badRequest) }

        // Methods are case-sensitive (RFC 9110, section 9.1).
        if token.elementsEqual("GET".utf8) { return .get }
        if token.elementsEqual("HEAD".utf8) { return .head }
        return .other
    }

    /// The path of `target`, from its origin or absolute form, without the query.
    private static func path(_ target: ArraySlice<UInt8>) throws(RequestRejection) -> [UInt8] {
        guard target.allSatisfy(HTTPSyntax.isTarget) else { throw RequestRejection(status: .badRequest) }

        // A slash in the query cannot start the path of an absolute target.
        var rest = target.prefix { $0 != HTTPSyntax.questionMark }
        if rest.first != HTTPSyntax.slash {
            let named = [plainScheme, secureScheme].first { HTTPSyntax.matches(rest.prefix($0.utf8.count), $0) }
            guard let scheme = named else { throw RequestRejection(status: .badRequest) }

            // An absolute target needs an authority, but an absent path asks for the root.
            rest = rest.dropFirst(scheme.utf8.count)
            guard !rest.isEmpty, rest.first != HTTPSyntax.slash else {
                throw RequestRejection(status: .badRequest)
            }
            guard let start = rest.firstIndex(of: HTTPSyntax.slash) else { return [HTTPSyntax.slash] }
            rest = rest[start...]
        }

        return Array(rest)
    }

    /// The version `text` names.
    private static func version(_ text: ArraySlice<UInt8>) throws(RequestRejection) -> HTTPVersion {
        let nameByteCount = versionName.utf8.count
        let digits = text.dropFirst(nameByteCount)
        guard text.count == versionByteCount, text.prefix(nameByteCount).elementsEqual(versionName.utf8),
            let major = HTTPSyntax.decimal(digits.prefix(1), maximumDigits: 1),
            digits.dropFirst().first == HTTPSyntax.period,
            let minor = HTTPSyntax.decimal(digits.suffix(1), maximumDigits: 1)
        else {
            throw RequestRejection(status: .badRequest)
        }

        guard major == 1 else { throw RequestRejection(status: .versionNotSupported) }
        return minor == 0 ? .http10 : .http11
    }
}
