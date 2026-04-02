#!/usr/bin/env bash
# PCP bootstrap.sh — Cross-platform settings generator
# Reads human-readable config from profile/ and merges into settings.json.
# Works on Windows (Git Bash/MSYS2), macOS, and Linux.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SETTINGS_FILE="$SCRIPT_DIR/settings.json"
PROFILE_DIR="$SCRIPT_DIR/profile"

# ── 1. Detect platform ──────────────────────────────────────────────────────
detect_platform() {
  case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*|Windows_NT) echo "windows" ;;
    Darwin)                           echo "macos"   ;;
    Linux)                            echo "linux"   ;;
    *)                                echo "linux"   ;;
  esac
}
PLATFORM="$(detect_platform)"

# ── 2. Find a working Python ─────────────────────────────────────────────────
PYTHON=""
for candidate in python3 python python3.exe python.exe; do
  if command -v "$candidate" &>/dev/null; then
    PYTHON="$candidate"
    break
  fi
done
if [[ -z "$PYTHON" ]]; then
  echo "ERROR: No python3 or python found on PATH." >&2
  exit 1
fi

# ── 3. Run the merge via Python (all JSON work happens here) ─────────────────
COUNTS=$("$PYTHON" - "$SCRIPT_DIR" "$PLATFORM" <<'PYEOF'
import sys, os, json, re

script_dir = sys.argv[1]
platform   = sys.argv[2]

settings_file = os.path.join(script_dir, "settings.json")
profile_dir   = os.path.join(script_dir, "profile")

# ── Read existing settings or start fresh ────────────────────────────────
if os.path.isfile(settings_file):
    with open(settings_file, "r", encoding="utf-8") as f:
        settings = json.load(f)
else:
    settings = {}

# ── 3a. Permissions from permissions.txt ─────────────────────────────────
perms_file = os.path.join(profile_dir, "permissions.txt")
new_rules = []
if os.path.isfile(perms_file):
    with open(perms_file, "r", encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            new_rules.append(line)

# Merge into existing allow list (deduplicate, sort)
existing_allow = settings.get("permissions", {}).get("allow", [])
merged = list(dict.fromkeys(existing_allow + new_rules))  # preserves order, dedupes
merged.sort(key=lambda s: s.lower())

settings.setdefault("permissions", {})
settings["permissions"]["allow"] = merged
perm_count = len(new_rules)

# ── 3b. Hooks from hooks.json ────────────────────────────────────────────
hooks_file = os.path.join(profile_dir, "hooks.json")
hooks_count = 0
if os.path.isfile(hooks_file):
    with open(hooks_file, "r", encoding="utf-8") as f:
        hooks_data = json.load(f)

    paths = hooks_data.get("_paths", {}).get(platform, {})
    hooks_template = hooks_data.get("hooks", {})

    # Convert hooks to string for token substitution
    hooks_str = json.dumps(hooks_template)

    # Helper: JSON-escape a value for safe insertion into a JSON string
    def json_escape(val):
        """Return val escaped for embedding inside a JSON string literal."""
        return json.dumps(val)[1:-1]  # dumps adds quotes; strip them

    # Phase 1: Simple substitution — {{TOKEN}} (no colon inside, no nested braces)
    def do_simple_sub(s, paths):
        def replacer(m):
            token = m.group(1)
            if ":" in token:
                return m.group(0)  # skip nested patterns
            if token in paths:
                return json_escape(paths[token])
            return m.group(0)
        for _ in range(5):
            new_s = re.sub(r"\{\{([^{}]+)\}\}", replacer, s)
            if new_s == s:
                break
            s = new_s
        return s

    hooks_str = do_simple_sub(hooks_str, paths)

    # Phase 2: Nested substitution — {{TOKEN:KEY=VALUE}}
    def do_nested_sub(s, paths):
        pattern = re.compile(r"\{\{(\w+):(\w+)=([^}]+)\}\}")
        for _ in range(5):
            m = pattern.search(s)
            if not m:
                break
            token = m.group(1)
            key   = m.group(2)
            value = m.group(3)
            template = paths.get(token, m.group(0))
            # Replace the inner placeholder within the template, then JSON-escape the result
            resolved = template.replace("{{" + key + "}}", value)
            s = s[:m.start()] + json_escape(resolved) + s[m.end():]
        return s

    hooks_str = do_nested_sub(hooks_str, paths)

    resolved_hooks = json.loads(hooks_str)
    settings["hooks"] = resolved_hooks
    hooks_count = len(resolved_hooks)

# ── 3c. MCP servers from mcp-templates/<platform>.json ───────────────────
mcp_file = os.path.join(profile_dir, "mcp-templates", f"{platform}.json")
mcp_count = 0
if os.path.isfile(mcp_file):
    with open(mcp_file, "r", encoding="utf-8") as f:
        mcp_template = json.load(f)

    existing_mcp = settings.get("mcpServers", {})
    existing_mcp.update(mcp_template)
    settings["mcpServers"] = existing_mcp
    mcp_count = len(mcp_template)

# ── 3d. Plugins from plugins.txt ─────────────────────────────────────────
plugins_file = os.path.join(profile_dir, "plugins.txt")
plugin_count = 0
if os.path.isfile(plugins_file):
    with open(plugins_file, "r", encoding="utf-8") as f:
        plugin_names = [l.strip() for l in f if l.strip() and not l.strip().startswith("#")]

    existing_plugins = settings.get("enabledPlugins", {})
    for name in plugin_names:
        existing_plugins[name] = True
    settings["enabledPlugins"] = existing_plugins
    plugin_count = len(plugin_names)

# ── Write settings.json ─────────────────────────────────────────────────
with open(settings_file, "w", encoding="utf-8") as f:
    json.dump(settings, f, indent=2, ensure_ascii=False)
    f.write("\n")

# Output counts for bash to parse
print(f"{perm_count}:{hooks_count}:{mcp_count}:{plugin_count}")
PYEOF
)

# ── 4. Configure git hooks if applicable ─────────────────────────────────────
GIT_HOOKS_MSG=""
if [[ -d "$SCRIPT_DIR/.git" && -d "$SCRIPT_DIR/.githooks" ]]; then
  git -C "$SCRIPT_DIR" config core.hooksPath .githooks
  GIT_HOOKS_MSG="  git hooks    → .githooks/ configured"
fi

# ── 5. Print summary ────────────────────────────────────────────────────────
IFS=':' read -r PERM_COUNT HOOKS_COUNT MCP_COUNT PLUGIN_COUNT <<< "$COUNTS"

echo ""
echo "╔══════════════════════════════════════════╗"
echo "║       PCP Bootstrap — Complete           ║"
echo "╠══════════════════════════════════════════╣"
printf "║  platform     → %-24s║\n" "$PLATFORM"
printf "║  permissions  → %-3s rules from profile   ║\n" "$PERM_COUNT"
printf "║  hooks        → %-3s hook events          ║\n" "$HOOKS_COUNT"
printf "║  mcp servers  → %-3s from template        ║\n" "$MCP_COUNT"
printf "║  plugins      → %-3s enabled              ║\n" "$PLUGIN_COUNT"
if [[ -n "$GIT_HOOKS_MSG" ]]; then
  echo "║$GIT_HOOKS_MSG"
fi
echo "╚══════════════════════════════════════════╝"
echo ""
echo "Settings written to: $SETTINGS_FILE"
