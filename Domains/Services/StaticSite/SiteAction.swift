/// What the server does before a response: nothing, unless the test build was asked to break something.
enum SiteAction: Equatable {
    /// Nothing more.
    case none

    /// The server faults, so that its supervisor starts it again.
    case faultSite

    /// The kernel breaks the network driver at its next transmission: the response.
    case faultLink

    /// The server asks for changes of the published site, which the storage domain must refuse, or faults.
    case changeSite

    #if SITE_TEST
        /// The path of the test build's request that has the server ask for changes of the published site.
        private static let changeSitePath = "/test/change-site"

        /// The path of the test build's request that faults the server.
        private static let faultSitePath = "/test/fault-site"

        /// The path of the test build's request that breaks the network driver.
        private static let faultLinkPath = "/test/fault-link"

        /// The action the test build's request for `path` asks for; nil for any other path.
        init?(path: [UInt8]) {
            if path.elementsEqual(Self.faultSitePath.utf8) {
                self = .faultSite
            } else if path.elementsEqual(Self.faultLinkPath.utf8) {
                self = .faultLink
            } else if path.elementsEqual(Self.changeSitePath.utf8) {
                self = .changeSite
            } else {
                return nil
            }
        }
    #endif
}
