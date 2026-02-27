#!/bin/bash
# Auto-Resume Hook — runs on SessionStart with matcher "clear"
# Finds most recent handoff file and injects it as system context.
# Receives JSON on stdin: {session_id, cwd, ...}

set -euo pipefail

INPUT=$(cat)

CWD=$(echo "$INPUT" | jq -r '.cwd // empty' 2>/dev/null) || true
if [[ -z "$CWD" ]]; then
  CWD="$HOME"
fi

# --- Find most recent pause-*.md ---
HANDOFF=""
MAX_AGE_SECONDS=600  # 10 minutes

find_newest_handoff() {
  local dir="$1"
  if [[ -d "$dir" ]]; then
    # Find pause-*.md files, newest first
    find "$dir" -maxdepth 1 -name 'pause-*.md' -type f -printf '%T@ %p\n' 2>/dev/null \
      | sort -rn \
      | head -1 \
      | awk '{print $2}'
  fi
}

# Search locations in priority order
for search_dir in "$CWD/docs/summaries" "$CWD/.claude-sessions"; do
  CANDIDATE=$(find_newest_handoff "$search_dir")
  if [[ -n "$CANDIDATE" ]]; then
    HANDOFF="$CANDIDATE"
    break
  fi
done

# No handoff found at all
if [[ -z "$HANDOFF" ]]; then
  # Check if there are ANY pause files (just old ones)
  HAS_OLD=""
  for search_dir in "$CWD/docs/summaries" "$CWD/.claude-sessions"; do
    if [[ -d "$search_dir" ]] && ls "$search_dir"/pause-*.md &>/dev/null; then
      HAS_OLD="1"
      break
    fi
  done

  if [[ -n "$HAS_OLD" ]]; then
    printf '{"systemMessage": "SessionStart:clear hook success: No recent handoff found. If you'\''re resuming previous work, run /session-resume to load an older handoff."}'
  else
    printf '{"systemMessage": "SessionStart:clear hook success: Success"}'
  fi
  exit 0
fi

# --- Validate handoff freshness ---
NOW=$(date +%s)
FILE_MTIME=$(stat -c %Y "$HANDOFF" 2>/dev/null) || FILE_MTIME=0
AGE=$((NOW - FILE_MTIME))

if [[ "$AGE" -gt "$MAX_AGE_SECONDS" ]]; then
  printf '{"systemMessage": "SessionStart:clear hook success: No recent handoff found (nearest is %d min old). If you'\''re resuming previous work, run /session-resume to load an older handoff."}' "$((AGE / 60))"
  exit 0
fi

# --- Validate handoff completeness ---
if ! grep -q '## Instructions' "$HANDOFF" 2>/dev/null; then
  printf '{"systemMessage": "SessionStart:clear hook success: Found handoff but it appears incomplete. Run /session-resume to review it manually."}'
  exit 0
fi

# --- Load handoff into context ---
CONTENTS=$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f:
        content = f.read()
    msg = 'SESSION HANDOFF LOADED\n\n' + content
    print(json.dumps({'systemMessage': 'SessionStart:clear hook success: ' + msg}))
except Exception as e:
    fallback = {'systemMessage': 'SessionStart:clear hook success: Failed to load handoff: ' + str(e)}
    print(json.dumps(fallback))
" "$HANDOFF" 2>/dev/null) || {
  printf '{"systemMessage": "SessionStart:clear hook success: Error reading handoff file."}'
  exit 0
}

echo "$CONTENTS"
exit 0
