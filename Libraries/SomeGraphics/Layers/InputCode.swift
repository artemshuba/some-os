/// Linux include/uapi/linux/input-event-codes.h, used by virtio 1.3 §5.8.6.
/// The X and Y codes agree for absolute and relative devices.
public enum InputCode {
    public static let sync: UInt16 = 0
    public static let key: UInt16 = 1
    public static let relative: UInt16 = 2
    public static let absolute: UInt16 = 3
    public static let report: UInt16 = 0
    public static let dropped: UInt16 = 3
    public static let x: UInt16 = 0
    public static let y: UInt16 = 1
    public static let wheel: UInt16 = 8
    public static let left: UInt16 = 0x110
    public static let middle: UInt16 = 0x112
    public static let escape: UInt16 = 1
}
