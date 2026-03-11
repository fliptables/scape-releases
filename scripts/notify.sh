#!/bin/bash
# Scape Hook Handler
# Called by Claude Code hooks to update session activity state and trigger
# macOS notifications. Reads hook event JSON from stdin.

JQ="$HOME/.claude/scape/jq"

input=$(cat)

notify_dir="$HOME/.claude/scape/notifications"
state_dir="$HOME/.claude/scape/sessions"
mkdir -p "$notify_dir" "$state_dir" 2>/dev/null

event=$(echo "$input" | "$JQ" -r '.hook_event_name // empty')
cwd=$(echo "$input" | "$JQ" -r '.cwd // empty')
project=$(basename "$cwd")
claude_pid="$PPID"
state_file="$state_dir/${claude_pid}.json"

# Helper: update activity_state via dedicated .activity file + session JSON.
# The .activity file is the source of truth for bridge.sh, avoiding a race
# where bridge.sh could overwrite the JSON with a stale activity_state.
update_activity() {
    local new_state="$1"
    # Write to dedicated activity file (bridge.sh reads this)
    echo "$new_state" > "$state_dir/${claude_pid}.activity"
    # Also patch the JSON directly for immediate FSEvents pickup by Scape
    if [[ -f "$state_file" ]]; then
        "$JQ" --arg ts "$(date -u +"%Y-%m-%dT%H:%M:%SZ")" \
            --arg activity "$new_state" \
            '.activity_state = $activity | .timestamp = $ts' \
            "$state_file" > "$state_file.tmp" \
            && mv "$state_file.tmp" "$state_file"
    fi
}

case "$event" in
    UserPromptSubmit)
        update_activity "thinking"
        ;;
    PreToolUse)
        update_activity "generating"
        ;;
    Stop)
        stop_active=$(echo "$input" | "$JQ" -r '.stop_hook_active // false')
        if [[ "$stop_active" == "true" ]]; then
            exit 0
        fi
        ts_id=$(date +%s)$$
        echo "{\"type\":\"finished\",\"project\":\"$project\",\"cwd\":\"$cwd\",\"pid\":$claude_pid}" > "$notify_dir/$ts_id.json"
        update_activity "finished"
        ;;
    Notification)
        ntype=$(echo "$input" | "$JQ" -r '.notification_type // empty')
        msg=$(echo "$input" | "$JQ" -r '.message // empty')
        ts_id=$(date +%s)$$
        echo "{\"type\":\"needs_input\",\"project\":\"$project\",\"cwd\":\"$cwd\",\"notification_type\":\"$ntype\",\"message\":\"$msg\"}" > "$notify_dir/$ts_id.json"
        update_activity "needs_attention"
        ;;
esac
