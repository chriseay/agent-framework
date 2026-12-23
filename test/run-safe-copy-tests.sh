#!/bin/bash
# Smoke-tests bootstrap.sh's safe_copy() function against its core scenarios,
# using synthetic fixtures — no real project is touched.
#
# Usage: test/run-safe-copy-tests.sh
# Exits non-zero if any scenario doesn't behave as expected.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FIXTURE_SCRIPT="$REPO_ROOT/test/fixtures/make-fixture.sh"
REL_PATH="project/example-framework-file.md"
FAILURES=0

# Source bootstrap.sh for its safe_copy() function only — main() doesn't
# run because this file is sourced, not executed (see bootstrap.sh's
# source guard).
# shellcheck source=/dev/null
source "$REPO_ROOT/bootstrap.sh"
# bootstrap.sh's `set -e` persists into this shell. Combined with pipefail it
# would abort the harness before any assertion ran.
set +e
# Never prompt, even when the tests are run from a terminal.
# shellcheck disable=SC2034  # read by safe_copy()
INTERACTIVE=false

assert() {
    local description="$1"
    local condition="$2"
    if [ "$condition" = "true" ]; then
        echo "  PASS: $description"
    else
        echo "  FAIL: $description"
        FAILURES=$((FAILURES + 1))
    fi
}

# Assert that a command succeeds.
check() {
    local description="$1"
    shift
    if "$@" > /dev/null 2>&1; then
        assert "$description" true
    else
        assert "$description" false
    fi
}

# Called indirectly, through check().
# shellcheck disable=SC2317,SC2329
has_line() { grep -qxF -- "$2" "$1"; }
# shellcheck disable=SC2317,SC2329
no_reports() { [ -z "$SKIPPED_FILES$CONFLICTS$STALE_FILES$FAILED_FILES" ]; }
# shellcheck disable=SC2317,SC2329
no_markers() { ! grep -qE '^(<<<<<<<|=======|>>>>>>>)' "$1"; }

# Build a scenario's fixture. Sets TARGET_DIR, FRAMEWORK_DIR, PRE_PULL_TMP,
# src, dst and base, and resets safe_copy()'s report variables.
setup_scenario() {
    local scenario="$1"
    TARGET_DIR=$(mktemp -d)
    FRAMEWORK_DIR=$(mktemp -d)
    PRE_PULL_TMP=$(mktemp -d)
    SKIPPED_FILES=""
    CONFLICTS=""
    STALE_FILES=""
    FAILED_FILES=""

    local framework_content
    framework_content=$("$FIXTURE_SCRIPT" "$scenario" "$TARGET_DIR" "$REL_PATH" "$FRAMEWORK_DIR")

    # $src must live under $FRAMEWORK_DIR — safe_copy() derives the
    # .framework-base/ relative path by stripping this prefix, matching how
    # bootstrap.sh's real call sites always pass paths under $FRAMEWORK_DIR.
    src="$FRAMEWORK_DIR/$REL_PATH"
    mkdir -p "$(dirname "$src")"
    printf '%s\n' "$framework_content" > "$src"

    dst="$TARGET_DIR/$REL_PATH"
    base="$TARGET_DIR/.framework-base/$REL_PATH"
}

teardown_scenario() {
    rm -rf "$TARGET_DIR" "$FRAMEWORK_DIR" "$PRE_PULL_TMP"
}

run_scenario() {
    local scenario="$1"
    echo ""
    echo "=== Scenario: $scenario ==="

    local src dst base
    setup_scenario "$scenario"
    [ -f "$dst" ] && cp "$dst" "$PRE_PULL_TMP/dst-before"
    [ -f "$base" ] && cp "$base" "$PRE_PULL_TMP/base-before"
    if [ "$scenario" = uncommitted-snapshot ]; then
        mkdir -p "$(dirname "$PRE_PULL_TMP/$REL_PATH")"
        mv "$base" "$PRE_PULL_TMP/$REL_PATH"
    fi

    safe_copy "$src" "$dst" "$REL_PATH"

    case "$scenario" in
        fresh-install)
            check "dst created and matches framework content" cmp "$src" "$dst"
            check "base snapshot created" test -f "$base"
            ;;
        clean-upgrade)
            check "dst silently matches framework content (no-op update)" cmp "$src" "$dst"
            check "no skip/conflict/stale entries recorded" no_reports
            ;;
        collision-upgrade)
            check "dst NOT overwritten — pre-existing content preserved" grep "pre-existing project content" "$dst"
            check "collision listed on its own line in SKIPPED_FILES" test "$SKIPPED_FILES" = "  - $REL_PATH"$'\n'
            check "base snapshot created from dst (for future merges)" cmp "$dst" "$base"
            # Same again, answering "n" to the interactive overwrite prompt.
            rm -f "$base"
            SKIPPED_FILES=""
            INTERACTIVE=true safe_copy "$src" "$dst" "$REL_PATH" > "$PRE_PULL_TMP/output" <<< "n"
            check "interactive: prompt branch reached" grep "Local edits detected" "$PRE_PULL_TMP/output"
            check "interactive: dst kept" cmp "$dst" "$PRE_PULL_TMP/dst-before"
            check "interactive: collision listed on its own line" test "$SKIPPED_FILES" = "  - $REL_PATH"$'\n'
            ;;
        reworded-line)
            check "local rewording survives" has_line "$dst" "Rule 2 LOCAL"
            check "dst is byte-identical to before" cmp "$dst" "$PRE_PULL_TMP/dst-before"
            check "one reworded line reported for checking" test "$STALE_FILES" = "  - $REL_PATH (lines: 1)"$'\n'
            ;;
        reworded-plus-framework-change)
            check "local rewording kept" has_line "$dst" "Rule 2 LOCAL"
            check "framework change applied" has_line "$dst" "Rule 8 FRAMEWORK"
            check "no conflict recorded" test -z "$CONFLICTS"
            check "base updated to framework version" cmp "$src" "$base"
            ;;
        overlapping-change)
            check "local side kept" has_line "$dst" "Rule 2 LOCAL"
            check "framework side present" has_line "$dst" "Rule 2 FRAMEWORK"
            check "conflict markers written" has_line "$dst" "<<<<<<< local"
            check "conflict recorded" test -n "$CONFLICTS"
            ;;
        deleted-duplicate)
            check "deletions kept" cmp "$dst" "$PRE_PULL_TMP/dst-before"
            check "duplicate counted once, blank line ignored" test "$STALE_FILES" = "  - $REL_PATH (lines: 1)"$'\n'
            ;;
        stale-base-unedited)
            check "unedited old version updated to framework" cmp "$src" "$dst"
            check "base updated to framework version" cmp "$src" "$base"
            check "nothing reported" no_reports
            ;;
        stale-base-edited)
            check "local edit kept" has_line "$dst" "LOCAL intro"
            check "dst is byte-identical to before" cmp "$dst" "$PRE_PULL_TMP/dst-before"
            check "missing framework line reported" test "$STALE_FILES" = "  - $REL_PATH (lines: 1)"$'\n'
            ;;
        no-history)
            check "merged to framework version" cmp "$src" "$dst"
            check "no conflict markers" no_markers "$dst"
            check "nothing reported" no_reports
            ;;
        skipped-base)
            check "edits saved into the base are not treated as framework text" cmp "$dst" "$PRE_PULL_TMP/dst-before"
            check "file recorded in SKIPPED_FILES" test -n "$SKIPPED_FILES"
            # Next run: the pre-pull snapshot is a real framework version.
            mkdir -p "$(dirname "$PRE_PULL_TMP/$REL_PATH")"
            git -C "$FRAMEWORK_DIR" show "HEAD~1:$REL_PATH" > "$PRE_PULL_TMP/$REL_PATH"
            safe_copy "$src" "$dst" "$REL_PATH"
            check "with a snapshot: local edit kept" has_line "$dst" "Rule 2 LOCAL"
            check "with a snapshot: framework change applied" has_line "$dst" "Rule 8 FRAMEWORK"
            ;;
        uncommitted-snapshot)
            check "local edit kept" has_line "$dst" "Rule 2 LOCAL"
            check "framework change applied" has_line "$dst" "Rule 8 FRAMEWORK"
            check "not skipped" test -z "$SKIPPED_FILES"
            ;;
        merge-error)
            check "dst untouched" cmp "$dst" "$PRE_PULL_TMP/dst-before"
            check "base untouched" cmp "$base" "$PRE_PULL_TMP/base-before"
            check "failure recorded" test -n "$FAILED_FILES"
            check "not reported as a conflict" test -z "$CONFLICTS"
            ;;
        conflict-rerun)
            check "run 1: conflict listed on its own line" test "$CONFLICTS" = "  - $REL_PATH"$'\n'
            cp "$dst" "$PRE_PULL_TMP/dst-run1"
            cp "$base" "$PRE_PULL_TMP/base-run1"

            # Run 2: markers unresolved, and the framework has moved on.
            sed 's/^Rule 8$/Rule 8 FRAMEWORK/' "$PRE_PULL_TMP/base-run1" > "$src"
            git -C "$FRAMEWORK_DIR" -c user.name=test -c user.email=test@example.invalid \
                -c commit.gpgsign=false commit -q -a -m "version"
            CONFLICTS="" STALE_FILES=""
            # Not $(...): a subshell would discard the report variables.
            safe_copy "$src" "$dst" "$REL_PATH" > "$PRE_PULL_TMP/output"
            check "run 2: dst with markers untouched" cmp "$dst" "$PRE_PULL_TMP/dst-run1"
            check "run 2: base untouched" cmp "$base" "$PRE_PULL_TMP/base-run1"
            check "run 2: reported as a conflict again" test "$CONFLICTS" = "  - $REL_PATH"$'\n'
            check "run 2: prints CONFLICT" grep "CONFLICT" "$PRE_PULL_TMP/output"
            grep -q "Merged" "$PRE_PULL_TMP/output" && result=false || result=true
            assert "run 2: does not print Merged" "$result"

            # Run 3: resolved, keeping the local wording.
            grep -vE '^(<<<<<<<|=======|>>>>>>>|Rule 2 FRAMEWORK)' "$PRE_PULL_TMP/dst-run1" > "$dst"
            CONFLICTS="" STALE_FILES=""
            safe_copy "$src" "$dst" "$REL_PATH"
            check "run 3: resolution kept" has_line "$dst" "Rule 2 LOCAL"
            check "run 3: newer framework change applied" has_line "$dst" "Rule 8 FRAMEWORK"
            check "run 3: no conflict" test -z "$CONFLICTS"
            check "run 3: base updated to framework version" cmp "$src" "$base"
            ;;
        history-failed|history-empty|history-partial)
            check "dst untouched" cmp "$dst" "$PRE_PULL_TMP/dst-before"
            check "base untouched" cmp "$base" "$PRE_PULL_TMP/base-before"
            check "failure recorded, with the reason" grep "history" <<< "$FAILED_FILES"
            check "not reported as skipped" test -z "$SKIPPED_FILES"
            # Without a base, one must not be created from the edited file.
            rm -f "$base"
            cp "$PRE_PULL_TMP/dst-before" "$dst"
            safe_copy "$src" "$dst" "$REL_PATH"
            check "no base: dst untouched" cmp "$dst" "$PRE_PULL_TMP/dst-before"
            check "no base: none created" test ! -e "$base"
            ;;
    esac

    teardown_scenario
}

# Run safe_copy() under bootstrap.sh's own shell options (errexit, no
# pipefail), where an unguarded non-zero status would kill a real install.
# This needs a separate process: errexit is ignored inside any function called
# from an if/&&/|| context.
run_errexit_scenario() {
    local scenario="$1"
    echo ""
    echo "=== Scenario: $scenario (under set -e) ==="

    local src dst base output
    setup_scenario "$scenario"
    # shellcheck disable=SC2016  # expanded by the child shell, not this one
    output=$("$BASH" -c '
        source "$1"
        FRAMEWORK_DIR=$2 TARGET_DIR=$3 PRE_PULL_TMP=$4
        case $- in *e*) echo ERREXIT-ON ;; esac
        safe_copy "$5" "$6" file
        echo SURVIVED
    ' _ "$REPO_ROOT/bootstrap.sh" "$FRAMEWORK_DIR" "$TARGET_DIR" "$PRE_PULL_TMP" \
        "$src" "$dst" < /dev/null 2>&1)
    [[ "$output" == *ERREXIT-ON*SURVIVED* ]] && result=true || result=false
    assert "safe_copy() completes without killing the script" "$result"

    teardown_scenario
}

for scenario in fresh-install clean-upgrade collision-upgrade \
    reworded-line reworded-plus-framework-change overlapping-change \
    deleted-duplicate stale-base-unedited stale-base-edited no-history \
    skipped-base uncommitted-snapshot merge-error conflict-rerun \
    history-failed history-empty history-partial; do
    run_scenario "$scenario"
done

for scenario in collision-upgrade reworded-line reworded-plus-framework-change \
    overlapping-change stale-base-unedited stale-base-edited no-history \
    skipped-base merge-error conflict-rerun history-failed history-empty \
    history-partial; do
    run_errexit_scenario "$scenario"
done

# Piped mode (the documented `curl ... | bash -s -- <dir>` install path):
# main() must run. With no target argument it prints a usage error and exits
# 1, which proves it ran without touching the network or filesystem.
echo ""
echo "=== Scenario: piped-execution ==="
piped_status=0
piped_output=$(bash -s -- < "$REPO_ROOT/bootstrap.sh" 2>&1) || piped_status=$?
[[ "$piped_output" == *"Target project directory is required"* ]] && result=true || result=false
assert "main() runs when bootstrap.sh is piped into bash" "$result"
[ "$piped_status" -eq 1 ] && result=true || result=false
assert "piped run exits 1 on missing target argument" "$result"

echo ""
if [ "$FAILURES" -eq 0 ]; then
    echo "All safe_copy() scenario checks passed."
    exit 0
else
    echo "$FAILURES check(s) failed."
    exit 1
fi
