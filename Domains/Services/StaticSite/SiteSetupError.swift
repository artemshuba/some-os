/// Why the web server could not set up what its sessions share.
enum SiteSetupError: Error {
    /// No slot was free for another capability over its pages.
    case noPages

    /// No slot was free for the channel that the shelf of revisions waits on.
    case noShelf

    /// No slot was free for another sender of the test build's requests.
    case noLinkFaults
}
