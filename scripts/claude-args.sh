#!/usr/bin/env bash
# Print claude_args on one line. Usage: claude-args.sh CONFIG_DIR OUT_DIR
# MODEL picks the model (default claude-sonnet-5-5).
# With CONTEXT7_API_KEY set, writes OUT_DIR/mcp-context7.json (mode 600) and references it.
# The key itself is never printed.
set -euo pipefail

config_dir="${1:?usage: claude-args.sh CONFIG_DIR OUT_DIR}"
out_dir="${2:?usage: claude-args.sh CONFIG_DIR OUT_DIR}"
model="${MODEL:-claude-sonnet-5-5}"
[[ "$model" =~ ^[A-Za-z0-9._:/@-]+$ ]] || { echo "ERROR: invalid model: $model" >&2; exit 1; }

args="--model $model --permission-mode bypassPermissions --json-schema '$(jq -c . "$config_dir/status-schema.json")'"

if [[ -n "${CONTEXT7_API_KEY:-}" ]]; then
    mcp_file="$out_dir/mcp-context7.json"
    mkdir -p "$out_dir"
    (
        umask 077
        jq -n --arg key "$CONTEXT7_API_KEY" \
            '{mcpServers: {context7: {type: "http", url: "https://mcp.context7.com/mcp", headers: {Authorization: ("Bearer " + $key)}}}}' \
            >"$mcp_file"
    )
    chmod 600 "$mcp_file"
    args+=" --mcp-config $mcp_file"
fi

echo "$args"
