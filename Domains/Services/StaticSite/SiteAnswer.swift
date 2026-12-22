import HTTP
import SiteFormat

/// The response to one request, including the content a GET would receive.
struct SiteAnswer {
    /// How long a client may keep a file whose path names its version: a year, the most that caches heed. Its
    /// bytes never change.
    private static let versionedCaching = "public, max-age=31536000, immutable"

    /// How a client may keep any other published file: it must ask again before each use, since the next
    /// revision may change it.
    private static let plainCaching = "no-cache"

    /// The media type of the short text that explains an error.
    private static let errorType = "text/plain; charset=utf-8"

    /// The head of the response.
    private let head: ResponseHead

    /// The content whose length the head gives, even for HEAD.
    private let content: SiteBody

    /// What the server does before the response, in the test build.
    let action: SiteAction

    /// The response to a request whose head ended in `outcome`, from `source`, where `site` is the built-in one.
    init(to outcome: HeadOutcome, from source: SiteSource, builtIn site: SiteResources) {
        switch outcome {
        case .complete(let request):
            self.init(to: request, from: source, builtIn: site)

        case .rejected(let status):
            self.init(error: status)

        case .needsMore:
            // The head never ended: the session ran out of time for it.
            self.init(error: .requestTimeout)
        }
    }

    /// The response for `status`, with its reason as the content.
    init(error status: HTTPStatus) {
        var bytes = Array(status.reason.utf8)
        bytes.append(0x0A)
        self.init(status: status, type: Self.errorType, content: bytes, action: .none)
    }

    /// The response to `request`, from `source`, where `site` is the built-in one.
    private init(to request: RequestHead, from source: SiteSource, builtIn site: SiteResources) {
        guard request.method != .other else {
            self.init(error: .methodNotAllowed)
            return
        }

        #if SITE_TEST
            // The response to a request that breaks something; the client gets it only if nothing broke.
            if let action = SiteAction(path: request.path) {
                let bytes = Array("ok\n".utf8)
                self.init(status: .ok, type: Self.errorType, content: bytes, action: action)
                return
            }
        #endif

        switch source {
        case .builtIn:
            guard let resource = site.resource(at: request.path) else {
                self.init(error: .notFound)
                return
            }

            self.init(status: .ok, type: resource.type, content: resource.bytes, action: .none)

        case .published(let revision):
            guard let file = revision.manifest.file(at: request.path) else {
                self.init(error: .notFound)
                return
            }

            self.init(file, from: revision)

        case .unavailable:
            self.init(error: .serviceUnavailable)
        }
    }

    /// The response that sends `file` of `revision`.
    private init(_ file: SiteFile, from revision: SiteRevision) {
        head = ResponseHead(
            status: .ok, contentType: String(decoding: file.type, as: UTF8.self),
            contentLength: Int(clamping: file.byteCount),
            cacheControl: file.isVersioned ? Self.versionedCaching : Self.plainCaching)
        content = .stored(file, revision)
        action = .none
    }

    /// A response for the given content and media type.
    private init(status: HTTPStatus, type: String, content: [UInt8], action: SiteAction) {
        head = ResponseHead(status: status, contentType: type, contentLength: content.count)
        self.content = .bytes(content)
        self.action = action
    }

    /// The bytes to send at once. HEAD omits the content for every status (RFC 9110, section 9.3.2).
    func encoded(headersOnly: Bool) -> [UInt8] {
        var bytes = head.encoded()
        if !headersOnly, case .bytes(let content) = content { bytes.append(contentsOf: content) }

        return bytes
    }

    /// The published file whose bytes follow, and its revision; nil when nothing does.
    func storedContent(headersOnly: Bool) -> (file: SiteFile, revision: SiteRevision)? {
        guard !headersOnly, case .stored(let file, let revision) = content, file.byteCount > 0 else {
            return nil
        }

        return (file, revision)
    }
}
