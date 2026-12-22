#!/bin/bash

# Agent Framework — Bootstrap Script
# One-liner install and update for Agent Framework.
#
# Usage:
#   curl -sL https://raw.githubusercontent.com/chriseay/agent-framework/main/bootstrap.sh | bash -s -- /path/to/project
#
# Or run directly:
#   ./bootstrap.sh /path/to/project

set -e

REPO_URL="https://github.com/chriseay/agent-framework.git"
FRAMEWORK_DIR="$HOME/.agent-framework"

# --- Interactivity detection ---
INTERACTIVE=false
[ -t 0 ] && INTERACTIVE=true

# --- Per-file safe copy (skips or prompts on local edits) ---
SKIPPED_FILES=""
CONFLICTS=""
STALE_FILES=""
FAILED_FILES=""

# Print the raw git log (including blob hashes) of every version of a framework
# file. Prints nothing if the framework directory is not a git repo; the .git
# check stops git from picking up an unrelated repo in a parent directory.
# Fails if there is a repo but git cannot read the file's full history from it,
# or finds none.
_framework_history() {
    [ -e "$FRAMEWORK_DIR/.git" ] || return 0
    local log
    log=$(git --literal-pathspecs -C "$FRAMEWORK_DIR" log --full-history -m --format= \
        --raw --no-abbrev --no-renames -- "$1" 2>/dev/null) || return 1
    [ -n "$log" ] || return 1
    printf '%s\n' "$log"
}

# Succeed if file $1 still has conflict markers written by safe_copy().
_has_conflict_markers() {
    LC_ALL=C grep -q $'^<<<<<<< local\r\\{0,1\\}$' "$1" &&
        LC_ALL=C grep -q $'^>>>>>>> framework\r\\{0,1\\}$' "$1"
}

# Succeed if file $2 is byte-identical to a version listed in history $1.
_is_past_version() {
    [ -n "$1" ] || return 1
    local hash
    hash=$(git -C "$FRAMEWORK_DIR" hash-object --no-filters "$2" 2>/dev/null) || return 1
    [ -n "$hash" ] || return 1
    case "$1" in
        *" $hash "*) return 0 ;;
    esac
    return 1
}

# Count lines that are in both the merge base ($1) and the framework file ($2)
# but missing from the merged result ($3). Repeated lines are counted, so losing
# one of two identical lines is noticed. Blank lines and trailing whitespace are
# ignored, and moved lines are not reported.
_count_missing_lines() {
    LC_ALL=C awk '
        { sub(/[ \t\r]+$/, "") }
        $0 == "" { next }
        n == 1 { in_base[$0]++ }
        n == 2 { in_src[$0]++ }
        n == 3 { in_result[$0]++ }
        END {
            missing = 0
            for (line in in_base) {
                want = in_base[line]
                if (in_src[line] < want) want = in_src[line]
                if (in_result[line] < want) missing += want - in_result[line]
            }
            print missing
        }
    ' n=1 "$1" n=2 "$2" n=3 "$3"
}

safe_copy() {
    local src="$1"
    local dst="$2"
    local label="$3"

    # Derive relative path and base snapshot location
    local relative="${src#"$FRAMEWORK_DIR"/}"
    local base="$TARGET_DIR/.framework-base/$relative"
    mkdir -p "$(dirname "$base")"

    # Case 1: Destination doesn't exist yet (fresh install)
    if [ ! -f "$dst" ]; then
        cp "$src" "$dst"
        cp "$src" "$base"
        return
    fi

    # Case 2: No local edits vs new framework version
    if diff -q "$src" "$dst" > /dev/null 2>&1; then
        cp "$src" "$dst"
        cp "$src" "$base"
        return
    fi

    # Conflict from an earlier run not resolved yet. Merging again would succeed
    # around the markers and hide them. Leave the base alone too, so framework
    # changes made since then are still merged once the conflict is resolved.
    if _has_conflict_markers "$dst"; then
        echo "  CONFLICT: $label (still contains conflict markers from an earlier run — resolve manually)"
        CONFLICTS="${CONFLICTS}  - ${label}"$'\n'
        return
    fi

    # Without a readable history there is no way to tell whether the base is a
    # framework version or a saved copy of an edited file, so don't guess.
    local history
    if ! history=$(_framework_history "$relative"); then
        echo "  NOT UPDATED: $label (framework git history could not be read — local file left unchanged)"
        FAILED_FILES="${FAILED_FILES}  - ${label} (framework git history could not be read)"$'\n'
        return
    fi

    # Case 3a: Unedited old framework version — safe to replace
    if _is_past_version "$history" "$dst"; then
        cp "$src" "$dst"
        cp "$src" "$base"
        echo "  Updated: $label"
        return
    fi

    # Case 3b: Local edits exist — determine merge base. A base that was never a
    # framework version is a copy of an edited file (Case 4 saves one when it
    # skips). Merging against that would treat the edits as framework text and
    # delete them, so ignore it. If the framework directory is not a git repo
    # there is no history to check against, and the base has to be trusted.
    # The pre-pull snapshot always comes from the framework clone, so it needs
    # no such check.
    local merge_base=""
    if [ -f "$base" ] && { [ -z "$history" ] || _is_past_version "$history" "$base"; }; then
        merge_base="$base"                          # subsequent upgrade
    elif [ -f "$PRE_PULL_TMP/$relative" ]; then
        merge_base="$PRE_PULL_TMP/$relative"        # first upgrade (pre-pull snapshot)
    fi

    if [ -n "$merge_base" ]; then
        # Attempt 3-way merge
        local tmp
        tmp=$(mktemp)
        cp "$dst" "$tmp"
        local merge_exit=0
        git merge-file -L "local" -L "base" -L "framework" \
            "$tmp" "$merge_base" "$src" || merge_exit=$?

        # 1-127 is the number of conflicts; anything higher is a failure to merge
        # (e.g. binary content). Leave the file alone, and keep the merge base so
        # this framework change is still seen as new on the next run.
        if [ "$merge_exit" -gt 127 ]; then
            rm -f "$tmp"
            [ "$merge_base" = "$base" ] || cp "$merge_base" "$base"
            echo "  NOT UPDATED: $label (could not be merged — local file left unchanged)"
            FAILED_FILES="${FAILED_FILES}  - ${label} (could not be merged)"$'\n'
            return
        fi

        # Must run before $base is updated: $merge_base may be the same file
        local missing
        missing=$(_count_missing_lines "$merge_base" "$src" "$tmp") || missing="unknown"

        cp "$tmp" "$dst"
        rm -f "$tmp"
        cp "$src" "$base"   # update base to new framework version

        if [ "$missing" != "0" ]; then
            echo "  Check: $label (framework lines not in your copy: $missing)"
            STALE_FILES="${STALE_FILES}  - ${label} (lines: $missing)"$'\n'
        fi

        if [ "$merge_exit" -eq 0 ]; then
            echo "  Merged: $label"
        else
            echo "  CONFLICT: $label (contains conflict markers — resolve manually)"
            CONFLICTS="${CONFLICTS}  - ${label}"$'\n'
        fi
        return
    fi

    # Case 4: No merge base available — fall back to safe_copy behaviour
    if [ "$INTERACTIVE" = false ]; then
        echo "  SKIPPED (local edits): $label"
        SKIPPED_FILES="${SKIPPED_FILES}  - ${label}"$'\n'
        cp "$dst" "$base"   # save base so next run can merge
        return
    fi

    echo ""
    echo "Local edits detected: $label"
    diff "$src" "$dst" | head -50
    echo ""
    read -p "Overwrite $label? (y/N) " -n 1 -r
    echo ""
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        cp "$src" "$dst"
        cp "$src" "$base"
        echo "  Overwritten: $label"
    else
        echo "  Skipped: $label"
        SKIPPED_FILES="${SKIPPED_FILES}  - ${label}"$'\n'
        cp "$dst" "$base"   # save base so next run can merge
    fi
}

# --- Main install/upgrade flow ---
# Wrapped in a function so this script can be sourced (e.g. by test/fixtures/
# tooling, to call safe_copy() directly) without running the full install.
main() {

# --- Argument parsing ---
if [ -z "$1" ]; then
    echo "Error: Target project directory is required."
    echo ""
    echo "Usage:"
    echo "  curl -sL https://raw.githubusercontent.com/chriseay/agent-framework/main/bootstrap.sh | bash -s -- /path/to/project"
    echo ""
    echo "Or run directly:"
    echo "  ./bootstrap.sh /path/to/project"
    exit 1
fi

TARGET_DIR="$1"

echo "Agent Framework Bootstrap"
echo "========================="
echo ""

# --- Phase 1: Prerequisites ---
MISSING=""
if ! command -v git &> /dev/null; then
    MISSING="git"
fi
if ! command -v claude &> /dev/null; then
    if [ -n "$MISSING" ]; then
        MISSING="$MISSING, claude (Claude Code CLI)"
    else
        MISSING="claude (Claude Code CLI)"
    fi
fi
if [ -n "$MISSING" ]; then
    echo "Error: Missing required tools: $MISSING"
    echo ""
    echo "Install Claude Code from: https://claude.ai/claude-code"
    exit 1
fi

# --- Phase 2: Clone or update ~/.agent-framework ---

# Snapshot framework files before pull (used as merge base on first upgrade)
PRE_PULL_TMP=$(mktemp -d)
_snapshot_framework_files() {
    local src_dir="$1" dst_dir="$2"
    [ -f "$src_dir/CLAUDE.md" ]          && cp "$src_dir/CLAUDE.md" "$dst_dir/CLAUDE.md"
    [ -f "$src_dir/AGENTS.md" ]          && cp "$src_dir/AGENTS.md" "$dst_dir/AGENTS.md"
    [ -f "$src_dir/claude-dispatch.sh" ] && cp "$src_dir/claude-dispatch.sh" "$dst_dir/claude-dispatch.sh"
    if [ -d "$src_dir/skills" ]; then
        mkdir -p "$dst_dir/skills"
        for f in "$src_dir/skills/"*.md; do
            [ -f "$f" ] && cp "$f" "$dst_dir/skills/$(basename "$f")"
        done
    fi
    if [ -d "$src_dir/.claude/agents" ]; then
        mkdir -p "$dst_dir/.claude/agents"
        for f in "$src_dir/.claude/agents/"*.md; do
            [ -f "$f" ] && cp "$f" "$dst_dir/.claude/agents/$(basename "$f")"
        done
    fi
}

if [ -d "$FRAMEWORK_DIR" ]; then
    if [ -d "$FRAMEWORK_DIR/.git" ]; then
        echo "Updating framework in $FRAMEWORK_DIR..."
        _snapshot_framework_files "$FRAMEWORK_DIR" "$PRE_PULL_TMP"
        if ! git -C "$FRAMEWORK_DIR" pull --ff-only 2>&1; then
            echo ""
            echo "Error: Could not update $FRAMEWORK_DIR (pull --ff-only failed)."
            echo "This usually means local modifications exist. To resolve:"
            echo "  cd $FRAMEWORK_DIR"
            echo "  git stash    # save local changes"
            echo "  git pull"
            echo "  git stash pop  # restore local changes (if needed)"
            exit 1
        fi
    else
        echo "Error: $FRAMEWORK_DIR exists but is not a git repository."
        echo "Remove it and re-run this script:"
        echo "  rm -rf $FRAMEWORK_DIR"
        exit 1
    fi
else
    echo "Cloning framework to $FRAMEWORK_DIR..."
    if ! git clone "$REPO_URL" "$FRAMEWORK_DIR" 2>&1; then
        echo ""
        echo "Error: Failed to clone $REPO_URL"
        exit 1
    fi
fi

echo ""

# --- Phase 3: Plugin registration ---
echo "Registering Claude Code plugin..."
claude plugin remove agent-framework 2>&1 || true
claude plugin marketplace add chriseay/agent-framework 2>&1 || true
claude plugin install agent-framework@agent-framework 2>&1

echo ""

# --- Phase 4: Copy framework files to target ---

# Resolve target to absolute path
mkdir -p "$TARGET_DIR"
TARGET_DIR="$(cd "$TARGET_DIR" && pwd)"

# Safety check
if [ "$TARGET_DIR" = "$FRAMEWORK_DIR" ]; then
    echo "Error: Target directory is the framework clone itself."
    echo "Choose a different project directory."
    exit 1
fi

echo "Target: $TARGET_DIR"
echo ""

# Copy framework files
echo "Copying framework files..."

safe_copy "$FRAMEWORK_DIR/CLAUDE.md" "$TARGET_DIR/CLAUDE.md" "CLAUDE.md"
safe_copy "$FRAMEWORK_DIR/AGENTS.md" "$TARGET_DIR/AGENTS.md" "AGENTS.md"

mkdir -p "$TARGET_DIR/.workflow"
if [ ! -f "$TARGET_DIR/.workflow/state.md" ]; then
    cp "$FRAMEWORK_DIR/templates/state.md" "$TARGET_DIR/.workflow/state.md"
fi

mkdir -p "$TARGET_DIR/skills"
for f in "$FRAMEWORK_DIR/skills/"*.md; do
    safe_copy "$f" "$TARGET_DIR/skills/$(basename "$f")" "skills/$(basename "$f")"
done

mkdir -p "$TARGET_DIR/templates/planning"
cp "$FRAMEWORK_DIR/templates/"*.md "$TARGET_DIR/templates/"
cp "$FRAMEWORK_DIR/templates/planning/"*.md "$TARGET_DIR/templates/planning/"
cp "$FRAMEWORK_DIR/templates/gitignore.template" "$TARGET_DIR/templates/gitignore.template"

mkdir -p "$TARGET_DIR/templates/project"
cp "$FRAMEWORK_DIR/templates/project/"*.md "$TARGET_DIR/templates/project/"

# Copy custom agent definitions
mkdir -p "$TARGET_DIR/.claude/agents"
if ls "$FRAMEWORK_DIR/.claude/agents/"*.md > /dev/null 2>&1; then
    for f in "$FRAMEWORK_DIR/.claude/agents/"*.md; do
        safe_copy "$f" "$TARGET_DIR/.claude/agents/$(basename "$f")" ".claude/agents/$(basename "$f")"
    done
fi

# Set up .claude/settings.json (worktree.baseRef + compound-bash PreToolUse hook).
# This is a JSON-aware merge, distinct from safe_copy's text-based 3-way merge above —
# different semantics (key presence/absence vs. line diffing). Never overwrites an
# existing conflicting key or attempts an additive array merge; skips and warns instead.
HOOK_SRC="$FRAMEWORK_DIR/templates/hooks/block-compound-bash.py"
HOOK_COPIED=false
if [ -f "$HOOK_SRC" ]; then
    mkdir -p "$TARGET_DIR/.claude/hooks"
    cp "$HOOK_SRC" "$TARGET_DIR/.claude/hooks/block-compound-bash.py"
    chmod +x "$TARGET_DIR/.claude/hooks/block-compound-bash.py"
    HOOK_COPIED=true
else
    echo "Warning: $HOOK_SRC not found in framework source — skipping compound-bash hook and settings.json setup."
    echo "  Re-run bootstrap.sh after updating \$FRAMEWORK_DIR (\$HOME/.agent-framework)."
fi

if [ "$HOOK_COPIED" = true ]; then
    if ! command -v jq &> /dev/null; then
        echo "Warning: jq not found — skipping .claude/settings.json setup (worktree.baseRef, compound-bash hook)."
        echo "  Install jq and re-run bootstrap.sh to enable this."
    else
        SETTINGS_FILE="$TARGET_DIR/.claude/settings.json"
        HOOK_ENTRY='{"matcher":"Bash","hooks":[{"type":"command","command":"python3 .claude/hooks/block-compound-bash.py"}]}'

        if [ ! -f "$SETTINGS_FILE" ]; then
            jq -n --argjson hook "$HOOK_ENTRY" \
                '{worktree: {baseRef: "head"}, hooks: {PreToolUse: [$hook]}}' \
                > "$SETTINGS_FILE"
            echo "Created .claude/settings.json (worktree.baseRef: head, compound-bash hook)."
        elif ! jq empty "$SETTINGS_FILE" > /dev/null 2>&1; then
            echo "Warning: $SETTINGS_FILE is not valid JSON — skipping settings.json setup entirely."
        else
            TMP_SETTINGS=$(mktemp)
            cp "$SETTINGS_FILE" "$TMP_SETTINGS"
            CHANGED=false

            EXISTING_BASEREF=$(jq -r '.worktree.baseRef // empty' "$TMP_SETTINGS")
            if [ -z "$EXISTING_BASEREF" ]; then
                jq '.worktree.baseRef = "head"' "$TMP_SETTINGS" > "$TMP_SETTINGS.new" && mv "$TMP_SETTINGS.new" "$TMP_SETTINGS"
                CHANGED=true
            elif [ "$EXISTING_BASEREF" != "head" ]; then
                echo "Warning: $SETTINGS_FILE already has worktree.baseRef=\"$EXISTING_BASEREF\" — skipping (recommended: \"head\", see skills/implement.md)."
            fi

            HOOK_PRESENT=$(jq --argjson hook "$HOOK_ENTRY" '[.hooks.PreToolUse[]? == $hook] | any' "$TMP_SETTINGS" 2>/dev/null || echo "false")
            HOOK_COUNT=$(jq '(.hooks.PreToolUse // []) | length' "$TMP_SETTINGS")
            if [ "$HOOK_PRESENT" != "true" ]; then
                if [ "$HOOK_COUNT" = "0" ]; then
                    jq --argjson hook "$HOOK_ENTRY" '.hooks.PreToolUse = [$hook]' "$TMP_SETTINGS" > "$TMP_SETTINGS.new" && mv "$TMP_SETTINGS.new" "$TMP_SETTINGS"
                    CHANGED=true
                else
                    echo "Warning: $SETTINGS_FILE already has hooks.PreToolUse entries — skipping compound-bash hook registration (add manually: reference .claude/hooks/block-compound-bash.py, already copied into this project)."
                fi
            fi

            if [ "$CHANGED" = true ]; then
                mv "$TMP_SETTINGS" "$SETTINGS_FILE"
                echo "Updated .claude/settings.json."
            else
                rm -f "$TMP_SETTINGS"
            fi
        fi
    fi
fi

# Copy Claude dispatch script
safe_copy "$FRAMEWORK_DIR/claude-dispatch.sh" "$TARGET_DIR/claude-dispatch.sh" "claude-dispatch.sh"
chmod +x "$TARGET_DIR/claude-dispatch.sh"

# Set up .claude/rules/ with project overrides starter (never overwrite existing)
mkdir -p "$TARGET_DIR/.claude/rules"
if [ ! -f "$TARGET_DIR/.claude/rules/project-overrides.md" ]; then
    cp "$FRAMEWORK_DIR/templates/project-overrides.md" "$TARGET_DIR/.claude/rules/project-overrides.md"
fi

# Set up .gitignore
MARKER="# Agent Framework"
if [ -f "$TARGET_DIR/.gitignore" ]; then
    if ! grep -q "$MARKER" "$TARGET_DIR/.gitignore"; then
        echo "" >> "$TARGET_DIR/.gitignore"
        cat "$FRAMEWORK_DIR/templates/gitignore.template" >> "$TARGET_DIR/.gitignore"
    fi
else
    cp "$FRAMEWORK_DIR/templates/gitignore.template" "$TARGET_DIR/.gitignore"
fi

# Ensure .framework-base/ is gitignored (added separately for existing installs)
if [ -f "$TARGET_DIR/.gitignore" ]; then
    if ! grep -q "\.framework-base" "$TARGET_DIR/.gitignore"; then
        printf "\n# Agent Framework merge base (local bootstrap artifact)\n.framework-base/\n" \
            >> "$TARGET_DIR/.gitignore"
    fi
fi

# --- Phase 5: Output ---
echo ""
echo "Done! Framework installed."
echo ""
echo "Files added:"
echo "  CLAUDE.md                            Core rules (auto-loaded by Claude Code)"
echo "  AGENTS.md                            Core rules (auto-loaded by Codex CLI)"
echo "  .workflow/state.md                   Position tracker"
echo "  .gitignore                           Git ignore rules"
echo "  skills/                              Workflow commands"
echo "  templates/                           Artifact templates"
echo "  .claude/agents/                      Framework sub-agent definitions"
echo "  .claude/rules/project-overrides.md   Project-specific Claude behaviour (auto-loaded)"
echo "  claude-dispatch.sh                   Claude headless dispatch"
echo ""
echo "Commands available: /new-project, /onboard, /discuss, /research,"
echo "  /plan, /implement, /test, /close-out, /retro, /status, /issues,"
echo "  /pause, /resume, /help"
echo ""
echo "Upgrading an existing project?"
echo "  Re-run this script on your project directory to get new skill files"
echo "  and commands. The plugin is re-registered automatically."
echo ""

if [ -n "$SKIPPED_FILES" ]; then
    echo "Files skipped (local edits preserved):"
    printf '%s' "$SKIPPED_FILES"
    echo ""
    echo "  To update skipped files: migrate your edits to"
    echo "  .claude/rules/project-overrides.md, then re-run bootstrap.sh."
    echo ""
fi

if [ -n "$CONFLICTS" ]; then
    echo "Files with merge conflicts (resolve manually):"
    printf '%s' "$CONFLICTS"
    echo ""
    echo "  Each file contains conflict markers: <<<<<<<, =======, >>>>>>>"
    echo "  1. Open the file and resolve each conflict region."
    echo "  2. Remove all conflict markers."
    echo "  3. Re-run bootstrap.sh. Files that still have unresolved conflicts are"
    echo "     listed here again and get no framework updates until resolved."
    echo ""
fi

if [ -n "$STALE_FILES" ]; then
    echo "Files to check (local edits kept; some framework lines are not in your copy):"
    printf '%s' "$STALE_FILES"
    echo ""
    echo "  This is expected if you reworded or deleted those lines yourself."
    echo "  If you did not, an earlier upgrade may have missed them. To compare:"
    echo "    diff \"$FRAMEWORK_DIR/<file>\" \"$TARGET_DIR/<file>\""
    echo "  Lines starting with < are framework text your copy does not have."
    echo "  Keeping custom behaviour in .claude/rules/project-overrides.md instead"
    echo "  avoids this check on future upgrades."
    echo ""
fi

if [ -n "$FAILED_FILES" ]; then
    echo "Files not updated (your copy is unchanged):"
    printf '%s' "$FAILED_FILES"
    echo ""
    echo "  Could not be merged: compare the file with the framework version and"
    echo "  update it by hand:"
    echo "    diff \"$FRAMEWORK_DIR/<file>\" \"$TARGET_DIR/<file>\""
    echo "  Framework git history could not be read: the framework clone may be"
    echo "  damaged. Move $FRAMEWORK_DIR aside, then re-run"
    echo "  bootstrap.sh to download a fresh copy."
    echo ""
fi

# Detect existing codebase
HAS_CODE=false
for pattern in "*.py" "*.js" "*.ts" "*.swift" "*.go" "*.rs" "*.java" "*.rb" "*.cpp" "*.c" "*.cs"; do
    if compgen -G "$TARGET_DIR/$pattern" > /dev/null 2>&1 || \
       compgen -G "$TARGET_DIR/**/$pattern" > /dev/null 2>&1; then
        HAS_CODE=true
        break
    fi
done

if [ -f "$TARGET_DIR/package.json" ] || \
   [ -f "$TARGET_DIR/Cargo.toml" ] || \
   [ -f "$TARGET_DIR/go.mod" ] || \
   [ -f "$TARGET_DIR/Gemfile" ] || \
   [ -f "$TARGET_DIR/requirements.txt" ] || \
   [ -f "$TARGET_DIR/Podfile" ] || \
   [ -d "$TARGET_DIR/.xcodeproj" ] || \
   compgen -G "$TARGET_DIR/*.xcodeproj" > /dev/null 2>&1; then
    HAS_CODE=true
fi

echo "Next steps:"
echo "  1. Open $TARGET_DIR in Claude Code"

if [ "$HAS_CODE" = true ]; then
    echo "  2. Type /onboard to scan your codebase and set up the workflow"
    echo ""
    echo "  Existing code detected — /onboard will scan your project and"
    echo "  generate PROJECT.md, ROADMAP.md, and README.md from what it finds."
else
    echo "  2. Type /new-project to set up PROJECT.md, ROADMAP.md, and README.md"
    echo ""
    echo "  No existing code detected — /new-project will walk you through"
    echo "  defining your project from scratch."
fi

echo ""
echo "  Type /help at any time to see available commands."

# Codex CLI integration
echo ""
if command -v codex &> /dev/null; then
    echo "Codex CLI detected ($(codex --version 2>/dev/null || echo 'unknown version'))."
    echo "To enable Codex CLI support, add this to ~/.codex/config.toml:"
    echo ""
    echo '  project_doc_fallback_filenames = ["CLAUDE.md"]'
    echo ""
    echo "This lets Codex read CLAUDE.md as a fallback alongside AGENTS.md."
else
    echo "Tip: Install Codex CLI to use it as an alternative agent backend."
    echo "See: https://openai.com/codex"
fi

# Clean up pre-pull temp snapshot
rm -rf "$PRE_PULL_TMP"

}
# --- End main() ---

# Only run main() when executed directly, not when sourced (e.g. by test
# tooling that needs safe_copy() without the full install/plugin flow).
#
# Note for anyone sourcing this file: the `set -e` near the top of this
# script (line 12) persists into whatever sources it. If you extend a test
# harness that sources bootstrap.sh with assertion patterns not already
# protected from errexit (e.g. a bare failing command outside an if/&&/||
# context), add `set +e` right after the `source` line.
#
# The guard uses `return` (valid only in a sourced file) rather than comparing
# BASH_SOURCE[0] to $0: when piped (`curl ... | bash`), BASH_SOURCE[0] is empty
# and $0 is "bash", so that comparison fails and main() would never run.
(return 0 2>/dev/null) || main "$@"
