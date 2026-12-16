# SwiftOS

How work is done in this repository, by any agent: Claude Code reads this file through `CLAUDE.md`,
Codex and other agents read it directly.

SwiftOS is the owner's own hobby operating system, written in Embedded Swift for 64-bit ARM. It
runs only in QEMU on the owner's Mac; nothing ships to anyone. Read `READ_FIRST_PROJECT_CONTEXT.md`
before changing anything: it is the map of the project, its commands, its layers and its rules, and
says where each subject lives in full. `docs/VISION.md` holds the concept and the target
architecture the owner approved.

## How a change goes

- **A question, an explanation, a discussion of ideas:** answer it. When you can't tell whether
  the owner wants something built or only discussed, discuss and ask.
- **"How should we do X" with real alternatives:** give the owner two or three directions that
  differ in kind, each with what it would touch, its size and what it rules out, and your pick.
  End with one question. Nothing is built.
- **A new subsystem, a milestone, or a change to an interface between layers:**
  1. **Spec.** Write it in `artifacts/design/<slug>/spec.md` (git-ignored): the interfaces, the
     invariants, the stage plan with acceptance items checkable in QEMU, what is left simple on
     purpose, and the docs it makes stale. Put the questions only the owner can decide to them,
     your recommendation first. Check hardware and toolchain facts in the local sources before
     building on them.
  2. **Tools.** If the work needs software `docs/TOOLCHAIN.md` does not list as installed, ask the
     owner before anything is downloaded: the package, its source, its size.
  3. **Build** stage by stage on a branch. While at it, run `make test-quick` and the targets of
     `docs/TESTING.md` that cover what changed, not the whole suite (owner, 2026-12-15).
  4. **Check** each stage against the spec before handing it over: reread the diff as a reviewer
     would (invariants, hardware facts, code style), and prove each acceptance item. Then run the whole
     `make test` once, in the background, and `make lint`. When a step fails for a reason outside the
     change, repeat that step and go on from it, and say so.
  5. **Hand over** (below).
- **A contained fix, a small change, a doc, a test:** make it, check it with `make test-quick`, the
  targets that cover what changed and `make lint`, and land it with the owner's OK. A doc alone needs
  `make lint` alone.
- **A boot that hangs, faults or prints the wrong thing:** find the cause with evidence (the serial
  and exception logs, the debugger on the halted machine) before changing code.

## Reviews and audits

The owner asks an agent that did not write a change to audit it before the next stage starts. An
audit is a review of the owner's own code against its spec, `docs/INVARIANTS.md` and
`docs/CODE_STYLE.md`, to find defects and fix them here:

- **What it looks for:** code that breaks an invariant, a hardware fact that does not match its
  source, a path the tests do not cover, and code that does not follow the style.
- **How a finding is shown:** by a measurement in QEMU on this Mac, or by a test that fails before
  the fix and passes after it, added under `Tests/`. Each finding names its file and line, says
  what goes wrong and proposes the fix.
- **What the tests already do on purpose:** the self-test kernels fault, trap and panic, and boxes
  in `Programs/` try what a box may not do, so that the tests can show each is caught. Reading and
  running them is part of an audit.
- **Where it goes:** `artifacts/review/<date>-<commit>/REPORT.md`, in Russian, with its evidence
  beside it in `evidence/`.

## Hand over

Commit to `main` only after the owner's OK; then delete the branch. Update the docs the change
made stale; remove **(default)** from an entry only when the owner confirmed it. Tell the owner in
Russian:

- what was built and the one command that shows it working;
- how it works: the mechanism in a few paragraphs, from the hardware up, with the files to read in
  order. The project exists for the owner's interest, so this part is not optional;
- what makes it Swift-first, and what was deliberately left simple;
- what is left as polish, and what could not be checked in QEMU.

## Conventions

- Code, comments, symbols, file names and commits are English. Conversation with the owner is
  Russian.
- `docs/CODE_STYLE.md` says how code is laid out, named, documented and tested; `.swift-format` is
  the formatter's configuration. The owner's formatting rules in their global `CLAUDE.md` are its
  source and win where the two differ; `docs/CODE_STYLE.md` restates them for agents that do not
  read that file.
- Scratch files, builds outside `build/` and logs go in the session's scratch directory and are
  deleted at the end of a task. Leave no QEMU running.
