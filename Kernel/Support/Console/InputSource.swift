/// Where a byte typed at the console comes from. Each source ends its lines in its own way.
public enum InputSource: Sendable {
    case serial
    case keyboard
}
