Update this solidtime fork with the latest upstream changes, keep every change this fork has made, and deploy the result live.

Read CLAUDE.md first. Its rules are non-negotiable.

## Goal

`bmlabs/main` (github.com/bmlabseu/solidtime) must end up containing all of `upstream/main`, with every fork change intact, CI green, and the new image running in production.

## Steps

1. Run `scripts/update.sh --check` to see what upstream has that bmlabs does not. If nothing, say so and stop.
2. Run `scripts/update.sh -y`. If it finishes, the deploy is done: go to step 6.
3. If it exits with code 2 (merge conflict), resolve the merge yourself:
   - Work in a separate git worktree created from `bmlabs/main` (inside your scratchpad), never in the user's checkout. It may have uncommitted work.
   - `git merge --no-ff upstream/main`, then resolve each conflict as described under "Resolving conflicts".
   - Commit with a message that lists each conflicted file and how it was resolved.
   - Put the result on a local branch, for example `sync/upstream-YYYY-MM-DD`.
4. Verify locally in that worktree before shipping:
   - `composer install`, `./vendor/bin/pint`, `./vendor/bin/phpstan analyse` (must be clean).
   - `npm ci`, `npm run type-check`, `npx eslint` and `npx prettier --check` on changed frontend files.
   - Check new migration filenames do not collide with an existing timestamp prefix.
   - phpunit needs Postgres; if none runs locally, CI runs it in the next step.
5. Run `scripts/update.sh -y --ship <your-branch>`. It pushes to a sync branch, waits for CI, pushes `bmlabs/main`, waits for "Build - Harbor", bumps the image in `~/Personal/Projects/hetzner-infra/solidtime/deployment.yaml`, and waits for the rollout. If CI fails, fix the cause on your branch, commit, and run step 5 again.
6. Report: how many upstream commits went in, each conflict and how you resolved it, the image tag now live, and anything that needs the user's attention.

## Resolving conflicts: keep the fork's changes

Default to keeping both sides. Upstream adds things; the fork adds things. Drop neither unless they truly contradict, and then keep the fork's behaviour and adapt upstream's addition to it.

Fork changes to protect (look at `git log bmlabs/main ^upstream/main` for the full list):

- **Auth via actors.** `app/Service/Auth/` (`Actor`, `UserActor`, `OrganizationApiKeyActor`, `ActorResolver`) and `PermissionStore` resolve permissions per actor, so organization API keys work without a user. Upstream code that calls `Auth::user()` for membership or permission checks must go through the actor instead, or API keys break.
- **OIDC login** (`OidcService`, the OIDC button in `resources/js/Pages/Auth/Login.vue`, `facile-it/php-openid-client`).
- **API middleware**: `auth.api` (`AuthenticateApi`), `update-api-token-last-used-at`, `ForceJsonResponse` priority.
- **Metadata on time entries** (`metadataRules()` / `getMetadata()` in `BaseFormRequest`), retainers, hideable nav items, business reporting, the API docs gate.
- **Quick hour picker** (`QuickHourPicker.vue`, `TimeRangeSelector.vue`): a quick pick on a running timer stops it at the current minute.
- **CI**: Node 24 in workflows, the fork's Postgres matrix in `phpunit.yml`, and `build-harbor.yml` as the only image build.
- **Fork-owned paths** in `scripts/fork-owned-paths.txt` always take the fork's state.

Never:

- add back `extensions/manifest.json`, upstream's private extensions (Invoicing, Billing, Services, SSO), their SSH key secrets, or the deleted publishing workflows (`build-public.yml`, `build-private.yml`, `build-onpremise.yml`);
- remove the `config.platform.php` pin in `composer.json`;
- add `@phpstan-ignore`, baseline entries, `assert()`, inline `@var` or silencing casts in new code;
- resolve `composer.lock` by hand. Take the fork's lock and run `composer update <only the packages upstream bumped> --no-install`.

## Safety

- Do not force-push `main` on any remote. `update.sh` only fast-forwards it.
- If something fails that you cannot fix with confidence (a red test you do not understand, a failed rollout, a crashing pod), stop and report. Do not keep deploying. To roll back, revert the image bump commit in hetzner-infra and push it.
