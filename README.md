# cc-statusline

A lean [Claude Code](https://claude.com/claude-code) status line in a single bash script.

```
✦ Sonnet 5.5 ◐ medium │ ~/Projects/app │ ⎇ main +1 !2 ?1 ↑1 diff +12 −3 │ ctx ████░░░░░░ 42% │ 5h 42% (2h13m) · 7d 18% (3d4h) │ $1.23 · 1h1m │ edits +10 −3
```

Shows model and effort, directory, git branch/status/diff, context usage, plan limits,
session cost and duration, and lines changed.

## Requirements

- bash 4.2+ (Git Bash on Windows works; stock macOS bash 3.2 does not)
- `jq` and `git` on `PATH`

## Install

1. Copy `statusline.sh` to `~/.claude/statusline.sh`.
2. Add this to `~/.claude/settings.json`:

   ```json
   "statusLine": {
     "type": "command",
     "command": "bash ~/.claude/statusline.sh"
   }
   ```

## Notes

- Forks are slow on Windows, so the script uses one `jq` call, one `git status` and one
  `git diff`; everything else is bash builtins.
- If `jq` is missing it degrades to defaults instead of erroring.
- Cost is estimated at API list prices, not what a subscription plan bills.
