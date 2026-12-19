/// When to send something again because the peer has not answered, and when to give it up
/// (RFC 6298; RFC 9293, 3.8.1 and 3.8.3).
struct RetransmissionTimer {
    /// A segment whose answer is being timed.
    private struct Measurement {
        /// The number that acknowledges it.
        let end: SequenceNumber

        let start: TransportInstant
    }

    private var estimate = RoundTripEstimate()

    /// The segment being timed, or nil while none is. One that was sent twice never is: its answer does
    /// not say which of the two it answers (RFC 6298, section 3).
    private var measurement: Measurement?

    /// How long the next probe of a closed window waits, or nil while none has been sent.
    private var probeInterval: UInt64?

    /// When the peer began to owe an answer, or nil when it owes none.
    private var silenceStart: TransportInstant?

    /// Whether the timer runs for a probe of a window that holds data back, not for an answer.
    private var isProbing = false

    /// When the timer expires, or nil while it does not run.
    private(set) var deadline: TransportInstant?

    /// How many times it has expired since the peer last took something.
    private(set) var expiryCount = 0

    /// How long to wait for an answer, in nanoseconds.
    var timeout: UInt64 { estimate.timeout }

    /// Whether the timer has run out.
    func hasExpired(now: TransportInstant) -> Bool {
        deadline.map { $0 <= now } ?? false
    }

    /// How long the peer has owed an answer, in nanoseconds.
    func silence(now: TransportInstant) -> UInt64 {
        silenceStart.map { now.nanoseconds > $0.nanoseconds ? now.nanoseconds - $0.nanoseconds : 0 } ?? 0
    }

    /// Starts the timer unless it runs for the same reason: a probe and an answer wait differently.
    mutating func start(isProbing: Bool, now: TransportInstant) {
        guard deadline == nil || isProbing != self.isProbing else {
            return
        }

        noteSilence(now: now)
        self.isProbing = isProbing
        deadline = now.advanced(byNanoseconds: isProbing ? probeInterval ?? timeout : timeout)
    }

    /// Counts the peer as silent from now on, unless it already does.
    mutating func noteSilence(now: TransportInstant) {
        silenceStart = silenceStart ?? now
    }

    /// Has the next wait for an answer be longer, after one that ran out.
    mutating func backOff() {
        expiryCount += 1
        deadline = nil
        measurement = nil
        estimate.backOff()
    }

    /// Has the next probe wait longer. What is known about the peer's answers stays.
    mutating func backOffProbe() {
        expiryCount += 1
        deadline = nil
        measurement = nil
        probeInterval = RoundTripEstimate.backedOff(probeInterval ?? timeout)
    }

    /// Stops the timer, so that the next segment starts it anew.
    mutating func stop() {
        deadline = nil
    }

    /// Notes that the peer has taken something new. The timer stops unless it `keepsRunning`.
    mutating func noteProgress(keepsRunning: Bool = false) {
        silenceStart = nil
        expiryCount = 0
        probeInterval = nil

        if !keepsRunning {
            deadline = nil
        }
    }

    /// Notes that the peer has answered, though it took nothing: its window is closed, and it may stay
    /// so for ever (RFC 9293, MUST-37).
    mutating func noteAnswer(now: TransportInstant) {
        if silenceStart != nil {
            silenceStart = now
        }

        expiryCount = 0
    }

    // MARK: - Measuring

    /// Times the segment that `end` acknowledges, unless another is being timed.
    mutating func beginMeasurement(until end: SequenceNumber, now: TransportInstant) {
        if measurement == nil {
            measurement = Measurement(end: end, start: now)
        }
    }

    /// Times nothing any more, because something was sent again.
    mutating func cancelMeasurement() {
        measurement = nil
    }

    /// Ends the measurement that `acknowledgment` answers.
    mutating func finishMeasurement(with acknowledgment: SequenceNumber, now: TransportInstant) {
        guard let measurement, acknowledgment.offset(from: measurement.end) >= 0 else {
            return
        }

        let start = measurement.start.nanoseconds
        estimate.measure(now.nanoseconds > start ? now.nanoseconds - start : 0)
        self.measurement = nil
    }

    /// Starts over for a connection whose SYN had to be sent again.
    mutating func restartAfterLostSynchronize() {
        estimate.restartAfterLostSynchronize()
    }
}
