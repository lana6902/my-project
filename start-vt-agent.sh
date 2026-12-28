#!/usr/bin/env bash
# Start vt-agent inside the sandbox.
cd "$(dirname "$0")" || exit 1
root="$PWD"
# 1. The sandbox paths, saved in the user settings (a repository cannot set them).
#    copilot config adds a list item only if it is not there yet.
for p in vt-starter/results vt-starter/greedy.tcl docs/disclosure.md docs/spec.md; do
  copilot config sandbox.userPolicy.filesystem.platforms.linux.deniedPaths "$root/$p" >/dev/null || exit 1
done
for p in .github AGENTS.md GLOSSARY.md start-vt-agent.sh vt-starter/design vt-starter/lib vt-starter/tools; do
  copilot config sandbox.userPolicy.filesystem.platforms.linux.readonlyPaths "$root/$p" >/dev/null || exit 1
done
# 2. The wall, and the agent.
exec copilot --agent vt-agent --sandbox "$@"
