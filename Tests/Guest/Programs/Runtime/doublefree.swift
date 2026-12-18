/// Gives one block of memory back twice, which its heap refuses by ending the program.
///
/// `ApplicationsDemonstration` expects this end. Change both together.
@main
struct DoubleFree {
    static func main() {
        // Wrong on purpose: the second release is what the test is about.
        let block = UnsafeMutableRawPointer.allocate(byteCount: 64, alignment: 16)
        unsafe block.storeBytes(of: 7, as: Int.self)
        print("value \(unsafe block.load(as: Int.self))")
        unsafe block.deallocate()
        unsafe block.deallocate()
        print("taken twice")
    }
}
