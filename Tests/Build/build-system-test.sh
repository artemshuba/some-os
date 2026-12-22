#!/bin/sh
# Checks the build's own rules in a scratch copy of the tree:
#
#   - a tree that is up to date builds nothing;
#   - a deleted source rebuilds its step, which succeeds when nothing needed the file and fails
#     when something did;
#   - a restored source rebuilds again and succeeds;
#   - a changed flag rebuilds, whether in an included rule file or on the command line;
#   - the program inventory refuses a broken declaration, an ID that is not a rising UInt64 or was a
#     removed program's, a kernel variant without a program profile, an unknown or pattern profile
#     and a self-test kernel without one, accepts a removed program's unused ID, checks only the Swift
#     programs the swift-apps kernel carries, and fails the image of a program whose source or
#     linker script is gone;
#   - the module registry refuses a module name registered twice, a domain whose folder holds no
#     source and a domain folder that registers no domain;
#   - a program profile changes what the bundle carries in the same build folder, to every program,
#     back, to none and back again, and an edit to the Swift runtime relinks the Swift programs of
#     the profile that carries them and leaves a direct build alone;
#   - `make clean` refuses a build directory that is not `build` or below it, from the command
#     line, from MAKEFLAGS or from the environment, cannot have its check replaced, and cleans
#     the Makefile's own tree when started from another directory.
#
# Usage: sh Tests/Build/build-system-test.sh [inventory|composition]   (from the repository root; `make
#        test-build-system` runs it, and `make test-build-system CHECKS=inventory` runs only the
#        checks of the program inventory and the module registry, which build nothing.
#        CHECKS=composition switches profiles in one build directory.
#
# Prints one line per check, "BUILD SYSTEM TEST: ok <check>" or "BUILD SYSTEM TEST: FAIL <check>"
# followed by make's output, then a summary line, and exits 0 only when every check is ok. Only the
# scratch copy is built or cleaned; it is removed at the end.

set -u

# MARK: - Constants

# What the scratch copy holds: everything `make build` reads, each at its own path, the concurrency
# runtime's source archive included, at the path the Makefile names.
COPIED_PATHS='Makefile mk Kernel System Libraries Protocols Domains Commands Runtime Tests/Guest Tests/UEFI Fonts Site Tools'
DOWNLOADS_DIR=artifacts/downloads

# A source nothing needs, added and deleted again, and a source the kernel needs.
UNNEEDED_SOURCE=Kernel/Core/BuildSystemTestScratch.swift
NEEDED_SOURCE=Kernel/Core/Panic/Panic.swift

# What the compiler says when the needed source is gone: KernelMain.swift calls `panic`.
MISSING_SOURCE_ERROR="cannot find 'panic' in scope"

# What make prints for Core's compile step and for the link. A tree that is up to date prints only
# make's own "Nothing to be done" line.
CORE_STEP='-module-name Core'
LINK_STEP='ld.lld'

# A program a box runs, and what make prints for its image's link and for the bundle's assembly:
# an edit to the program must reach the kernel through both.
PROGRAM_SOURCE=Tests/Guest/Programs/Runtime/first.S
PROGRAM_IMAGE=build/programs/first.elf
PROGRAM_STEP='-T Runtime/ABI/box.ld -o build/programs/first.elf'
BUNDLE_STEP='Box/bundle.S'

# The Swift programs' own runtime: its header, a source to add to it, a source its heap shares with the
# kernel's, the programs linked with it, and a C program that is not.
SWIFT_RUNTIME_HEADER=Runtime/Swift/output.h
SWIFT_RUNTIME_ADDITION=Runtime/Swift/scratch.c
SWIFT_HEAP_SOURCE=Kernel/Support/Memory/BlockHeap.swift
SWIFT_PROGRAMS='version printer longline statistics objects copies exhaustion doublefree identity greet arguments reader count'
SWIFT_PROGRAMS_BUT_VERSION='printer longline statistics objects copies exhaustion doublefree identity greet arguments reader count'

# The bundle's list, and the IDs of the programs each profile the checks build with carries: the direct
# programs, every program with the Swift ones, and none. The Swift programs are built with theirs.
BUNDLE_LIST=build/programs/bundled-programs.h
BUNDLE_LIST_STEP='bundle-list'
DIRECT_IDS='0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15'
DIRECT_IDS_WITHOUT_DECLARED='0 2 3 4 5 6 7 8 9 10 11 12 13 14 15'
SWIFT_APPS_IDS='0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31'
EMPTY_IDS=''
SWIFT_PROFILE=PROGRAM_PROFILE=swift-apps

# Where the system's version is written, and another valid one, which every Swift program and the kernel
# must carry once it is changed.
SYSTEM_IDENTITY=Kernel/someOS/SystemIdentity.swift
OTHER_VERSION=2.10.3-rc.1
C_PROGRAM=hello

# The rule file of the programs, which the Makefile includes, a C program compiled under its flags, and a
# make file of the test's own that prints those flags.
PROGRAM_RULES=mk/programs.mk
C_PROGRAM_STEP='-o build/programs/hello.o'
FLAGS_PRINTER=build-system-test-flags.mk

# What make prints when a bundled program has no source, and which source it names.
SOURCELESS_PROGRAM_ERROR='the bundled program first has no source'
MISSING_PROGRAM_SOURCE_ERROR="the bundled program first has no source or script it names: $PROGRAM_SOURCE"

# A program declared in the inventory and its declaration's start, which the inventory's checks change,
# and a program linked with a script of its own and what make prints when that script is gone.
DECLARED_SOURCE=Tests/Guest/Programs/Isolation/intruder.S
DECLARATION="\$(call program,1,intruder,asm,$DECLARED_SOURCE,direct,)"
DECLARATION_START='^\$(call program,1,intruder,asm,'"$DECLARED_SOURCE",
RETIRED_IDS_LINE='^PROGRAM_RETIRED_IDS :=$'
LARGEST_ID_PLUS_ONE=18446744073709551616
VERSION_GROUPS='s|^\(\$(call program,16,version,swift,[^,]*,\)commands swift-apps,|\1commands,|'
SCRIPT_PROGRAM_IMAGE=build/programs/heapedge.elf
PROGRAM_SCRIPT=Tests/Guest/Programs/Memory/heapedge.ld
MISSING_SCRIPT_ERROR="the bundled program heapedge has no source or script it names: $PROGRAM_SCRIPT"

# The rule file of the module registry, the start of the guest domains' list in it, and the folder
# of the first guest domain.
MODULE_RULES=mk/modules.mk
GUEST_DOMAINS_START='^GUEST_DOMAINS := Greeter '
GUEST_DOMAIN_FOLDER=Tests/Guest/Domains/Greeter

# A self-test kernel of each profile's list in the Makefile.
SELFTEST_PROFILE_LIST='^SELFTEST_KERNELS_SWIFT_APPS := swift-apps$'

# A header picolibc's step installs, and what make prints for that step.
PICOLIBC_HEADER=build/picolibc/install/include/stdio.h
PICOLIBC_STEP='build-picolibc.sh'

# The concurrency runtime's module, written beside its library by one step, and what make prints
# for that step.
CONCURRENCY_MODULE=build/concurrency/module/_Concurrency.swiftmodule/aarch64-none-none-elf.swiftmodule
CONCURRENCY_STEP='build-concurrency.sh'

# Build directories `clean` must refuse.
REFUSED_BUILD_DIRS='. / Kernel .. ../build /build ./build build/.. build/../Kernel buildx'

# MARK: - Setup

[ -f Makefile ] && [ -d Kernel ] || { echo "run from the repository root" >&2; exit 2; }

sh Tests/Build/bitmap-inputs.sh || exit 1

scratch=$(mktemp -d "${TMPDIR:-/tmp}/someos-build-system-test.XXXXXX") || exit 1
trap 'rm -rf "$scratch"' EXIT

# The scratch directory as make sees it from inside: its real path, without symbolic links, which
# is what `clean` prints.
scratch=$(cd "$scratch" && pwd -P) || exit 1
for path in $COPIED_PATHS; do
    mkdir -p "$scratch/$(dirname "$path")"
    cp -R "$path" "$scratch/$path"
done
mkdir -p "$scratch/$(dirname "$DOWNLOADS_DIR")"
cp -R "$DOWNLOADS_DIR" "$scratch/$DOWNLOADS_DIR"

# The makes below are the test's own, not sub-makes of the one that started it: flags such as -s
# or a BUILD_DIR on its command line would otherwise reach them through the environment.
unset MAKEFLAGS MFLAGS MAKELEVEL
output="$scratch/make.out"

failures=0
checks=0

# Records one check: ok when the command `$2...` succeeded, FAIL with make's output otherwise.
check() {
    name="$1"
    shift
    checks=$((checks + 1))
    if "$@"; then
        echo "BUILD SYSTEM TEST: ok $name"
    else
        failures=$((failures + 1))
        echo "BUILD SYSTEM TEST: FAIL $name"
        sed 's/^/    /' "$output"
    fi
}

# Runs make in the scratch copy with the arguments given, its output in $output; returns its status.
scratch_make() {
    make -C "$scratch" --no-print-directory "$@" > "$output" 2>&1
}

# Prints the summary line and exits: 0 only when every check was ok.
report() {
    if [ "$failures" -eq 0 ]; then
        echo "BUILD SYSTEM TEST: passed, $checks checks"
        exit 0
    fi

    echo "BUILD SYSTEM TEST: $failures of $checks checks failed"
    exit 1
}

# Succeeds when make's last output contains the text $1.
printed() {
    grep -qF -e "$1" "$output"
}

# Succeeds when make's last output is empty but for make's own "Nothing to be done" line.
printed_nothing() {
    ! grep -v "^make: Nothing to be done for" "$output" | grep -q .
}

# Succeeds when the bundle's list names exactly the programs of IDs $1, in order.
bundles() {
    [ "$(grep -o 'row([0-9]*' "$scratch/$BUNDLE_LIST" | sed 's/row(//' | tr '\n' ' ' | sed 's/ $//')" = "$1" ]
}

# MARK: - Checks: system composition

# Reuse one folder so stale guest modules and EFI test payloads are present when building the product.
composition_build() {
    scratch_make build "PROGRAM_PROFILE=$1" "VARIANT_DEFINES=$2" &&
        python3 -I Tests/Build/check-core-inputs.py "${3:-$1}" "$scratch/build" >> "$output" 2>&1 &&
        python3 -I Tests/Programs/check-bundle.py "$1" "$scratch/build" >> "$output" 2>&1
}

check_composition() {
    check "the direct composition includes guest scenarios" composition_build direct ""
    check "the guarded composition excludes guest scenarios" composition_build efi-test "-DEFI_KERNEL -DEFI_TEST"
    check "the session composition uses isolated test peers" composition_build swift-apps "-DEFI_KERNEL -DSESSION_TEST" session
    check "the product excludes guarded settings and payloads" composition_build product "-DEFI_KERNEL"
    check "the direct composition returns after EFI" composition_build direct ""
}

if [ "${1:-}" = composition ]; then
    check_composition
    report
fi

# MARK: - Checks: the program inventory

# Make stops while it reads the rules, before it builds anything, so `make -n clean` is enough to see it.
reads_rules() { scratch_make -n clean; }

# Changes the file $1 with the sed script $2, runs the command that follows, and puts the file back.
# Succeeds when the script changed the file and the command succeeded.
with_edit() {
    file="$scratch/$1"
    script=$2
    shift 2
    cp "$file" "$file.saved" || return 1
    sed -e "$script" "$file.saved" > "$file"
    if cmp -s "$file" "$file.saved"; then
        echo "the sed script $script changed nothing in $1" > "$output"
        status=1
    else
        "$@"
        status=$?
    fi
    mv "$file.saved" "$file"
    return $status
}

# Succeeds when make stops while it reads the rules and prints $1.
rules_refused() { ! reads_rules && printed "$1"; }

# Changes the file $1 with the sed script $2: make must stop and print $3.
refuses_edit() { with_edit "$1" "$2" rules_refused "$3"; }

# Prints what the make expression $1 expands to once the rules are read, with the make arguments after it.
rules_value() {
    expression=$1
    shift
    printf 'print-rules-value:\n\t@echo %s\n' "$expression" > "$scratch/$FLAGS_PRINTER"
    make -C "$scratch" -s --no-print-directory -f Makefile -f "$FLAGS_PRINTER" print-rules-value "$@" 2> "$output"
}

# Succeeds when the make expression $1 expands to $2 once the rules are read.
rules_give() { [ "$(rules_value "$1")" = "$2" ]; }

# Changes the declaration of DECLARATION with the sed replacement $1: make must stop and print $2.
refuses_declaration() { refuses_edit "$PROGRAM_RULES" "s|$DECLARATION_START|$1|" "$2"; }

reads_the_inventory() { reads_rules && grep -qF -e "$DECLARATION" "$scratch/$PROGRAM_RULES"; }
refuses_a_second_name() {
    refuses_declaration "\$(call program,1,first,asm,$DECLARED_SOURCE," 'program first: its name is declared twice'
}
refuses_a_second_id() {
    refuses_declaration "\$(call program,0,intruder,asm,$DECLARED_SOURCE," "program intruder: ID 0 is another program's"
}
refuses_an_id_below_the_last() {
    refuses_declaration "\$(call program,3,intruder,asm,$DECLARED_SOURCE," \
        'program hijacker: ID 2 is not above 3 of the program before it'
}
refuses_a_leading_zero() {
    refuses_declaration "\$(call program,01,intruder,asm,$DECLARED_SOURCE," \
        "program intruder: ID '01' is not a decimal number without a leading zero"
}
refuses_an_id_above_uint64() {
    refuses_declaration "\$(call program,$LARGEST_ID_PLUS_ONE,intruder,asm,$DECLARED_SOURCE," \
        "program intruder: ID $LARGEST_ID_PLUS_ONE is above the largest UInt64"
}
refuses_a_retired_id() {
    refuses_edit "$PROGRAM_RULES" "s|$RETIRED_IDS_LINE|PROGRAM_RETIRED_IDS := 1|" \
        "program intruder: ID 1 was a removed program's"
}

# Removes the declaration of DECLARATION and retires its ID, as removing a program does: the rules still
# read, and the direct kernel carries the other direct programs by their own IDs.
accepts_a_removed_program() {
    with_edit "$PROGRAM_RULES" "\\|$DECLARATION_START|d
s|$RETIRED_IDS_LINE|PROGRAM_RETIRED_IDS := 1|" \
        rules_give '$(foreach p,$(BUNDLED_PROGRAMS),$(PROGRAM_ID_$(p)))' "$DIRECT_IDS_WITHOUT_DECLARED"
}

# The Swift programs test-swift-apps checks are those the swift-apps kernel carries: version too while it
# is in that kernel's group, and the others alone once it is only a command.
checks_the_swift_apps_programs() {
    rules_give '$(SWIFT_APPS_SWIFT_PROGRAMS)' "$SWIFT_PROGRAMS"
}
checks_only_the_swift_apps_programs() {
    with_edit "$PROGRAM_RULES" "$VERSION_GROUPS" rules_give '$(SWIFT_APPS_SWIFT_PROGRAMS)' \
        "$SWIFT_PROGRAMS_BUT_VERSION"
}
refuses_a_second_source() {
    refuses_declaration "\$(call program,1,intruder,asm,$PROGRAM_SOURCE," \
        "program intruder: $PROGRAM_SOURCE is another program's source"
}
refuses_an_unknown_runtime() {
    refuses_declaration "\$(call program,1,intruder,rust,$DECLARED_SOURCE," \
        "program intruder: runtime 'rust' is not one of"
}
refuses_an_unknown_group() {
    refuses_edit "$PROGRAM_RULES" 's|^\(\$(call program,1,intruder,asm,'"$DECLARED_SOURCE"',\)direct,|\1drect,|' \
        "program intruder: group 'drect' is not one of"
}
refuses_no_group() {
    refuses_edit "$PROGRAM_RULES" 's|^\(\$(call program,1,intruder,asm,'"$DECLARED_SOURCE"',\)direct,|\1,|' \
        'program intruder: it is in no group'
}
refuses_an_unknown_profile() {
    ! scratch_make -n clean PROGRAM_PROFILE=bogus && printed "PROGRAM_PROFILE 'bogus' is not one of"
}
keeps_the_product_programs_with_trailing_spaces() {
    programs=$(rules_value '$(BUNDLED_PROGRAMS)' VARIANT_DEFINES=-DEFI_KERNEL 'PROGRAM_PROFILE=product  ') \
        && [ "$programs" = 'version greet count' ]
}
refuses_a_pattern_profile() {
    ! scratch_make -n clean 'PROGRAM_PROFILE=%' && printed "PROGRAM_PROFILE '%' is not one of" \
        && ! scratch_make -n clean 'PROGRAM_PROFILE=prod%' && printed "PROGRAM_PROFILE 'prod%' is not one of" \
        && ! scratch_make -n clean VARIANT_DEFINES=-DEFI_KERNEL 'PROGRAM_PROFILE=prod%' \
        && printed "PROGRAM_PROFILE 'prod%' is not one of"
}
refuses_an_unknown_variant() {
    ! scratch_make -n clean VARIANT_DEFINES=-DBUILD_SYSTEM_TEST_VARIANT \
        && printed "the kernel variant '-DBUILD_SYSTEM_TEST_VARIANT' has no program profile"
}
refuses_another_profile_for_a_pinned_variant() {
    ! scratch_make -n clean VARIANT_DEFINES=-DEFI_KERNEL PROGRAM_PROFILE=direct \
        && printed "the kernel variant '-DEFI_KERNEL' is built with the product programs, not direct"
}
refuses_a_selftest_without_a_profile() {
    refuses_edit Makefile "s/$SELFTEST_PROFILE_LIST/SELFTEST_KERNELS_SWIFT_APPS :=/" \
        'self-test kernels with no program profile: swift-apps'
}
refuses_a_selftest_with_two_profiles() {
    refuses_edit Makefile "s/$SELFTEST_PROFILE_LIST/SELFTEST_KERNELS_SWIFT_APPS := swift-apps panic/" \
        'a self-test kernel has more than one program profile'
}

# Moves the file $1 aside, builds the image $2, and puts the file back. Succeeds when the build failed and
# printed $3. The image's rule fails before it compiles, so nothing else need be built.
missing_input_fails() {
    mv "$scratch/$1" "$scratch/program-input"
    ! scratch_make "$2" && printed "$3"
    status=$?
    mv "$scratch/program-input" "$scratch/$1"
    return $status
}
missing_source_fails_the_image() {
    missing_input_fails "$PROGRAM_SOURCE" "$PROGRAM_IMAGE" "$MISSING_PROGRAM_SOURCE_ERROR"
}
missing_script_fails_the_image() {
    missing_input_fails "$PROGRAM_SCRIPT" "$SCRIPT_PROGRAM_IMAGE" "$MISSING_SCRIPT_ERROR"
}

check "the rules read the inventory" reads_the_inventory
check "the inventory refuses a name declared twice" refuses_a_second_name
check "the inventory refuses an ID declared twice" refuses_a_second_id
check "the inventory refuses an ID not above the one before it" refuses_an_id_below_the_last
check "the inventory refuses an ID with a leading zero" refuses_a_leading_zero
check "the inventory refuses an ID above the largest UInt64" refuses_an_id_above_uint64
check "the inventory refuses a removed program's ID" refuses_a_retired_id
check "the inventory accepts a removed program's unused ID" accepts_a_removed_program
check "the Swift programs checked are the swift-apps kernel's" checks_the_swift_apps_programs
check "a Swift command outside swift-apps is not checked there" checks_only_the_swift_apps_programs
check "the inventory refuses a source declared twice" refuses_a_second_source
check "the inventory refuses an unknown runtime" refuses_an_unknown_runtime
check "the inventory refuses an unknown group" refuses_an_unknown_group
check "the inventory refuses a program in no group" refuses_no_group
check "the rules refuse an unknown program profile" refuses_an_unknown_profile
check "trailing spaces in the product profile keep its commands" keeps_the_product_programs_with_trailing_spaces
check "the rules refuse a program profile that is a pattern" refuses_a_pattern_profile
check "the rules refuse a kernel variant with no program profile" refuses_an_unknown_variant
check "the rules refuse another profile for a variant pinned to one" refuses_another_profile_for_a_pinned_variant
check "the rules refuse a self-test kernel with no program profile" refuses_a_selftest_without_a_profile
check "the rules refuse a self-test kernel with two program profiles" refuses_a_selftest_with_two_profiles
check "a program's missing source fails its image" missing_source_fails_the_image
check "a program's missing linker script fails its image" missing_script_fails_the_image

# MARK: - Checks: the module registry

# Changes the start of the guest domains' list to $1: make must stop and print $2.
refuses_guest_domains() { refuses_edit "$MODULE_RULES" "s|$GUEST_DOMAINS_START|$1|" "$2"; }

refuses_a_driver_name_twice() {
    refuses_guest_domains 'GUEST_DOMAINS := Greeter Clock ' 'the module name Clock is registered twice'
}
refuses_a_kernel_module_name() {
    refuses_guest_domains 'GUEST_DOMAINS := Greeter Core ' 'the module name Core is registered twice'
}
refuses_a_domain_without_sources() {
    refuses_guest_domains 'GUEST_DOMAINS := Greeter Missing ' \
        'domain Missing: its folder Tests/Guest/Domains/Missing holds no Swift source'
}
refuses_an_unregistered_folder() {
    refuses_guest_domains 'GUEST_DOMAINS := ' \
        "these folders hold a domain's sources but register none: $GUEST_DOMAIN_FOLDER"
}

check "the registry refuses a module name registered twice" refuses_a_driver_name_twice
check "the registry refuses a kernel module's name" refuses_a_kernel_module_name
check "the registry refuses a domain whose folder holds no source" refuses_a_domain_without_sources
check "the registry refuses a domain folder it does not register" refuses_an_unregistered_folder

if [ "${1:-}" = inventory ]; then
    report
fi

# MARK: - Checks: up to date

build_succeeds() { scratch_make build; }
build_does_nothing() { scratch_make build && printed_nothing; }

check "the first build succeeds" build_succeeds
check "a build with nothing changed runs nothing" build_does_nothing

# A regenerated font must reach all pixel producers even when no domain source changed.
bitmap_rebuilds_consumers() {
    printf 'with Path(sys.argv[1]).open("a") as out: out.write("\\n")\n' >> "$scratch/Tools/console-font.py"
    touch -r "$scratch/build/generated/ConsoleBitmap.swift" "$scratch/Tools/console-font.py"
    scratch_make build && printed 'Tools/console-font.py' &&
        printed '-module-name GraphicsDemo' && printed '-module-name Terminal' && printed '-module-name Compositor'
}
check "a changed bitmap rebuilds all font consumers" bitmap_rebuilds_consumers

# MARK: - Checks: deleted and restored sources

added_builds() {
    printf '/// Scratch source for the build-system test.\nenum BuildSystemTestScratch {}\n' \
        > "$scratch/$UNNEEDED_SOURCE"
    scratch_make build && printed "$CORE_STEP"
}
check "adding a source rebuilds Core" added_builds

deleted_unneeded_rebuilds() {
    rm "$scratch/$UNNEEDED_SOURCE"
    scratch_make build && printed "$CORE_STEP" && printed "$LINK_STEP"
}
check "deleting an unneeded source rebuilds Core and links" deleted_unneeded_rebuilds
check "then a build runs nothing" build_does_nothing

deleted_needed_fails() {
    mv "$scratch/$NEEDED_SOURCE" "$scratch/needed-source.swift"
    ! scratch_make build && printed "$MISSING_SOURCE_ERROR"
}
check "deleting a needed source fails the build" deleted_needed_fails

restored_rebuilds() {
    mv "$scratch/needed-source.swift" "$scratch/$NEEDED_SOURCE"
    scratch_make build && printed "$CORE_STEP" && printed "$LINK_STEP"
}
check "restoring it rebuilds and succeeds" restored_rebuilds
check "then a build runs nothing" build_does_nothing

# Hold the source timestamp equal to Core.o's. An mtime-only build misses the edit.
same_time_edit_rebuilds() {
    printf '\n' >> "$scratch/$NEEDED_SOURCE"
    touch -r "$scratch/build/objects/Core.o" "$scratch/$NEEDED_SOURCE"
    scratch_make build && printed "$CORE_STEP" && printed "$LINK_STEP"
}
check "same-timestamp edits rebuild Core and link" same_time_edit_rebuilds
check "then a build runs nothing" build_does_nothing

# The bundle includes the program's image with `.incbin`, which no compiler reports as an input. The
# edit adds a non-zero byte to the image: a zero would fill the image's padding, and an edit that
# leaves the image's bytes alone rightly stops at the image.
program_edit_rebuilds_bundle() {
    printf '    .byte 1\n' >> "$scratch/$PROGRAM_SOURCE"
    scratch_make build && printed "$PROGRAM_STEP" && printed "$BUNDLE_STEP" && printed "$LINK_STEP"
}
check "editing a program rebuilds its image, the bundle and the link" program_edit_rebuilds_bundle
check "then a build runs nothing" build_does_nothing

# MARK: - Checks: program profiles and the Swift programs

# A profile changes what the bundle carries in the same build folder: its list, the bundle and the link
# are made again, and a repeat runs nothing.
swift_apps_profile_builds() {
    scratch_make build "$SWIFT_PROFILE" && printed "-o build/programs/version.elf" && printed "$BUNDLE_STEP" \
        && printed "$LINK_STEP" && bundles "$SWIFT_APPS_IDS"
}
swift_apps_build_does_nothing() { scratch_make build "$SWIFT_PROFILE" && printed_nothing; }
check "building with the Swift programs bundles every program" swift_apps_profile_builds
check "then that build runs nothing" swift_apps_build_does_nothing

# The Swift programs share a runtime of their own: an edit to it, and a source added to it, must relink
# each of them and the bundle, and leave the C programs, which have another start, alone.
swift_programs_relinked() {
    for program in $SWIFT_PROGRAMS; do
        printed "-o build/programs/$program.elf" || return 1
    done
    ! printed "-o build/programs/$C_PROGRAM.elf"
}
swift_runtime_edit_relinks() {
    sed 's/^#define OUTPUT_BUFFER_SIZE .*/#define OUTPUT_BUFFER_SIZE 512/' "$scratch/$SWIFT_RUNTIME_HEADER" \
        > "$scratch/header" && mv "$scratch/header" "$scratch/$SWIFT_RUNTIME_HEADER"
    scratch_make build "$SWIFT_PROFILE" && swift_programs_relinked && printed "$BUNDLE_STEP" \
        && printed "$LINK_STEP"
}
swift_heap_edit_relinks() {
    sed 's|largestRequest = Int.max / 4|largestRequest = Int.max / 8|' "$scratch/$SWIFT_HEAP_SOURCE" \
        > "$scratch/heap" && ! cmp -s "$scratch/heap" "$scratch/$SWIFT_HEAP_SOURCE" \
        && mv "$scratch/heap" "$scratch/$SWIFT_HEAP_SOURCE"
    scratch_make build "$SWIFT_PROFILE" && swift_programs_relinked && printed "$CORE_STEP"
}
swift_identity_edit_relinks() {
    sed "s|let version: StaticString = \".*\"|let version: StaticString = \"$OTHER_VERSION\"|" \
        "$scratch/$SYSTEM_IDENTITY" > "$scratch/identity" && ! cmp -s "$scratch/identity" "$scratch/$SYSTEM_IDENTITY" \
        && mv "$scratch/identity" "$scratch/$SYSTEM_IDENTITY"
    scratch_make build "$SWIFT_PROFILE" && swift_programs_relinked && printed "$LINK_STEP" \
        && grep -qF "$OTHER_VERSION" "$scratch/build/programs/bundled/version.elf"
}
swift_runtime_addition_relinks() {
    printf 'const int build_system_test_scratch = 1;\n' > "$scratch/$SWIFT_RUNTIME_ADDITION"
    scratch_make build "$SWIFT_PROFILE" && swift_programs_relinked
}
swift_runtime_deletion_relinks() {
    rm "$scratch/$SWIFT_RUNTIME_ADDITION"
    scratch_make build "$SWIFT_PROFILE" && swift_programs_relinked
}
check "editing the Swift runtime's header relinks the Swift programs alone, and the bundle" swift_runtime_edit_relinks
check "then a build runs nothing" swift_apps_build_does_nothing
check "editing the blocks of both heaps relinks the Swift programs and rebuilds the kernel" swift_heap_edit_relinks
check "then a build runs nothing" swift_apps_build_does_nothing
check "a new version of the system relinks the Swift programs and the kernel, and is in their images" \
    swift_identity_edit_relinks
check "then a build runs nothing" swift_apps_build_does_nothing
check "adding a source to the Swift runtime relinks the Swift programs alone" swift_runtime_addition_relinks
check "deleting it relinks them again" swift_runtime_deletion_relinks
check "then a build runs nothing" swift_apps_build_does_nothing

# Back to the direct programs, then to none, then back again: each time the list, the bundle and the link
# follow, and a repeat runs nothing. The direct programs have no Swift one: an edit to the Swift runtime
# leaves a direct build with nothing to do.
direct_profile_builds() {
    scratch_make build && printed "$BUNDLE_STEP" && printed "$LINK_STEP" && bundles "$DIRECT_IDS"
}
swift_edit_leaves_direct_alone() {
    sed 's/^#define OUTPUT_BUFFER_SIZE .*/#define OUTPUT_BUFFER_SIZE 384/' "$scratch/$SWIFT_RUNTIME_HEADER" \
        > "$scratch/header" && mv "$scratch/header" "$scratch/$SWIFT_RUNTIME_HEADER"
    scratch_make build && printed_nothing
}
empty_profile_builds() {
    scratch_make build PROGRAM_PROFILE=empty && printed "$BUNDLE_STEP" && printed "$LINK_STEP" \
        && bundles "$EMPTY_IDS"
}
empty_build_does_nothing() { scratch_make build PROGRAM_PROFILE=empty && printed_nothing; }
check "building with the direct programs again bundles only them" direct_profile_builds
check "then a build runs nothing" build_does_nothing
check "editing the Swift runtime leaves a direct build with nothing to do" swift_edit_leaves_direct_alone
check "building with no program bundles none" empty_profile_builds
check "then that build runs nothing" empty_build_does_nothing
check "building with the direct programs once more bundles only them" direct_profile_builds
check "then a build runs nothing" build_does_nothing

# The program's old image is still in build/: the bundle must not carry it.
deleted_program_fails() {
    mv "$scratch/$PROGRAM_SOURCE" "$scratch/program-source.S"
    ! scratch_make build && printed "$SOURCELESS_PROGRAM_ERROR"
}
restored_program_builds() {
    mv "$scratch/program-source.S" "$scratch/$PROGRAM_SOURCE"
    scratch_make build
}
check "deleting a bundled program's source fails the build, though its image is left" deleted_program_fails
check "restoring it succeeds" restored_program_builds
check "then a build runs nothing" build_does_nothing

# The headers are no step's output, so a missing one must force the step that installs them.
deleted_header_rebuilds() {
    rm "$scratch/$PICOLIBC_HEADER"
    scratch_make build && printed "$PICOLIBC_STEP" && [ -f "$scratch/$PICOLIBC_HEADER" ]
}
check "deleting an installed picolibc header rebuilds picolibc" deleted_header_rebuilds
check "then a build runs nothing" build_does_nothing

# The module is no step's output, so its absence must force the step that writes it.
deleted_module_rebuilds() {
    rm "$scratch/$CONCURRENCY_MODULE"
    scratch_make build && printed "$CONCURRENCY_STEP" && [ -f "$scratch/$CONCURRENCY_MODULE" ]
}
check "deleting the concurrency module rebuilds the runtime" deleted_module_rebuilds
check "then a build runs nothing" build_does_nothing
force_build() { scratch_make -B build && printed "$CORE_STEP" && printed "$LINK_STEP"; }
check "make -B forces a rebuild" force_build

# MARK: - Checks: flags

changed_flag_rebuilds() {
    scratch_make build SELFTEST_DEFINES=-DSELFTEST_PANIC && printed "$CORE_STEP"
}
restored_flag_rebuilds() {
    scratch_make build && printed "$CORE_STEP"
}
check "a changed flag rebuilds Core" changed_flag_rebuilds
check "the flag changed back rebuilds Core" restored_flag_rebuilds

# The program rules live in an included file. Its edits and its variables, overridden on the command
# line, must reach the programs and the bundle's list as an edit to the Makefile would. The bundle itself
# is assembled again only when an image's bytes changed, which a comment does not change.
included_rules_edit_rebuilds() {
    printf '\n# Build-system test.\n' >> "$scratch/$PROGRAM_RULES"
    touch -r "$scratch/build/programs/first.elf" "$scratch/$PROGRAM_RULES"
    scratch_make build && printed "$PROGRAM_STEP" && printed "$C_PROGRAM_STEP" && printed "$BUNDLE_LIST_STEP"
}
program_flags() {
    printf 'print-program-flags:\n\t@echo $(PROGRAM_C_FLAGS)\n' > "$scratch/$FLAGS_PRINTER"
    make -C "$scratch" -s --no-print-directory -f Makefile -f "$FLAGS_PRINTER" print-program-flags
}
overridden_program_flag_rebuilds() {
    flags=$(program_flags) && [ -n "$flags" ] || return 1
    scratch_make build "PROGRAM_C_FLAGS=$flags -DBUILD_SYSTEM_TEST_OVERRIDE" \
        && printed "$C_PROGRAM_STEP" && printed -DBUILD_SYSTEM_TEST_OVERRIDE && ! printed "$CORE_STEP"
}
restored_program_flag_rebuilds() { scratch_make build && printed "$C_PROGRAM_STEP"; }
check "a same-timestamp edit to the included program rules rebuilds the programs and the bundle's list" \
    included_rules_edit_rebuilds
check "then a build runs nothing" build_does_nothing
check "a program flag overridden on the command line recompiles the programs and not Core" \
    overridden_program_flag_rebuilds
check "the flag restored recompiles them again" restored_program_flag_rebuilds
check "then a build runs nothing" build_does_nothing

check_composition

# MARK: - Checks: clean

refuses_unsafe_build_dirs() {
    for dir in $REFUSED_BUILD_DIRS ''; do
        if scratch_make -n clean BUILD_DIR="$dir" || ! printed 'refusing to clean'; then
            echo "BUILD_DIR='$dir' was not refused" >> "$output"
            return 1
        fi
    done
}
accepts_build_dirs() {
    scratch_make -n clean BUILD_DIR=build/selftest-panic \
        && printed "rm -rf '$scratch/build/selftest-panic' '$scratch/.build'"
}
ignores_environment() { BUILD_DIR=. scratch_make -n clean && printed "rm -rf '$scratch/build' '$scratch/.build'"; }
refuses_environment_override() { ! BUILD_DIR=. scratch_make -e -n clean; }
refuses_makeflags() { ! MAKEFLAGS='BUILD_DIR=.' scratch_make -n clean && printed 'refusing to clean'; }
keeps_its_check() {
    scratch_make -n clean CLEANABLE_BUILD_DIR=/nonexistent BUILD_DIR_IS_CLEANABLE=yes \
        && printed "rm -rf '$scratch/build' '$scratch/.build'" && ! printed /nonexistent \
        && ! scratch_make -n clean BUILD_DIR=. BUILD_DIR_IS_CLEANABLE=yes
}
cleans_from_elsewhere() {
    (cd "$scratch/Kernel" && make -n -f ../Makefile clean) > "$output" 2>&1 \
        && printed "rm -rf '$scratch/build' '$scratch/.build'"
}

refuses_linked_parent() {
    ln -s ../Kernel "$scratch/build/link" || return 1
    ! scratch_make -n clean BUILD_DIR=build/link/Core && printed 'refusing to clean'
}
check "clean refuses a symbolic link in the path" refuses_linked_parent
check "make -n clean refuses BUILD_DIR outside build" refuses_unsafe_build_dirs
check "make -n clean accepts a directory below build" accepts_build_dirs
check "BUILD_DIR in the environment is ignored" ignores_environment
check "BUILD_DIR in the environment under make -e is refused" refuses_environment_override
check "BUILD_DIR=. in MAKEFLAGS is refused" refuses_makeflags
check "the command line cannot replace clean's check" keeps_its_check
check "clean started from another directory cleans the Makefile's tree" cleans_from_elsewhere

# MARK: - Report

report
