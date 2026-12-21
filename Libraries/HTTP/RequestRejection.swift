/// The status a request's head is refused with, thrown by the steps of ``RequestHeadParser``.
struct RequestRejection: Error {
    /// The status of the answer.
    let status: HTTPStatus
}
