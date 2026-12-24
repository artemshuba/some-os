import SiteFormat

/// What a parser said of a request that came in runs: the request, the files' bytes put back together, and
/// how it ended.
struct ParsedPublication: Equatable {
    var requests: [PublicationRequest] = []
    var contents: [Int: [UInt8]] = [:]
    var endedFiles: [Int] = []
    var refusal: PublicationRefusal?

    /// Whether every run of content came where the one before it in its file ended.
    var isInOrder = true

    /// Gives `runs` to a new parser one after another, then the end.
    init(_ runs: [ArraySlice<UInt8>]) {
        var parser = PublicationParser()

        for run in runs {
            let bytes = Array(run)
            var position = 0
            takeEvents(of: &parser, in: bytes, from: &position)

            if refusal == nil, position != bytes.count {
                isInOrder = false
            }
        }

        refusal = parser.end()
    }

    init(_ bytes: [UInt8]) {
        self.init([bytes[...]])
    }

    private mutating func takeEvents(
        of parser: inout PublicationParser, in bytes: [UInt8], from position: inout Int
    ) {
        while true {
            switch parser.next(in: bytes.span, from: &position) {
            case .needsMore:
                return
            case .request(let request):
                requests.append(request)
            case .content(let range, let file, let offset):
                isInOrder = isInOrder && offset == UInt64(contents[file, default: []].count)
                contents[file, default: []] += bytes[range]
            case .fileEnded(let file):
                endedFiles.append(file)
            case .refused(let reason):
                refusal = reason
                return
            }
        }
    }
}
