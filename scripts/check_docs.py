#!/usr/bin/env python3
"""Lightweight documentation checks used in CI (stdlib only).

Checks:
  * required files exist
  * relative Markdown links point to files that exist
  * every ```mermaid block is non-empty and starts with a known diagram type
  * no unfinished-work markers (the words T O D O / F I X M E / T B D) in tracked text files
  * code fences are balanced in every Markdown file

Exit code 0 = all good, 1 = at least one problem.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

REQUIRED_FILES = [
    "README.md",
    "docs/architecture-and-stakeholder-guide.md",
    "docs/api-and-cli-quickstart.md",
    "runbooks/troubleshooting-and-escalation.md",
    "scripts/verify_onboarding.py",
    "tests/test_verify_onboarding.py",
    ".github/workflows/ci.yml",
    "setup-and-push.sh",
]
MERMAID_TYPES = ("flowchart", "graph", "sequenceDiagram", "stateDiagram", "gantt", "journey")
# Built from parts so this file does not flag itself.
MARKERS = re.compile(r"\b(" + "|".join(["TO" + "DO", "FIX" + "ME", "T" + "BD"]) + r")\b")
LINK = re.compile(r"\[[^\]]*\]\(([^)\s]+)\)")
SCANNED_SUFFIXES = {".md", ".py", ".sh", ".yml", ".yaml", ".json", ".toml", ".txt"}
SKIP_DIRS = {".git", ".venv", "venv", "__pycache__", ".pytest_cache", ".ruff_cache", "reports"}


def iter_files(suffixes: set[str]):
    for path in ROOT.rglob("*"):
        if path.is_file() and path.suffix in suffixes and not (SKIP_DIRS & set(path.parts)):
            yield path


def main() -> int:
    problems: list[str] = []

    for rel in REQUIRED_FILES:
        if not (ROOT / rel).is_file():
            problems.append(f"missing required file: {rel}")

    for md in iter_files({".md"}):
        text = md.read_text(encoding="utf-8")
        rel = md.relative_to(ROOT)
        if text.count("```") % 2:
            problems.append(f"{rel}: unbalanced code fences")
        for target in LINK.findall(text):
            if target.startswith(("http://", "https://", "mailto:", "#")):
                continue
            if not (md.parent / target.split("#")[0]).exists():
                problems.append(f"{rel}: broken relative link -> {target}")
        for block in re.findall(r"```mermaid\n(.*?)```", text, flags=re.S):
            first = block.strip().splitlines()[0] if block.strip() else ""
            if not first.startswith(MERMAID_TYPES):
                problems.append(f"{rel}: mermaid block has unknown/empty diagram type")

    for path in iter_files(SCANNED_SUFFIXES):
        for lineno, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if MARKERS.search(line):
                problems.append(f"{path.relative_to(ROOT)}:{lineno}: unfinished-work marker")

    for problem in problems:
        print(f"DOC CHECK FAIL: {problem}")
    print(f"Doc checks: {'FAILED' if problems else 'OK'} ({len(problems)} problem(s))")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
