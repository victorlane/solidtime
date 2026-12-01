Update this solidtime fork with the latest upstream changes, keep every change this fork has made, and deploy the result live.

Read CLAUDE.md and scripts/ai-merge-rules.md first. Their rules are non-negotiable.

## Goal

`bmlabs/main` (github.com/bmlabseu/solidtime) must end up containing all of `upstream/main`, with every fork change intact, CI green, and the new image running in production.

## Steps

1. Check for an open pull request from a `sync/upstream-*` branch (`gh pr list -R bmlabseu/solidtime`). The scheduled sync may already have prepared one. If it exists and its CI is green, merge it with a merge commit (never squash), then run `scripts/update.sh -y --deploy bmlabs/main` and go to step 6.
2. Run `scripts/update.sh --check` to see what upstream has that bmlabs does not. If nothing, say so and stop.
3. Run `scripts/update.sh -y`. If it finishes, the deploy is done: go to step 6.
4. If it exits with code 2 (merge conflict), resolve the merge yourself:
   - Work in a separate git worktree created from `bmlabs/main` (inside your scratchpad), never in the user's checkout. It may have uncommitted work.
   - `git merge --no-ff upstream/main`, then resolve each conflict following scripts/ai-merge-rules.md, and run its verification list.
   - Commit with a message that lists each conflicted file and how it was resolved.
   - Put the result on a local branch, for example `sync/upstream-YYYY-MM-DD`.
5. Run `scripts/update.sh -y --ship <your-branch>`. It pushes to a sync branch, waits for CI, pushes `bmlabs/main`, waits for "Build - Harbor", bumps the image in `~/Personal/Projects/hetzner-infra/solidtime/deployment.yaml`, and waits for the rollout. If CI fails, fix the cause on your branch, commit, and run step 5 again.
6. Report: how many upstream commits went in, each conflict and how you resolved it, the image tag now live, and anything that needs the user's attention.

## Safety

- Do not force-push `main` on any remote. `update.sh` only fast-forwards it.
- If something fails that you cannot fix with confidence (a red test you do not understand, a failed rollout, a crashing pod), stop and report. Do not keep deploying. To roll back, revert the image bump commit in hetzner-infra and push it.
