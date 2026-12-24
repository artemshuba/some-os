import HTTP
import Testing

struct ResponseHeadTests {
    private func text(_ head: ResponseHead) -> String {
        String(decoding: head.encoded(), as: UTF8.self)
    }

    @Test func aFoundResourceGivesItsTypeAndLengthInBytes() {
        let head = ResponseHead(status: .ok, contentType: "text/html; charset=utf-8", contentLength: 1234)
        #expect(
            text(head) == "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n"
                + "Content-Length: 1234\r\nConnection: close\r\n\r\n")
    }

    @Test func aResourceThatMayBeKeptSaysSo() {
        let head = ResponseHead(status: .ok, contentType: "text/css", contentLength: 3, cacheControl: "no-cache")
        #expect(
            text(head) == "HTTP/1.1 200 OK\r\nContent-Type: text/css\r\nCache-Control: no-cache\r\n"
                + "Content-Length: 3\r\nConnection: close\r\n\r\n")
    }

    @Test func aRefusedMethodNamesTheAllowedOnes() {
        let head = ResponseHead(status: .methodNotAllowed, contentType: "text/plain", contentLength: 0)
        #expect(
            text(head) == "HTTP/1.1 405 Method Not Allowed\r\nAllow: GET, HEAD\r\nContent-Type: text/plain\r\n"
                + "Content-Length: 0\r\nConnection: close\r\n\r\n")
    }

    @Test func everyStatusHasItsCodeAndReason() {
        let statuses: [(HTTPStatus, String)] = [
            (.badRequest, "400 Bad Request"), (.notFound, "404 Not Found"), (.requestTimeout, "408 Request Timeout"),
            (.contentTooLarge, "413 Content Too Large"), (.uriTooLong, "414 URI Too Long"),
            (.fieldsTooLarge, "431 Request Header Fields Too Large"), (.notImplemented, "501 Not Implemented"),
            (.serviceUnavailable, "503 Service Unavailable"), (.versionNotSupported, "505 HTTP Version Not Supported"),
        ]
        for (status, line) in statuses {
            let head = ResponseHead(status: status, contentType: "", contentLength: 0)
            #expect(text(head) == "HTTP/1.1 \(line)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
        }
    }
}
