import someOS

/// What every session of the web server uses: its pages, its clock and the site.
final class SiteTools: Sendable {
    let allowance: PageAllowance
    let clock: MonotonicClock
    let site: SiteResources

    #if SITE_TEST
        /// Where a request of the test build asks the kernel to break the network driver at its next
        /// transmission. Each request carries where the kernel says that it is armed.
        let linkFaults: Sender<Sender<Bool>>
    #endif

    /// The tools of a server started with `grant`, whose deadlines are on `clock`.
    init(grant: borrowing StaticSiteGrant, clock: consuming MonotonicClock) throws(SiteSetupError) {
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

        self.clock = clock
        site = SiteResources(SiteContent.resources())
    }

    /// The moment `nanoseconds` from now.
    func deadline(after nanoseconds: UInt64) -> ClockInstant {
        clock.now().advanced(byNanoseconds: nanoseconds)
    }
}
