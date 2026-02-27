#!/bin/bash
# Uninstall claude-session-handoff
# Removes hooks, skills, and state directory. Patches settings.json to remove hook entries.

set -euo pipefail

CLAUDE_DIR="$HOME/.claude"

echo "Uninstalling claude-session-handoff..."

# --- Remove hooks ---
rm -f "$CLAUDE_DIR/hooks/context-monitor.sh"
rm -f "$CLAUDE_DIR/hooks/auto-resume.sh"
echo "  Removed hooks"

# --- Remove skills ---
rm -rf "$CLAUDE_DIR/skills/session-pause"
rm -rf "$CLAUDE_DIR/skills/session-resume"
echo "  Removed skills"

# --- Remove state ---
rm -rf "$CLAUDE_DIR/state/context-monitor"
echo "  Removed state directory"

# --- Patch settings.json ---
SETTINGS="$CLAUDE_DIR/settings.json"

if [[ -f "$SETTINGS" ]]; then
  python3 -c "
import json, shutil

settings_path = '$SETTINGS'

with open(settings_path, 'r') as f:
    settings = json.load(f)

hooks = settings.get('hooks', {})
changed = False

# Remove UserPromptSubmit entries referencing context-monitor
if 'UserPromptSubmit' in hooks:
    before = len(hooks['UserPromptSubmit'])
    hooks['UserPromptSubmit'] = [
        entry for entry in hooks['UserPromptSubmit']
        if not any(h.get('command', '').endswith('context-monitor.sh') for h in entry.get('hooks', []))
    ]
    if not hooks['UserPromptSubmit']:
        del hooks['UserPromptSubmit']
    if len(hooks.get('UserPromptSubmit', [])) != before:
        changed = True

# Remove SessionStart clear entries referencing auto-resume
if 'SessionStart' in hooks:
    before = len(hooks['SessionStart'])
    hooks['SessionStart'] = [
        entry for entry in hooks['SessionStart']
        if not (entry.get('matcher') == 'clear' and
                any(h.get('command', '').endswith('auto-resume.sh') for h in entry.get('hooks', [])))
    ]
    if len(hooks['SessionStart']) != before:
        changed = True

if changed:
    shutil.copy2(settings_path, settings_path + '.bak')
    with open(settings_path, 'w') as f:
        json.dump(settings, f, indent=2)
        f.write('\n')
    print('  Removed hook entries from settings.json (backup at settings.json.bak)')
else:
    print('  No hook entries found in settings.json')
" 2>/dev/null || echo "  Could not patch settings.json — remove hook entries manually"
fi

echo ""
echo "Done! Restart Claude Code for changes to take effect."
