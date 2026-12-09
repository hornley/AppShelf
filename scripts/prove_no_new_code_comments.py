import importlib.util
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parent.parent
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("comment_gate", ROOT / "scripts/check_no_new_code_comments.py")
gate = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = gate
spec.loader.exec_module(gate)

cases = {
    "python": ('value = "https://example.test/#fragment"\n', '## added comment\n'),
    "swift": ('let value = "https://example.test/#fragment"\n', '// added comment\n'),
    "shell": ('printf "https://example.test/#fragment"\n', '$(echo "quoted"; # actual nested comment\n true)\n'),
    "yaml": ('value: "https://example.test/#fragment"\n', "value: O'Brien # added comment\n"),
}

for language, (safe, bad) in cases.items():
    assert not gate.findings_for(safe, language), (language, "string/URL false positive")
    bad_findings = gate.findings_for(bad, language)
    assert bad_findings, (language, "comment was missed")
    assert any(line in gate.added_lines_from_text("", bad) for line, _ in bad_findings), (language, "new-file comment was not rejected")

swift_multiline = "let value = 1 /* block comment */\n/** documentation */\n"
assert {kind for _, kind in gate.findings_for(swift_multiline, "swift")} == {"comment"}
shell_edge = "value=$(printf '%s' \"# string\"; # nested comment\n true)\ntext='first\n# still string\nlast'\ncat <<'EOF'\n# heredoc text\nEOF\n"
shell_findings = gate.findings_for(shell_edge, "shell")
assert len(shell_findings) == 1, shell_findings
new_shebang = gate.findings_for("#!/usr/bin/env bash\nprintf 'ready'\n", "shell")
assert new_shebang == [(1, "syntax directive")], new_shebang
yaml_edge = "value: O'Brien # real comment\nblock: | # marker comment\n  # block content\nplain: this # trailing comment\n"
assert len(gate.findings_for(yaml_edge, "yaml")) == 3
python_docstring = '"""Module documentation."""\n\ndef function():\n    """Function documentation."""\n    return "https://example.test/#fragment"\n'
python_findings = gate.findings_for(python_docstring, "python")
assert python_findings == [(1, "docstring"), (4, "docstring")], python_findings
unicode_previous = "value = 'before\u2028after'; pass\n"
unicode_current = "value = 'before\u2028after'; # forbidden\n"
unicode_added = gate.added_lines_from_text(unicode_previous, unicode_current)
assert (1, "comment") in gate.findings_for(unicode_current, "python")
assert 1 in unicode_added, unicode_added


def run(*args, cwd, check=True):
    return subprocess.run(args, cwd=cwd, check=check, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)


def make_repo(root):
    run("git", "init", "-q", cwd=root)
    run("git", "config", "user.email", "proof@example.test", cwd=root)
    run("git", "config", "user.name", "Comment Gate Proof", cwd=root)
    scripts = root / "scripts"
    scripts.mkdir()
    shutil.copy2(ROOT / "scripts/check_no_new_code_comments.py", scripts)


def commit_base(root, files):
    for name, source in files.items():
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(source)
    run("git", "add", "-A", cwd=root)
    run("git", "commit", "-qm", "base", cwd=root)


def gate_run(root, expected, label, base="HEAD"):
    result = run(sys.executable, "scripts/check_no_new_code_comments.py", "--base", base, cwd=root, check=False)
    assert result.returncode == expected, (label, result.returncode, result.stdout, result.stderr)
    return result


with tempfile.TemporaryDirectory(prefix="comment-gate-proof-") as temporary:
    temp_root = Path(temporary)
    additions = temp_root / "additions"
    additions.mkdir()
    make_repo(additions)
    commit_base(additions, {"README.md": "proof fixture\n"})
    (additions / "new.py").write_text('"""New module documentation."""\n')
    gate_run(additions, 1, "untracked Python docstring")

    renamed = temp_root / "renamed"
    renamed.mkdir()
    make_repo(renamed)
    commit_base(renamed, {"old.swift": "// legacy comment\nlet value = 1\n"})
    run("git", "mv", "old.swift", "new.swift", cwd=renamed)
    (renamed / "new.swift").write_text("// legacy comment\nlet value = 1\nlet added = 2\n")
    gate_run(renamed, 0, "rename preserving legacy comment")
    (renamed / "new.swift").write_text("// legacy comment\nlet value = 1\n// new comment\n")
    gate_run(renamed, 1, "rename with added comment")

    multiline = temp_root / "multiline"
    multiline.mkdir()
    make_repo(multiline)
    commit_base(multiline, {"legacy.swift": "/* legacy first line\n legacy second line */\nlet value = 1\n"})
    (multiline / "legacy.swift").write_text("/* legacy first line\n// forbidden added line\n legacy second line */\nlet value = 1\n")
    gate_run(multiline, 1, "added line inside legacy multiline Swift comment")

    generated = temp_root / "generated"
    generated.mkdir()
    make_repo(generated)
    commit_base(generated, {"README.md": "proof fixture\n"})
    generated_path = generated / "Generated/Model.swift"
    generated_path.parent.mkdir()
    generated_path.write_text("/* generated comment */\nstruct Model {}\n")
    gate_run(generated, 1, "untracked generated source")

    syntax = temp_root / "syntax"
    syntax.mkdir()
    make_repo(syntax)
    commit_base(syntax, {"README.md": "proof fixture\n"})
    (syntax / "new.sh").write_text("#!/usr/bin/env bash\nprintf 'ready'\n")
    result = gate_run(syntax, 1, "new shell shebang")
    assert "syntax directive" in result.stderr, result.stderr

    tracked_baseline = temp_root / "tracked-baseline"
    tracked_baseline.mkdir()
    make_repo(tracked_baseline)
    commit_base(tracked_baseline, {"README.md": "proof fixture\n"})
    baseline_source = "#!/usr/bin/env bash\nprintf 'approved fixture state\\n'\n"
    tracked_path = tracked_baseline / "approved-phone-state.sh"
    tracked_path.write_text(baseline_source)
    run("git", "add", "approved-phone-state.sh", cwd=tracked_baseline)
    run("git", "commit", "-qm", "tracked baseline content", cwd=tracked_baseline)
    tracked_base = run("git", "rev-parse", "HEAD", cwd=tracked_baseline).stdout.strip()
    baseline_destination = ".agents/skills/verify-appshelf/scripts/approved-phone-state.sh"
    (tracked_baseline / baseline_destination).parent.mkdir(parents=True)
    run("git", "mv", "approved-phone-state.sh", baseline_destination, cwd=tracked_baseline)
    run("git", "commit", "-qm", "tracked rename", cwd=tracked_baseline)
    assert run("git", "ls-files", "--", baseline_destination, cwd=tracked_baseline).stdout.strip() == baseline_destination
    gate_root = gate.ROOT
    gate.ROOT = tracked_baseline
    assert gate.changed_paths(tracked_base)[baseline_destination] == "approved-phone-state.sh"
    gate_run(tracked_baseline, 0, "tracked rename matching local untracked baseline remains tracked", tracked_base)
    tracked_destination = tracked_baseline / baseline_destination
    tracked_destination.write_text(tracked_destination.read_text() + "# proof comment\n")
    assert gate.changed_paths(tracked_base)[baseline_destination] == "approved-phone-state.sh"
    gate_run(tracked_baseline, 1, "tracked baseline content with added comment", tracked_base)
    gate.ROOT = gate_root

print("Comment-gate proof passed: Python, Swift, shell, YAML, docstrings, multiline comments, strings/URLs, shell substitutions and heredocs, YAML scalars, shebangs, additions, renames, generated sources, and legacy-comment preservation.")
