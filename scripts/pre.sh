#!/usr/bin/env bash
# Start of an iteration, before the Claude step: check out the branch, restore the ledger and
# write total, before, claude_args and prompt to $GITHUB_OUTPUT.
# Reads PLAN, BRANCH, BASE, STOP_AFTER_MINUTES, RUNNER_TEMP and GITHUB_OUTPUT from the environment,
# and optionally MAX_ITERATIONS, MODEL, PROTECTED_BRANCH, PROMPT_FILE (relative to the repo root) and
# CONTEXT7_API_KEY. Runs in the repo to work on.
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091  # sourced relative to this file; lint runs without -x
source "$script_dir/lib.sh"

cd "$(git rev-parse --show-toplevel)"

plan="${PLAN:?PLAN is required}"
branch="${BRANCH:?BRANCH is required}"
base="${BASE:?BASE is required}"
minutes="${STOP_AFTER_MINUTES:?STOP_AFTER_MINUTES is required}"
config_dir="$(cd "$script_dir/../config" && pwd)"
runner_temp="${RUNNER_TEMP:?RUNNER_TEMP is required}"
output="${GITHUB_OUTPUT:?GITHUB_OUTPUT is required}"

# The Claude step has a hard timeout of 330 minutes; the soft stop must come before it
[[ "$minutes" =~ ^[0-9]+$ && "$minutes" -lt 330 ]] || die "stop_after_minutes phải là số nguyên từ 0 đến 329: $minutes"

# execute-plan.yml chains exactly 4 iteration jobs; a larger cap would end on "continue" silently
max_iterations="${MAX_ITERATIONS:-}"
[[ -z "$max_iterations" || "$max_iterations" =~ ^[1-4]$ ]] || die "max_iterations phải từ 1 đến 4: $max_iterations"

bash "$script_dir/checkout-branch.sh" "$plan" "$branch" "$base" >/dev/null

total="$(count_total "$plan")"
[[ "$total" -gt 0 ]] || die "plan không có task nào: $plan"

bash "$script_dir/sdd-ledger.sh" import "$plan"
before="$(count_complete "$plan")"

# A repo may bring its own prompt; it is read from the branch just checked out
template="$config_dir/prompt.md"
if [[ -n "${PROMPT_FILE:-}" ]]; then
    [[ -f "$PROMPT_FILE" ]] || die "prompt_file không tồn tại trên branch $branch: $PROMPT_FILE"
    template="$PROMPT_FILE"
fi

stop_after_epoch=$(($(date +%s) + minutes * 60))
prompt="$(PLAN="$plan" BRANCH="$branch" STOP_AFTER_EPOCH="$stop_after_epoch" \
    bash "$script_dir/render-prompt.sh" "$template")"
claude_args="$(bash "$script_dir/claude-args.sh" "$config_dir" "$runner_temp/plan-run")"

# Random delimiter that cannot occur in the prompt
delim="PROMPT_$(od -An -N12 -tx1 /dev/urandom | tr -d ' \n')"
while [[ "$prompt" == *"$delim"* ]]; do
    delim="${delim}_x"
done

{
    echo "total=$total"
    echo "before=$before"
    echo "claude_args=$claude_args"
    echo "prompt<<$delim"
    echo "$prompt"
    echo "$delim"
} >>"$output"
