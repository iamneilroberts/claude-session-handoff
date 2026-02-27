#!/bin/bash
# Install claude-session-handoff
# Copies hooks and skills to ~/.claude/, creates state directory,
# and patches settings.json to register the hooks.

set -euo pipefail

CLAUDE_DIR="$HOME/.claude"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "Installing claude-session-handoff..."

# --- Check dependencies ---
for cmd in python3 jq; do
  if ! command -v "$cmd" &>/dev/null; then
    echo "ERROR: $cmd is required but not found. Install it first."
    exit 1
  fi
done

# --- Copy hooks ---
mkdir -p "$CLAUDE_DIR/hooks"
cp "$SCRIPT_DIR/hooks/context-monitor.sh" "$CLAUDE_DIR/hooks/"
cp "$SCRIPT_DIR/hooks/auto-resume.sh" "$CLAUDE_DIR/hooks/"
chmod +x "$CLAUDE_DIR/hooks/context-monitor.sh"
chmod +x "$CLAUDE_DIR/hooks/auto-resume.sh"
echo "  Hooks installed to $CLAUDE_DIR/hooks/"

# --- Copy skills ---
mkdir -p "$CLAUDE_DIR/skills/session-pause"
mkdir -p "$CLAUDE_DIR/skills/session-resume"
cp "$SCRIPT_DIR/skills/session-pause/SKILL.md" "$CLAUDE_DIR/skills/session-pause/"
cp "$SCRIPT_DIR/skills/session-resume/SKILL.md" "$CLAUDE_DIR/skills/session-resume/"
echo "  Skills installed to $CLAUDE_DIR/skills/"

# --- Create state directory ---
mkdir -p "$CLAUDE_DIR/state/context-monitor"
echo "  State directory created at $CLAUDE_DIR/state/context-monitor/"

# --- Patch settings.json ---
SETTINGS="$CLAUDE_DIR/settings.json"

if [[ ! -f "$SETTINGS" ]]; then
  echo "  No settings.json found — creating one."
  echo '{}' > "$SETTINGS"
fi

# Use Python for safe JSON patching
python3 -c "
import json, sys, shutil

settings_path = '$SETTINGS'

with open(settings_path, 'r') as f:
    settings = json.load(f)

hooks = settings.setdefault('hooks', {})
changed = False

# --- Add UserPromptSubmit hook ---
ups_hooks = hooks.setdefault('UserPromptSubmit', [])
context_monitor_cmd = '~/.claude/hooks/context-monitor.sh'

# Check if already registered
already_has_monitor = any(
    any(h.get('command', '').endswith('context-monitor.sh') for h in entry.get('hooks', []))
    for entry in ups_hooks
)

if not already_has_monitor:
    ups_hooks.append({
        'matcher': '',
        'hooks': [{
            'type': 'command',
            'command': context_monitor_cmd,
            'timeout': 5
        }]
    })
    changed = True
    print('  Added UserPromptSubmit hook for context-monitor')
else:
    print('  UserPromptSubmit hook already registered (skipped)')

# --- Add SessionStart clear hook ---
ss_hooks = hooks.setdefault('SessionStart', [])
auto_resume_cmd = '~/.claude/hooks/auto-resume.sh'

already_has_resume = any(
    entry.get('matcher') == 'clear' and
    any(h.get('command', '').endswith('auto-resume.sh') for h in entry.get('hooks', []))
    for entry in ss_hooks
)

if not already_has_resume:
    ss_hooks.append({
        'matcher': 'clear',
        'hooks': [{
            'type': 'command',
            'command': auto_resume_cmd,
            'timeout': 5
        }]
    })
    changed = True
    print('  Added SessionStart hook for auto-resume')
else:
    print('  SessionStart hook already registered (skipped)')

if changed:
    # Backup before writing
    shutil.copy2(settings_path, settings_path + '.bak')
    with open(settings_path, 'w') as f:
        json.dump(settings, f, indent=2)
        f.write('\n')
    print('  Settings saved (backup at settings.json.bak)')
else:
    print('  No settings changes needed')
"

echo ""
echo "Done! Start a new Claude Code session to activate."
echo ""
echo "How it works:"
echo "  - Context monitor runs on every prompt, warns at ~60%, auto-saves handoff at ~75%"
echo "  - After handoff, type /clear — your context is restored automatically"
echo "  - Use /session-pause for a richer manual handoff"
echo "  - Use /session-resume to load older handoffs in new sessions"
