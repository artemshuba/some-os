#if EFI_KERNEL
    import Support
    import someOS

    /// A server of TCP streams and what starts it again after a fault.
    ///
    /// - Context: Boot thread.
    final class SupervisedServer {
        /// What each life is started with.
        private let lives: StreamServerLives
        private let supervisor: Supervisor

        /// Whether no life is left, and none comes.
        var hasEnded: Bool { lives.hasEnded }

        /// How many lives it had. Asked after ``join()``.
        var endedLifeCount: Int { supervisor.endedLifeCount }

        /// Whether it ended by itself and gave every page back. Asked after ``join()``.
        var gaveBack: Bool { supervisor.recentEndings.last?.isFinish == true && lives.pages.pagesInUse == 0 }

        /// Starts `program`, which may be charged for `slotLimit` slots, with a grant that `makeGrant` makes from
        /// `lives` for each life.
        init<Program: DomainProgram>(
            _ program: Program.Type, over lives: StreamServerLives, slotLimit: Int = TypedDomain.standardSlotLimit,
            grantingEachLife makeGrant: @escaping (TypedDomain) -> Program.Grant
        ) {
            let supervisor = Supervisor(TypedDomain(name: Program.name, slotLimit: slotLimit))
            self.lives = lives
            self.supervisor = supervisor

            // The supervisor keeps what it starts each life with, and nothing that keeps it.
            supervisor.whenLetGo = { lives.hasEnded = true }
            supervisor.start(program, grantingEachLife: makeGrant)
        }

        /// Lets the server end once the network service has: it gets no more listeners.
        func disconnect() {
            lives.currentLife = nil
            lives.link.disconnect()
        }

        /// Waits until it has ended.
        func join() {
            supervisor.join()
        }
    }
#endif
