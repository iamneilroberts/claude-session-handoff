---
name: session-resume
description: Manually load a session handoff file to resume previous work. Fallback when auto-resume doesn't apply (new terminal, older handoffs).
user_invocable: true
args: "[date or topic filter]"
---

# Session Resume

Find and load a session handoff file to resume previous work.

## Steps

1. **Search for handoff files** in this order:
   - `docs/summaries/pause-*.md`
   - `docs/summaries/handoff-*.md`
   - `.claude-sessions/pause-*.md`

2. **If an argument was provided**, filter results by date (YYYY-MM-DD) or topic slug substring match.

3. **If multiple files found**, list the 5 most recent with dates and any topic info from the filename:
   ```
   Found 3 handoff files:
   1. docs/summaries/pause-2026-02-26-context-hooks.md (2 hours ago)
   2. docs/summaries/pause-2026-02-25-auth-refactor.md (1 day ago)
   3. docs/summaries/handoff-2026-02-24-api-redesign.md (2 days ago)

   Which one should I load?
   ```
   Ask the user to pick one.

4. **If exactly one file found**, load it directly.

5. **If no files found**, tell the user:
   > No handoff files found. This session appears to be a fresh start. What would you like to work on?

6. **After loading the handoff file**, do the following:
   - Present a brief summary of what's in the handoff (accomplished, remaining work, branch)
   - Run `git status --short` and `git branch --show-current` to verify current git state matches the handoff
   - If there's a mismatch (different branch, unexpected changes), warn the user
   - If the handoff has a **Remaining Work** section, present it and ask: "Should I continue with the remaining work, or do you have something else in mind?"
