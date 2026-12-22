import Store
import StoreFormat

/// Values too large for one object, for a session to read and change a run at a time.
extension SharedStore {
    /// The large value whose object `link` names.
    func largeValue(of link: StoredLink) async throws(StoreFailure) -> LargeValue {
        try await use { engine throws(StoreFailure) in try await engine.largeValue(of: link) }
    }

    /// Reads the bytes `run` of `value`, or as many of them as it has, into the start of `buffer`.
    func read(
        _ run: ByteRun, of value: LargeValue, into buffer: consuming DiskBuffer
    ) async throws(StoreFailure) -> DiskBuffer {
        await watch.beginReading()

        return try await use(with: buffer) { engine, buffer throws(StoreFailure) in
            try await engine.read(value, at: run.offset, count: run.count, into: buffer)
        }
    }

    /// Puts the first bytes of `buffer` into `draft` where `run` says, for the session with `hold`, which keeps
    /// what that gives in place of `draft`.
    ///
    /// - Throws: ``StoreFailure/ended`` as ``put(_:knowing:in:)``.
    func write(
        _ buffer: borrowing DiskBuffer, at run: ByteRun, to draft: LargeDraft, in hold: SessionHold
    ) async throws(StoreFailure) -> LargeDraft {
        try await use { engine throws(StoreFailure) in
            let written = try await engine.write(buffer, count: run.count, at: run.offset, to: draft)
            self.replace(draft, with: written, in: hold, &engine)
            return written
        }
    }

    /// Leaves `draft` its first `byteCount` bytes alone, for the session with `hold`, as
    /// ``write(_:at:to:in:)``.
    func truncate(
        _ draft: LargeDraft, to byteCount: UInt64, in hold: SessionHold
    ) async throws(StoreFailure) -> LargeDraft {
        try await use { engine throws(StoreFailure) in
            let cut = try await engine.truncate(draft, to: byteCount)
            self.replace(draft, with: cut, in: hold, &engine)
            return cut
        }
    }

    /// Lets go of `draft`, which the session with `hold` has no name for any more.
    func drop(_ draft: LargeDraft, from hold: SessionHold) async throws(StoreFailure) {
        try await use { engine throws(StoreFailure) in
            self.replace(draft, with: nil, in: hold, &engine)
        }
    }
}
