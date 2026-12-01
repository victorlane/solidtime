#!/usr/bin/env bash
#
# Prepare an upstream update as a pull request on bmlabs. Runs bi-weekly from
# .github/workflows/upstream-sync.yml and works the same locally.
#
#   1. fetch upstream; stop if there is nothing new, or if a sync PR is
#      already open
#   2. merge upstream/main into <target>/main (scripts/sync-remote.sh,
#      fork-owned paths enforced)
#   3. on a conflict, hand the merge to Claude Code (scripts/ai.sh --pr),
#      which resolves, verifies and commits it but cannot push
#   4. check the guard rails, push sync/upstream-YYYY-MM-DD, open the PR
#
# It never touches main and never deploys. After the PR is green and merged
# (with a merge commit, not a squash), deploy with:
#
#   scripts/update.sh -y --deploy bmlabs/main
#
# Locally it needs a clean checkout, because a conflicted merge is resolved
# in place. CI checkouts are always clean.
#
set -euo pipefail

TARGET_REMOTE=${TARGET_REMOTE:-bmlabs}   # the workflow sets origin
SOURCE_REMOTE=${SOURCE_REMOTE:-upstream}
BRANCH=${BRANCH:-sync/upstream-$(date -u +%Y-%m-%d)}
DRY_RUN=${DRY_RUN:-0}                    # 1 = do everything except push and open the PR

step() { printf '\n==> %s\n' "$*"; }
say()  { printf '%s\n' "$*"; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

REPO_ROOT=$(git rev-parse --show-toplevel)
cd "$REPO_ROOT"
for tool in git gh jq; do command -v "$tool" >/dev/null || die "'$tool' is not installed"; done
GH_REPO=$(git remote get-url "$TARGET_REMOTE" | sed -E 's#^(git@github\.com:|https://([^@/]+@)?github\.com/)##; s#\.git$##')

# GitHub Actions: write the outcome to the job summary as well.
summary() { [ -n "${GITHUB_STEP_SUMMARY:-}" ] && printf '%s\n' "$*" >> "$GITHUB_STEP_SUMMARY"; return 0; }

# ------------------------------------------------------------ 1. anything new?
step "fetching"
git fetch --prune --quiet "$SOURCE_REMOTE"
git fetch --prune --quiet "$TARGET_REMOTE"
NEW=$(git rev-list --count "$TARGET_REMOTE/main..$SOURCE_REMOTE/main")
say "$NEW upstream commit(s) not yet in $TARGET_REMOTE/main"
if [ "$NEW" -eq 0 ]; then
    summary "Up to date with upstream; no PR needed."
    exit 0
fi

OPEN_PR=
if [ "$DRY_RUN" != 1 ]; then
    OPEN_PR=$(gh pr list -R "$GH_REPO" --state open --base main --json number,headRefName,url \
        | jq -r '[.[] | select(.headRefName | startswith("sync/upstream-"))][0].url // empty')
fi
if [ -n "$OPEN_PR" ]; then
    say "a sync PR is already open: $OPEN_PR. Merge or close it first."
    summary "$NEW new upstream commit(s), but a sync PR is already open: $OPEN_PR"
    exit 0
fi

# ------------------------------------------------------------ 2. merge
step "merging $SOURCE_REMOTE/main into $TARGET_REMOTE/main"
git branch -D "$BRANCH" >/dev/null 2>&1 || true
set +e
scripts/sync-remote.sh --no-fetch -s "$SOURCE_REMOTE" -t "$TARGET_REMOTE" -T main --merge --land "$BRANCH"
status=$?
set -e

NOTES=$(mktemp)
RESOLVED_BY=clean
if [ "$status" -eq 2 ]; then
    # ------------------------------------------------------- 3. Claude Code
    step "merge conflicts: handing to Claude Code"
    [ -z "$(git status --porcelain --untracked-files=no)" ] \
        || die "the checkout has uncommitted changes; the conflicted merge is resolved in place, so run this from a clean checkout"

    git checkout --quiet -B "$BRANCH" "$TARGET_REMOTE/main"
    git merge --no-ff --no-commit "$SOURCE_REMOTE/main" >/dev/null 2>&1 || true

    # Fork-owned paths take the fork's state before Claude sees anything.
    while IFS= read -r p; do
        p=${p%%#*}; p=$(printf '%s' "$p" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
        [ -n "$p" ] || continue
        if git cat-file -e "$TARGET_REMOTE/main:$p" 2>/dev/null; then
            git checkout "$TARGET_REMOTE/main" -- "$p"
        else
            git rm -q -f --ignore-unmatch -- "$p"
        fi
    done < scripts/fork-owned-paths.txt

    say "still conflicting:"
    git diff --name-only --diff-filter=U | sed 's/^/  /'

    scripts/ai.sh --pr "$BRANCH" "$NOTES" --target "$TARGET_REMOTE"
    RESOLVED_BY=claude

    [ "$(git rev-parse --abbrev-ref HEAD)" = "$BRANCH" ] || die "Claude Code left the checkout off $BRANCH"
    [ ! -f "$(git rev-parse --git-path MERGE_HEAD)" ] || die "Claude Code did not conclude the merge"
    [ -z "$(git diff --name-only --diff-filter=U)" ] || die "conflicts remain after Claude Code"
elif [ "$status" -ne 0 ]; then
    die "sync-remote.sh failed (exit $status)"
fi

RESULT_SHA=$(git rev-parse "$BRANCH")

# ------------------------------------------------------------ 4. guard rails
step "checking the result"
git merge-base --is-ancestor "$TARGET_REMOTE/main" "$RESULT_SHA" || die "result does not contain $TARGET_REMOTE/main"
git merge-base --is-ancestor "$SOURCE_REMOTE/main" "$RESULT_SHA" || die "result does not contain $SOURCE_REMOTE/main"
if git ls-tree -r --name-only "$RESULT_SHA" | grep -qx 'extensions/manifest.json'; then
    die "extensions/manifest.json came back (see CLAUDE.md)"
fi
if git grep -qE 'SSH_PRIVATE_KEY_[A-Z]+_EXTENSION|extension-(invoicing|billing|services|sso)' "$RESULT_SHA" -- .github/workflows; then
    die "a workflow references upstream's private extensions (see CLAUDE.md)"
fi
if git grep -qE '^(<<<<<<<|>>>>>>>) ' "$RESULT_SHA" -- app routes resources config database tests; then
    die "conflict markers left in the result"
fi
say "ok"

# ------------------------------------------------------------ PR body
BODY=$(mktemp)
{
    echo "Merges **$NEW** new upstream commit(s) from solidtime-io/solidtime into \`main\`."
    echo
    if [ "$RESOLVED_BY" = claude ]; then
        echo "The merge conflicted. Claude Code resolved it with \`scripts/ai-merge-rules.md\`:"
        echo
        if [ -s "$NOTES" ]; then cat "$NOTES"; else echo "_(no summary written; read the merge commit message)_"; fi
    else
        echo "The merge was clean. Fork-owned paths were kept at the fork's state."
    fi
    echo
    echo "### Before merging"
    echo "- [ ] All CI checks green"
    echo "- [ ] Merge with **Create a merge commit**, not squash, so upstream history stays connected"
    echo
    echo "### After merging"
    echo '```'
    echo "scripts/update.sh -y --deploy bmlabs/main"
    echo '```'
    echo
    echo "<details><summary>Upstream commits</summary>"
    echo
    git --no-pager log --format='- %h %s' "$TARGET_REMOTE/main..$SOURCE_REMOTE/main" | head -100
    echo
    echo "</details>"
    echo
    echo "🤖 Generated with [Claude Code](https://claude.com/claude-code)"
} > "$BODY"

if [ "$DRY_RUN" = 1 ]; then
    step "dry run: not pushing"
    cat "$BODY"
    exit 0
fi

step "pushing $BRANCH and opening the PR"
git push --force-with-lease "$TARGET_REMOTE" "$RESULT_SHA:refs/heads/$BRANCH"
URL=$(gh pr create -R "$GH_REPO" --base main --head "$BRANCH" \
    --title "Merge upstream solidtime ($NEW commits, $(date -u +%Y-%m-%d))" \
    --body-file "$BODY")
say "$URL"
summary "Opened $URL ($NEW upstream commits, resolved: $RESOLVED_BY)"
