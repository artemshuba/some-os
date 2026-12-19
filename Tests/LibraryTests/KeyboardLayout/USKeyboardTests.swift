import KeyboardLayout
import Testing

/// The device supplies evdev events, including releases and synchronization records.
struct USKeyboardTests {
    private func type(_ events: [(UInt8, UInt8)]) -> String {
        var keyboard = USKeyboard()
        let bytes = events.compactMap { code, value in
            keyboard.receive([1, 0, code, 0, value, 0, 0, 0].span)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    @Test func pressRepeatRelease() {
        #expect(type([(30, 1), (30, 2), (30, 0), (57, 1), (14, 1), (28, 1), (96, 1)]) == "aa \u{8}\r\r")
        #expect(type([(42, 1), (54, 1), (42, 0), (47, 1), (54, 0), (47, 1)]) == "Vv")
        #expect(type([(58, 1), (58, 2), (58, 0), (47, 1), (2, 1), (42, 1), (47, 1), (2, 1)]) == "V1v!")
    }

    @Test func shortcutKeysDoNotLeakLetters() {
        for key: UInt8 in [29, 97, 56, 100, 125, 126] {
            #expect(type([(key, 1), (31, 1), (key, 0), (31, 1)]) == "s")
        }
        #expect(type([(29, 1), (97, 1), (29, 0), (31, 1), (97, 0), (31, 1)]) == "s")
    }

    @Test func controlKeysOfTheConsole() {
        for control: UInt8 in [29, 97] {
            let combination = type([(control, 1), (46, 1), (46, 2), (46, 0), (32, 1), (32, 2), (control, 0), (46, 1)])
            #expect(combination == "\u{3}\u{4}c")
        }
        for other: UInt8 in [56, 100, 125, 126] {
            #expect(type([(29, 1), (other, 1), (46, 1), (32, 1)]) == "")
            #expect(type([(other, 1), (46, 1), (32, 1)]) == "")
        }
        #expect(type([(42, 1), (29, 1), (46, 1)]) == "\u{3}")
    }

    @Test func allPrintableKeys() {
        let row: [(UInt8, UInt8)] = (2...57).filter { ![14, 15, 28, 29, 42, 54, 55, 56].contains($0) }.map { ($0, 1) }
        #expect(type(row) == "1234567890-=qwertyuiop[]asdfghjkl;'`\\zxcvbnm,./ ")
        #expect(type([(42, 1)] + row) == "!@#$%^&*()_+QWERTYUIOP{}ASDFGHJKL:\"~|ZXCVBNM<>? ")
    }

    @Test func ignoredReports() {
        var keyboard = USKeyboard()
        let valid: [UInt8] = [1, 0, 30, 0, 1, 0, 0, 0]
        for count in 0..<valid.count {
            #expect(keyboard.receive(Array(valid.prefix(count)).span) == nil)
        }
        for index in valid.indices {
            var invalid = valid
            invalid[index] = 255
            #expect(keyboard.receive(invalid.span) == nil)
        }
        #expect(type([(103, 1), (59, 1), (30, 3)]) == "")
        #expect(keyboard.receive([0, 0, 0, 0, 0, 0, 0, 0].span) == nil)
    }
}
