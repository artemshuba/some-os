import Screen
import someOS

/// The boot session's hardware snapshot, copied by value to the terminal on each request.
public struct BootInfo: BitwiseCopyable, Sendable {
    /// Whether the initial input queue came online within the startup budget.
    public enum Keyboard: BitwiseCopyable, Sendable {
        case absent
        case ready
        case timeout
        case failed
    }

    /// What was found on the disk beside the boot disk.
    public enum DataDisk: BitwiseCopyable, Sendable {
        case absent
        case store(mebibytes: Int)
        case noStore
        case unusable
        case timeout
    }

    private let cores: Int
    private let memoryMiB: UInt64
    private let width: Int
    private let height: Int
    private let keyboard: Keyboard
    private let dataDisk: DataDisk

    /// The banner shares its identity with the version command.
    public var title: String {
        SystemIdentity.name.description + " " + SystemIdentity.version.description
    }

    /// The same fields appear in the graphical and plain serial versions of the summary. A machine without a
    /// data disk has no row for one.
    public var fields: [(String, String)] {
        let input: String
        switch keyboard {
        case .absent: input = "Serial only"
        case .ready: input = "VirtIO"
        case .timeout: input = "VirtIO timeout"
        case .failed: input = "VirtIO unavailable"
        }

        #if arch(arm64)
            let architecture = "AArch64"
        #else
            let architecture = "Unknown"
        #endif

        return [
            ("Architecture", architecture),
            ("CPU cores", String(cores)),
            ("Memory", String(memoryMiB) + " MiB"),
            ("Display", width > 0 ? String(width) + "x" + String(height) : "Serial only"),
            ("Graphics", width > 0 ? "VirtIO GPU" : "Unavailable"),
            ("Keyboard", input),
        ] + storage
    }

    /// The data disk's row, if there is the disk.
    private var storage: [(String, String)] {
        let found: String
        switch dataDisk {
        case .absent: return []
        case .store(let mebibytes): found = "Store, " + String(mebibytes) + " MiB"
        case .noStore: found = "No store"
        case .unusable: found = "Unusable"
        case .timeout: found = "Timeout"
        }

        return [("Data disk", found)]
    }

    /// A mode is supplied only once both the GPU frame and the terminal surface are ready.
    public init(cores: Int, memoryMiB: UInt64, mode: ScreenMode?, keyboard: Keyboard, dataDisk: DataDisk = .absent) {
        self.cores = cores
        self.memoryMiB = memoryMiB
        width = mode?.width ?? 0
        height = mode?.height ?? 0
        self.keyboard = keyboard
        self.dataDisk = dataDisk
    }
}
