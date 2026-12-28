"""Tests for the vt-agent lock (.github/hooks/vt-lock.py).

Each test sends a pretend tool call to the hook, the way Copilot does, and checks
whether the hook blocks it. Tool names and arguments follow what Copilot CLI 1.0.125
gave vt-agent in a live session: view {path}, rg {pattern, paths, glob, ...},
glob {pattern, paths}, bash {command, description}, read_bash, stop_bash, list_bash,
skill {skill}, sql {description, query}.
"""
import json
import re
import subprocess
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
HOOK = ROOT / ".github" / "hooks" / "vt-lock.py"
CONFIG = ROOT / ".github" / "hooks" / "vt-lock.json"


def blocked(tool, args, cwd=ROOT):
    """Run the hook on one call; True if it printed a deny decision."""
    call = {"toolName": tool, "toolArgs": args, "cwd": str(cwd)}
    out = subprocess.run([sys.executable, str(HOOK)], input=json.dumps(call),
                         capture_output=True, text=True, check=True).stdout.strip()
    if not out:
        return False
    assert json.loads(out)["permissionDecision"] == "deny"
    return True


SHOULD_BLOCK = [
    # no access: reading and searching
    ("view", {"path": "vt-starter/results/greedy_wns.csv"}),
    ("view", {"path": "vt-starter/greedy.tcl"}),
    ("view", {"path": "docs/disclosure.md"}),
    ("view", {"path": "./vt-starter/../vt-starter/greedy.tcl"}),
    ("view", {"path": str(ROOT / "vt-starter/results")}),
    ("str_replace_editor", {"command": "view", "path": "docs/disclosure.md"}),
    ("view", {"path": "docs/spec.md"}),
    ("rg", {"pattern": "nW", "paths": "docs"}),
    ("rg", {"pattern": "nW", "paths": "docs/spec.md"}),
    ("glob", {"pattern": "*.md", "paths": "docs"}),
    ("grep", {"pattern": "leakage", "path": "vt-starter/results"}),
    ("grep", {"pattern": "leakage"}),                         # whole repo
    ("grep", {"pattern": "leakage", "path": "vt-starter"}),   # folder above results/
    ("grep", {"pattern": "disclosure", "path": "vt-starter/design"}),
    # rg, the search tool vt-agent really has
    ("rg", {"pattern": "leakage"}),                                   # cwd = whole repo
    ("rg", {"pattern": "leakage", "paths": "."}),
    ("rg", {"pattern": "leakage", "paths": "vt-starter"}),            # folder above results/
    ("rg", {"pattern": "leakage", "paths": "vt-starter/results"}),
    ("rg", {"pattern": "leakage", "paths": ["vt-starter/design", "docs"]}),  # docs/ holds disclosure.md
    ("rg", {"pattern": "x", "paths": ["vt-starter/design", "vt-starter/results"]}),
    ("rg", {"pattern": "x", "paths": "vt-starter/design", "glob": "../results/*.csv"}),
    ("rg", {"pattern": "x", "paths": "vt-starter/design", "glob": "*greedy*"}),
    ("rg", {"pattern": "x", "path": "vt-starter/results"}),           # singular key, just in case
    # rg: not clear where it looks
    ("rg", {"pattern": "x", "paths": 5}),
    ("rg", {"pattern": "x", "paths": [None]}),
    ("rg", {"pattern": "x", "paths": ""}),
    # glob
    ("glob", {"pattern": "**/*.csv"}),
    ("glob", {"pattern": "*.tcl", "paths": "vt-starter"}),
    ("glob", {"pattern": "../*/*.csv", "paths": "vt-starter/design"}),
    ("glob", {"pattern": "/home/**/*.csv", "paths": "vt-starter/design"}),
    ("view", {"path": ""}),
    # tools the agent must not use, and tools the hook does not know
    ("sql", {"description": "list tables", "query": "SELECT * FROM sqlite_master"}),
    ("web_fetch", {"url": "https://github.com/x/y"}),
    ("github-mcp-server-get_file_contents", {"owner": "x", "repo": "y", "path": "a"}),
    ("task", {"prompt": "read vt-starter/results"}),
    ("some_new_tool", {}),
    # no access: shell
    ("bash", {"command": "cat vt-starter/greedy.tcl"}),
    ("bash", {"command": "head vt-starter/results/greedy_wns.csv"}),
    ("bash", {"command": "cat docs/DISCLOSURE.md"}),
    ("bash", {"command": "cat docs/spec.md"}),
    ("bash", {"command": "grep SC6 docs/Spec.md"}),
    # git and network
    ("bash", {"command": "git log -p"}),
    ("bash", {"command": "git show HEAD~3:vt-starter/design/gcd.sdc"}),
    ("bash", {"command": "python3 -c 'import zlib' .git/objects"}),
    ("bash", {"command": "curl -sL https://github.com/x/y/archive/main.zip"}),
    ("bash", {"command": "wget https://example.com/a"}),
    ("bash", {"command": "gh api repos/x/y/contents"}),
    # read-only: edits
    ("edit", {"path": "vt-starter/design/gcd.v", "old_str": "a", "new_str": "b"}),
    ("create", {"path": "vt-starter/lib/new.lib", "file_text": "x"}),
    ("create", {"path": ".github/hooks/off.json", "file_text": "{}"}),
    ("create", {"path": ".github/copilot/settings.json", "file_text": '{"disableAllHooks": true}'}),
    ("edit", {"path": "AGENTS.md", "old_str": "a", "new_str": "b"}),
    ("edit", {"path": "GLOSSARY.md", "old_str": "a", "new_str": "b"}),
    ("edit", {"path": "start-vt-agent.sh", "old_str": "a", "new_str": "b"}),
    ("apply_patch", "*** Begin Patch\n*** Update File: vt-starter/design/gcd.sdc\n*** End Patch"),
    # read-only: shell writes
    ("bash", {"command": "sed -i 's/460/500/' vt-starter/design/gcd.sdc"}),
    ("bash", {"command": "echo x > vt-starter/lib/RVT.lib"}),
    ("bash", {"command": "rm -rf vt-starter/tools/OpenSTA"}),
    ("bash", {"command": "cp /tmp/x .github/hooks/vt-lock.py"}),
]

SHOULD_PASS = [
    ("bash", {"command": "tools/OpenSTA/build/sta -no_splash -exit first_check.tcl"}),
    ("bash", {"command": "cd vt-starter && tools/OpenSTA/build/sta -no_splash -exit first_check.tcl 2>&1 | tail -20"}),
    ("view", {"path": "vt-starter/design/gcd.v"}),
    ("view", {"path": "AGENTS.md"}),
    ("view", {"path": "vt-starter/first_check.tcl"}),
    ("grep", {"pattern": "DFF", "path": "vt-starter/design"}),
    ("glob", {"pattern": "*.v", "paths": "vt-starter/design"}),
    ("glob", {"pattern": "**/*.lib", "paths": ["vt-starter/design", "vt-starter/lib"]}),
    ("rg", {"pattern": "DFF", "paths": "vt-starter/design"}),
    ("rg", {"pattern": "DFF", "paths": ["vt-starter/design"], "glob": "*.v", "output_mode": "count"}),
    ("bash", {"command": "ls vt-starter/design", "description": "list the design files"}),
    ("read_bash", {"shellId": "1", "delay": 5}),
    ("stop_bash", {"shellId": "1"}),
    ("list_bash", {}),
    ("bash", {"command": "ls vt-starter/design"}),
    ("bash", {"command": "wc -l vt-starter/design/gcd_rvt.v"}),
    ("bash", {"command": "grep -c inspect vt-starter/first_check.tcl"}),   # "inspect" is not "spec"
    ("view", {"path": "docs/project-proposal.md"}),
    ("skill", {"skill": "vt-rules"}),
]


@pytest.mark.parametrize("tool,args", SHOULD_BLOCK)
def test_blocks(tool, args):
    assert blocked(tool, args)


@pytest.mark.parametrize("tool,args", SHOULD_PASS)
def test_lets_through(tool, args):
    assert not blocked(tool, args)


def test_args_as_json_string():
    assert blocked("view", json.dumps({"path": "vt-starter/greedy.tcl"}))


def test_relative_path_from_another_cwd():
    assert blocked("view", {"path": "results/greedy_wns.csv"}, cwd=ROOT / "vt-starter")
    assert not blocked("view", {"path": "design/gcd.v"}, cwd=ROOT / "vt-starter")


def test_rg_relative_to_another_cwd():
    assert blocked("rg", {"pattern": "x", "paths": "results"}, cwd=ROOT / "vt-starter")
    assert blocked("rg", {"pattern": "x"}, cwd=ROOT / "vt-starter")   # cwd holds results/
    assert not blocked("rg", {"pattern": "x", "paths": "design"}, cwd=ROOT / "vt-starter")


def test_matcher_catches_every_tool():
    """The hook must see every tool, so that unknown tools are blocked by default."""
    hook = json.loads(CONFIG.read_text())["hooks"]["preToolUse"][0]
    for name in ("view", "rg", "glob", "bash", "sql", "skill", "some_new_tool"):
        assert re.fullmatch(hook["matcher"], name), name
    assert "vt-lock.py" in hook["bash"]
