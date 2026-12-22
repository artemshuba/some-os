import ProgramLibrary
import ShellSession
import Support

/// What the session does while the data disk is asked for a program, in turns as everything else.
extension ShellHost {
    /// Answers with the command at `position` of the list: the system's own come first, then the installed programs,
    /// which the data disk is asked for.
    mutating func answerCatalogEntry(at position: Int, for endpoint: ShellEndpoint) {
        let rights = endpoint.rights

        if let entry = rights.entry(at: position) {
            answer(.catalogEntry(entry), for: endpoint)
        } else if let source = endpoint.source, position >= rights.catalog.count {
            let inquiry = source.ask(.entry(at: position - rights.catalog.count))
            pending = PendingRequest(endpoint: endpoint, kind: .catalogEntry(inquiry))
        } else {
            answer(.catalogEntry(nil), for: endpoint)
        }
    }

    /// One turn of a request that waits for the data disk.
    mutating func serve(_ request: PendingRequest, on console: inout BootSession) -> Turn {
        // Nobody waits for it once the life that asked is over.
        guard request.endpoint.isLive else {
            pending = nil
            return .moved
        }

        // As much each turn, however much waits: nobody takes any of it now, and a Ctrl+C may come behind it.
        let hasRead = readConsole(upTo: Self.inputBatch, on: &console)

        if typeahead.first == Typeahead.interrupt {
            giveUp(request, on: &console)
            return .moved
        }

        let hasMoved =
            switch request.kind {
            case .launch(let launch): serve(launch, for: request.endpoint, on: &console)
            case .catalogEntry(let inquiry): serve(inquiry, for: request.endpoint)
            }

        console.flush()
        return hasRead || hasMoved ? .moved : .waiting
    }

    // MARK: - Private

    /// One turn of a launch. Returns whether anything moved.
    private mutating func serve(
        _ launch: InstalledLaunch, for endpoint: ShellEndpoint, on console: inout BootSession
    ) -> Bool {
        switch launch.advance() {
        case .waiting:
            return false

        case .moved:
            return true

        case .refused(let reason, let stage):
            pending = nil
            refuse(reason, stage: stage, for: endpoint)

        case .unavailable(let reason, let name):
            pending = nil
            console.write(name)
            console.write(": not started: ")
            console.write(reason)
            console.write("\n")

            // What was typed after the command may be answers meant for the program.
            discardInput(on: &console)
            complete(.notStarted, for: endpoint)

        case .ready(let stages):
            pending = nil
            begin(endpoint.start(stages), on: &console)
        }

        return true
    }

    /// One turn of a question for `help`. Returns whether the answer came. Whatever keeps the disk from giving an
    /// entry ends the list.
    private mutating func serve(_ inquiry: ProgramInquiry, for endpoint: ShellEndpoint) -> Bool {
        guard let reply = inquiry.poll() else {
            return false
        }

        pending = nil
        let entry = reply.entry
        answer(.catalogEntry(entry.flatMap { endpoint.rights.entry(for: $0) }), for: endpoint)
        return true
    }

    /// Ctrl+C: the interpreter waits for the disk no longer. Nothing was started for it.
    private mutating func giveUp(_ request: PendingRequest, on console: inout BootSession) {
        pending = nil

        switch request.kind {
        case .launch:
            _ = typeahead.next()
            typeahead.startLine()
            console.write("^C\n")
            complete(.cancelled, for: request.endpoint)

        case .catalogEntry:
            // The interpreter ends its list, and then takes the Ctrl+C as at any prompt.
            answer(.catalogEntry(nil), for: request.endpoint)
        }
    }
}
