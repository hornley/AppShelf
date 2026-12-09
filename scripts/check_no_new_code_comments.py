import argparse
import ast
import difflib
import hashlib
import io
import os
import subprocess
import sys
import tokenize
from pathlib import Path

from tree_sitter import Language, Parser
import tree_sitter_bash
import tree_sitter_swift
import tree_sitter_yaml


ROOT = Path(__file__).resolve().parent.parent
SUPPORTED = {".swift": "swift", ".py": "python", ".sh": "shell", ".yml": "yaml", ".yaml": "yaml", ".pbxproj": "pbxproj"}
NON_CODE = {".md", ".txt", ".json", ".plist", ".strings", ".xcworkspacedata", ".png", ".jpg", ".jpeg", ".pdf", ".svg", ".xcassets"}
LOCAL_UNTRACKED_BASELINE = {
    ".agents/skills/verify-appshelf/SKILL.md": "b1141b10a228d7517613b1cac3723b65da7f2256c4359f73d6b98fa1de970e7f",
    ".agents/skills/verify-appshelf/features/README.md": "325254669d13d0cbc00812b1ede5b347a7a0bfb5af5dfd9664c839e7fe6bc167",
    ".agents/skills/verify-appshelf/features/on-this-iphone.md": "ba5f438377a87c204c97c221d73c05129d3954dca0d1ab0ba2d3a25d544f8c59",
    ".agents/skills/verify-appshelf/scripts/approved-phone-state.sh": "934abd1aaa7bbef2909505d7352119d7033030791ca4cbc463074de76b15a738",
}
PARSERS = {
    "swift": Parser(Language(tree_sitter_swift.language())),
    "shell": Parser(Language(tree_sitter_bash.language())),
    "yaml": Parser(Language(tree_sitter_yaml.language())),
}


def git(*args):
    return subprocess.run(["git", *args], cwd=ROOT, check=True, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout


def changed_paths(base):
    records = git("diff", "--name-status", "-M", "-z", base).decode(errors="surrogateescape").split("\0")
    paths = {}
    index = 0
    while index < len(records) and records[index]:
        status = records[index]
        index += 1
        count = 2 if status.startswith(("R", "C")) else 1
        names = records[index:index + count]
        index += count
        paths[names[-1]] = names[0] if status.startswith("R") else names[-1]
    for args in (("diff", "--name-only", "-z"), ("diff", "--cached", "--name-only", "-z")):
        for path in git(*args).decode(errors="surrogateescape").split("\0"):
            if path:
                paths.setdefault(path, path)
    for path in git("ls-files", "--others", "--exclude-standard", "-z").decode(errors="surrogateescape").split("\0"):
        if path:
            paths.setdefault(path, path)
    result = {}
    for path, old in paths.items():
        file_path = ROOT / path
        if not file_path.is_file():
            continue
        if path.startswith("scripts/__pycache__/") and file_path.suffix == ".pyc":
            continue
        baseline = LOCAL_UNTRACKED_BASELINE.get(path)
        is_untracked = not git("ls-files", "--", path).strip()
        if is_untracked and baseline and hashlib.sha256(file_path.read_bytes()).hexdigest() == baseline:
            continue
        result[path] = old
    return result


def added_lines(base, path, old_path, current):
    try:
        previous = git("show", f"{base}:{old_path}").decode("utf-8", errors="replace")
    except subprocess.CalledProcessError:
        return set(range(1, current.count("\n") + 2))
    return added_lines_from_text(previous, current)


def added_lines_from_text(previous, current):
    def newline_lines(text):
        parts = text.split("\n")
        return [line + "\n" for line in parts[:-1]] + ([parts[-1]] if parts[-1] else [])

    old_lines = newline_lines(previous)
    new_lines = newline_lines(current)
    added = set()
    for tag, _, _, start, end in difflib.SequenceMatcher(a=old_lines, b=new_lines, autojunk=False).get_opcodes():
        if tag in ("insert", "replace"):
            added.update(range(start + 1, end + 1))
    return added


def python_findings(source):
    findings = []
    try:
        for token in tokenize.tokenize(io.BytesIO(source.encode()).readline):
            if token.type == tokenize.COMMENT:
                findings.append((token.start[0], "comment"))
        tree = ast.parse(source)
    except (tokenize.TokenError, SyntaxError, IndentationError) as error:
        raise ValueError(f"cannot tokenize Python: {error}") from error
    for node in ast.walk(tree):
        if isinstance(node, (ast.Module, ast.ClassDef, ast.FunctionDef, ast.AsyncFunctionDef)):
            body = getattr(node, "body", None)
            if body and isinstance(body[0], ast.Expr) and isinstance(body[0].value, ast.Constant) and isinstance(body[0].value.value, str):
                findings.extend((line, "docstring") for line in range(body[0].lineno, body[0].end_lineno + 1))
    return findings


def tree_findings(source, language):
    tree = PARSERS[language].parse(source.encode())
    findings = []
    stack = [tree.root_node]
    while stack:
        node = stack.pop()
        if node.type in {"comment", "multiline_comment"}:
            first_line = node.start_point.row + 1
            last_line = node.end_point.row + 1
            kind = "syntax directive" if language == "shell" and first_line == 1 and source.startswith("#!") else "comment"
            findings.extend((line, kind) for line in range(first_line, last_line + 1))
        stack.extend(node.children)
    if tree.root_node.has_error:
        raise ValueError(f"cannot parse {language} source")
    return findings


def yaml_findings(source):
    return tree_findings(source, "yaml")


def pbxproj_findings(source):
    findings = set()
    index = 0
    line = 1
    in_string = False
    escaped = False
    in_block_comment = False
    while index < len(source):
        character = source[index]
        following = source[index + 1] if index + 1 < len(source) else ""
        if character == "\n":
            line += 1
            if in_block_comment:
                findings.add(line)
            index += 1
            continue
        if in_block_comment:
            findings.add(line)
            if character == "*" and following == "/":
                in_block_comment = False
                index += 2
            else:
                index += 1
            continue
        if in_string:
            if escaped:
                escaped = False
            elif character == "\\":
                escaped = True
            elif character == '"':
                in_string = False
            index += 1
            continue
        if character == '"':
            in_string = True
            index += 1
            continue
        if character == "/" and following == "/":
            findings.add(line)
            index += 2
            while index < len(source) and source[index] != "\n":
                index += 1
            continue
        if character == "/" and following == "*":
            findings.add(line)
            in_block_comment = True
            index += 2
            continue
        index += 1
    if in_block_comment or in_string or escaped:
        raise ValueError("cannot parse pbxproj comments")
    return [(comment_line, "comment") for comment_line in sorted(findings)]


def findings_for(source, language):
    if language == "python":
        return python_findings(source)
    if language == "pbxproj":
        return pbxproj_findings(source)
    return tree_findings(source, language)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--base", default=os.environ.get("BASE_REF", "origin/main"))
    args = parser.parse_args()
    failures = []
    for path, old_path in changed_paths(args.base).items():
        language = SUPPORTED.get(Path(path).suffix.lower())
        if language is None:
            if Path(path).suffix.lower() in NON_CODE or path in {"AGENTS.md", ".gitignore"}:
                continue
            failures.append(f"{path}: unsupported changed file type")
            continue
        source = (ROOT / path).read_text()
        try:
            findings = findings_for(source, language)
        except ValueError as error:
            failures.append(f"{path}: {error}")
            continue
        changed = added_lines(args.base, path, old_path, source)
        failures.extend(f"{path}:{line}: new {kind}" for line, kind in findings if line in changed)
    if failures:
        print("\n".join(failures), file=sys.stderr)
        return 1
    print("No new comments or docstrings found.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
