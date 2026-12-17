import _Concurrency

/// Reading all of a store beside its clients: both copies of everything that has two, and every value.
///
/// It goes in steps, each a call, as making room does, and goes on past damage. A copy that is not whole is
/// written again from the other one. Nothing else is repaired, and no block becomes free: what is lost stays as
/// it is.
///
/// A scrub reads what could be reached when its walk began, and what is stored later is not read. There is one
/// set of marks, so it ends when a cycle begins that makes room, for which clients may wait.
extension StoreEngine where Medium: ~Copyable {
    /// Whether a scrub is under way.
    public var isScrubbing: Bool { scrub != nil }

    /// Begins a scrub, unless one or a cycle is under way. ``goOnScrubbing()`` then takes it on. Returns whether
    /// it did.
    public mutating func startScrubbing(_ limits: ReclaimLimits = ReclaimLimits()) -> Bool {
        guard scrub == nil, cycle == nil, !hasEnded else {
            return false
        }

        scrub = StoreScrub(limits: limits)
        scrubReport = ScrubReport()
        return true
    }

    /// Ends the scrub under way. ``scrubReport`` says what it found by then.
    public mutating func stopScrubbing() {
        guard scrub != nil else {
            return
        }

        scrub = nil
        space.marks = nil
        pins.endKeeping()
    }

    /// Takes the scrub under way on by one step, and returns whether there is more to do. ``scrubReport`` says
    /// what it found so far.
    ///
    /// - Throws: ``StoreFailure/medium`` when the medium does nothing any more, ``StoreFailure/damaged(block:)``
    ///   when it does not keep the marks, and ``StoreFailure/ended``. The scrub is over then.
    public mutating func goOnScrubbing() async throws(StoreFailure) -> Bool {
        guard !hasEnded else {
            stopScrubbing()
            throw .ended
        }

        guard var scrub = scrub.take() else {
            return false
        }

        do throws(StoreFailure) {
            let hasMore = try await goOn(with: &scrub)
            scrubReport = scrub.reportSoFar
            self.scrub = scrub

            if !hasMore {
                scrubReport.isComplete = true
                stopScrubbing()
            }

            return hasMore
        } catch {
            scrubReport = scrub.reportSoFar
            self.scrub = scrub
            stopScrubbing()
            throw error
        }
    }

    /// Takes `scrub` on by one step, and returns whether there is more to do.
    private mutating func goOn(with scrub: inout StoreScrub) async throws(StoreFailure) -> Bool {
        let publications = [current] + (previous.map { [$0] } ?? [])

        if scrub.maps != nil {
            if try await scrub.maps?.step(under: publications.map { $0.map }, in: space, &scrub.report) == false {
                scrub.maps = nil
                startWalk(&scrub)
            }
        } else if scrub.walk != nil {
            if try await scrub.walk?.step(pins: pins, in: &space) == false {
                pins.endKeeping()
                scrub.report = scrub.reportSoFar
                scrub.walk = nil
                scrub.comparedZone = 0
            }
        } else if let zone = scrub.comparedZone {
            return try await compare(from: zone, &scrub)
        } else {
            for publication in publications {
                try await examine(publication, &scrub.report)
            }

            scrub.maps = MapScrub(of: space.layout)
        }

        return true
    }

    /// Reads both copies of `publication`, which is the current one or the one before it.
    private func examine(_ publication: Publication, _ report: inout ScrubReport) async throws(StoreFailure) {
        let blocks = space.layout.publicationBlocks(slot: publication.slot)
        report.objectCount += 1

        _ = try await space.examineCopies(at: blocks, repairing: true, &report) { bytes in
            Publication.reading(bytes, ofSlot: publication.slot) == .whole(publication)
        }
    }

    /// Starts the walk over everything that both publications and the open sessions lead to.
    private mutating func startWalk(_ scrub: inout StoreScrub) {
        // As for a cycle: what is taken from here on is marked, and what is let go stays until the walk came to it.
        startMarks(scrub.limits)
        pins.keepReleased()
        let roots = RootWalk.roots(of: current) + (previous.map { RootWalk.roots(of: $0) } ?? [])
        scrub.walk = RootWalk(StoreWalk(adding: scrub.report, limits: scrub.limits.walk), from: roots)
    }

    /// Counts the blocks of the next zone from `zone` on in which something was found and whose map says that
    /// they are free, and returns whether there may be more zones.
    private mutating func compare(from zone: Int, _ scrub: inout StoreScrub) async throws(StoreFailure) -> Bool {
        guard let touched = space.marks?.touched else {
            throw .medium
        }

        guard let zone = touched.first(from: zone) else {
            return false
        }

        guard let marks = try await space.marks?.page(ofZone: zone, on: space.medium) else {
            throw .medium
        }

        do throws(StoreFailure) {
            scrub.report.freeInUseCount += try await space.blocks.freeBlockCount(among: marks, on: space.medium)
        } catch {
            // The map may have been whole when the scrub came to it.
            try await space.checkMedium(after: error)
            scrub.report.skippedCount += 1
        }

        scrub.comparedZone = zone + 1
        return true
    }
}
