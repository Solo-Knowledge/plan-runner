#!/usr/bin/env bash
# Tests for render-prompt.sh, claude-args.sh and the files under config/.
set -euo pipefail

# shellcheck disable=SC1091  # resolved at run time
source "$(dirname "${BASH_SOURCE[0]}")/testlib.sh"
RENDER_SH="$SCRIPTS_DIR/render-prompt.sh"
ARGS_SH="$SCRIPTS_DIR/claude-args.sh"
CONFIG="$(cd "$SCRIPTS_DIR/../config" && pwd)"

test_render_substitutesValues() {
    out="$(PLAN=docs/p.md BRANCH=feat/x STOP_AFTER_EPOCH=1800000000 bash "$RENDER_SH" "$CONFIG/prompt.md")"
    assert_contains "$out" "docs/p.md"
    assert_contains "$out" "feat/x"
    assert_contains "$out" "1800000000"
    assert_contains "$out" "2027-01-15T08:00:00Z"
    # shellcheck disable=SC2016  # literal text on purpose
    assert_not_contains "$out" '${'
}

test_template_coversRequiredPoints() {
    local text needle
    text="$(cat "$CONFIG/prompt.md")"
    # shellcheck disable=SC2016  # literal text on purpose
    for needle in "superpowers:subagent-driven-development" "resuming.md" \
        "superpowers:finishing-a-development-branch" ".superpowers/ledger/" ".superpowers/sdd/" \
        "Cần người kiểm tra" '${STOP_AFTER_EPOCH}' "worktree" "blocked" "continue" "done" "pr_body"; do
        assert_contains "$text" "$needle"
    done
}

test_schema_isValidAndQuoteFree() {
    jq -e '.properties.status.enum == ["done","continue","blocked"]' "$CONFIG/status-schema.json" >/dev/null
    assert_not_contains "$(cat "$CONFIG/status-schema.json")" "'"
}

test_settings_deniesPushAndPrCommands() {
    local rule
    for rule in "Bash(git push)" "Bash(git push *)" "Bash(gh pr *)" "Bash(gh api *)" "Bash(gh workflow *)"; do
        jq -e --arg r "$rule" '.permissions.deny | index($r) != null' "$CONFIG/settings.json" >/dev/null
    done
}

# A headless session ends when the main agent answers, killing any background subagent.
test_settings_keepsSubagentsInForeground() {
    jq -e '.env.CLAUDE_CODE_DISABLE_BACKGROUND_TASKS == "1"' "$CONFIG/settings.json" >/dev/null
}

test_template_forbidsAnsweringWhileWorkIsRunning() {
    assert_contains "$(cat "$CONFIG/prompt.md")" "chạy nền"
}

test_args_withoutContext7() {
    mkdir out
    out="$(env -u CONTEXT7_API_KEY bash "$ARGS_SH" "$CONFIG" "$PWD/out")"
    assert_eq "--model claude-sonnet-5-5 --permission-mode bypassPermissions --json-schema '$(jq -c . "$CONFIG/status-schema.json")'" "$out"
    assert_no_file out/mcp-context7.json
}

test_args_modelFromEnv() {
    mkdir out
    out="$(env -u CONTEXT7_API_KEY MODEL=claude-opus-5-5 bash "$ARGS_SH" "$CONFIG" "$PWD/out")"
    assert_contains "$out" "--model claude-opus-5-5 "
}

test_args_rejectsModelWithShellCharacters() {
    mkdir out
    rc=0
    MODEL="x' --evil" bash "$ARGS_SH" "$CONFIG" "$PWD/out" >/dev/null 2>&1 || rc=$?
    [[ "$rc" -ne 0 ]]
}

test_args_withContext7_writesPrivateMcpConfig() {
    mkdir out
    out="$(CONTEXT7_API_KEY=k-123 bash "$ARGS_SH" "$CONFIG" "$PWD/out")"
    [[ "$out" == *"--mcp-config $PWD/out/mcp-context7.json" ]] || { echo "bad suffix: $out" >&2; return 1; }
    assert_not_contains "$out" "k-123"
    assert_eq 600 "$(stat -c %a out/mcp-context7.json)"
    jq -e '.mcpServers.context7.type == "http"
        and .mcpServers.context7.url == "https://mcp.context7.com/mcp"
        and .mcpServers.context7.headers.Authorization == "Bearer k-123"' out/mcp-context7.json >/dev/null
}

run_tests
