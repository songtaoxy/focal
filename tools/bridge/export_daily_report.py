#!/usr/bin/env python3
"""Zero-dependency CLI exporting Focal daily reports from local Markdown repos (CHARTER §4)."""

from __future__ import annotations

import argparse
import datetime as dt
import json
import re
import sys
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Dict, List, Optional, Tuple

STATE_MAP: Dict[str, str] = {
    " ": "todo",
    "-": "doing",
    "!": "blocked",
    "x": "done",
    "~": "canceled",
}

TASK_LINE_RE = re.compile(r"^(?P<indent> *)- \[(?P<state>[ \-!x~])\] (?P<body>.*)$")
ANCHOR_RE = re.compile(r"\s+\^(?P<anchor>[0-9a-hjkmnp-tv-z]{6})$")
PRIORITY_RE = re.compile(r"(?<!\S)!p([0-3])(?!\S)")
TAG_RE = re.compile(r"(?<!\S)@([A-Za-z0-9_\-/\u4e00-\u9fff]+)")
PRIVACY_RE = re.compile(r"(?<!\S)(#private|@local)(?!\S)", re.IGNORECASE)
KV_FIELD_RE = re.compile(r"(?<!\S)(due|sched|done|remind|est|act|rec):([^\s]+)")
DYNAMIC_COL_RE = re.compile(r"\[([A-Za-z0-9_\-\u4e00-\u9fff]+)::\s*([^\]]*)\]")
MINUTES_RE = re.compile(r"^(?:(\d+)h)?(?:(\d+)m?)?$")


@dataclass
class TaskEntry:
    anchor_id: Optional[str]
    status: str
    title: str
    project_path: str
    section: str
    line_number: int
    indent_level: int
    priority: Optional[str] = None
    tags: List[str] = field(default_factory=list)
    is_private: bool = False
    due: Optional[str] = None
    sched: Optional[str] = None
    done: Optional[str] = None
    remind: Optional[str] = None
    rec: Optional[str] = None
    est_minutes: int = 0
    act_minutes: int = 0
    columns: Dict[str, str] = field(default_factory=dict)
    notes: List[str] = field(default_factory=list)
    is_leaf: bool = True


def parse_minutes(raw: str) -> int:
    text = raw.strip().lower()
    if not text:
        return 0
    if text.isdigit():
        return int(text)
    match = MINUTES_RE.match(text)
    if not match or (not match.group(1) and not match.group(2)):
        return 0
    hours = int(match.group(1) or 0)
    minutes = int(match.group(2) or 0)
    return hours * 60 + minutes


def extract_date_prefix(raw: Optional[str]) -> Optional[str]:
    if not raw or len(raw) < 10:
        return None
    candidate = raw[:10]
    try:
        dt.date.fromisoformat(candidate)
        return candidate
    except ValueError:
        return None


def parse_markdown_file(path: Path, repo_root: Path) -> List[TaskEntry]:
    rel_path = path.relative_to(repo_root).as_posix()
    text = path.read_text(encoding="utf-8")
    lines = text.splitlines()
    entries: List[TaskEntry] = []
    in_frontmatter = False
    section = ""
    current_task: Optional[TaskEntry] = None

    for idx, line in enumerate(lines, start=1):
        if idx == 1 and line.strip() == "---":
            in_frontmatter = True
            continue
        if in_frontmatter:
            if line.strip() == "---":
                in_frontmatter = False
            continue

        stripped = line.strip()
        if stripped.startswith("## "):
            section = stripped[3:].strip()
            current_task = None
            continue

        task_match = TASK_LINE_RE.match(line)
        if task_match:
            indent_spaces = len(task_match.group("indent"))
            indent_level = indent_spaces // 2
            status = STATE_MAP[task_match.group("state")]
            body = task_match.group("body").rstrip()

            anchor_id: Optional[str] = None
            anchor_match = ANCHOR_RE.search(body)
            if anchor_match:
                anchor_id = anchor_match.group("anchor")
                body = body[: anchor_match.start()].rstrip()

            priority_match = PRIORITY_RE.search(body)
            priority = f"p{priority_match.group(1)}" if priority_match else None
            is_private = bool(PRIVACY_RE.search(body))
            tags = [t for t in TAG_RE.findall(body) if t.lower() != "local"]

            kv: Dict[str, str] = {}
            for key, value in KV_FIELD_RE.findall(body):
                kv[key] = value

            columns = {k.strip(): v.strip() for k, v in DYNAMIC_COL_RE.findall(body)}

            clean_title = DYNAMIC_COL_RE.sub("", body)
            clean_title = KV_FIELD_RE.sub("", clean_title)
            clean_title = PRIORITY_RE.sub("", clean_title)
            clean_title = PRIVACY_RE.sub("", clean_title)
            clean_title = TAG_RE.sub("", clean_title)
            clean_title = re.sub(r"\s+", " ", clean_title).strip()

            entry = TaskEntry(
                anchor_id=anchor_id,
                status=status,
                title=clean_title or body,
                project_path=rel_path,
                section=section,
                line_number=idx,
                indent_level=indent_level,
                priority=priority,
                tags=sorted(set(tags)),
                is_private=is_private,
                due=kv.get("due"),
                sched=kv.get("sched"),
                done=kv.get("done"),
                remind=kv.get("remind"),
                rec=kv.get("rec"),
                est_minutes=parse_minutes(kv.get("est", "")),
                act_minutes=parse_minutes(kv.get("act", "")),
                columns=columns,
            )
            entries.append(entry)
            current_task = entry
            continue

        if current_task is not None and stripped.startswith("> "):
            current_task.notes.append(stripped[2:].strip())
        elif not stripped:
            current_task = None

    for i, entry in enumerate(entries):
        if i + 1 < len(entries) and entries[i + 1].section == entry.section:
            if entries[i + 1].indent_level > entry.indent_level:
                entry.is_leaf = False

    return entries


def collect_repo_tasks(repo_root: Path, exclude_private: bool) -> Tuple[List[TaskEntry], List[str]]:
    tasks: List[TaskEntry] = []
    scanned_files: List[str] = []
    for folder in ("areas", "archive"):
        target = repo_root / folder
        if not target.exists():
            continue
        for md_file in sorted(target.rglob("*.md")):
            if any(part.startswith(".") for part in md_file.relative_to(repo_root).parts):
                continue
            scanned_files.append(md_file.relative_to(repo_root).as_posix())
            parsed = parse_markdown_file(md_file, repo_root)
            if exclude_private:
                parsed = [t for t in parsed if not t.is_private]
            tasks.extend(parsed)
    return tasks, scanned_files


def build_report(repo_root: Path, report_date: str, exclude_private: bool) -> Dict[str, object]:
    tasks, scanned_files = collect_repo_tasks(repo_root, exclude_private=exclude_private)
    done_today: List[TaskEntry] = []
    canceled_today: List[TaskEntry] = []
    doing_now: List[TaskEntry] = []
    blocked_now: List[TaskEntry] = []
    due_or_overdue: List[TaskEntry] = []

    for task in tasks:
        done_prefix = extract_date_prefix(task.done)
        due_prefix = extract_date_prefix(task.due)
        if task.status == "done" and done_prefix == report_date:
            done_today.append(task)
        elif task.status == "canceled" and done_prefix == report_date:
            canceled_today.append(task)
        elif task.status == "doing":
            doing_now.append(task)
        elif task.status == "blocked":
            blocked_now.append(task)

        if task.status in ("todo", "doing", "blocked") and due_prefix is not None and due_prefix <= report_date:
            due_or_overdue.append(task)

    leaf_tasks = [t for t in tasks if t.is_leaf]
    summary = {
        "scanned_files": len(scanned_files),
        "total_tasks": len(tasks),
        "leaf_tasks": len(leaf_tasks),
        "done_today": len(done_today),
        "doing": len(doing_now),
        "blocked": len(blocked_now),
        "canceled_today": len(canceled_today),
        "due_or_overdue": len(due_or_overdue),
        "est_minutes_total": sum(t.est_minutes for t in leaf_tasks),
        "act_minutes_total": sum(t.act_minutes for t in leaf_tasks),
        "act_minutes_done_today": sum(t.act_minutes for t in done_today if t.is_leaf),
    }

    return {
        "repo": str(repo_root),
        "date": report_date,
        "exclude_private": exclude_private,
        "summary": summary,
        "scanned_files": scanned_files,
        "sections": {
            "done_today": [asdict(t) for t in done_today],
            "doing": [asdict(t) for t in doing_now],
            "blocked": [asdict(t) for t in blocked_now],
            "due_or_overdue": [asdict(t) for t in due_or_overdue],
            "canceled_today": [asdict(t) for t in canceled_today],
        },
    }


def format_task_line(item: Dict[str, object]) -> str:
    bits: List[str] = [f"- {item['title']}"]
    if item.get("priority"):
        bits.append(f"!{item['priority']}")
    if item.get("is_private"):
        bits.append("#private")
    if item.get("act_minutes"):
        bits.append(f"act:{item['act_minutes']}m")
    if item.get("est_minutes"):
        bits.append(f"est:{item['est_minutes']}m")
    if item.get("due"):
        bits.append(f"due:{item['due']}")
    if item.get("anchor_id"):
        bits.append(f"^{item['anchor_id']}")
    bits.append(f"({item['project_path']}:{item['line_number']})")
    return " ".join(bits)


def render_markdown(report: Dict[str, object]) -> str:
    summary = report["summary"]
    assert isinstance(summary, dict)
    sections = report["sections"]
    assert isinstance(sections, dict)

    lines: List[str] = [
        f"# Focal 日报 ({report['date']})",
        "",
        f"- 扫描文件：{summary['scanned_files']} | 任务总数：{summary['total_tasks']}（叶子：{summary['leaf_tasks']}）",
        f"- 当日完成：{summary['done_today']} | 进行中：{summary['doing']} | 阻塞：{summary['blocked']} | 到期/逾期：{summary['due_or_overdue']} | 当日取消：{summary['canceled_today']}",
        f"- 预估总计：{summary['est_minutes_total']}m | 实际总计：{summary['act_minutes_total']}m | 当日完成实际：{summary['act_minutes_done_today']}m",
        "",
    ]
    labels = [
        ("done_today", "## 当日完成"),
        ("doing", "## 进行中 [-]"),
        ("blocked", "## 阻塞 [!]"),
        ("due_or_overdue", "## 到期 / 逾期"),
        ("canceled_today", "## 当日取消 [~]"),
    ]
    for key, heading in labels:
        items = sections[key]
        assert isinstance(items, list)
        lines.append(heading)
        if not items:
            lines.append("- 无")
        else:
            for item in items:
                lines.append(format_task_line(item))
        lines.append("")
    return "\n".join(lines).rstrip() + "\n"


def parse_args(argv: List[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Export Focal Markdown daily report (zero external deps).")
    parser.add_argument("--repo", required=True, help="Path to local Focal Markdown repository root.")
    parser.add_argument("--date", default=dt.date.today().isoformat(), help="Report date (YYYY-MM-DD).")
    parser.add_argument("--format", choices=("md", "json"), default="md", help="Output format.")
    parser.add_argument("--output", help="Optional output file path (defaults to stdout).")
    parser.add_argument("--dry-run", action="store_true", help="Print report preview without writing --output.")
    parser.add_argument("--exclude-private", action="store_true", help="Exclude #private / @local tasks.")
    return parser.parse_args(argv)


def main(argv: List[str]) -> int:
    args = parse_args(argv)
    try:
        dt.date.fromisoformat(args.date)
    except ValueError:
        print(f"Error: invalid --date '{args.date}' (expected YYYY-MM-DD)", file=sys.stderr)
        return 2

    repo_root = Path(args.repo).expanduser().resolve()
    if not repo_root.is_dir():
        print(f"Error: repository directory not found: {repo_root}", file=sys.stderr)
        return 2

    report = build_report(repo_root, args.date, exclude_private=args.exclude_private)
    rendered = (
        json.dumps(report, ensure_ascii=False, indent=2) + "\n"
        if args.format == "json"
        else render_markdown(report)
    )

    if args.output and not args.dry_run:
        out_path = Path(args.output).expanduser()
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(rendered, encoding="utf-8")
        print(f"Wrote {args.format} report to {out_path}")
        return 0

    if args.dry_run and args.output:
        print(f"[DRY-RUN] Would write {args.format} report to {args.output}", file=sys.stderr)
    sys.stdout.write(rendered)
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
