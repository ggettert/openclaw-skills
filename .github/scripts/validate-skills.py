#!/usr/bin/env python3
"""validate-skills.py — CI validation for AgentSkills in this repo.

Checks every direct child directory of the repo root that contains a SKILL.md for:
  1. YAML frontmatter presence and parseability
  2. Required fields: name, description
  3. Description length <= 160 bytes
  4. Shell syntax (bash -n) on every *.sh
  5. Python syntax (py_compile) on every *.py
  6. No double-quoted inline Python (python3 -c "...") in skill files
     (Single-quoted inline Python is acceptable per repo convention)

Exit 0 on pass, exit 1 on any failure.
"""
from __future__ import annotations

import re
import subprocess
import sys
import py_compile
from pathlib import Path

ROOT = Path(__file__).parent.parent.parent  # repo root


# ---------------------------------------------------------------------------
# Frontmatter parser (no external deps — handles simple YAML only)
# ---------------------------------------------------------------------------

def parse_frontmatter(text: str) -> "dict[str, str] | None":
    """Return key→value dict from YAML frontmatter, or None if not found.

    Handles:
    - Simple scalar:  key: value
    - Quoted scalar:  key: "value" or key: 'value'
    - Block scalars:  key: >   or  key: |  (folded/literal; collects indented lines)

    Note: block scalar detection matches the literal YAML characters ``>`` / ``|``
    (and their chomp/clip variants) as they appear in raw file content.  HTML
    entity encoding (e.g. ``&gt;``) is never produced by raw YAML on disk and
    is not handled here.
    """
    if not text.startswith("---"):
        return None
    end = text.find("\n---", 3)
    if end == -1:
        return None
    yaml_block = text[3:end]
    result: dict[str, str] = {}
    lines = yaml_block.splitlines()
    i = 0
    while i < len(lines):
        line = lines[i]
        m = re.match(r'^([A-Za-z_][\w-]*):\s*(.*)', line)
        if m:
            key = m.group(1)
            raw = m.group(2).strip()
            if raw in (">", "|", ">-", "|-", ">+", "|+"):
                # Block scalar: collect following indented lines
                block_lines = []
                i += 1
                while i < len(lines) and (lines[i].startswith(" ") or lines[i].startswith("\t")):
                    block_lines.append(lines[i].strip())
                    i += 1
                val = " ".join(block_lines)
                result[key] = val
                continue
            else:
                # Strip surrounding quotes
                if len(raw) >= 2 and (
                    (raw[0] == '"' and raw[-1] == '"') or
                    (raw[0] == "'" and raw[-1] == "'")
                ):
                    raw = raw[1:-1]
                result[key] = raw
        i += 1
    return result


# ---------------------------------------------------------------------------
# Validators
# ---------------------------------------------------------------------------

def check_skill_md(skill_dir: Path, errors: list) -> "dict[str, str] | None":
    skill_md = skill_dir / "SKILL.md"
    try:
        text = skill_md.read_text(encoding="utf-8")
    except OSError as e:
        errors.append(f"{skill_dir.name}: cannot read SKILL.md: {e}")
        return None

    fm = parse_frontmatter(text)
    if fm is None:
        errors.append(f"{skill_dir.name}: SKILL.md is missing YAML frontmatter")
        return None

    for field in ("name", "description"):
        if field not in fm or not fm[field]:
            errors.append(f"{skill_dir.name}: SKILL.md frontmatter missing '{field}'")

    if "description" in fm:
        desc_bytes = len(fm["description"].encode("utf-8"))
        if desc_bytes > 160:
            errors.append(
                f"{skill_dir.name}: description is {desc_bytes} bytes (limit 160); "
                f"truncated: {fm['description'][:100]!r}..."
            )

    return fm


def check_shell_scripts(skill_dir: Path, errors: list) -> None:
    for sh in sorted(skill_dir.rglob("*.sh")):
        rel = sh.relative_to(ROOT)
        result = subprocess.run(
            ["bash", "-n", str(sh)],
            capture_output=True, text=True
        )
        if result.returncode != 0:
            errors.append(
                f"{rel}: bash -n failed:\n    {result.stderr.strip()}"
            )
        else:
            print(f"  \u2713 bash -n {rel}")


def check_python_files(skill_dir: Path, errors: list) -> None:
    for pyf in sorted(skill_dir.rglob("*.py")):
        rel = pyf.relative_to(ROOT)
        try:
            py_compile.compile(str(pyf), doraise=True)
            print(f"  \u2713 py_compile {rel}")
        except py_compile.PyCompileError as e:
            errors.append(f"{rel}: Python syntax error: {e}")


def check_no_double_quoted_inline_python(skill_dir: Path, errors: list) -> None:
    """Flag double-quoted inline Python: python3 -c "...".

    Single-quoted inline Python (python3 -c '...') is the accepted form in
    this repo (used extensively in aws-ecs-monitor shell scripts).  The repo
    convention bans only the double-quoted variant, which is harder to audit.
    """
    # Matches: python3 -c "
    pattern = re.compile(r'python3\s+-c\s+"')
    for f in sorted(skill_dir.rglob("*")):
        if not f.is_file():
            continue
        try:
            text = f.read_text(encoding="utf-8", errors="strict")
        except (UnicodeDecodeError, OSError):
            continue
        for i, line in enumerate(text.splitlines(), 1):
            if pattern.search(line):
                rel = f.relative_to(ROOT)
                errors.append(
                    f"{rel}:{i}: double-quoted inline Python (python3 -c \"...\") "
                    "detected — use a .py file or single-quoted form"
                )


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

def find_skill_dirs() -> list:
    dirs = []
    for entry in sorted(ROOT.iterdir()):
        if (entry.is_dir() and not entry.name.startswith(".")
                and (entry / "SKILL.md").exists()):
            dirs.append(entry)
    return dirs


def main() -> int:
    skill_dirs = find_skill_dirs()
    if not skill_dirs:
        print("\u26a0\ufe0f  No skill directories found (looking for dirs with SKILL.md)")
        return 1

    print(f"Found {len(skill_dirs)} skill(s): {[d.name for d in skill_dirs]}\n")

    all_errors: list = []

    for skill_dir in skill_dirs:
        errors: list = []
        print(f"\u2500\u2500 {skill_dir.name} \u2500\u2500")

        fm = check_skill_md(skill_dir, errors)
        if fm:
            desc_bytes = len(fm.get("description", "").encode("utf-8"))
            print(f"  \u2713 SKILL.md frontmatter: name={fm.get('name')!r}, "
                  f"description={desc_bytes}B")

        check_shell_scripts(skill_dir, errors)
        check_python_files(skill_dir, errors)
        check_no_double_quoted_inline_python(skill_dir, errors)

        if errors:
            for err in errors:
                print(f"  \u2717 {err}", file=sys.stderr)
            all_errors.extend(errors)
        else:
            print(f"  \u2713 all checks passed\n")

    if all_errors:
        print(f"\n{'=' * 60}", file=sys.stderr)
        print(f"FAILED: {len(all_errors)} error(s):", file=sys.stderr)
        for err in all_errors:
            print(f"  \u2022 {err}", file=sys.stderr)
        return 1

    print(f"\n\u2705 All {len(skill_dirs)} skill(s) passed validation.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
