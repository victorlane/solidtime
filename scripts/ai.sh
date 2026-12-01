#!/usr/bin/env bash
#
# Open Claude Code with the upstream-update task: merge the latest upstream
# solidtime into bmlabs, keep every fork change intact, and deploy it live.
#
# The instructions live in scripts/ai-update-prompt.md; edit that file to
# change what Claude is told. Extra arguments go straight to `claude`, e.g.
#
#   scripts/ai.sh                          # interactive session
#   scripts/ai.sh --permission-mode auto   # fewer approval prompts
#
set -euo pipefail

REPO_ROOT=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
PROMPT_FILE="$REPO_ROOT/scripts/ai-update-prompt.md"

command -v claude >/dev/null || { echo "error: 'claude' (Claude Code) is not installed" >&2; exit 1; }
[ -f "$PROMPT_FILE" ] || { echo "error: $PROMPT_FILE is missing" >&2; exit 1; }

cd "$REPO_ROOT"
exec claude "$@" "$(cat "$PROMPT_FILE")"
