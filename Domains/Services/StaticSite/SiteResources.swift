/// The files of the built-in site, made once when the server starts and only read after.
final class SiteResources: Sendable {
    /// The path a request for the root stands for.
    private static let indexPath = "/index.html"

    private let entries: [SiteResource]

    init(_ entries: [SiteResource]) {
        self.entries = entries
    }

    /// The file at `path`, the target's path without its query; nil when there is none.
    func resource(at path: [UInt8]) -> SiteResource? {
        let wanted = path.elementsEqual("/".utf8) ? Array(Self.indexPath.utf8) : path
        return entries.first { $0.path.utf8.elementsEqual(wanted) }
    }
}
