/// The display name shared by the kernel, its domains and the EFI loader.
public enum SystemIdentity {
    /// An ASCII identifier. Tools/system-name.sh reads this literal for image names and tests.
    public static let name: StaticString = "someOS"

    /// Development version shared by the boot banner and the version command.
    public static let version: StaticString = "0.1.0-dev"
}
