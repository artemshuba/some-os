# Working on someOS

These instructions apply to all coding agents. Claude Code imports them through
`CLAUDE.md`. Read [the project guide](READ_FIRST_PROJECT_CONTEXT.md) before changing any
files. It covers the Embedded Swift kernel, its AArch64 QEMU target, module boundaries,
build commands and engineering rules. Use the [architecture index](docs/ARCHITECTURE.md)
to find the relevant subsystem guide. Read that guide and the applicable
[invariants](docs/INVARIANTS.md) before designing an interface.

## Scope the request

- Answer questions and discuss ideas directly. If implementation intent is unclear,
  clarify it before making changes.
- For a design question with genuine alternatives, present two or three distinct approaches.
  Explain the affected components, effort and trade-offs, recommend one and end with one
  decision question. Wait for a decision before implementing.
- For a contained change, run `make test-quick`, the relevant targets in
  [Testing](docs/TESTING.md) and `make lint`. Documentation-only changes require `make lint`.
  Obtain maintainer approval before merging.

## Subsystems, milestones and interfaces between layers

1. Write a specification in `artifacts/design/<slug>/spec.md` (ignored by Git). Cover interfaces,
   invariants, stages, QEMU acceptance criteria, deliberate simplifications and affected docs.
   Verify hardware and toolchain assumptions against local sources. Refer only decisions that
   require maintainer input, with a recommendation first.
2. Before downloading software absent from the installed list in [Toolchain](docs/TOOLCHAIN.md),
   request approval and state the package, source and size.
3. Work in stages on a branch. During development, run `make test-quick` and the targets
   covering the change. Reserve the full suite for stage completion.
4. Review the diff against the specification, invariants, hardware references and coding
   conventions. Verify every acceptance criterion. A new mechanism comes with two or three
   [breakages](docs/TESTING.md#regression-checks-with-deliberate-breakages) of its own in
   `Tests/Breakages/`, at least one of its stop or error path, and `make test-breakages` shows
   each caught. Then run `make test` once in the background and run `make lint`. If a failure
   is unrelated to the change, repeat that step, continue from there and report it.
5. Follow the handover procedure below.

If a guest hangs, faults or prints unexpected output, establish the cause before editing
the code. Use serial and exception logs and inspect the halted machine in the debugger.

## Independent review

Before the next stage, the maintainer requests a review by an agent independent of the
implementation. Review the change against its specification, [invariants](docs/INVARIANTS.md)
and [coding conventions](docs/CODE_STYLE.md). Check hardware assumptions, untested paths
and deviations from the design. Address defects in this repository.

- Support each finding with a QEMU measurement or a regression test under `Tests/` that fails
  before the fix and passes afterwards. Include the file, line, impact and proposed fix.
- Self-test kernels deliberately trigger faults, traps and panics. Programs in `Programs/`
  exercise restrictions on hardware-isolated domains. Read and run these tests during review.
- Write the report in Russian in `artifacts/review/<date>-<commit>/REPORT.md`. Keep evidence
  in an adjacent `evidence/` directory.

## Handover

Changes to `main` require explicit maintainer approval. Delete the branch after merging.
Update affected documentation. Remove a **(default)** marker only after maintainer confirmation.

Report in Russian. Include one command that demonstrates the change and explain the mechanism
from the hardware up in a few paragraphs, with source files in reading order. Describe how the
design uses Swift, deliberate simplifications, remaining refinements and anything QEMU could
not verify.

## Conventions

- Use English for code, comments, symbols, filenames and commits. Communicate in Russian.
- Follow [Code style](docs/CODE_STYLE.md) and `.swift-format`. If the maintainer's global
  `CLAUDE.md` specifies different formatting rules, those take precedence. Update the
  repository guide to match.
- Keep temporary files, logs and builds outside `build/` in the session scratch directory.
  Remove them when finished and stop all QEMU instances started for the task.
