# SwiftOS

Read `READ_FIRST_PROJECT_CONTEXT.md` before changing anything: it holds the guardrails, the
layering, the invariants and the state of the toolchain. `docs/VISION.md` holds the concept and the
target architecture the owner approved.

## You do the work yourself

You design, write, review and check the code in this session, with no subagents (owner,
2026-12-12: the agent team cost too many tokens). The agent definitions in `.claude/agents/` are
kept but unused; start one only when the owner asks for it.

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
  2. **Tools.** If the work needs software the context file lists as not installed, ask the owner
     before anything is downloaded: the package, its source, its size.
  3. **Build** stage by stage on a branch, each stage green on `make test` and `make lint`.
  4. **Check** each stage against the spec before handing it over: reread the diff as a reviewer
     would (invariants, hardware facts, code style), and prove each acceptance item.
  5. **Hand over** (below).
- **A contained fix, a small change, a doc, a test:** make it, check it with `make test` and
  `make lint`, and land it with the owner's OK.
- **A boot that hangs, faults or prints the wrong thing:** find the cause with evidence (the serial
  and exception logs, the debugger on the halted machine) before changing code.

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
  the formatter's configuration. The owner's formatting rules in the global `CLAUDE.md` are its
  source and win where the two differ.
- Scratch files, builds outside `build/` and logs go in the session's scratchpad and are deleted at
  the end of a task. Leave no QEMU running.
