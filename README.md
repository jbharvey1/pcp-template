# PCP: Portable Claude Profile

Sync your Claude Code configuration across machines and operating systems.

Claude Code's `~/.claude/` directory is like `.bashrc` — it grows organically with instructions, slash commands, skills, hooks, plugins, and permissions until it becomes essential to your productivity. But it's trapped on one machine. PCP fixes that.

## The Idea

Your `~/.claude/` directory becomes a git repo. A whitelist `.gitignore` tracks only the portable files — everything else (settings, sessions, memory, credentials) is automatically ignored. A bootstrap script generates machine-specific `settings.json` from human-readable template files.

```
~/.claude/
  .gitignore              ← whitelist: ignore *, un-ignore portables
  CLAUDE.md               ← your personal instructions (tracked)
  commands/               ← slash commands (tracked)
  skills/                 ← custom skills (tracked)
  keybindings.json        ← key bindings (tracked)
  bootstrap.sh            ← setup script (tracked)
  profile/
    permissions.txt       ← intentional permission rules
    plugins.txt           ← plugin manifest
    hooks.json            ← hook templates with platform tokens
    mcp-templates/        ← per-OS MCP server configs
      windows.json
      macos.json
      linux.json

  settings.json           ← GENERATED, not tracked
  projects/               ← auto-memory, not tracked
  plugins/                ← cache, not tracked
  sessions/               ← ephemeral, not tracked
```

## Why This Approach

**Track intent, not state.** Claude Code's `settings.json` accumulates hundreds of one-off permission approvals, machine-specific paths, and session artifacts. PCP separates the configuration you *designed* (30 intentional permission rules) from the state that *accumulated* (450+ one-click approvals). Only the intent is portable.

**Whitelist, don't blacklist.** Claude Code adds new file types with every update. A blacklist `.gitignore` would need constant maintenance. PCP's whitelist approach (`*` then `!portable-files`) is future-proof — new files are automatically ignored.

**Work with Claude Code, not around it.** PCP uses Claude Code's native layered config system (`settings.json` + `settings.local.json`) rather than inventing a parallel mechanism. If Anthropic ships native profile sync ([#22648](https://github.com/anthropics/claude-code/issues/22648)), PCP can be retired gracefully.

## Quick Start

### 1. Set up your current machine

```bash
cd ~/.claude
git init

# Copy the template files
cp /path/to/pcp-template/.gitignore .
cp /path/to/pcp-template/bootstrap.sh .
mkdir -p profile/mcp-templates
cp /path/to/pcp-template/profile/* profile/
cp /path/to/pcp-template/profile/mcp-templates/* profile/mcp-templates/

# Edit the profile files for your setup
vim profile/permissions.txt    # your permission rules
vim profile/plugins.txt        # your installed plugins
vim profile/hooks.json         # your hooks + platform paths
vim profile/mcp-templates/*.json  # your MCP servers per OS

# Stage, commit, push
git add -A
git commit -m "Initial portable Claude profile"
gh repo create <your-user>/pcp --private --source=. --push
```

### 2. Set up a new machine

If Claude Code hasn't been run yet:

```bash
git clone git@github.com:<your-user>/pcp.git ~/.claude
cd ~/.claude
bash bootstrap.sh
```

If Claude Code is already installed:

```bash
cd ~/.claude
git init
git remote add origin git@github.com:<your-user>/pcp.git
git fetch
git reset origin/main
git checkout -- .
bash bootstrap.sh
```

### 3. Day-to-day

```bash
# After editing commands or CLAUDE.md:
cd ~/.claude && git add -A && git commit -m "Add /newcommand" && git push

# On another machine:
cd ~/.claude && git pull
```

## What bootstrap.sh Does

```
bootstrap.sh
  │
  ├── Detects platform (Windows/macOS/Linux via uname)
  ├── Finds Python (python3 → python fallback)
  │
  ├── Reads profile/permissions.txt     → adds rules to permissions.allow[]
  ├── Reads profile/hooks.json          → resolves {{platform}} tokens, sets hooks
  ├── Reads profile/mcp-templates/*.json → merges into mcpServers
  ├── Reads profile/plugins.txt         → merges into enabledPlugins
  │
  ├── MERGES into settings.json (preserves existing manual additions)
  ├── Configures git hooks path
  └── Prints summary
```

The bootstrap **merges** — it never overwrites existing settings. Running it twice is safe (idempotent). Machine-specific permissions that Claude Code accumulates at runtime are preserved.

## Template Files

### `profile/permissions.txt`

One permission rule per line. Comments (`#`) and blank lines are ignored. Only include rules you want on **every** machine — machine-specific tools accumulate locally.

```
# Core tools
Grep
WebSearch

# Shell basics
Bash(git:*)
Bash(gh:*)
Bash(ls:*)
Bash(curl:*)
# ... add your own
```

### `profile/plugins.txt`

One plugin name per line:

```
superpowers@claude-plugins-official
context7@claude-plugins-official
# ... your plugins
```

### `profile/hooks.json`

Hook templates with platform-adaptive paths:

```json
{
  "_paths": {
    "windows": { "MY_SCRIPT": "C:/path/to/script.sh" },
    "macos":   { "MY_SCRIPT": "~/path/to/script.sh" },
    "linux":   { "MY_SCRIPT": "~/path/to/script.sh" }
  },
  "hooks": {
    "PostToolUse": [
      {
        "matcher": "Write|Edit",
        "hooks": [
          { "type": "command", "command": "{{MY_SCRIPT}}", "timeout": 5 }
        ]
      }
    ]
  }
}
```

Token substitution: `{{TOKEN}}` is replaced with the value from `_paths.<platform>`.

For nested substitution: `{{TOKEN:KEY=VALUE}}` gets the template string from `_paths`, then replaces `{{KEY}}` within it.

### `profile/mcp-templates/<platform>.json`

MCP server configs that differ per OS:

```json
{
  "my-server": {
    "command": "node",
    "args": ["/platform/specific/path/server.js"]
  }
}
```

## What's NOT Portable

| Component | Why | Where it lives |
|---|---|---|
| `settings.json` | Machine-specific paths, accumulated approvals | Generated by bootstrap |
| `settings.local.json` | Machine-specific overrides | Each machine |
| `projects/*/memory/` | Tied to git repo path hash | Each machine |
| `plugins/cache/` | Binary cache | Reinstalled via marketplace |
| Sessions, history | Ephemeral | Each machine |
| Credentials | Auth tokens | Each machine |

## Security

- **Keep your repo private** — CLAUDE.md and commands may reference personal infrastructure
- **Pre-commit hook** — included `.githooks/pre-commit` scans for API keys, tokens, and session IDs before every commit
- **No secrets in profile/** — `permissions.txt` contains only generic patterns, not commands with embedded credentials

## Prior Art

| Project | Approach | Gap |
|---|---|---|
| [claude-config-portable](https://github.com/nizanrosh/claude-config-portable) | Go CLI, export/import as encoded string | Snapshot only, no ongoing sync |
| [ai-dotfiles](https://github.com/freemty/ai-dotfiles) | Git-based sync + secret redaction | Unix-only, no intent/state separation |
| [claudectx](https://github.com/foxj77/claudectx) | Profile switcher on same machine | Different problem |
| [claude-code-config](https://github.com/jarrodwatts/claude-code-config) | Curated starter kit | One-shot clone, no sync |

Anthropic feature request [#22648](https://github.com/anthropics/claude-code/issues/22648) for native account-level settings sync is open. PCP is designed to be retired when that ships.

## License

MIT
