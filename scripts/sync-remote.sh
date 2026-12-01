#!/usr/bin/env bash
#
# Sync a branch from one remote onto another, without letting the source
# quietly change code this fork owns.
#
# Two strategies, because the two directions want different things:
#
#   --rebase            mirroring your own work, e.g. origin -> bmlabs.
#                       Fast-forwards when it can, otherwise replays the
#                       target-only commits onto the source. Can push.
#
#   --merge             vendor sync, e.g. upstream -> bmlabs. Merges the
#                       source in the way this fork has always integrated
#                       upstream. NEVER pushes: it lands the result on a
#                       local branch for you to review and test first.
#
# With no options it runs the vendor sync: upstream/main merged into
# bmlabs/main. Without an explicit --rebase/--merge, the strategy follows
# the source: merge when the source is upstream, rebase otherwise.
#
# In both strategies the script reports every file the source touches that
# this fork has also customised, and it enforces scripts/fork-owned-paths.txt
# so upstream cannot restore the workflows or extension manifest this fork
# deliberately deleted.
#
# Nothing is pushed unless --push is given, and all merging and rebasing
# happens in a throwaway worktree, so your checkout is never touched.
#
set -euo pipefail

SOURCE_REMOTE=upstream
SOURCE_BRANCH=main
TARGET_REMOTE=bmlabs
TARGET_BRANCH=
STRATEGY=
LAND_BRANCH=
DO_PUSH=0
DO_FETCH=1

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
OWNED_FILE="$SCRIPT_DIR/fork-owned-paths.txt"

usage() {
    cat <<'USAGE'
Usage: scripts/sync-remote.sh [options]

  -s, --source <remote>         source remote            (default: upstream)
  -S, --source-branch <branch>  branch on the source     (default: main)
  -t, --target <remote>         remote to update         (default: bmlabs)
  -T, --target-branch <branch>  branch on the target     (default: source branch)

      --rebase                  replay target-only commits onto the source
                                (default unless the source is upstream)
      --merge                   merge the source in; lands locally, never pushes
                                (default when the source is upstream)
      --land <branch>           local branch to land a merge on
                                (default: sync/<source>-<branch>-into-<target-branch>)

      --push                    actually push; ignored by --merge
      --no-fetch                skip "git fetch", use the refs already local
  -h, --help                    this text

Examples
  scripts/sync-remote.sh                          # merge     upstream/main -> bmlabs/main
  scripts/sync-remote.sh -s origin                # dry run   origin/main -> bmlabs/main
  scripts/sync-remote.sh -s origin --push         # mirror    origin/main -> bmlabs/main

Exit codes: 0 success or already up to date, 1 usage/setup error,
2 the merge or rebase conflicted and nothing was written.
USAGE
}

while [ $# -gt 0 ]; do
    case "$1" in
        -s|--source)        SOURCE_REMOTE=${2:?missing value for $1}; shift 2 ;;
        -S|--source-branch) SOURCE_BRANCH=${2:?missing value for $1}; shift 2 ;;
        -t|--target)        TARGET_REMOTE=${2:?missing value for $1}; shift 2 ;;
        -T|--target-branch) TARGET_BRANCH=${2:?missing value for $1}; shift 2 ;;
        --rebase)           STRATEGY=rebase; shift ;;
        --merge)            STRATEGY=merge; shift ;;
        --land)             LAND_BRANCH=${2:?missing value for $1}; shift 2 ;;
        --push)             DO_PUSH=1; shift ;;
        --no-fetch)         DO_FETCH=0; shift ;;
        -h|--help)          usage; exit 0 ;;
        *)                  echo "unknown option: $1" >&2; usage >&2; exit 1 ;;
    esac
done

if [ -z "$STRATEGY" ]; then
    if [ "$SOURCE_REMOTE" = upstream ]; then STRATEGY=merge; else STRATEGY=rebase; fi
fi
TARGET_BRANCH=${TARGET_BRANCH:-$SOURCE_BRANCH}
LAND_BRANCH=${LAND_BRANCH:-sync/$SOURCE_REMOTE-$SOURCE_BRANCH-into-$TARGET_BRANCH}

say()   { printf '%s\n' "$*"; }
head1() { printf '\n== %s ==\n' "$*"; }
die()   { printf 'error: %s\n' "$*" >&2; exit 1; }
indent() { sed 's/^/  /'; }

git rev-parse --git-dir >/dev/null 2>&1 || die "not inside a git repository"

for remote in "$SOURCE_REMOTE" "$TARGET_REMOTE"; do
    git remote get-url "$remote" >/dev/null 2>&1 || die "no remote named '$remote'"
done
[ "$SOURCE_REMOTE" != "$TARGET_REMOTE" ] || die "source and target remote are the same"

# ---------------------------------------------------------------- fork-owned
# Paths where this fork's state always wins over the source.
FORK_OWNED=()
if [ -f "$OWNED_FILE" ]; then
    while IFS= read -r line; do
        line=${line%%#*}
        line=$(printf '%s' "$line" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
        [ -n "$line" ] && FORK_OWNED[${#FORK_OWNED[@]}]="$line"
    done < "$OWNED_FILE"
fi

if [ "$DO_FETCH" -eq 1 ]; then
    head1 "fetching"
    git fetch --prune "$SOURCE_REMOTE"
    git fetch --prune "$TARGET_REMOTE"
fi

SRC_REF="refs/remotes/$SOURCE_REMOTE/$SOURCE_BRANCH"
TGT_REF="refs/remotes/$TARGET_REMOTE/$TARGET_BRANCH"

git rev-parse --verify --quiet "$SRC_REF" >/dev/null \
    || die "$SOURCE_REMOTE/$SOURCE_BRANCH does not exist"
SRC_SHA=$(git rev-parse "$SRC_REF")

say ""
say "strategy: $STRATEGY"
say "source:   $SOURCE_REMOTE/$SOURCE_BRANCH ($(git rev-parse --short "$SRC_SHA")) $(git remote get-url "$SOURCE_REMOTE")"
say "target:   $TARGET_REMOTE/$TARGET_BRANCH $(git remote get-url "$TARGET_REMOTE")"

# Target branch does not exist yet: creating it is always safe.
if ! git rev-parse --verify --quiet "$TGT_REF" >/dev/null; then
    head1 "target branch does not exist yet"
    say "$TARGET_REMOTE has no branch '$TARGET_BRANCH'; it would be created at $(git rev-parse --short "$SRC_SHA")."
    if [ "$DO_PUSH" -eq 0 ]; then
        say ""
        say "dry run: re-run with --push to create it."
        exit 0
    fi
    head1 "pushing"
    git push "$TARGET_REMOTE" "$SRC_SHA:refs/heads/$TARGET_BRANCH"
    exit 0
fi

TGT_SHA=$(git rev-parse "$TGT_REF")
say "          ($(git rev-parse --short "$TGT_SHA"))"

BASE=$(git merge-base "$SRC_SHA" "$TGT_SHA")
read -r AHEAD BEHIND <<<"$(git rev-list --left-right --count "$SRC_SHA...$TGT_SHA")"
# AHEAD  = commits on the source the target is missing
# BEHIND = commits on the target the source does not have

head1 "difference"
say "$AHEAD commit(s) on $SOURCE_REMOTE/$SOURCE_BRANCH that $TARGET_REMOTE/$TARGET_BRANCH is missing"
say "$BEHIND commit(s) on $TARGET_REMOTE/$TARGET_BRANCH that $SOURCE_REMOTE/$SOURCE_BRANCH does not have"

if [ "$AHEAD" -gt 0 ]; then
    head1 "incoming commits"
    git --no-pager log --oneline --no-decorate "$SRC_SHA" "^$TGT_SHA"
fi

if [ "$AHEAD" -eq 0 ] && [ "$BEHIND" -eq 0 ]; then
    head1 "result"
    say "already identical, nothing to do."
    exit 0
fi

if [ "$AHEAD" -eq 0 ]; then
    head1 "result"
    say "$TARGET_REMOTE/$TARGET_BRANCH is ahead of the source and has nothing to take from it."
    say "Sync the other direction instead, or pass --source/--target explicitly."
    exit 0
fi

# ------------------------------------------------- what the source would touch
INCOMING_FILES=$(git diff --name-only "$BASE" "$SRC_SHA")
FORK_FILES=$(git diff --name-only "$BASE" "$TGT_SHA")
OVERLAP=$(comm -12 <(printf '%s\n' "$INCOMING_FILES" | sort -u) \
                   <(printf '%s\n' "$FORK_FILES" | sort -u) | sed '/^$/d')

head1 "files the source changes that this fork has also customised"
if [ -z "$OVERLAP" ]; then
    say "none - the source only touches files this fork has left alone."
else
    say "$(printf '%s\n' "$OVERLAP" | wc -l | tr -d ' ') file(s). Review these before trusting the result:"
    say ""
    printf '%s\n' "$OVERLAP" | tr '\n' '\0' \
        | xargs -0 git --no-pager diff --stat "$BASE" "$SRC_SHA" -- | indent
fi

# Which fork-owned paths is the source trying to change?
OWNED_HITS=""
for p in ${FORK_OWNED[@]+"${FORK_OWNED[@]}"}; do
    if printf '%s\n' "$INCOMING_FILES" | grep -qxF -- "$p"; then
        OWNED_HITS="$OWNED_HITS$p"$'\n'
    fi
done
OWNED_HITS=$(printf '%s' "$OWNED_HITS" | sed '/^$/d')

if [ -n "$OWNED_HITS" ]; then
    head1 "fork-owned paths the source tries to change"
    say "these are pinned to this fork's state and will be re-asserted after the merge:"
    say ""
    printf '%s\n' "$OWNED_HITS" | indent
fi

# ------------------------------------------------------------ fast-forward
if [ "$BEHIND" -eq 0 ]; then
    head1 "result"
    say "fast-forward: $TARGET_REMOTE/$TARGET_BRANCH -> $(git rev-parse --short "$SRC_SHA")"
    say "(the target has no commits of its own, so there is no custom code to protect)"
    if [ "$DO_PUSH" -eq 0 ]; then
        say ""
        say "dry run: re-run with --push to update $TARGET_REMOTE."
        exit 0
    fi
    head1 "pushing"
    git push "$TARGET_REMOTE" "$SRC_SHA:refs/heads/$TARGET_BRANCH"
    head1 "done"
    say "$TARGET_REMOTE/$TARGET_BRANCH is now at $(git rev-parse --short "$SRC_SHA")."
    exit 0
fi

# ------------------------------------------------------- throwaway worktree
WORKTREE=$(mktemp -d "${TMPDIR:-/tmp}/sync-remote.XXXXXX")/wt
cleanup() {
    git worktree remove --force "$WORKTREE" >/dev/null 2>&1 || true
    rmdir "$(dirname "$WORKTREE")" >/dev/null 2>&1 || true
}
trap cleanup EXIT

git worktree add --quiet --detach "$WORKTREE" "$TGT_SHA"

# Force every fork-owned path back to this fork's state, whether the source
# changed it, deleted it, or restored something the fork had removed.
enforce_fork_owned() {
    local p restored=""
    for p in ${FORK_OWNED[@]+"${FORK_OWNED[@]}"}; do
        if git cat-file -e "$TGT_SHA:$p" 2>/dev/null; then
            git -C "$WORKTREE" checkout "$TGT_SHA" -- "$p" 2>/dev/null || continue
        else
            git -C "$WORKTREE" rm -q -f --ignore-unmatch -- "$p" >/dev/null 2>&1 || continue
        fi
        restored="$restored$p"$'\n'
    done
    printf '%s' "$restored" | sed '/^$/d'
}

if [ "$STRATEGY" = rebase ]; then
    # --------------------------------------------------------------- rebase
    head1 "rebasing"
    say "branches have diverged; replaying the $BEHIND target-only commit(s) onto $(git rev-parse --short "$SRC_SHA")."

    if ! git -C "$WORKTREE" -c rebase.autoStash=false rebase --onto "$SRC_SHA" "$BASE" HEAD; then
        CONFLICTS=$(git -C "$WORKTREE" diff --name-only --diff-filter=U || true)
        git -C "$WORKTREE" rebase --abort >/dev/null 2>&1 || true
        head1 "conflict"
        say "the rebase conflicted, so nothing was pushed."
        if [ -n "$CONFLICTS" ]; then
            say ""
            say "conflicting files:"
            printf '%s\n' "$CONFLICTS" | indent
        fi
        say ""
        say "Resolve it by hand, or use --merge if this is a vendor sync:"
        say "  git checkout -B $LAND_BRANCH $TARGET_REMOTE/$TARGET_BRANCH"
        say "  git rebase $SOURCE_REMOTE/$SOURCE_BRANCH"
        exit 2
    fi

    RESULT_SHA=$(git -C "$WORKTREE" rev-parse HEAD)

    head1 "rebase clean"
    say "result: $(git rev-parse --short "$RESULT_SHA")"
    git --no-pager log --oneline --no-decorate "$RESULT_SHA" "^$SRC_SHA"

    if [ "$DO_PUSH" -eq 0 ]; then
        say ""
        say "dry run: re-run with --push to force-push this onto $TARGET_REMOTE/$TARGET_BRANCH."
        say "(rewrites history on the target; --force-with-lease guards against a concurrent push)"
        exit 0
    fi

    head1 "pushing"
    git push --force-with-lease="refs/heads/$TARGET_BRANCH:$TGT_SHA" \
        "$TARGET_REMOTE" "$RESULT_SHA:refs/heads/$TARGET_BRANCH"
    head1 "done"
    say "$TARGET_REMOTE/$TARGET_BRANCH is now at $(git rev-parse --short "$RESULT_SHA")."
    exit 0
fi

# ----------------------------------------------------------------- merge
head1 "merging"
say "merging $SOURCE_REMOTE/$SOURCE_BRANCH into $TARGET_REMOTE/$TARGET_BRANCH."

MERGE_MSG="Merge $SOURCE_REMOTE/$SOURCE_BRANCH into $TARGET_BRANCH"

set +e
git -C "$WORKTREE" merge --no-commit --no-ff -m "$MERGE_MSG" "$SRC_SHA" >/dev/null 2>&1
MERGE_STATUS=$?
set -e

# Fork-owned paths are resolved to this fork's state first; a conflict there
# is not a conflict, it is the whole point.
ENFORCED=$(enforce_fork_owned)

REMAINING=$(git -C "$WORKTREE" diff --name-only --diff-filter=U || true)

if [ -n "$REMAINING" ]; then
    git -C "$WORKTREE" merge --abort >/dev/null 2>&1 || true
    head1 "conflict"
    say "the merge conflicted outside the fork-owned paths, so nothing was written."
    say ""
    say "conflicting files:"
    printf '%s\n' "$REMAINING" | indent
    say ""
    say "Resolve it by hand:"
    say "  git checkout -B $LAND_BRANCH $TARGET_REMOTE/$TARGET_BRANCH"
    say "  git merge $SOURCE_REMOTE/$SOURCE_BRANCH"
    exit 2
fi

if [ "$MERGE_STATUS" -ne 0 ] && [ ! -f "$(git -C "$WORKTREE" rev-parse --git-path MERGE_HEAD)" ]; then
    head1 "error"
    say "the merge failed for a reason other than a conflict; nothing was written."
    exit 2
fi

git -C "$WORKTREE" commit -q --no-edit -m "$MERGE_MSG"
RESULT_SHA=$(git -C "$WORKTREE" rev-parse HEAD)

if [ -n "$ENFORCED" ]; then
    head1 "fork-owned paths re-asserted"
    printf '%s\n' "$ENFORCED" | indent
fi

# Prove the pinned paths really survived.
head1 "verifying fork-owned paths"
DRIFT=""
for p in ${FORK_OWNED[@]+"${FORK_OWNED[@]}"}; do
    want=$(git rev-parse --quiet --verify "$TGT_SHA:$p" 2>/dev/null || echo absent)
    got=$(git rev-parse --quiet --verify "$RESULT_SHA:$p" 2>/dev/null || echo absent)
    if [ "$want" = "$got" ]; then
        printf '  ok       %s%s\n' "$p" "$([ "$want" = absent ] && echo ' (stays deleted)')"
    else
        printf '  DRIFTED  %s\n' "$p"
        DRIFT=yes
    fi
done
[ -z "$DRIFT" ] || die "a fork-owned path did not survive the merge; refusing to land it"

head1 "landed"
git branch --force "$LAND_BRANCH" "$RESULT_SHA"
say "merge result is on the local branch '$LAND_BRANCH' ($(git rev-parse --short "$RESULT_SHA"))."
say "Nothing was pushed. Review it, run the test suite, then push it yourself."
say ""
say "  git diff $TARGET_REMOTE/$TARGET_BRANCH..$LAND_BRANCH"
say "  git log --oneline $TARGET_REMOTE/$TARGET_BRANCH..$LAND_BRANCH"
say "  git push $TARGET_REMOTE $LAND_BRANCH:$TARGET_BRANCH"
