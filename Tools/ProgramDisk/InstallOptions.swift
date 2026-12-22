/// What the options of an installation say of the program.
struct InstallOptions: Equatable {
    /// The option before what the program does, which every installation has.
    private static let descriptionOption = "--description"

    /// The option of a program that reads its input.
    private static let inputOption = "--reads-input"

    /// The option before what is to be wrong with the program.
    private static let defectOption = "--defect"

    /// What the program does.
    let description: String

    /// Whether it reads its input.
    let readsInput: Bool

    /// What is wrong with it on purpose; nil for nothing.
    let defect: Defect?

    /// The options that `arguments` are. One given twice counts as it was given last.
    init(_ arguments: ArraySlice<String>) throws(ProgramDiskError) {
        var left = arguments
        var description: String?
        var readsInput = false
        var defect: Defect?

        while let option = left.popFirst() {
            switch option {
            case Self.descriptionOption:
                description = left.popFirst()

            case Self.inputOption:
                readsInput = true

            case Self.defectOption:
                guard let named = left.popFirst().flatMap(Defect.init(rawValue:)) else {
                    throw .usage("the defects are \(Defect.allCases.map(\.rawValue).joined(separator: ", "))")
                }

                defect = named

            default:
                throw .usage("no such option: \(option)")
            }
        }

        guard let description else {
            throw .usage("a program needs a description")
        }

        self.description = description
        self.readsInput = readsInput
        self.defect = defect
    }
}
