#!/bin/zsh
set -eu
export PATH="$HOME/.local/bin:$HOME/.bun/bin:$HOME/.npm-global/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export CLAUDE_CONFIG_DIR="$HOME/Library/Application Support/dev.lasse.Meter/claude"
cd "$HOME/Library/Application Support/dev.lasse.Meter/Workspace"
exec /usr/bin/env -i HOME="$HOME" USER="$USER" PATH="$PATH" TMPDIR="$TMPDIR" TERM="$TERM" CLAUDE_CONFIG_DIR="$CLAUDE_CONFIG_DIR" DISABLE_AUTOUPDATER=1 DISABLE_TELEMETRY=1 claude /usage --safe-mode --strict-mcp-config --tools ''
