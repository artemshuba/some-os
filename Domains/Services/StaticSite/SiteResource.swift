/// One file of the built-in site: where it is, what it is and its bytes.
struct SiteResource: Sendable {
    /// The path a request names it by, which starts with `/`.
    let path: String

    /// Its media type, for `Content-Type`.
    let type: String

    /// Its bytes, as the build made them.
    let bytes: [UInt8]
}
