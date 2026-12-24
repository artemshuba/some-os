import someOS

/// What every session of the web server uses: its pages, its clock and the site, built in and published.
final class SiteTools: Sendable {
    let allowance: PageAllowance
    let clock: MonotonicClock
    let site: SiteResources

    /// The published revisions; nil when there is no store that may hold one.
    let shelf: RevisionShelf?

    #if SITE_TEST
        /// Where a request of the test build asks the kernel to break the network driver at its next
        /// transmission. Each request carries where the kernel says that it is armed.
        let linkFaults: Sender<Sender<Bool>>
    #endif

    /// The tools of a server started with `grant`, whose deadlines are on `clock` and which finds its right to the
    /// store through `rights`, if there is one.
    init(
        grant: borrowing StaticSiteGrant, clock: consuming MonotonicClock, rights: consuming SiteRights?
    ) throws(SiteSetupError) {
        do throws(PageError) {
            allowance = try grant.allowance.duplicate()
        } catch {
            throw .noPages
        }

        #if SITE_TEST
            do throws(ChannelError) {
                linkFaults = try grant.linkFaults.duplicate()
            } catch {
                throw .noLinkFaults
            }
        #endif

        shelf = try Self.shelf(for: rights, readingInto: allowance)
        self.clock = clock
        site = SiteResources(SiteContent.resources())
    }

    /// The shelf for the store that `rights` lead to, with pages of `allowance`; nil without them.
    private static func shelf(
        for rights: consuming SiteRights?, readingInto allowance: borrowing PageAllowance
    ) throws(SiteSetupError) -> RevisionShelf? {
        guard let rights = rights.take() else {
            return nil
        }

        let pages: PageAllowance

        do throws(PageError) {
            pages = try allowance.duplicate()
        } catch {
            throw .noPages
        }

        do throws(ChannelError) {
            return try RevisionShelf(rights: rights, allowance: pages)
        } catch {
            throw .noShelf
        }
    }

    /// Where the response to a request that came now is to come from.
    func source() async -> SiteSource {
        guard let shelf else {
            return .builtIn
        }

        return await shelf.newest(at: clock.now())
    }

    /// The moment `nanoseconds` from now.
    func deadline(after nanoseconds: UInt64) -> ClockInstant {
        clock.now().advanced(byNanoseconds: nanoseconds)
    }
}
