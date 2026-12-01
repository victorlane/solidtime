#!/usr/bin/env bash
#
# Pull the latest upstream solidtime into bmlabs, keep every fork change, and
# deploy it live. One command, start to finish:
#
#   1. merge upstream/main into bmlabs/main   (scripts/sync-remote.sh, in a
#      throwaway worktree, fork-owned paths enforced)
#   2. push the result to a sync branch on bmlabs and wait for CI to go green
#   3. fast-forward bmlabs/main to it, then build the image on victorlane/solidtime
#      (the repo with the Harbor credentials): push the commit as deploy/<sha>
#      and dispatch "Build - Harbor" there
#   4. bump the image in hetzner-infra/solidtime/deployment.yaml and push,
#      so ArgoCD rolls it out (migrations run on start via AUTO_DB_MIGRATE)
#   5. wait for the rollout in the cluster and check the running image
#
# If the merge conflicts, nothing is pushed. Run scripts/ai.sh to have Claude
# Code resolve it, or resolve it by hand and continue with:
#
#   scripts/update.sh --ship <local-branch>
#
# The bi-weekly workflow (.github/workflows/upstream-sync.yml) opens the
# merge as a pull request instead. Once that is merged, deploy it with:
#
#   scripts/update.sh -y --deploy bmlabs/main
#
# Your current checkout is never touched; all merging happens in a worktree.
#
set -euo pipefail

TARGET_REMOTE=bmlabs
SOURCE_REMOTE=upstream
# Images are built on this remote only; bmlabseu/solidtime has no Harbor credentials.
BUILD_REMOTE=${BUILD_REMOTE:-origin}
LAND_BRANCH=sync/upstream-main-into-main
INFRA_DIR=${INFRA_DIR:-"$HOME/Personal/Projects/hetzner-infra"}
DEPLOY_FILE=solidtime/deployment.yaml
IMAGE_REPO=harbor.bmlabs.eu/victorlane/solidtime
KUBE_CONTEXT=${KUBE_CONTEXT:-bmlabs}
NAMESPACE=solidtime
DEPLOYMENT=solidtime

SHIP_BRANCH=
DEPLOY_REV=
SKIP_CI=0
ASSUME_YES=0
CHECK_ONLY=0

usage() {
    cat <<'USAGE'
Usage: scripts/update.sh [options]

  (no options)          merge upstream, test, deploy
  --check               only report what upstream has that bmlabs does not
  --ship <branch>       skip the merge; test and deploy an already-merged
                        local branch (use after resolving conflicts)
  --deploy <rev>        only deploy: <rev> is already on bmlabs/main (e.g. a
                        merged sync PR); waits for its image, then rolls out
  --skip-ci             do not wait for CI on the sync branch (not advised)
  -y, --yes             do not ask before pushing to bmlabs/main
  -h, --help            this text

Environment
  INFRA_DIR             hetzner-infra checkout  (default: ~/Personal/Projects/hetzner-infra)
  KUBE_CONTEXT          kubectl context         (default: bmlabs)

Exit codes: 0 deployed or nothing to do, 1 error, 2 merge conflict.
USAGE
}

while [ $# -gt 0 ]; do
    case "$1" in
        --check)   CHECK_ONLY=1; shift ;;
        --ship)    SHIP_BRANCH=${2:?missing branch for --ship}; shift 2 ;;
        --deploy)  DEPLOY_REV=${2:?missing revision for --deploy}; shift 2 ;;
        --skip-ci) SKIP_CI=1; shift ;;
        -y|--yes)  ASSUME_YES=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *)         echo "unknown option: $1" >&2; usage >&2; exit 1 ;;
    esac
done

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
say()  { printf '%s\n' "$*"; }
die()  { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }

REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || die "run this inside the solidtime repo"
cd "$REPO_ROOT"

for tool in git gh jq kubectl; do
    command -v "$tool" >/dev/null || die "'$tool' is not installed"
done
git remote get-url "$TARGET_REMOTE" >/dev/null 2>&1 || die "no git remote '$TARGET_REMOTE'"
git remote get-url "$SOURCE_REMOTE" >/dev/null 2>&1 || die "no git remote '$SOURCE_REMOTE'"

# git@github.com:owner/repo.git or https://github.com/owner/repo(.git) -> owner/repo
gh_repo_of() { git remote get-url "$1" | sed -E 's#^(git@github\.com:|https://github\.com/)##; s#\.git$##'; }
GH_REPO=$(gh_repo_of "$TARGET_REMOTE")
git remote get-url "$BUILD_REMOTE" >/dev/null 2>&1 || die "no git remote '$BUILD_REMOTE' (the repo that builds images)"
BUILD_REPO=$(gh_repo_of "$BUILD_REMOTE")

# ------------------------------------------------------------------ helpers

# Wait for every workflow run GitHub starts for a commit, then fail if any failed.
# $1 = commit sha, $2 = optional workflow name to restrict to
wait_for_runs() {
    local sha=$1 only=${2:-} repo=${3:-$GH_REPO} json pending failed waited=0
    say "waiting for GitHub Actions on ${sha:0:8} in $repo${only:+ ($only)}"
    while :; do
        json=$(gh run list -R "$repo" --commit "$sha" --limit 50 \
            --json databaseId,name,status,conclusion,event)
        if [ -n "$only" ]; then
            json=$(jq --arg n "$only" '[.[] | select(.name == $n)]' <<<"$json")
        fi
        if [ "$(jq length <<<"$json")" -eq 0 ]; then
            [ "$waited" -lt 180 ] || die "no workflow runs appeared for ${sha:0:8} after 3 minutes"
            sleep 10; waited=$((waited + 10)); continue
        fi
        pending=$(jq '[.[] | select(.status != "completed")] | length' <<<"$json")
        if [ "$pending" -eq 0 ]; then break; fi
        printf '  %s run(s) still going...\r' "$pending"
        sleep 20
    done
    printf '\n'
    jq -r '.[] | "  \(.conclusion // "?")\t\(.name)"' <<<"$json"
    failed=$(jq -r '[.[] | select(.conclusion != "success" and .conclusion != "skipped")] | map(.name) | join(", ")' <<<"$json")
    if [ -n "$failed" ]; then
        die "failed: $failed  (gh run list -R $repo --commit $sha)"
    fi
}

# Build the image on the build repo: push the commit as deploy/<sha8> and
# dispatch "Build - Harbor" on that branch, then wait for it.
build_image() {
    local sha=$1 branch="deploy/${1:0:8}" waited=0
    say "building on $BUILD_REPO from $branch"
    git push --quiet --force "$BUILD_REMOTE" "$sha:refs/heads/$branch"
    gh workflow run "Build - Harbor" -R "$BUILD_REPO" --ref "$branch"
    # The dispatched run takes a moment to show up under the commit.
    until gh run list -R "$BUILD_REPO" --commit "$sha" --workflow "Build - Harbor" --json databaseId -q 'length' | grep -qv '^0$'; do
        [ "$waited" -lt 120 ] || die "the Harbor build on $BUILD_REPO did not start"
        sleep 5; waited=$((waited + 5))
    done
    wait_for_runs "$sha" "Build - Harbor" "$BUILD_REPO"
}

confirm() {
    [ "$ASSUME_YES" -eq 1 ] && return 0
    local reply
    read -r -p "$1 [y/N] " reply
    [[ "$reply" =~ ^[Yy]$ ]]
}

# ------------------------------------------------------------ 1. merge
step "1/5 fetching"
git fetch --prune --quiet "$SOURCE_REMOTE"
git fetch --prune --quiet "$TARGET_REMOTE"

NEW=$(git rev-list --count "$TARGET_REMOTE/main..$SOURCE_REMOTE/main")
say "$NEW upstream commit(s) not yet in $TARGET_REMOTE/main"

if [ "$CHECK_ONLY" -eq 1 ]; then
    git --no-pager log --oneline --no-decorate "$TARGET_REMOTE/main..$SOURCE_REMOTE/main" | head -60
    exit 0
fi

if [ -n "$DEPLOY_REV" ]; then
    # A sync PR was merged already (scripts/upstream-pr.sh); CI ran on the PR.
    RESULT_SHA=$(git rev-parse --verify --quiet "$DEPLOY_REV^{commit}") || die "unknown revision '$DEPLOY_REV'"
    git merge-base --is-ancestor "$RESULT_SHA" "$TARGET_REMOTE/main" \
        || die "${RESULT_SHA:0:8} is not on $TARGET_REMOTE/main; merge it first"
    step "3/5 image for ${RESULT_SHA:0:8}"
    git --no-pager log --oneline --no-decorate -1 "$RESULT_SHA"
    confirm "Deploy ${RESULT_SHA:0:8} live?" || die "stopped before deploying"
    build_image "$RESULT_SHA"
else
    if [ -n "$SHIP_BRANCH" ]; then
        git rev-parse --verify --quiet "$SHIP_BRANCH" >/dev/null || die "no local branch '$SHIP_BRANCH'"
        RESULT_SHA=$(git rev-parse "$SHIP_BRANCH")
        say "shipping existing branch $SHIP_BRANCH (${RESULT_SHA:0:8})"
    else
        if [ "$NEW" -eq 0 ]; then
            say "nothing to update."
            exit 0
        fi
        step "1/5 merging $SOURCE_REMOTE/main into $TARGET_REMOTE/main"
        # Drop a stale result from an earlier run, so it can never be shipped by mistake.
        git branch -D "$LAND_BRANCH" >/dev/null 2>&1 || true
        set +e
        "$REPO_ROOT/scripts/sync-remote.sh" --no-fetch --merge --land "$LAND_BRANCH"
        status=$?
        set -e
        if [ "$status" -eq 2 ]; then
            say ""
            say "The merge conflicts, nothing was pushed. Next:"
            say "  scripts/ai.sh                          # let Claude Code resolve it and deploy"
            say "  or resolve by hand, then: scripts/update.sh --ship <branch>"
            exit 2
        fi
        [ "$status" -eq 0 ] || die "sync-remote.sh failed (exit $status)"
        RESULT_SHA=$(git rev-parse "$LAND_BRANCH")
    fi

    git merge-base --is-ancestor "$TARGET_REMOTE/main" "$RESULT_SHA" \
        || die "${RESULT_SHA:0:8} does not contain $TARGET_REMOTE/main; it would not fast-forward. Rebuild it on top of $TARGET_REMOTE/main."

    # Guard rails from CLAUDE.md: upstream's private extensions must stay out.
    if git ls-tree -r --name-only "$RESULT_SHA" | grep -qx 'extensions/manifest.json'; then
        die "extensions/manifest.json is present in the result; remove it (see CLAUDE.md)"
    fi
    if git grep -nE 'SSH_PRIVATE_KEY_[A-Z]+_EXTENSION|extension-(invoicing|billing|services|sso)' "$RESULT_SHA" -- .github/workflows >/dev/null; then
        die "a workflow references upstream's private extensions; remove it (see CLAUDE.md)"
    fi

    # ------------------------------------------------------------ 2. CI
    SYNC_BRANCH="sync/upstream-$(date +%Y-%m-%d)"
    step "2/5 CI on $TARGET_REMOTE/$SYNC_BRANCH"
    git push --quiet --force-with-lease "$TARGET_REMOTE" "$RESULT_SHA:refs/heads/$SYNC_BRANCH"
    if [ "$SKIP_CI" -eq 1 ]; then
        say "skipped (--skip-ci)"
    else
        wait_for_runs "$RESULT_SHA"
    fi

    # ------------------------------------------------------------ 3. main + image
    step "3/5 push to $TARGET_REMOTE/main and build the image"
    git --no-pager log --oneline --no-decorate -1 "$RESULT_SHA"
    confirm "Push ${RESULT_SHA:0:8} to $TARGET_REMOTE/main and deploy it live?" || die "stopped before pushing main"
    # Plain push: fails instead of overwriting if main moved in the meantime.
    git push "$TARGET_REMOTE" "$RESULT_SHA:refs/heads/main"
    build_image "$RESULT_SHA"
fi

# ------------------------------------------------------------ 4. deploy
IMAGE="$IMAGE_REPO:sha-$RESULT_SHA"
step "4/5 roll out $IMAGE"
[ -d "$INFRA_DIR/.git" ] || die "hetzner-infra not found at $INFRA_DIR (set INFRA_DIR)"
[ -z "$(git -C "$INFRA_DIR" status --porcelain -- "$DEPLOY_FILE")" ] \
    || die "$INFRA_DIR/$DEPLOY_FILE has uncommitted changes"
git -C "$INFRA_DIR" pull --quiet --ff-only

sed -i.bak -E "s#($IMAGE_REPO):[A-Za-z0-9._-]+#\1:sha-$RESULT_SHA#g" "$INFRA_DIR/$DEPLOY_FILE"
rm -f "$INFRA_DIR/$DEPLOY_FILE.bak"

if git -C "$INFRA_DIR" diff --quiet -- "$DEPLOY_FILE"; then
    say "deployment.yaml already points at this image."
else
    SUMMARY=$(git --no-pager log --format='%s' -1 "$RESULT_SHA")
    git -C "$INFRA_DIR" commit --quiet -m "solidtime: roll out ${RESULT_SHA:0:8} ($SUMMARY)" \
        -m "Bumps app, worker and scheduler to $IMAGE." -- "$DEPLOY_FILE"
    git -C "$INFRA_DIR" push --quiet
    say "pushed to hetzner-infra; ArgoCD will sync it."
fi

# ------------------------------------------------------------ 5. verify
step "5/5 waiting for the rollout ($KUBE_CONTEXT/$NAMESPACE/$DEPLOYMENT)"
waited=0
until kubectl --context "$KUBE_CONTEXT" -n "$NAMESPACE" get deploy "$DEPLOYMENT" \
        -o jsonpath='{.spec.template.spec.containers[0].image}' | grep -qF "$IMAGE"; do
    [ "$waited" -lt 600 ] || die "ArgoCD has not applied the new image after 10 minutes"
    sleep 15; waited=$((waited + 15))
done
kubectl --context "$KUBE_CONTEXT" -n "$NAMESPACE" rollout status "deploy/$DEPLOYMENT" --timeout=10m

step "done"
say "live: $IMAGE"
say "upstream merged: $NEW commit(s)"
