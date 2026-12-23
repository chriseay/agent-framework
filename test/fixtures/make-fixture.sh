#!/bin/bash
# Generates a synthetic project directory reproducing one of safe_copy()'s
# scenarios, for testing bootstrap.sh's merge logic without touching any
# real project. Prints the framework's current content for the file on stdout.
#
# Usage: make-fixture.sh <scenario> <target-dir> <relative-file-path> [framework-dir]
#
# framework-dir is only needed by scenarios marked [git], which create a git
# repo there holding past versions of the file.
#
# Scenarios (map directly to safe_copy()'s internal cases in bootstrap.sh):
#   fresh-install      - no existing file at all (safe_copy Case 1)
#   clean-upgrade      - file + .framework-base/ both already match the
#                        framework's current content, no local edits
#                        (safe_copy Case 2 — silent no-op update)
#   collision-upgrade  - a real project file exists at this path, but no
#                        .framework-base/ entry exists yet — the framework
#                        is shipping a file of this name for the first time
#                        (safe_copy Case 4 — must not silently overwrite)
#   reworded-line      - one line reworded locally, framework unchanged
#   reworded-plus-framework-change
#                      - one line reworded locally, framework changed elsewhere
#   overlapping-change - same line changed locally and by the framework
#   deleted-duplicate  - one of two identical lines, and a blank line, deleted
#   stale-base-unedited [git]
#                      - file is an unedited old version, base is newer than it
#   stale-base-edited [git]
#                      - as above, but the old version also has a local edit
#   no-history         - unedited old version, framework dir is not a git repo
#   skipped-base [git] - base is a copy of the *edited* file, as Case 4 saves
#   uncommitted-snapshot [git]
#                      - base holds text the framework repo never committed;
#                        the test moves it into the pre-pull snapshot
#   merge-error        - binary content, which git merge-file refuses to merge
#   conflict-rerun [git]
#                      - same line changed locally and by the framework; the test
#                        runs safe_copy again with a newer framework version
#   history-failed     - framework .git is unreadable; base is a copy of the
#                        edited file
#   history-empty [git]
#                      - as above, but git works and has no commits of the file
#   history-partial [git]
#                      - git log lists the newest version, then fails; base is
#                        the real merge base, but is missing from that list
#
# Any relative-file-path works — this isn't hardcoded to any one framework
# file, so it can test collisions for future additions the same way.

set -euo pipefail

USAGE="Usage: make-fixture.sh <scenario> <target-dir> <relative-file-path> [framework-dir]"
SCENARIO="${1:?$USAGE}"
TARGET_DIR="${2:?$USAGE}"
REL_PATH="${3:?$USAGE}"
FRAMEWORK_DIR="${4:-}"

FRAMEWORK_CONTENT="fixture: current framework content for ${REL_PATH}"
EXISTING_CONTENT="fixture: pre-existing project content for ${REL_PATH} (never touched by framework)"

DST="$TARGET_DIR/$REL_PATH"
BASE="$TARGET_DIR/.framework-base/$REL_PATH"

# Multi-line document. The two variable lines are far enough apart that
# git merge-file treats changes to them as independent.
#   doc <rule-2-text> <rule-8-text> [extra final line]
doc() {
    printf '%s\n' "# Guide" "" "Rule 1" "$1" "Rule 3" "---" "Rule 4" "" \
        "Rule 5" "Rule 6" "---" "Rule 7" "$2" "Rule 9" "Rule 10"
    if [ -n "${3:-}" ]; then
        printf '%s\n' "$3"
    fi
}

# Record stdin as the next committed version of the file in the framework repo.
commit_version() {
    : "${FRAMEWORK_DIR:?this scenario needs the framework-dir argument}"
    mkdir -p "$(dirname "$FRAMEWORK_DIR/$REL_PATH")"
    cat > "$FRAMEWORK_DIR/$REL_PATH"
    [ -d "$FRAMEWORK_DIR/.git" ] || git init -q "$FRAMEWORK_DIR"
    git -C "$FRAMEWORK_DIR" add -- "$REL_PATH"
    # Identity passed inline: CI runners may have none configured.
    git -C "$FRAMEWORK_DIR" -c user.name=test -c user.email=test@example.invalid \
        -c commit.gpgsign=false commit -q -m "version" > /dev/null
}

mkdir -p "$(dirname "$DST")" "$(dirname "$BASE")"

case "$SCENARIO" in
    fresh-install)
        # No file, no base — safe_copy Case 1 fires.
        rm -f "$DST" "$BASE"
        ;;
    clean-upgrade)
        # File and base both already equal the framework's current content.
        printf '%s\n' "$FRAMEWORK_CONTENT" > "$DST"
        printf '%s\n' "$FRAMEWORK_CONTENT" > "$BASE"
        ;;
    collision-upgrade)
        # Real project content exists; framework has never shipped this
        # file before, so no .framework-base/ entry exists.
        printf '%s\n' "$EXISTING_CONTENT" > "$DST"
        rm -f "$BASE"
        ;;
    reworded-line)
        doc "Rule 2 LOCAL" "Rule 8" > "$DST"
        doc "Rule 2" "Rule 8" > "$BASE"
        FRAMEWORK_CONTENT=$(doc "Rule 2" "Rule 8")
        ;;
    reworded-plus-framework-change)
        doc "Rule 2 LOCAL" "Rule 8" > "$DST"
        doc "Rule 2" "Rule 8" > "$BASE"
        FRAMEWORK_CONTENT=$(doc "Rule 2" "Rule 8 FRAMEWORK")
        ;;
    overlapping-change)
        doc "Rule 2 LOCAL" "Rule 8" > "$DST"
        doc "Rule 2" "Rule 8" > "$BASE"
        FRAMEWORK_CONTENT=$(doc "Rule 2 FRAMEWORK" "Rule 8")
        ;;
    deleted-duplicate)
        doc "Rule 2" "Rule 8" > "$BASE"
        # Drops line 8 (blank) and line 11 (the second "---").
        doc "Rule 2" "Rule 8" | sed -e '8d' -e '11d' > "$DST"
        FRAMEWORK_CONTENT=$(doc "Rule 2" "Rule 8")
        ;;
    stale-base-unedited)
        doc "Rule 2" "Rule 8" | commit_version
        doc "Rule 2" "Rule 8" "Rule 11 (v2)" | commit_version
        doc "Rule 2 (v3)" "Rule 8" "Rule 11 (v2)" | commit_version
        doc "Rule 2" "Rule 8" > "$DST"
        doc "Rule 2" "Rule 8" "Rule 11 (v2)" > "$BASE"
        FRAMEWORK_CONTENT=$(doc "Rule 2 (v3)" "Rule 8" "Rule 11 (v2)")
        ;;
    stale-base-edited)
        # The project got v1 and added a line; base wrongly claims v2.
        doc "Rule 2" "Rule 8" | commit_version
        doc "Rule 2" "Rule 8" "Rule 11 (v2)" | commit_version
        { echo "LOCAL intro"; doc "Rule 2" "Rule 8"; } > "$DST"
        doc "Rule 2" "Rule 8" "Rule 11 (v2)" > "$BASE"
        FRAMEWORK_CONTENT=$(doc "Rule 2" "Rule 8" "Rule 11 (v2)")
        ;;
    no-history)
        doc "Rule 2" "Rule 8" > "$DST"
        doc "Rule 2" "Rule 8" > "$BASE"
        FRAMEWORK_CONTENT=$(doc "Rule 2" "Rule 8 FRAMEWORK")
        ;;
    skipped-base)
        doc "Rule 2" "Rule 8" | commit_version
        doc "Rule 2" "Rule 8 FRAMEWORK" | commit_version
        doc "Rule 2 LOCAL" "Rule 8" > "$DST"
        cp "$DST" "$BASE"
        FRAMEWORK_CONTENT=$(doc "Rule 2" "Rule 8 FRAMEWORK")
        ;;
    uncommitted-snapshot)
        doc "Rule 2" "Rule 8" | commit_version
        doc "Rule 2 LOCAL" "Rule 8" "Uncommitted" > "$DST"
        doc "Rule 2" "Rule 8" "Uncommitted" > "$BASE"
        FRAMEWORK_CONTENT=$(doc "Rule 2" "Rule 8 FRAMEWORK" "Uncommitted")
        ;;
    merge-error)
        printf 'local\0binary\n' > "$DST"
        printf 'base\0binary\n' > "$BASE"
        ;;
    conflict-rerun)
        doc "Rule 2" "Rule 8" | commit_version
        doc "Rule 2 FRAMEWORK" "Rule 8" | commit_version
        doc "Rule 2 LOCAL" "Rule 8" > "$DST"
        doc "Rule 2" "Rule 8" > "$BASE"
        FRAMEWORK_CONTENT=$(doc "Rule 2 FRAMEWORK" "Rule 8")
        ;;
    history-failed)
        : "${FRAMEWORK_DIR:?this scenario needs the framework-dir argument}"
        # A .git file pointing nowhere: git fails outright, without searching
        # parent directories for another repo.
        echo "gitdir: /nonexistent/framework.git" > "$FRAMEWORK_DIR/.git"
        doc "Rule 2 LOCAL" "Rule 8" > "$DST"
        cp "$DST" "$BASE"
        FRAMEWORK_CONTENT=$(doc "Rule 2" "Rule 8 FRAMEWORK")
        ;;
    history-empty)
        echo "unrelated" | REL_PATH="unrelated-file.md" commit_version
        doc "Rule 2 LOCAL" "Rule 8" > "$DST"
        cp "$DST" "$BASE"
        FRAMEWORK_CONTENT=$(doc "Rule 2" "Rule 8 FRAMEWORK")
        ;;
    history-partial)
        doc "Rule 2" "Rule 8" | commit_version
        doc "Rule 2" "Rule 8 v2" | commit_version
        doc "Rule 2" "Rule 8 FRAMEWORK" | commit_version
        # Delete the first commit object, so git log fails when it gets there.
        first=$(git -C "$FRAMEWORK_DIR" rev-parse HEAD~2)
        rm -f "$FRAMEWORK_DIR/.git/objects/${first:0:2}/${first:2}"
        doc "Rule 2 LOCAL" "Rule 8" > "$DST"
        doc "Rule 2" "Rule 8" > "$BASE"
        FRAMEWORK_CONTENT=$(doc "Rule 2" "Rule 8 FRAMEWORK")
        ;;
    *)
        echo "Unknown scenario: $SCENARIO" >&2
        echo "See the scenario list at the top of $0" >&2
        exit 1
        ;;
esac

printf '%s\n' "$FRAMEWORK_CONTENT"
