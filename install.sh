#!/usr/bin/env bash
# Links every skill in ./skills into the folders AI coding agents read.
#
#   ./install.sh                 personal install (all your projects)
#   ./install.sh --project DIR   install into one project at DIR
#   ./install.sh --copy ...      copy instead of symlink (e.g. to commit into a project)
#   ./install.sh --only stark-api ...   install just one skill
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/skills"
MODE=link
PROJECT=""
ONLY=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --project) PROJECT="$(cd "$2" && pwd)"; shift 2 ;;
    --copy)    MODE=copy; shift ;;
    --only)    ONLY="$2"; shift 2 ;;
    -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

if [[ -n "$PROJECT" ]]; then
  # Claude Code, cross-tool standard (Codex, Cursor, Gemini CLI, OpenCode, Copilot), GitHub Copilot
  TARGETS=("$PROJECT/.claude/skills" "$PROJECT/.agents/skills" "$PROJECT/.github/skills")
else
  TARGETS=("$HOME/.claude/skills" "$HOME/.agents/skills")
fi

for target in "${TARGETS[@]}"; do
  mkdir -p "$target"
  for skill in "$SRC"/*/; do
    name="$(basename "$skill")"
    [[ -n "$ONLY" && "$name" != "$ONLY" ]] && continue
    dest="$target/$name"
    rm -rf "$dest"
    if [[ "$MODE" == copy ]]; then cp -R "$skill" "$dest"; else ln -s "${skill%/}" "$dest"; fi
    echo "  $name -> $dest"
  done
done
echo "Done. Restart your agent if it was already running."
