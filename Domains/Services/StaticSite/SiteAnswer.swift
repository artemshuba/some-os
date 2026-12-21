import HTTP

/// The response to one request, including the content a GET would receive.
struct SiteAnswer {
    /// The media type of the short text that explains an error.
    private static let errorType = "text/plain; charset=utf-8"

    /// The head of the response.
    private let head: ResponseHead

    /// The content whose length the head gives, even for HEAD.
    private let content: [UInt8]

    /// What the server does once the response is out, in the test build.
    let action: SiteAction

    /// The bytes to send. HEAD omits the content for every status (RFC 9110, section 9.3.2).
    func encoded(headersOnly: Bool) -> [UInt8] {
        var bytes = head.encoded()
        if !headersOnly { bytes.append(contentsOf: content) }
        return bytes
    }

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
                self.init(status: .ok, type: Self.errorType, content: bytes, action: action)
                return
            }
        #endif

        guard let resource = site.resource(at: request.path) else {
            self.init(error: .notFound)
            return
        }

        self.init(status: .ok, type: resource.type, content: resource.bytes, action: .none)
    }

    /// The response for `status`, with its reason as the content.
    private init(error status: HTTPStatus) {
        var bytes = Array(status.reason.utf8)
        bytes.append(0x0A)
        self.init(status: status, type: Self.errorType, content: bytes, action: .none)
    }

    /// A response for the given content and media type.
    private init(status: HTTPStatus, type: String, content: [UInt8], action: SiteAction) {
        head = ResponseHead(status: status, contentType: type, contentLength: content.count)
        self.content = content
        self.action = action
    }
}
