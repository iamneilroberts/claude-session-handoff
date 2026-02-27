#!/bin/bash
# Context Monitor Hook — runs on UserPromptSubmit
# Monitors transcript size and turn count, warns at ~60%, generates handoff at ~75%.
# Receives JSON on stdin: {session_id, transcript_path, ...}
# Outputs text (warning) or nothing.

set -euo pipefail

# --- Parse stdin ---
INPUT=$(cat)

SESSION_ID=$(echo "$INPUT" | jq -r '.session_id // empty' 2>/dev/null) || true
TRANSCRIPT=$(echo "$INPUT" | jq -r '.transcript_path // empty' 2>/dev/null) || true

# Graceful exit if we can't parse essentials
if [[ -z "$SESSION_ID" || -z "$TRANSCRIPT" || ! -f "$TRANSCRIPT" ]]; then
  exit 0
fi

# Derive CWD from transcript path (project dir)
# Transcript lives at: ~/.claude/projects/<project-hash>/<session>.jsonl
CWD=$(echo "$INPUT" | jq -r '.cwd // empty' 2>/dev/null) || true
if [[ -z "$CWD" ]]; then
  CWD="$HOME"
fi

# --- State file ---
STATE_DIR="$HOME/.claude/state/context-monitor"
mkdir -p "$STATE_DIR"
STATE_FILE="$STATE_DIR/${SESSION_ID}"

# Load previous state
WARNED_60=0
WARNED_75=0
LAST_OFFSET=0

if [[ -f "$STATE_FILE" ]]; then
  WARNED_60=$(grep '^warned_60=' "$STATE_FILE" | cut -d= -f2 || echo 0)
  WARNED_75=$(grep '^warned_75=' "$STATE_FILE" | cut -d= -f2 || echo 0)
  LAST_OFFSET=$(grep '^last_offset=' "$STATE_FILE" | cut -d= -f2 || echo 0)
fi

# Both thresholds already fired — nothing to do
if [[ "$WARNED_60" == "1" && "$WARNED_75" == "1" ]]; then
  exit 0
fi

# --- Scan transcript incrementally with Python ---
read -r TURNS BYTES NEW_OFFSET LAST_TURNS <<'PYEOF'
PYEOF_PLACEHOLDER
PYEOF

# The actual Python script:
RESULT=$(python3 -c "
import sys, json, os

transcript = '$TRANSCRIPT'
last_offset = $LAST_OFFSET

try:
    file_size = os.path.getsize(transcript)
except OSError:
    print('0 0 0 ')
    sys.exit(0)

# If file is smaller than offset (truncated/new file), reset
if file_size < last_offset:
    last_offset = 0

turns = 0
total_bytes = 0
last_turns_text = []

try:
    with open(transcript, 'r', encoding='utf-8', errors='replace') as f:
        f.seek(last_offset)
        for line in f:
            line = line.strip()
            if not line:
                continue
            total_bytes += len(line.encode('utf-8'))
            try:
                obj = json.loads(line)
            except json.JSONDecodeError:
                continue

            msg_type = obj.get('type', '')

            # Check for compact boundary — reset counters
            if msg_type == 'summary' or obj.get('isSummary'):
                turns = 0
                total_bytes = 0
                last_turns_text = []
                continue

            # Count human and assistant turns
            if msg_type in ('human', 'assistant', 'user'):
                turns += 1

                # Keep last 6 turns for handoff
                content = ''
                if isinstance(obj.get('message'), dict):
                    parts = obj['message'].get('content', '')
                    if isinstance(parts, list):
                        content = ' '.join(
                            p.get('text', '') for p in parts if isinstance(p, dict) and p.get('type') == 'text'
                        )[:2000]
                    elif isinstance(parts, str):
                        content = parts[:2000]
                elif isinstance(obj.get('message'), str):
                    content = obj['message'][:2000]

                role = msg_type if msg_type in ('human', 'user') else 'assistant'
                last_turns_text.append({'role': role, 'content': content})
                last_turns_text = last_turns_text[-6:]

        new_offset = f.tell()
except OSError:
    print('0 0 0 ')
    sys.exit(0)

# Encode last turns as JSON for handoff generation
turns_json = json.dumps(last_turns_text)
print(f'{turns} {total_bytes} {new_offset} {turns_json}')
" 2>/dev/null) || { exit 0; }

# Parse Python output
TURNS=$(echo "$RESULT" | awk '{print $1}')
BYTES=$(echo "$RESULT" | awk '{print $2}')
NEW_OFFSET=$(echo "$RESULT" | awk '{print $3}')
# Last turns JSON is everything after the third space
LAST_TURNS_JSON=$(echo "$RESULT" | cut -d' ' -f4-)

# Defaults if parsing failed
TURNS=${TURNS:-0}
BYTES=${BYTES:-0}
NEW_OFFSET=${NEW_OFFSET:-0}

# --- Save state (always, to track offset) ---
save_state() {
  cat > "${STATE_FILE}.tmp" <<EOF
warned_60=$WARNED_60
warned_75=$WARNED_75
last_offset=$NEW_OFFSET
EOF
  mv "${STATE_FILE}.tmp" "$STATE_FILE"
}

# --- Check thresholds ---

# 75% threshold: turns >= 28 OR bytes >= 600KB
if [[ "$WARNED_75" != "1" ]] && { [[ "$TURNS" -ge 28 ]] || [[ "$BYTES" -ge 614400 ]]; }; then
  WARNED_75=1
  WARNED_60=1  # skip 60% if we jumped straight to 75%
  save_state

  # --- Generate handoff file ---
  SESSION_SHORT="${SESSION_ID:0:8}"
  DATE_STR=$(date '+%Y-%m-%d')
  TIME_STR=$(date '+%H:%M')

  # Find output directory
  HANDOFF_DIR=""
  if [[ -d "$CWD/docs/summaries" ]]; then
    HANDOFF_DIR="$CWD/docs/summaries"
  elif [[ -d "$CWD/docs" ]]; then
    HANDOFF_DIR="$CWD/docs/summaries"
    mkdir -p "$HANDOFF_DIR"
  else
    HANDOFF_DIR="$CWD/.claude-sessions"
    mkdir -p "$HANDOFF_DIR"
  fi

  HANDOFF_FILE="$HANDOFF_DIR/pause-${DATE_STR}-${SESSION_SHORT}.md"

  # Gather git info (best-effort, suppress errors)
  GIT_BRANCH=$(cd "$CWD" && git branch --show-current 2>/dev/null) || GIT_BRANCH="(not a git repo)"
  GIT_STATUS=$(cd "$CWD" && git status --short 2>/dev/null) || GIT_STATUS="(unavailable)"
  GIT_DIFF_STAT=$(cd "$CWD" && git diff --stat 2>/dev/null) || GIT_DIFF_STAT="(unavailable)"
  GIT_LOG=$(cd "$CWD" && git log --oneline -5 2>/dev/null) || GIT_LOG="(unavailable)"

  HAS_CHANGES="no"
  if [[ -n "$GIT_STATUS" && "$GIT_STATUS" != "(unavailable)" ]]; then
    HAS_CHANGES="yes"
  fi

  # Generate conversation context from last turns
  CONV_CONTEXT=$(python3 -c "
import json, sys
try:
    turns = json.loads(sys.argv[1])
    lines = []
    for t in turns:
        role = 'Human' if t['role'] in ('human', 'user') else 'Assistant'
        content = t['content'].strip()
        if len(content) > 500:
            content = content[:500] + '...'
        lines.append(f'**{role}:** {content}')
    print('\n\n'.join(lines))
except Exception:
    print('(conversation context unavailable)')
" "$LAST_TURNS_JSON" 2>/dev/null) || CONV_CONTEXT="(conversation context unavailable)"

  # Write handoff (atomic)
  cat > "${HANDOFF_FILE}.tmp" <<HANDOFF_EOF
# Auto Session Pause
**Date:** ${DATE_STR} at ${TIME_STR}
**Session:** ${SESSION_SHORT}
**Branch:** ${GIT_BRANCH}
**Uncommitted changes:** ${HAS_CHANGES}

## Git State
\`\`\`
${GIT_STATUS:-"(clean)"}
\`\`\`

## Recent Changes
\`\`\`
${GIT_DIFF_STAT:-"(none)"}
\`\`\`

## Recent Commits
\`\`\`
${GIT_LOG}
\`\`\`

## Last Conversation Context
${CONV_CONTEXT}

## Instructions
Continue the work from this session. Review the git state and conversation
context above to understand where things left off. Ask the user what to
focus on next if the direction isn't clear from context.
HANDOFF_EOF

  mv "${HANDOFF_FILE}.tmp" "$HANDOFF_FILE"

  echo "Automated handoff saved to ${HANDOFF_FILE}. Type /clear to continue with fresh context."
  exit 0
fi

# 60% threshold: turns >= 20 OR bytes >= 400KB
if [[ "$WARNED_60" != "1" ]] && { [[ "$TURNS" -ge 20 ]] || [[ "$BYTES" -ge 409600 ]]; }; then
  WARNED_60=1
  save_state
  echo "[CONTEXT MONITOR] Context approaching 60%. Consider wrapping up your current task soon. Use /session-pause for a manual handoff, or I'll auto-generate one at ~75%."
  exit 0
fi

# No threshold hit — just save offset
save_state
exit 0
