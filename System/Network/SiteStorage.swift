#if EFI_KERNEL
    import SiteFormat
    import someOS

    /// The rights to the published site in the store: the web server's to read it, and the publisher's to change it.
    ///
    /// - Context: Boot thread.
    struct SiteStorage {
        /// The web server's, which can change nothing.
        let reading = SupervisedStoreRight(to: SiteManifest.collection, canWrite: false)

        /// The publisher's.
        let publishing = SupervisedStoreRight(to: SiteManifest.collection, canWrite: true)

        /// Both, for the storage domain to serve.
        var rights: [StoreRight] { [reading, publishing] }

        /// Ends both, when nobody will use them.
        func end() {
            for right in rights {
                right.end()
            }
        }
    }
#endif
