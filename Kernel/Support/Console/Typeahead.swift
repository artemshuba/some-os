/// What was typed at the console and has no owner yet: neither the interpreter nor a program has it.
///
/// Every byte of both sources passes through here in the order it came, so one place settles what a
/// line ending is, what Ctrl+C throws away and what happens when nobody reads. The buffer is allocated
/// once and never grows. A line that does not fit is lost whole, from its first byte to its ending,
/// because what is left of a command must never run as another one.
///
/// - Context: Thread, one caller at a time.
public struct Typeahead {
    /// What became of a byte.
    public enum Arrival: Equatable, Sendable {
        /// It waits for an owner, or was the second half of a line ending.
        case taken

        /// It was Ctrl+C. Everything that waited is gone.
        case interrupt

        /// There was no room, and the line it belongs to is lost. Said once a line.
        case lineLost

        /// It belongs to a line already said to be lost.
        case dropped
    }

    /// Ends every line once it is in the buffer, whichever way its source ended it.
    public static let lineFeed: UInt8 = 0x0A

    /// Ctrl+C, ASCII's end of text.
    public static let interrupt: UInt8 = 0x03

    /// Ctrl+D, ASCII's end of transmission.
    public static let endOfInput: UInt8 = 0x04

    /// How many bytes wait at most: 4 KiB.
    public static let capacity = 4096

    /// Stands for the lost end of a line whose start an owner already has. No line editor accepts it,
    /// so the owner refuses the line.
    private static let spoiled: UInt8 = 0x00

    private static let carriageReturn: UInt8 = 0x0D

    /// A ring: ``count`` bytes from ``start`` on.
    private var bytes = [UInt8](repeating: 0, count: Typeahead.capacity)
    private var start = 0

    /// How many bytes wait.
    public private(set) var count = 0

    /// Whether the byte before was a carriage return, for each source: a line feed right after it ends
    /// the same line.
    private var serialReturned = false
    private var keyboardReturned = false

    /// Whether an owner has the start of the line at the front of the buffer.
    private var isInsideLine = false

    /// Whether the bytes that come belong to a lost line.
    private var isLosingLine = false

    /// The byte at the front, which stays there.
    public var first: UInt8? { count == 0 ? nil : bytes[start] }

    /// The byte that came last of those that wait.
    private var last: UInt8? { count == 0 ? nil : bytes[(start + count - 1) % Self.capacity] }

    /// Nothing typed yet.
    public init() {}

    // MARK: - Arriving

    /// Takes the next byte of `source`.
    public mutating func receive(_ byte: UInt8, from source: InputSource) -> Arrival {
        guard let byte = normalize(byte, from: source) else {
            return .taken
        }

        if byte == Self.interrupt {
            clear()
            return .interrupt
        }

        if isLosingLine {
            endLostLine(with: byte)
            return .dropped
        }

        guard count == Self.capacity else {
            append(byte)
            return .taken
        }

        loseLastLine()
        isLosingLine = true
        endLostLine(with: byte)
        return .lineLost
    }

    /// Puts a Ctrl+C in front of the owner that is to see it, after ``Arrival/interrupt``.
    public mutating func keepInterrupt() {
        append(Self.interrupt)
    }

    // MARK: - Leaving

    /// Takes the byte at the front.
    public mutating func next() -> UInt8? {
        guard let byte = first else {
            return nil
        }

        start = (start + 1) % Self.capacity
        count -= 1
        isInsideLine = byte != Self.lineFeed
        return byte
    }

    /// Says that the next byte starts a line for its owner, whatever the one before it had.
    public mutating func startLine() {
        isInsideLine = false
    }

    /// Throws away the rest of a line whose start an owner took and gave up, down to its ending, even
    /// what has not come yet: it must not reach the next owner as a line of its own.
    public mutating func abandonLine() {
        guard isInsideLine else {
            return
        }

        while let byte = next() {
            if byte == Self.lineFeed {
                return
            }
        }

        isInsideLine = false
        isLosingLine = true
    }

    /// Throws away everything that waits, and the rest of the line it stops in, which is still to come.
    /// ``clear()`` takes that line back once it is known that nothing more of it comes.
    public mutating func discard() {
        let isLineOpen = count == 0 ? isInsideLine : last != Self.lineFeed
        let losesLine = isLosingLine || isLineOpen
        clear()
        isLosingLine = losesLine
    }

    /// Throws away everything that waits. Bytes still to come are taken again at once.
    public mutating func clear() {
        start = 0
        count = 0
        isInsideLine = false
        isLosingLine = false
    }

    // MARK: - Private

    /// `byte` with both ways to end a line made one; nil for the line feed of a pair.
    private mutating func normalize(_ byte: UInt8, from source: InputSource) -> UInt8? {
        let isReturn = byte == Self.carriageReturn
        let hadReturned: Bool

        switch source {
        case .serial:
            hadReturned = serialReturned
            serialReturned = isReturn

        case .keyboard:
            hadReturned = keyboardReturned
            keyboardReturned = isReturn
        }

        if hadReturned && byte == Self.lineFeed {
            return nil
        }

        return isReturn ? Self.lineFeed : byte
    }

    /// Removes the bytes after the last line ending. An owner that has the start of their line gets a
    /// byte that spoils it instead.
    private mutating func loseLastLine() {
        while let last, last != Self.lineFeed {
            count -= 1
        }

        if count == 0 && isInsideLine {
            append(Self.spoiled)
        }
    }

    /// Lets go of a lost line at the byte that ends it. An owner that has the start gets that byte, whether
    /// or not it already took ``spoiled``: without it the next line would end the lost one.
    ///
    /// The end of the input is kept when there is room for it, and ends nothing here: what follows it on
    /// the same line is no command.
    private mutating func endLostLine(with byte: UInt8) {
        guard byte == Self.lineFeed || byte == Self.endOfInput else {
            return
        }

        isLosingLine = byte != Self.lineFeed

        // While a line is being lost, only its marker can wait for an owner inside it.
        let owesEnding = isInsideLine && (count == 0 || first == Self.spoiled)

        if count < Self.capacity, byte == Self.endOfInput || owesEnding {
            append(byte)
        }
    }

    private mutating func append(_ byte: UInt8) {
        bytes[(start + count) % Self.capacity] = byte
        count += 1
    }
}
