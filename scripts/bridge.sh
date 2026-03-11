#!/bin/bash
# Scape State Bridge
# This script is invoked by Claude Code's statusline mechanism.
# It receives session state JSON via stdin, writes an enriched state file
# for Scape to monitor, and optionally forwards to the user's
# original statusline command.

JQ="$HOME/.claude/scape/jq"

input=$(cat)

# === Write State File ===
state_dir="$HOME/.claude/scape/sessions"
mkdir -p "$state_dir" 2>/dev/null

claude_pid="$PPID"

# Determine account — use email from oauthAccount in .claude.json
cfg_dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
acct=$("$JQ" -r '.oauthAccount.emailAddress // empty' "$cfg_dir/.claude.json" 2>/dev/null)
if [[ -z "$acct" ]]; then
    # Fallback to directory-based label
    if [[ "$CLAUDE_CONFIG_DIR" == *"claude-work"* ]]; then acct="work"
    elif [[ "$CLAUDE_CONFIG_DIR" == *".claude"* ]] || [[ -z "$CLAUDE_CONFIG_DIR" ]]; then acct="personal"
    else acct="unknown"
    fi
fi

# Get git branch and detect worktree
git_branch=""
is_worktree="false"
worktree_parent=""
if git rev-parse --git-dir > /dev/null 2>&1; then
    git_branch=$(git -c core.fileMode=false branch --show-current 2>/dev/null)
    [[ -z "$git_branch" ]] && git_branch=$(git -c core.fileMode=false rev-parse --short HEAD 2>/dev/null)

    git_dirty=$(git status --porcelain 2>/dev/null | wc -l | tr -d ' ')

    git_dir=$(git rev-parse --git-dir 2>/dev/null)
    common_dir=$(git rev-parse --git-common-dir 2>/dev/null)
    if [[ -n "$git_dir" ]] && [[ -n "$common_dir" ]] && [[ "$git_dir" != "$common_dir" ]]; then
        is_worktree="true"
        worktree_parent=$(cd "$common_dir/.." && pwd -P)
    fi
fi

# Detect tool metadata
tool_id="${SCAPE_TOOL_ID:-}"
tool_name="${SCAPE_TOOL_NAME:-}"

# Embedded terminal correlation
scape_uuid="${SCAPE_SESSION_UUID:-}"

# Read activity_state from dedicated .activity file (written by notify.sh hooks).
# Reading here — right before writing — minimizes the race window vs reading
# at the top of the script before slow git operations.
activity="idle"
if [[ -f "$state_dir/${claude_pid}.activity" ]]; then
    activity=$(cat "$state_dir/${claude_pid}.activity" 2>/dev/null)
    [[ -z "$activity" ]] && activity="idle"
elif [[ -f "$state_dir/${claude_pid}.json" ]]; then
    # Fallback: read from JSON if .activity file doesn't exist yet
    existing_activity=$("$JQ" -r '.activity_state // "idle"' "$state_dir/${claude_pid}.json" 2>/dev/null)
    if [[ -n "$existing_activity" ]]; then
        activity="$existing_activity"
    fi
fi

# Write state file atomically
echo "$input" | "$JQ" --arg pid "$claude_pid" \
    --arg ts "$(date -u +"%Y-%m-%dT%H:%M:%SZ")" \
    --arg acct "$acct" \
    --arg cfg "${CLAUDE_CONFIG_DIR:-$HOME/.claude}" \
    --arg branch "$git_branch" \
    --arg activity "$activity" \
    --arg iterm "${ITERM_SESSION_ID:-}" \
    --arg ttyp "$(tty 2>/dev/null || echo "")" \
    --argjson is_wt "$is_worktree" \
    --arg wt_parent "$worktree_parent" \
    --arg tool_id "$tool_id" \
    --arg tool_name "$tool_name" \
    --arg git_dirty "${git_dirty:-0}" \
    --arg scape_uuid "$scape_uuid" \
    '. + { pid: ($pid|tonumber), timestamp: $ts, account: $acct,
           config_dir: $cfg, git_branch: $branch, activity_state: $activity,
           iterm_session_id: $iterm, tty: $ttyp,
           is_worktree: $is_wt, worktree_parent: $wt_parent,
           tool_id: $tool_id, tool_name: $tool_name,
           git_dirty: ($git_dirty|tonumber),
           scape_session_uuid: $scape_uuid }' \
    > "$state_dir/${claude_pid}.json.tmp" 2>/dev/null \
    && mv "$state_dir/${claude_pid}.json.tmp" "$state_dir/${claude_pid}.json" 2>/dev/null

# === Forward to user's original statusline command if one was saved ===
original_cmd_file="$HOME/.claude/scape/original-statusline.txt"
if [[ -f "$original_cmd_file" ]]; then
    original_cmd=$(cat "$original_cmd_file")
    echo "$input" | eval "$original_cmd"
fi
