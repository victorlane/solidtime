#!/usr/bin/env bash
#
# Claude Code for upstream updates. Two modes:
#
#   scripts/ai.sh [claude args]
#       Interactive. Opens Claude Code with scripts/ai-update-prompt.md:
#       merge the latest upstream into bmlabs, keep every fork change, and
#       deploy it live.
#
#   scripts/ai.sh --pr <branch> <notes-file> [--target <remote>] [claude args]
#       Headless, used by scripts/upstream-pr.sh (and the scheduled workflow).
#       Expects a conflicted `git merge upstream/main` in progress on <branch>
#       in the current checkout. Claude resolves and commits it using
#       scripts/ai-pr-prompt.md and writes a PR summary to <notes-file>.
#       It cannot push; the caller does that.
#
# Both prompts share scripts/ai-merge-rules.md. Edit those files to change
# what Claude is told.
#
set -euo pipefail

REPO_ROOT=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
cd "$REPO_ROOT"

command -v claude >/dev/null || { echo "error: 'claude' (Claude Code) is not installed" >&2; exit 1; }

if [ "${1:-}" != "--pr" ]; then
    exec claude "$@" "$(cat "$REPO_ROOT/scripts/ai-update-prompt.md")"
fi

BRANCH=${2:?usage: ai.sh --pr <branch> <notes-file>}
NOTES_FILE=${3:?usage: ai.sh --pr <branch> <notes-file>}
shift 3
TARGET=bmlabs
if [ "${1:-}" = "--target" ]; then TARGET=${2:?missing remote for --target}; shift 2; fi

PROMPT=$(cat "$REPO_ROOT/scripts/ai-pr-prompt.md")
PROMPT=${PROMPT//'{{BRANCH}}'/$BRANCH}
PROMPT=${PROMPT//'{{TARGET}}'/$TARGET}
PROMPT=${PROMPT//'{{NOTES_FILE}}'/$NOTES_FILE}

# Unattended, so permissions are an allowlist: edit files, run the
# toolchain, commit. No push, no gh, no network tools.
exec claude -p "$PROMPT" \
    --max-turns 250 \
    --allowedTools \
        "Read" "Edit" "Write" "Glob" "Grep" "TodoWrite" \
        "Bash(git status:*)" "Bash(git diff:*)" "Bash(git log:*)" "Bash(git show:*)" \
        "Bash(git add:*)" "Bash(git rm:*)" "Bash(git checkout:*)" "Bash(git restore:*)" \
        "Bash(git commit:*)" "Bash(git merge-base:*)" "Bash(git ls-files:*)" "Bash(git grep:*)" \
        "Bash(git rev-parse:*)" "Bash(git cat-file:*)" \
        "Bash(composer install:*)" "Bash(composer update:*)" "Bash(composer validate:*)" \
        "Bash(npm ci:*)" "Bash(npm run:*)" "Bash(npx eslint:*)" "Bash(npx prettier:*)" "Bash(npx vue-tsc:*)" \
        "Bash(./vendor/bin/pint:*)" "Bash(./vendor/bin/phpstan:*)" "Bash(php -l:*)" "Bash(php artisan:*)" \
        "Bash(ls:*)" "Bash(grep:*)" "Bash(sed -n:*)" "Bash(head:*)" "Bash(tail:*)" "Bash(wc:*)" "Bash(diff:*)" \
    --disallowedTools "Bash(git push:*)" "Bash(git remote:*)" "Bash(gh:*)" "Bash(curl:*)" "Bash(wget:*)" \
    "$@"
