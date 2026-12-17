import Support
import someOS

/// The kernel's side of a page allowance: how many pages its buffers may hold, and how many they
/// hold now, wherever they went.
///
/// - Context: Thread, as kernel code.
final class PageAccount {
    /// What the account counts with.
    private var quota: PageQuota

    /// How many pages its buffers hold now.
    var pagesInUse: Int {
        quota.pagesInUse
    }

    /// Lifetime reservations, including buffers already returned to the account.
    var reservationsGranted: Int { quota.reservationsGranted }

    /// An account whose buffers may hold up to `pageLimit` pages.
    init(pageLimit: Int) {
        quota = PageQuota(pageLimit: pageLimit)
    }

    /// A new buffer's run of `pageCount` zeroed page frames, counted against the account.
    ///
    /// - Throws: ``PageError/invalidPageCount`` for fewer than one page,
    ///   ``PageError/allowanceExhausted`` when the account has fewer pages left,
    ///   ``PageError/outOfFrames`` when no run that long is free. Nothing is taken then.
    func takeBuffer(pages pageCount: Int) throws(PageError) -> BufferFrames {
        guard pageCount >= 1 else {
            throw .invalidPageCount
        }

        guard quota.reserve(pageCount) else {
            throw .allowanceExhausted
        }

        guard let run = KernelHeap.takeBufferPages(pageCount) else {
            quota.release(pageCount)
            throw .outOfFrames
        }

        return BufferFrames(run, number: quota.reservationsGranted, takenFrom: self)
    }

    /// Takes back `pageCount` pages a buffer of the account held.
    func giveBack(pages pageCount: Int) {
        quota.release(pageCount)
    }
}
