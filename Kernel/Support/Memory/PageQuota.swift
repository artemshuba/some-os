/// A quota of pages: how many its holders may hold at once, and how many they hold now. What a
/// typed domain's page allowance counts with.
public struct PageQuota {
    /// The most pages the quota's holders may hold at once.
    public let pageLimit: Int

    /// How many pages they hold now.
    public private(set) var pagesInUse = 0

    /// How many reservations the quota has granted, ever.
    public private(set) var reservationsGranted = 0

    /// A quota of `pageLimit` pages, none held. A negative limit counts as none.
    public init(pageLimit: Int) {
        self.pageLimit = max(pageLimit, 0)
    }

    /// Reserves `pageCount` pages; returns false, and changes nothing, for fewer than one page or
    /// more than are left.
    public mutating func reserve(_ pageCount: Int) -> Bool {
        // Subtracted, not added: a count near `Int.max` cannot overflow.
        guard pageCount >= 1, pageCount <= pageLimit - pagesInUse else {
            return false
        }

        pagesInUse += pageCount
        reservationsGranted += 1
        return true
    }

    /// Gives back `pageCount` pages of a reservation. Traps when more are given back than are held.
    public mutating func release(_ pageCount: Int) {
        precondition(pageCount >= 0 && pageCount <= pagesInUse, "more pages given back than a quota holds")
        pagesInUse -= pageCount
    }
}
