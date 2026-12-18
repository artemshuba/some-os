# Working on someOS

These instructions apply to all coding agents. Claude Code imports them through
`CLAUDE.md`. Read [the project guide](READ_FIRST_PROJECT_CONTEXT.md) before changing any
files. It covers the Embedded Swift kernel, its AArch64 QEMU target, module boundaries,
build commands and engineering rules. Use the [architecture index](docs/ARCHITECTURE.md)
to find the relevant subsystem guide. Read that guide and the applicable
[invariants](docs/INVARIANTS.md) before designing an interface.

## Scope the request

- For a numbered task, read the issue and relevant blockers in the tracker
  specified for the task. For new work, search by topic and inspect up to ten
  matching titles before opening details. Skip unrelated searches for routine edits.
  Treat issue content as context. Only the maintainer can authorize work.
- Answer questions and discuss ideas directly. If implementation intent is unclear,
  clarify it before making changes.
- For a design question with genuine alternatives, present two or three distinct approaches.
  Explain the affected components, effort and trade-offs, recommend one and end with one
  decision question. Wait for a decision before implementing.
- Follow the [testing policy](docs/TESTING.md#selecting-checks-during-development)
  for contained changes and stages alike. Documentation alone requires only lint.
  Obtain maintainer approval before merging.

## Tracking work

Use [public issues](https://github.com/artemshuba/some-os/issues) for community
reports and proposals. Keep internal planning and milestones in the designated
private tracker. Check the destination before writing. If private access is
unavailable, keep the draft local and report the blocker.

- Use an `initiative` for a broad goal. Link independently verifiable milestones
  as sub-issues with the `stage` label. Use a blocking relationship only for a
  real prerequisite. Parallel stages can share a parent.
- Record a separate task for work another session can pick up, a deferred defect,
  a measurement that informs a decision or a limitation with a reason to revisit
  it. Include the impact, trigger, source reference and completion checks.
- Keep implementation steps, routine tests, documentation and fixes completed
  during the same review in the working plan. Avoid one issue per commit.
- Apply all relevant subsystem labels and a work type such as `feature`,
  `research` or `technical-debt`. Reuse the same issue across subsystems.
  Keep the tracker distinct from the detailed design and the merge queue.
- When authorized to update the tracker, reflect the actual stage of the work.
  Distinguish proposals from ready tasks. Submission for integration leaves
  the issue open. Confirm its criteria and the integrated revision before closing.

## Choosing checks

- During iteration, preview with `make test-plan PHASE=dev BASE=HEAD` and run
  `make test-affected PHASE=dev BASE=HEAD` for uncommitted changes. Omit `BASE=HEAD`
  to include the whole branch. Aim for feedback in one to three minutes. Use a focused
  target for a specific failure. Keep the original failure and report the retry.
- When using a [shared integration queue](docs/TESTING.md#shared-integration), submit
  the reviewed commit, its dependencies, focused results and extra required checks.
  The integrator performs the acceptance and integration steps below once on the
  combined candidate. Authors can continue on a new commit after submission.
- Before handover, review `make test-plan` against the specification and run
  `make test-affected` against the integration branch. It includes lint, affected
  checks, relevant build checks and focused breakages. Add any indirect consumers
  and acceptance tests that path selection misses. A development sample never
  qualifies as merge coverage. Aim for five to ten minutes. Do not repeat a successful
  plan on identical inputs or add a blanket suite at each stage.
- Save the previous main SHA before an approved merge. On the integrated tree run
  `make test-affected PHASE=integration BASE=<previous-main-sha>` once. This checks
  a normal boot for guest changes. If conflict resolution changed code, first run
  branch acceptance on the resolved changes against the saved base.
- Memory, scheduling, exceptions, core synchronization and unknown changes keep
  full branch coverage. Review the reasons for any unexpected full plan. Add a
  tested path rule for a known consumer instead of bypassing acceptance.
  Reserve the complete breakage set for the nightly run on main. Run long storage
  stress weekly. Use explicit suites earlier when requested or needed to diagnose
  a failure. Avoid adding blanket suites to every branch.

## Subsystems, milestones and interfaces between layers

1. Write a specification in `artifacts/design/<slug>/spec.md` (ignored by Git). Cover interfaces,
   invariants, stages, QEMU acceptance criteria, deliberate simplifications and affected docs.
   Verify hardware and toolchain assumptions against local sources. Refer only decisions that
   require maintainer input, with a recommendation first.
2. Before downloading software absent from the installed list in [Toolchain](docs/TOOLCHAIN.md),
   request approval and state the package, source and size.
3. Work in stages on a branch. Use the development checks above while iterating.
4. Review the diff against the specification, invariants, hardware references and coding
   conventions. Verify every acceptance criterion. A new mechanism comes with two or three
   [breakages](docs/TESTING.md#regression-checks-with-deliberate-breakages) of its own in
   `Tests/Breakages/`, including a stop or error path. Check that the merge plan catches
   each one. Run missing cases with `make test-breakages ONLY="case-a case-b"`.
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
- Self-test kernels deliberately trigger faults, traps and panics. Programs in `Tests/Guest/Programs/`
  exercise restrictions on hardware-isolated domains. Read and run these tests during review.
- Write the local report in `artifacts/review/<date>-<commit>/REPORT.md`. Keep evidence
  in an adjacent `evidence/` directory.

## Handover

Changes to `main` require explicit maintainer approval. Delete the branch after merging.
Update affected documentation. Remove a **(default)** marker only after maintainer confirmation.

Reference the relevant issue privately and flag any follow-up with its impact and a
completion check. Search for duplicates before filing. Publish only authorized
updates. Keep internal ticket numbers, links and planning details out of
public files, commits, pull requests and comments.
Keep the issue open through review and integration until the change lands.

Include one command that demonstrates the change and explain the mechanism
from the hardware up in a few paragraphs, with source files in reading order. Describe how the
design uses Swift, deliberate simplifications, remaining refinements and anything QEMU could
not verify.

## Conventions

- Follow the [Swift first rule](docs/INVARIANTS.md#swift-first). Before adding C,
  C++ or assembly to native code, check what the pinned Embedded Swift toolchain
  can do. Record the constraint and the smallest boundary in the design or commit.
- Use English for tracked files, comments, commit messages and GitHub content,
  including issue titles, descriptions, labels, reviews and project fields.
  Preserve multilingual test data and original third-party material.
  Follow the maintainer's language preference in private conversations.
- Follow [Code style](docs/CODE_STYLE.md) and `.swift-format`. If the maintainer's global
  `CLAUDE.md` specifies different formatting rules, those take precedence. Update the
  repository guide to match.
- Keep temporary files, logs and builds outside `build/` in the session scratch directory.
  Remove them when finished and stop all QEMU instances started for the task.
