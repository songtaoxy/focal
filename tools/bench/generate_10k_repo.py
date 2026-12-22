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


def generate_path_c_repo(output_dir: Path, total_tasks: int) -> None:
    """Generate a deterministic Path C repository (1 task per .md + hierarchical projects)."""
    projects = [
        "areas/work/focal/core",
        "areas/work/focal/codec",
        "areas/work/focal/sync-engine",
        "areas/personal/health",
    ]
    for proj in projects:
        proj_dir = output_dir / proj
        proj_dir.mkdir(parents=True, exist_ok=True)
        meta = f"---\ntitle: {proj.split('/')[-1]}\nstatus: active\norder: a0\n---\n"
        (proj_dir / "_project.md").write_text(meta, encoding="utf-8")

    (output_dir / "inbox").mkdir(parents=True, exist_ok=True)
    status_names = ("todo", "doing", "blocked", "done", "canceled")
    last_root: dict[str, str] = {}

    for idx in range(total_tasks):
        proj = projects[idx % len(projects)]
        anchor = encode_anchor(idx + 1)
        state = status_names[idx % len(status_names)]
        prio = f"p{idx % 4}"
        mod = MODULES[idx % len(MODULES)]
        due = f"2026-12-{(idx % 28) + 1:02d}"
        est = ((idx % 6) + 1) * 15
        act = est if state == "done" else (est // 2 if state == "doing" else 0)
        parent_line = ""
        if idx % 4 in (1, 2) and proj in last_root:
            parent_line = f"parent: {last_root[proj]}\n"
        else:
            last_root[proj] = anchor
        tag = f"tag{idx % 12}"
        private_line = "private: true\n" if idx % 50 == 0 else ""
        content = (
            f"---\n"
            f"id: {anchor}\n"
            f"title: Synthetic task {idx}\n"
            f"status: {state}\n"
            f"{parent_line}"
            f"section: Section {(idx // 200) + 1}\n"
            f"order: {(idx + 1) * 1000}\n"
            f"priority: {prio}\n"
            f"tags: [{tag}]\n"
            f"{private_line}"
            f"due: {due}\n"
            f"est: {est}\n"
            f"act: {act}\n"
            f"custom:\n"
            f"  module: {mod}\n"
            f"---\n\n"
            f"Notes for synthetic task {idx}.\n"
        )
        (output_dir / proj / f"synthetic-task-{idx}--{anchor}.md").write_text(content, encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate a deterministic Focal benchmark corpus.")
    parser.add_argument("--lines", type=int, default=10_000, help="Total line or task count (default: 10000)")
    parser.add_argument("--output", type=Path, required=True, help="Output Markdown path or Path C directory")
    parser.add_argument("--path-c", action="store_true", help="Generate Path C one-task-per-.md repository")
    args = parser.parse_args()

    if args.path_c:
        generate_path_c_repo(args.output, args.lines)
        print(f"Generated Path C repo with {args.lines} tasks -> {args.output}")
        return 0

    args.output.parent.mkdir(parents=True, exist_ok=True)
    content = "\n".join(build_lines(args.lines)) + "\n"
    args.output.write_bytes(content.encode("utf-8"))
    print(f"Generated {args.lines} lines -> {args.output} ({len(content)} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
