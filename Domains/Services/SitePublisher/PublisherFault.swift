#if SITE_TEST
    import SiteFormat

    /// Where the publisher of the test build faults on purpose, when a file of the publication has the path that asks
    /// for it.
    enum PublisherFault {
        /// All of the publication is in the transaction, and nothing is committed.
        case beforeCommit

        /// The publication is the newest revision, and the client was not told.
        case afterCommit

        /// The path that asks for this fault.
        private var path: String {
            switch self {
            case .beforeCommit: "/test/fault-before-commit"
            case .afterCommit: "/test/fault-after-commit"
            }
        }

        /// Faults if a file of `list` asks for it.
        func happen(for list: PublishedList) {
            let path = Array(path.utf8)

            if list.files.contains(where: { $0.path == path }) {
                preconditionFailure("the publisher was asked to fault")
            }
        }
    }
#endif
