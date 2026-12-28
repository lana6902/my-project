"""The lock for vt-agent's rules (vt-rules skill, AGENTS.md).

Copilot runs this script before each read, search, edit or shell call and sends the
tool call as JSON on stdin. The script prints a "deny" decision to block the call,
or prints nothing to let it run. Standard library only.

  NO_ACCESS: no reading, searching or running, because these reveal baseline results.
  READ_ONLY: reading is fine; no change.
  Shell: no git (its history holds the results), no network tools.
  Any tool this script does not know is blocked, except the few in NO_CHECK.

Tool arguments, as Copilot CLI 1.0.125 defines them (seen in a session log):
  view {path}; rg {pattern, paths, glob, type, ...}; glob {pattern, paths};
  bash {command, ...}. paths is one directory or a list; it defaults to cwd.

This script sees only the text of a call. Shell commands that reach a file without
naming it (globs, find, variables) are for the sandbox to stop: start-vt-agent.sh
adds the same paths to its deniedPaths and readonlyPaths.
"""
import json
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

NO_ACCESS = ["vt-starter/results", "vt-starter/greedy.tcl", "docs/disclosure.md", "docs/spec.md"]
READ_ONLY = ["vt-starter/design", "vt-starter/lib", "vt-starter/tools", ".github",
             "AGENTS.md", "GLOSSARY.md", "start-vt-agent.sh"]

READ_TOOLS = {"view", "grep", "rg", "glob"}
SEARCH_TOOLS = {"grep", "rg", "glob"}
NO_CHECK = {"skill", "read_bash", "stop_bash", "list_bash"}   # no file or network access
EDIT_TOOLS = {"edit", "create", "apply_patch", "str_replace_editor"}
SHELL_TOOLS = {"bash", "write_bash", "powershell", "write_powershell"}

# Words that name a NO_ACCESS path, in a shell command or a search pattern.
SECRET_WORDS = re.compile(r"results|greedy|disclosure|\bspec\b", re.IGNORECASE)
# git reads its history (which holds the results); network tools can fetch them from GitHub.
SHELL_BANNED = re.compile(r"\bgit\b|\bcurl\b|\bwget\b|\bgh\b", re.IGNORECASE)
# Words that name a READ_ONLY path in a shell command.
READ_ONLY_WORDS = re.compile(
    r"design|\blib\b|\btools\b|\.github|AGENTS\.md|GLOSSARY\.md|start-vt-agent", re.IGNORECASE)
# Signs that a shell command writes to, moves or deletes a file (from the Tutorial 5 template).
WRITE_SIGNS = re.compile(
    r">(?!&)"                                   # > file, >> file (but not 2>&1)
    r"|\btee\b|\bsed\b[^|;&]*\s-i|\bperl\b[^|;&]*\s-i"
    r"|\b(rm|mv|cp|truncate|dd|touch|ln|chmod|unlink|install|patch)\b"
    r"|\bopen\(|\.write|write_text"            # Python one-liners
    r"|Set-Content|Add-Content|Out-File|Remove-Item|Move-Item|Copy-Item|New-Item",
    re.IGNORECASE,
)
# apply_patch sends a patch as plain text, with lines such as "*** Update File: a/b.txt".
PATCH_FILE = re.compile(r"^\*\*\* (?:Add File|Update File|Delete File|Move to): (.+)$", re.MULTILINE)


def resolve(path, cwd):
    """The real absolute path (.. and symlinks resolved), relative paths taken from cwd."""
    path = str(path).strip().replace("\\", "/")
    return Path(os.path.realpath(os.path.join(cwd, os.path.expanduser(path))))


def inside(path, entries):
    """True if path is one of the entries or inside one of them."""
    return any(path == ROOT / e or path.is_relative_to(ROOT / e) for e in entries)


def contains_no_access(path):
    """True if a search from path would reach a NO_ACCESS entry (path is above it)."""
    return any((ROOT / e).is_relative_to(path) for e in NO_ACCESS)


def search_roots(args):
    """The folders a search tool looks in, or None when that is not clear."""
    roots = []
    for key in ("paths", "path"):
        value = args.get(key)
        if value is None:
            continue
        if isinstance(value, str):
            roots.append(value)
        elif isinstance(value, list) and all(isinstance(v, str) for v in value):
            roots.extend(value)
        else:
            return None
    return roots or ["."]                              # Copilot's default is cwd


def decide(tool, args, cwd):
    """The reason to block this call, or None to let it run."""
    if tool in NO_CHECK:
        return None
    if isinstance(args, str):
        args = {"patch": args} if tool == "apply_patch" else {"command": args}
    if not isinstance(args, dict):
        return "the hook cannot read this call's arguments"

    if tool in SEARCH_TOOLS:
        roots = search_roots(args)
        if roots is None or any(not r.strip() for r in roots):
            return "it is not clear where this search looks"
        for r in roots:
            target = resolve(r, cwd)
            if inside(target, NO_ACCESS):
                return "it reveals baseline results"
            if contains_no_access(target):
                return ("this search would reach baseline results; search a narrower "
                        "folder, such as vt-starter/design")
        globs = " ".join(str(args.get(k) or "") for k in ("pattern", "glob", "include"))
        if SECRET_WORDS.search(globs):
            return "the search names baseline results"
        if tool == "glob" or args.get("glob"):
            file_glob = str(args.get("pattern") if tool == "glob" else args.get("glob"))
            if ".." in file_glob or file_glob.startswith(("/", "~")):
                return "a glob may not leave the search folder"
        return None

    if tool == "view" or (tool in EDIT_TOOLS and args.get("command") == "view"):
        path = args.get("path") or args.get("file_path") or ""
        if not str(path).strip():
            return "it is not clear what this call reads"
        if inside(resolve(path, cwd), NO_ACCESS):
            return "it reveals baseline results"
        return None

    if tool in EDIT_TOOLS:
        if tool == "apply_patch":
            paths = PATCH_FILE.findall(str(args.get("patch") or args.get("input") or ""))
        else:
            paths = [args.get("path") or args.get("file_path") or ""]
        for p in paths:
            if not p:
                continue
            target = resolve(p, cwd)
            if inside(target, NO_ACCESS):
                return "it reveals baseline results"
            if inside(target, READ_ONLY):
                return f"{target.relative_to(ROOT)} is read-only"
        return None

    if tool in SHELL_TOOLS:
        command = str(args.get("command") or args.get("input") or "")
        if SECRET_WORDS.search(command):
            return "the command names baseline results"
        if SHELL_BANNED.search(command):
            return "git and network tools (curl, wget, gh) are not allowed"
        if READ_ONLY_WORDS.search(command) and WRITE_SIGNS.search(command):
            return "the command may change a read-only path"
        return None

    return f"the tool '{tool}' is not allowed for vt-agent"


def main():
    call = json.load(sys.stdin)
    tool = call.get("toolName", call.get("tool_name", ""))
    args = call.get("toolArgs", call.get("tool_input", {}))
    if isinstance(args, str):                          # the arguments can arrive as a JSON string
        try:
            args = json.loads(args)
        except ValueError:
            pass                                       # not JSON: a patch or a command, keep the text
    cwd = call.get("cwd") or os.getcwd()
    reason = decide(tool, args, cwd)
    if reason:
        print(json.dumps({
            "permissionDecision": "deny",
            "permissionDecisionReason": (
                f"Blocked by the repository hook: {reason}. See the vt-rules skill and AGENTS.md."
            ),
        }))


if __name__ == "__main__":
    main()
