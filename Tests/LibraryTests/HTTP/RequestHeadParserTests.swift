import HTTP
import Testing

struct RequestHeadParserTests {
    private static let request = "GET /site.css?v=2 HTTP/1.1\r\nHost: 127.0.0.1:8080\r\nAccept: */*\r\n\r\n"

    private static let limits = RequestLimits()

    private func outcome(_ text: String, limits: RequestLimits? = limits) -> HeadOutcome {
        guard let limits else {
            Issue.record("the standard limits are refused")
            return .needsMore
        }

        var parser = RequestHeadParser(limits: limits)
        return parser.receive(contentsOf: text.utf8)
    }

    private func head(_ method: HTTPMethod, _ path: String, _ version: HTTPVersion = .http11) -> HeadOutcome {
        .complete(RequestHead(method: method, path: Array(path.utf8), version: version))
    }

    @Test func aRequestGivesItsMethodPathAndVersion() {
        #expect(outcome(Self.request) == head(.get, "/site.css"))
        #expect(outcome("HEAD / HTTP/1.0\r\n\r\n") == head(.head, "/", .http10))
        #expect(outcome("DELETE /x HTTP/1.1\r\nHost: a\r\n\r\n") == head(.other, "/x"))
        #expect(outcome("get / HTTP/1.1\r\nHost: a\r\n\r\n") == head(.other, "/"))
    }

    @Test func everySplitOfARequestGivesTheSameHead() throws {
        let bytes = Array(Self.request.utf8)
        for cut in 0...bytes.count {
            var parser = RequestHeadParser(limits: try #require(Self.limits))
            let expected = cut == bytes.count ? head(.get, "/site.css") : .needsMore
            #expect(parser.receive(contentsOf: bytes[..<cut]) == expected)
            #expect(parser.receive(contentsOf: bytes[cut...]) == head(.get, "/site.css"))
        }
    }

    @Test func onlyTheLastByteOfTheHeadCompletesIt() throws {
        var parser = RequestHeadParser(limits: try #require(Self.limits))
        let bytes = Array(Self.request.utf8)
        for byte in bytes.dropLast() { #expect(parser.receive(byte) == .needsMore) }
        #expect(parser.receive(10) == head(.get, "/site.css"))
        #expect(parser.receive(contentsOf: "garbage\r\n".utf8) == head(.get, "/site.css"))
    }

    @Test func anAbsoluteTargetWithoutAPathIgnoresSlashesInTheQuery() {
        #expect(outcome("GET http://someos?next=/site.css HTTP/1.1\r\nHost: someos\r\n\r\n") == head(.get, "/"))
    }

    @Test func absoluteTargetsNeedAnAuthority() {
        for target in ["http://", "http:///site.css", "https://?q=/bird.png"] {
            #expect(outcome("GET \(target) HTTP/1.1\r\nHost: someos\r\n\r\n") == .rejected(.badRequest))
        }
    }

    @Test func absoluteTargetsGiveTheirPath() {
        #expect(outcome("GET http://example.test/a?b HTTP/1.1\r\nHost: x\r\n\r\n") == head(.get, "/a"))
        #expect(outcome("GET HTTPS://example.test HTTP/1.1\r\nHost: x\r\n\r\n") == head(.get, "/"))
        #expect(outcome("GET * HTTP/1.1\r\nHost: x\r\n\r\n") == .rejected(.badRequest))
        #expect(outcome("GET ftp://example.test/ HTTP/1.1\r\nHost: x\r\n\r\n") == .rejected(.badRequest))
    }

    @Test func lineEndingsMayBeBareLineFeedsButNotBareCarriageReturns() {
        #expect(outcome("GET / HTTP/1.1\nHost: a\n\n") == head(.get, "/"))
        #expect(outcome("GET / HTTP/1.1\rHost: a\r\n\r\n") == .rejected(.badRequest))
        #expect(outcome("GET / HTTP/1.1\r\nHost: a\rb\r\n\r\n") == .rejected(.badRequest))
        #expect(outcome("GET / HTTP/1.1\r\nHost: a\r\n\r\r\n") == .rejected(.badRequest))
    }

    @Test func oneEmptyLineMayComeBeforeTheRequestLine() {
        #expect(outcome("\r\nGET / HTTP/1.1\r\nHost: a\r\n\r\n") == head(.get, "/"))
        #expect(outcome("\r\n\r\nGET / HTTP/1.1\r\nHost: a\r\n\r\n") == .rejected(.badRequest))
    }

    @Test func versionsOtherThanOneAreNotSupported() {
        #expect(outcome("GET / HTTP/1.2\r\nHost: a\r\n\r\n") == head(.get, "/"))
        #expect(outcome("GET / HTTP/2.0\r\n\r\n") == .rejected(.versionNotSupported))
        #expect(outcome("GET / HTTP/0.9\r\n\r\n") == .rejected(.versionNotSupported))
        for version in ["HTTP/1.10", "http/1.1", "HTTP/1", "HTTP/1.x", "HTTX/1.1"] {
            #expect(outcome("GET / \(version)\r\nHost: a\r\n\r\n") == .rejected(.badRequest), "\(version)")
        }
    }

    @Test func aMalformedRequestLineIsBad() {
        let lines = [
            "GET  / HTTP/1.1", "GET / HTTP/1.1 ", " GET / HTTP/1.1", "GET /", "GE(T / HTTP/1.1",
            "GET /a b HTTP/1.1", "GET\t/ HTTP/1.1", "GET /\u{7f} HTTP/1.1",
        ]
        for line in lines {
            #expect(outcome(line + "\r\nHost: a\r\n\r\n") == .rejected(.badRequest), "\(line)")
        }
    }

    @Test func http11NeedsExactlyOneHost() {
        #expect(outcome("GET / HTTP/1.1\r\n\r\n") == .rejected(.badRequest))
        #expect(outcome("GET / HTTP/1.1\r\nHost: a\r\nhost: b\r\n\r\n") == .rejected(.badRequest))
        #expect(outcome("GET / HTTP/1.0\r\nHost: a\r\nHOST: a\r\n\r\n") == .rejected(.badRequest))
        #expect(outcome("GET / HTTP/1.1\r\nhOsT:a\r\n\r\n") == head(.get, "/"))
    }

    @Test func malformedFieldLinesAreBad() {
        let fields = [
            "Host : a", "Host\t: a", " Folded: a", "\tFolded: a", "NoColon", ": empty", "Bad[Name]: a",
            "Nul: a\u{0}b", "Escape: \u{1b}",
        ]
        for field in fields {
            let request = "GET / HTTP/1.1\r\nHost: a\r\n\(field)\r\n\r\n"
            #expect(outcome(request) == .rejected(.badRequest), "\(field)")
        }
        #expect(outcome("GET / HTTP/1.1\r\nHost: a\r\nObsolete: caf\u{e9}\t \r\n\r\n") == head(.get, "/"))
    }

    @Test func contentIsRefusedBeforeTheRequestIsServed() {
        let cases: [(String, HeadOutcome)] = [
            ("Content-Length: 0", head(.get, "/")),
            ("Content-Length: 0\r\nContent-Length: 0", head(.get, "/")),
            ("Content-Length: 5", .rejected(.contentTooLarge)),
            ("Content-Length: 5\r\nContent-Length: 6", .rejected(.badRequest)),
            ("Content-Length: +5", .rejected(.badRequest)),
            ("Content-Length: 5, 5", .rejected(.badRequest)),
            ("Content-Length:", .rejected(.badRequest)),
            ("Content-Length: 1234567890123456789", .rejected(.badRequest)),
            ("Transfer-Encoding: chunked", .rejected(.notImplemented)),
            ("Transfer-Encoding: chunked\r\nContent-Length: 0", .rejected(.badRequest)),
            ("Content-Length: 3\r\nTransfer-Encoding: gzip", .rejected(.badRequest)),
        ]
        for (fields, expected) in cases {
            #expect(outcome("GET / HTTP/1.1\r\nHost: a\r\n\(fields)\r\n\r\n") == expected, "\(fields)")
        }
    }

    @Test func aRequestLineLongerThanItsLimitIsTooLong() throws {
        let limits = try #require(RequestLimits(requestLineByteCount: 20, headByteCount: 64))
        let fits = "GET /" + String(repeating: "a", count: 6) + " HTTP/1.1"
        #expect(fits.utf8.count == 20)
        #expect(outcome(fits + "\r\nHost: a\r\n\r\n", limits: limits) == head(.get, "/aaaaaa"))
        #expect(outcome("GET /aaaaaaa HTTP/1.1\r\nHost: a\r\n\r\n", limits: limits) == .rejected(.uriTooLong))
        #expect(outcome(String(repeating: "A", count: 80), limits: limits) == .rejected(.uriTooLong))
    }

    @Test func aHeadLongerThanItsLimitIsTooLarge() throws {
        let limits = try #require(RequestLimits(requestLineByteCount: 20, headByteCount: 40))
        let head = "GET / HTTP/1.1\r\nHost: a\r\nX: "
        let fits = head + String(repeating: "b", count: 40 - head.utf8.count - 4) + "\r\n\r\n"
        #expect(fits.utf8.count == 40)
        #expect(outcome(fits, limits: limits) == self.head(.get, "/"))
        #expect(outcome(head + String(repeating: "b", count: 40), limits: limits) == .rejected(.fieldsTooLarge))
    }

    @Test func aRefusalStaysWhateverFollows() throws {
        var parser = RequestHeadParser(limits: try #require(Self.limits))
        #expect(parser.receive(contentsOf: "GET / HTTP/3.0\r\n".utf8) == .rejected(.versionNotSupported))
        #expect(parser.receive(contentsOf: "Host: a\r\n\r\n".utf8) == .rejected(.versionNotSupported))
    }

    @Test func limitsMustLeaveRoomForTheEndOfTheHead() {
        #expect(RequestLimits(requestLineByteCount: 0) == nil)
        #expect(RequestLimits(requestLineByteCount: 10, headByteCount: 13) == nil)
        #expect(RequestLimits(requestLineByteCount: 10, headByteCount: 14) != nil)
    }
}
