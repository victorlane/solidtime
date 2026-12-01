# Merging upstream into this fork: rules

Shared by `scripts/ai-update-prompt.md` (interactive, deploys) and
`scripts/ai-pr-prompt.md` (scheduled, opens a pull request). Read CLAUDE.md as well.

## Resolving conflicts: keep the fork's changes

Default to keeping both sides. Upstream adds things; the fork adds things. Drop neither unless they truly contradict, and then keep the fork's behaviour and adapt upstream's addition to it.

Fork changes to protect (`git log <target>/main ^upstream/main` has the full list):

- **Auth via actors.** `app/Service/Auth/` (`Actor`, `UserActor`, `OrganizationApiKeyActor`, `ActorResolver`) and `PermissionStore` resolve permissions per actor, so organization API keys work without a user. Upstream code that calls `Auth::user()` for membership or permission checks must go through the actor instead, or API keys break. `PermissionStore::isMember()` is the example.
- **OIDC login** (`OidcService`, the OIDC button in `resources/js/Pages/Auth/Login.vue`, `facile-it/php-openid-client`).
- **API middleware**: `auth.api` (`AuthenticateApi`), `update-api-token-last-used-at`, `ForceJsonResponse` priority, next to upstream's `check-organization-member`.
- **Metadata on time entries** (`metadataRules()` / `getMetadata()` in `BaseFormRequest`), retainers, hideable nav items, business reporting, the API docs gate.
- **Quick hour picker** (`QuickHourPicker.vue`, `TimeRangeSelector.vue`): a quick pick on a running timer stops it at the current minute.
- **E2E adaptations to fork behaviour**: stopping an empty entry within 3s deletes it, so `e2e/utils/currentTimeEntry.ts` waits past that window (`waitPastDiscardWindow`) before stopping; and `playwright.yml` lifts the fork's 168h duration cap with `TIME_ENTRY_MAX_DURATION_HOURS`. New upstream e2e tests that stop a timer some other way may need the same wait.
- **CI**: Node 24 in workflows, the fork's Postgres matrix in `phpunit.yml`, `build-harbor.yml` as the only image build, and `upstream-sync.yml`.
- **Fork-owned paths** in `scripts/fork-owned-paths.txt` always take the fork's state.

## Never

- add back `extensions/manifest.json`, upstream's private extensions (Invoicing, Billing, Services, SSO), their SSH key secrets, or the deleted publishing workflows (`build-public.yml`, `build-private.yml`, `build-onpremise.yml`);
- remove the `config.platform.php` pin in `composer.json`;
- add `@phpstan-ignore`, baseline entries, `assert()`, inline `@var` or silencing casts in new code;
- resolve `composer.lock` by hand. Take the fork's lock (`git checkout --ours composer.lock`) and run `composer update <only the packages upstream bumped> --no-install --no-scripts`. Compare the upstream lock with the merge-base lock to find them.

## Verify before committing

- `composer install`, `./vendor/bin/pint`, `./vendor/bin/phpstan analyse` (must be clean).
- `npm ci`, `npm run type-check`, then `npx eslint` and `npx prettier --check` on changed frontend files.
- No conflict markers left: `git diff --check` and `grep -rn '^<<<<<<<\|^>>>>>>>' app routes resources config database tests`.
- New migration filenames must not reuse an existing timestamp prefix.
- phpunit needs Postgres. If none is available, CI runs it on the pushed branch.
