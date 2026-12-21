#!/usr/bin/env python3
"""Deterministic 10,000-line Focal Markdown benchmark corpus generator."""

import argparse
from pathlib import Path

ALPHABET = "0123456789abcdefghjkmnpqrstvwxyz"
STATES = ("[ ]", "[-]", "[!]", "[x]", "[~]")
PRIORITIES = ("!p0", "!p1", "!p2", "!p3")
MODULES = ("domain", "codec", "store", "sync", "git", "ai", "ui")


def encode_anchor(index: int) -> str:
    chars = []
    n = index
    for _ in range(6):
        chars.append(ALPHABET[n & 31])
        n >>= 5
    return "".join(reversed(chars))


def build_lines(total_lines: int) -> list[str]:
    lines = [
        "---",
        "title: Focal 10k Benchmark Corpus",
        "area: bench",
        "---",
        "",
    ]
    task_idx = 0
    section_idx = 0
    while len(lines) < total_lines:
        if (len(lines) - 5) % 200 == 0:
            section_idx += 1
            lines.append(f"## Section {section_idx}")
            continue

        state = STATES[task_idx % len(STATES)]
        prio = PRIORITIES[task_idx % len(PRIORITIES)]
        mod = MODULES[task_idx % len(MODULES)]
        indent = "  " if (task_idx % 4 == 1 or task_idx % 4 == 2) else ""
        anchor = encode_anchor(task_idx + 1)
        due = f"2026-12-{(task_idx % 28) + 1:02d}"
        est = ((task_idx % 6) + 1) * 15
        act = est if state == "[x]" else (est // 2 if state == "[-]" else 0)
        tag = "@local" if task_idx % 50 == 0 else f"@tag{task_idx % 12}"
        lines.append(
            f"{indent}- {state} Synthetic task #{task_idx} {prio} {tag} "
            f"due:{due} est:{est}m act:{act}m [module:: {mod}] ^{anchor}"
        )
        task_idx += 1
    return lines[:total_lines]


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate a deterministic Focal benchmark Markdown file.")
    parser.add_argument("--lines", type=int, default=10_000, help="Total line count (default: 10000)")
    parser.add_argument("--output", type=Path, required=True, help="Output Markdown path")
    args = parser.parse_args()

    args.output.parent.mkdir(parents=True, exist_ok=True)
    content = "\n".join(build_lines(args.lines)) + "\n"
    args.output.write_bytes(content.encode("utf-8"))
    print(f"Generated {args.lines} lines -> {args.output} ({len(content)} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
