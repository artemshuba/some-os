import Foundation
import Support
import Testing

/// The header programs in boxes include, `Runtime/ABI/Trap.h`, says what the kernel decodes:
/// the same call numbers as `TrapCall.Number`, the same refusal codes as `TrapError` and the same status for
/// a program without a reader.
struct TrapHeaderTests {
    /// The header, from the repository, whose root is four folders up from this file.
    private static let headerURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Runtime/ABI/Trap.h")

    /// Every `#define NAME VALUE` of the header whose value is a number.
    private static func definitions() throws -> [String: Int64] {
        let text = try String(contentsOf: headerURL, encoding: .utf8)
        var definitions: [String: Int64] = [:]

        for line in text.split(separator: "\n") {
            let words = line.split(separator: " ")

            if words.count == 3, words[0] == "#define", let value = Int64(words[2]) {
                definitions[String(words[1])] = value
            }
        }

        return definitions
    }

    @Test func theCallNumbersAreTheKernels() throws {
        let definitions = try Self.definitions()

        #expect(definitions["TRAP_CALL_WRITE"] == Int64(TrapCall.Number.write.rawValue))
        #expect(definitions["TRAP_CALL_EXIT"] == Int64(TrapCall.Number.exit.rawValue))
        #expect(definitions["TRAP_CALL_GROW_HEAP"] == Int64(TrapCall.Number.growHeap.rawValue))
        #expect(definitions["TRAP_CALL_READ"] == Int64(TrapCall.Number.read.rawValue))
    }

    @Test func theRefusalCodesAreTheKernels() throws {
        let definitions = try Self.definitions()

        #expect(definitions["TRAP_ERROR_UNKNOWN_CALL"] == TrapError.unknownCall.rawValue)
        #expect(definitions["TRAP_ERROR_BAD_HANDLE"] == TrapError.badHandle.rawValue)
        #expect(definitions["TRAP_ERROR_BAD_ADDRESS"] == TrapError.badAddress.rawValue)
        #expect(definitions["TRAP_ERROR_NO_MEMORY"] == TrapError.noMemory.rawValue)
        #expect(definitions["TRAP_ERROR_LINE_DISCARDED"] == TrapError.lineDiscarded.rawValue)
        #expect(definitions["TRAP_ERROR_READER_GONE"] == TrapError.readerGone.rawValue)
    }

    @Test func theStatusWithoutAReaderIsTheKernels() throws {
        #expect(try Self.definitions()["TRAP_STATUS_READER_GONE"] == TrapCall.readerGoneStatus)
    }

    @Test func theHeaderDefinesNothingTheTestsMiss() throws {
        #expect(try Self.definitions().count == 11)
    }
}
