---
name: session-pause
description: Manually generate a rich session handoff file for clean context transition. Use when context is getting large, switching phases, or before a break.
user_invocable: true
---

# Session Pause

Generate a detailed handoff file so a fresh session can pick up seamlessly.

## Steps

1. **Gather git state** by running these commands:
   - `git branch --show-current`
   - `git status --short`
   - `git diff --stat`
   - `git log --oneline -5`

2. **Summarize from session memory** — write these sections from what you know:
   - **What Was Accomplished**: list of completed tasks with file paths
   - **Decisions Made**: key decisions with rationale
   - **Files Created or Modified**: table with file path, action, and description
   - **Remaining Work**: actionable next steps with specific file paths
   - **Open Questions**: anything that needs user input

3. **Determine output path**:
   - If `docs/summaries/` exists, write there
   - Otherwise create `.claude-sessions/` in the project root
   - Filename: `pause-{YYYY-MM-DD}-{topic-slug}.md` where topic-slug is a 2-3 word summary of the work

4. **Write the handoff file** using atomic write (write to `.tmp` then rename):

```markdown
# Session Pause: {Topic}
**Date:** {YYYY-MM-DD} at {HH:MM}
**Branch:** {branch}
**Uncommitted changes:** {yes/no}

## What Was Accomplished
1. {task} -> output at `{file path}`

## Decisions Made
- {decision}: {what} BECAUSE {why}

## Files Created or Modified
| File Path | Action | Description |
|-----------|--------|-------------|
| `{path}` | Created/Modified | {what changed} |

## Git State
```
{git status --short}
```

## Recent Changes
```
{git diff --stat}
```

## Recent Commits
```
{git log --oneline -5}
```

## Remaining Work
1. **Next**: {specific action with file paths}
2. **Then**: {specific action}

## Open Questions
- [ ] {question} — impacts {what}

## Instructions
Continue the work from this session. Start with the Remaining Work section.
Review git state to confirm nothing has changed since the handoff.
```

5. **Warn about uncommitted changes** if `git status --short` shows any output.

6. **Tell the user**: "Handoff saved to `{path}`. Type `/clear` to continue — I'll pick up automatically."
