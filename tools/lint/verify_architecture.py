#!/usr/bin/env python3
"""Focal repository architecture & hygiene gate."""

import os
import re
import subprocess
import sys
from pathlib import Path
from typing import List, Optional, Set, Tuple

REPO_ROOT = Path(__file__).resolve().parents[2]
ALLOWED_ROOT_ENTRIES: Set[str] = {
    ".git",
    ".gitattributes",
    ".github",
    ".gitignore",
    "CHARTER.md",
    "README.md",
    "ais",
    "modules",
    "tools",
    "ops",
}
GOVERNED_DOMAINS: Tuple[str, ...] = ("ais", "modules", "tools", "ops")
IGNORED_DIRS: Set[str] = {
    ".git",
    ".worktrees",
    ".build",
    ".swiftpm",
    ".generated",
    "__pycache__",
    "DerivedData",
}
MAX_EFFECTIVE_LINES = 250

CORE_FORBIDDEN_IMPORTS: Set[str] = {
    "SwiftUI",
    "AppKit",
    "UIKit",
    "CoreHaptics",
    "FocalDesign",
    "FocalMac",
    "FocaliOS",
    "DonutRuntime",
    "DonutContext",
    "DonutUI",
    "DonutKit",
}
DOMAIN_FORBIDDEN_IMPORTS: Set[str] = {
    "SQLite3",
    "FocalCodec",
    "FocalStore",
    "FocalSync",
    "FocalGit",
    "FocalAI",
}
DESIGN_FORBIDDEN_IMPORTS: Set[str] = {
    "SQLite3",
    "FocalMac",
    "FocaliOS",
    "DonutRuntime",
    "DonutContext",
    "DonutUI",
    "DonutKit",
}
BRIDGE_ALLOWED_IMPORTS: Set[str] = {
    "Foundation",
    "CryptoKit",
    "SQLite3",
    "FocalCore",
    "MTableKernel",
}
BRIDGE_FORBIDDEN_IMPORTS: Set[str] = {
    "AppKit",
    "UIKit",
    "SwiftUI",
    "MTableSurface",
    "MTableMacWorkbench",
}
IMPORT_RE = re.compile(r"^\s*(?:@testable\s+)?import\s+(?:[a-z]+\s+)?([A-Za-z_][A-Za-z0-9_]*)")
LEGACY_FORBIDDEN_DIRS: Tuple[str, ...] = (
    "modules/apps/mac/smart-grid",
    "modules/core/store",
    "modules/core/git",
)
LEGACY_FORBIDDEN_SYMBOLS: Tuple[str, ...] = (
    "FocalStore",
    "FocalTaskStore",
    "FocalGitBridge",
    "GitProcessRunner",
    "SmartGrid",
    "NSOutlineView",
)
LEGACY_SYMBOL_RE = re.compile(r"\b(" + "|".join(LEGACY_FORBIDDEN_SYMBOLS) + r")\b")
COMMENT_OR_STRING_RE = re.compile(
    r'("""[\s\S]*?"""|"(?:\\.|[^"\\])*")|(//[^\n]*|/\*[\s\S]*?\*/)'
)


def count_effective_swift_lines(text: str) -> Tuple[int, int]:
    """Count effective Swift lines (excluding blank and pure comment lines) and total lines."""
    lines = text.splitlines()
    effective = 0
    in_block_comment = False

    for raw in lines:
        s = raw.strip()
        if not s:
            continue

        if in_block_comment:
            end_idx = s.find("*/")
            if end_idx == -1:
                continue
            in_block_comment = False
            remainder = s[end_idx + 2 :].strip()
            if not remainder or remainder.startswith("//"):
                continue
            s = remainder

        while "/*" in s:
            start_idx = s.find("/*")
            end_idx = s.find("*/", start_idx + 2)
            if end_idx != -1:
                s = (s[:start_idx] + " " + s[end_idx + 2 :]).strip()
            else:
                s = s[:start_idx].strip()
                in_block_comment = True
                break

        if not s or s.startswith("//"):
            continue
        effective += 1

    return effective, len(lines)


def strip_swift_comments(text: str) -> str:
    def _repl(match: re.Match[str]) -> str:
        if match.group(1) is not None:
            return match.group(1)
        return "\n" * match.group(2).count("\n")

    return COMMENT_OR_STRING_RE.sub(_repl, text)


def check_root_cleanliness(violations: List[str]) -> None:
    entries = {p.name for p in REPO_ROOT.iterdir() if p.name not in {".DS_Store", ".worktrees"}}
    unexpected = sorted(entries - ALLOWED_ROOT_ENTRIES)
    for item in unexpected:
        violations.append(f"[ROOT] Disallowed top-level entry: {item}")

    for required in ("CHARTER.md", "README.md", ".gitignore", "ais", "modules", "tools", "ops"):
        if required not in entries:
            violations.append(f"[ROOT] Missing required entry: {required}")


def check_hygiene_and_empty_dirs(violations: List[str]) -> None:
    if (REPO_ROOT / ".git").exists():
        res = subprocess.run(
            ["git", "-C", str(REPO_ROOT), "ls-files"],
            capture_output=True,
            text=True,
            check=False,
        )
        if res.returncode == 0:
            for tracked in res.stdout.splitlines():
                if Path(tracked).name == ".DS_Store":
                    violations.append(f"[HYGIENE] Tracked .DS_Store file in git: {tracked}")

    for root, dirs, files in os.walk(REPO_ROOT):
        dirs[:] = [d for d in dirs if d not in IGNORED_DIRS]
        rel_root = Path(root).relative_to(REPO_ROOT)
        meaningful_files = [f for f in files if f != ".DS_Store"]

        if rel_root != Path(".") and rel_root.parts[0] in GOVERNED_DOMAINS:
            if not dirs and not meaningful_files:
                violations.append(f"[EMPTY_DIR] Empty governed directory not allowed: {rel_root}")


def check_legacy_retired_dirs(violations: List[str]) -> None:
    for rel_dir in LEGACY_FORBIDDEN_DIRS:
        if (REPO_ROOT / rel_dir).exists():
            violations.append(f"[LEGACY_DIR] Retired v3 directory must not exist: {rel_dir}")


def check_legacy_symbols(rel: Path, content: str, violations: List[str]) -> None:
    code_only = strip_swift_comments(content)
    for idx, line in enumerate(code_only.splitlines(), start=1):
        match = LEGACY_SYMBOL_RE.search(line)
        if match:
            violations.append(
                f"[LEGACY_SYMBOL] {rel}:{idx} references retired symbol '{match.group(1)}'"
            )


def check_swift_files(violations: List[str]) -> Tuple[int, int]:
    modules_dir = REPO_ROOT / "modules"
    checked = 0
    max_effective_seen = 0

    for root, dirs, files in os.walk(modules_dir):
        dirs[:] = [d for d in dirs if d not in IGNORED_DIRS]
        for fname in sorted(files):
            if not fname.endswith(".swift"):
                continue
            fpath = Path(root) / fname
            rel = fpath.relative_to(REPO_ROOT)
            content = fpath.read_text(encoding="utf-8")
            check_legacy_symbols(rel, content, violations)
            if rel == Path("modules/Package.swift"):
                continue

            checked += 1
            effective, total = count_effective_swift_lines(content)
            if effective > max_effective_seen:
                max_effective_seen = effective
            if effective > MAX_EFFECTIVE_LINES:
                violations.append(
                    f"[LINES] {rel} has {effective} effective lines (physical: {total}, max: {MAX_EFFECTIVE_LINES})"
                )

            rel_parts = rel.parts
            forbidden: Set[str] = set()
            allowed: Optional[Set[str]] = None
            if len(rel_parts) >= 2 and rel_parts[1] == "core":
                forbidden |= CORE_FORBIDDEN_IMPORTS
                if len(rel_parts) >= 3 and rel_parts[2] == "domain":
                    forbidden |= DOMAIN_FORBIDDEN_IMPORTS
            elif len(rel_parts) >= 2 and rel_parts[1] == "design":
                forbidden |= DESIGN_FORBIDDEN_IMPORTS
            elif len(rel_parts) >= 2 and rel_parts[1] == "bridge":
                forbidden |= BRIDGE_FORBIDDEN_IMPORTS
                allowed = BRIDGE_ALLOWED_IMPORTS

            if forbidden or allowed is not None:
                for idx, line in enumerate(content.splitlines(), start=1):
                    match = IMPORT_RE.match(line)
                    if not match:
                        continue
                    mod = match.group(1)
                    if mod in forbidden:
                        violations.append(
                            f"[IMPORT] {rel}:{idx} imports forbidden module '{mod}'"
                        )
                    elif allowed is not None and mod not in allowed:
                        violations.append(
                            f"[IMPORT] {rel}:{idx} imports disallowed bridge module '{mod}' "
                            f"(allowed: {', '.join(sorted(allowed))})"
                        )

    return checked, max_effective_seen


def check_zero_spm_deps(violations: List[str]) -> None:
    pkg_file = REPO_ROOT / "modules" / "Package.swift"
    if not pkg_file.exists():
        violations.append("[SPM] Missing modules/Package.swift")
        return

    cleaned = strip_swift_comments(pkg_file.read_text(encoding="utf-8"))
    if re.search(r"\.package\s*\(", cleaned):
        violations.append("[SPM] modules/Package.swift must not declare third-party .package(...) dependencies")


def main() -> int:
    violations: List[str] = []
    check_root_cleanliness(violations)
    check_hygiene_and_empty_dirs(violations)
    check_legacy_retired_dirs(violations)
    checked_swift, max_effective = check_swift_files(violations)
    check_zero_spm_deps(violations)

    if violations:
        print("Focal architecture gate FAILED:")
        for v in violations:
            print(f"  - {v}")
        return 1

    print(
        f"Focal architecture gate PASSED "
        f"(swift_files={checked_swift}, max_effective_lines={max_effective}/{MAX_EFFECTIVE_LINES})."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
