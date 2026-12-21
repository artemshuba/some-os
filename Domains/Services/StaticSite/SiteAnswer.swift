import HTTP

/// The response to one request: its head, and the bytes that follow it.
struct SiteAnswer {
    /// The media type of the short text that explains an error.
    private static let errorType = "text/plain; charset=utf-8"

    /// The head of the response.
    let head: ResponseHead

    /// What follows the head: the content, unless the request was `HEAD`.
    let content: [UInt8]

    /// What the server does once the response is out, in the test build.
    let action: SiteAction

    /// The response to a request whose head ended in `outcome`, from the files of `site`.
    init(to outcome: HeadOutcome, from site: SiteResources) {
        switch outcome {
        case .complete(let request):
            self.init(to: request, from: site)

        case .rejected(let status):
            self.init(error: status)

        case .needsMore:
            // The head never ended: the session ran out of time for it.
            self.init(error: .requestTimeout)
        }
    }

    /// The response to `request`, from the files of `site`.
    private init(to request: RequestHead, from site: SiteResources) {
        guard request.method != .other else {
            self.init(error: .methodNotAllowed)
            return
        }

        #if SITE_TEST
            // The response to a request that breaks something; the client gets it only if nothing broke.
            if let action = SiteAction(path: request.path) {
                let bytes = Array("ok\n".utf8)
                self.init(status: .ok, type: Self.errorType, content: bytes, length: bytes.count, action: action)
                return
            }
        #endif

        guard let resource = site.resource(at: request.path) else {
            self.init(error: .notFound)
            return
        }

        // A response to HEAD has the fields of GET, without the content (RFC 9110, section 9.3.2).
        let content = request.method == .head ? [] : resource.bytes
        self.init(status: .ok, type: resource.type, content: content, length: resource.bytes.count, action: .none)
    }

    /// The response for `status`, with its reason as the content.
    private init(error status: HTTPStatus) {
        var bytes = Array(status.reason.utf8)
        bytes.append(0x0A)
        self.init(status: status, type: Self.errorType, content: bytes, length: bytes.count, action: .none)
    }

    /// A response of `status` for `length` bytes of `type`, of which `content` follows the head.
    private init(status: HTTPStatus, type: String, content: [UInt8], length: Int, action: SiteAction) {
        head = ResponseHead(status: status, contentType: type, contentLength: length)
        self.content = content
        self.action = action
    }
}
