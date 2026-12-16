#!/usr/bin/env bash
# Installs agent-toolkit into the user profile for whichever of Claude Code, Codex, opencode and
# Antigravity are present:
# AGENTS.md as the profile-level instructions, skills/common always, and any other
# skills/<group> you opt into (running that group's setup.sh, if it has one).
# For Claude Code it also installs hooks/*.mjs as PreToolUse hooks (needs node).
#
# Works on Linux, WSL, and native Windows via Git Bash.
#
#   ./install.sh              install into the current environment's home
#   ./install.sh --dry-run    show what would happen, change nothing
#   ./install.sh --no-backup  overwrite AGENTS.md without keeping a .bak copy
#   ./install.sh --windows    (from WSL) also install into the Windows profile

set -euo pipefail
shopt -s nullglob

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE="$ROOT/AGENTS.md"

DRY_RUN=0
BACKUP=1
WITH_WINDOWS=0

for arg in "$@"; do
  case "$arg" in
    --dry-run)   DRY_RUN=1 ;;
    --no-backup) BACKUP=0 ;;
    --windows)   WITH_WINDOWS=1 ;;
    -h|--help)   sed -n '2,13p' "${BASH_SOURCE[0]}" | cut -c3-; exit 0 ;;
    *)           echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

[[ -f "$SOURCE" ]] || { echo "source not found: $SOURCE" >&2; exit 1; }

is_wsl() { [[ -n "${WSL_DISTRO_NAME:-}" ]] || grep -qi microsoft /proc/version 2>/dev/null; }

windows_home() {
  local user
  user="$(cmd.exe /c 'echo %USERNAME%' 2>/dev/null | tr -d '\r\n')" || return 1
  [[ -n "$user" && -d "/mnt/c/Users/$user" ]] && printf '/mnt/c/Users/%s' "$user"
}

install_to() {
  local dest="$1"
  if [[ $DRY_RUN -eq 1 ]]; then
    echo "  would install -> $dest"
    return
  fi
  mkdir -p "$(dirname "$dest")"
  if [[ $BACKUP -eq 1 && -s "$dest" ]] && ! cmp -s "$SOURCE" "$dest"; then
    local bak="$dest.bak-$(date +%Y%m%d%H%M%S)"
    cp "$dest" "$bak"
    echo "  backed up   -> $bak"
  fi
  cp "$SOURCE" "$dest"
  echo "  installed   -> $dest"
}

skill_names() { (cd "$1" && echo */ | tr -d /); }

install_skills() {
  local dest="$1" group skill count=0
  for group in "${SELECTED[@]}"; do
    for skill in "$ROOT/skills/$group"/*/; do
      [[ $DRY_RUN -eq 1 ]] || { mkdir -p "$dest"; cp -R "${skill%/}" "$dest/"; }
      count=$((count + 1))
    done
  done
  if [[ $DRY_RUN -eq 1 ]]; then
    echo "  would install $count skills -> $dest"
  else
    echo "  installed   $count skills -> $dest"
  fi
}

native_path() {
  if command -v cygpath >/dev/null; then cygpath -m "$1"
  elif [[ $1 == /mnt/* ]] && command -v wslpath >/dev/null; then wslpath -m "$1"
  else printf '%s' "$1"
  fi
}

install_claude_hooks() {
  local claude="$1" hook runtime=node
  [[ $claude == /mnt/* ]] && runtime=node.exe
  if ! command -v node >/dev/null || ! command -v "$runtime" >/dev/null; then
    echo "  skipped     Claude hooks (no $runtime)"
    return
  fi
  for hook in "$ROOT/hooks"/*.mjs; do
    local dest="$claude/hooks/$(basename "$hook")"
    if [[ $DRY_RUN -eq 1 ]]; then
      echo "  would hook  -> $dest (and register it in $claude/settings.json)"
      continue
    fi
    mkdir -p "$claude/hooks"
    cp "$hook" "$dest"
    if node - "$claude/settings.json" "node \"$(native_path "$dest")\"" "$(basename "$hook")" "$BACKUP" <<'JS'
const fs = require('fs');
const [file, command, name, backup] = process.argv.slice(2);
const before = fs.existsSync(file) ? fs.readFileSync(file, 'utf8').replace(/^﻿/, '') : '';
let settings;
try {
  settings = before.trim() ? JSON.parse(before) : {};
} catch {
  process.exit(3);
}
const pre = ((settings.hooks ??= {}).PreToolUse ??= []).filter(
  (entry) => !entry.hooks?.some((hook) => hook.command?.includes(name)),
);
pre.push({ matcher: 'Read|Edit|Write|MultiEdit|NotebookEdit', hooks: [{ type: 'command', command }] });
settings.hooks.PreToolUse = pre;
const after = JSON.stringify(settings, null, 2) + '\n';
if (after === before) process.exit(0);
if (backup === '1' && before) {
  const stamp = new Date().toISOString().replace(/\D/g, '').slice(0, 14);
  fs.copyFileSync(file, `${file}.bak-${stamp}`);
  console.log(`  backed up   -> ${file}.bak-${stamp}`);
}
fs.writeFileSync(`${file}.tmp`, after);
fs.renameSync(`${file}.tmp`, file);
JS
    then
      echo "  hooked      -> $dest"
    else
      echo "  skipped     registering $(basename "$hook"): $claude/settings.json couldn't be updated (invalid JSON?)"
    fi
  done
}

has_tool() {
  [[ -d "$1" ]] && return 0
  echo "  skipped     $2 (no $1)"
  return 1
}

install_for_home() {
  local home="$1" label="$2" shared=0
  local opencode="${XDG_CONFIG_HOME:-$home/.config}/opencode"
  echo "$label ($home)"
  if has_tool "$home/.claude" "Claude Code"; then
    install_to "$home/.claude/CLAUDE.md"
    install_skills "$home/.claude/skills"
    install_claude_hooks "$home/.claude"
  fi
  if has_tool "$home/.codex" "Codex"; then
    install_to "$home/.codex/AGENTS.md"
    shared=1
  fi
  if has_tool "$opencode" "opencode"; then
    install_to "$opencode/AGENTS.md"
    shared=1
  fi
  if has_tool "$home/.gemini" "Antigravity"; then
    install_to "$home/.gemini/AGENTS.md"
    install_skills "$home/.gemini/config/skills"
  fi
  [[ $shared -eq 1 ]] && install_skills "$home/.agents/skills"
  return 0
}

SELECTED=(common)
for dir in "$ROOT"/skills/*/; do
  group="$(basename "$dir")"
  [[ $group == common ]] && continue
  read -rp "Install $group skills ($(skill_names "$dir"))? [y/N] " answer || answer=""
  [[ $answer =~ ^[Yy] ]] && SELECTED+=("$group")
done

echo "source: $ROOT"
install_for_home "$HOME" "current environment"

if [[ $WITH_WINDOWS -eq 1 ]]; then
  if ! is_wsl; then
    echo "--windows only applies when running under WSL" >&2
    exit 2
  fi
  win_home="$(windows_home)" || { echo "could not resolve Windows profile" >&2; exit 1; }
  XDG_CONFIG_HOME= install_for_home "$win_home" "windows profile"
elif is_wsl; then
  echo "note: running under WSL — re-run with --windows to also install into the Windows profile"
fi

for group in "${SELECTED[@]}"; do
  setup="$ROOT/skills/$group/setup.sh"
  [[ -f "$setup" ]] || continue
  echo "$group setup"
  if [[ $DRY_RUN -eq 1 ]]; then
    echo "  would run $setup"
  else
    bash "$setup"
  fi
done
