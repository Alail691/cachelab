#!/usr/bin/env python3
"""把按周归档的任务文档拆成逐日文件。

用法：
    python3 tools/split_tasks.py docs/tasks --out-dir docs/tasks/days

按 `## Dnn` 这一级标题切分。每个日文件前面接上所属周的头部（标题与本周目标），
这样单独打开一天的文件也知道自己在整周里的位置。
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

DAY_HEADING = re.compile(r"^##\s+(D\d{2})\b\s*(.*)$")


def split_week(text: str) -> tuple[str, list[tuple[str, str]]]:
    """返回 (周头部, [(天编号, 该天正文), ...])。"""
    lines = text.splitlines()
    preamble: list[str] = []
    days: list[tuple[str, list[str]]] = []
    current: list[str] | None = None
    current_id = ""

    for line in lines:
        m = DAY_HEADING.match(line)
        if m:
            if current is not None:
                days.append((current_id, current))
            current_id = m.group(1)
            current = [line]
        elif current is None:
            preamble.append(line)
        else:
            current.append(line)

    if current is not None:
        days.append((current_id, current))

    head = "\n".join(preamble).strip()
    return head, [(cid, "\n".join(body).strip() + "\n") for cid, body in days]


def main() -> int:
    ap = argparse.ArgumentParser(description="拆分按周归档的任务文档")
    ap.add_argument("src", type=Path, help="含 W1.md … W9.md 的目录")
    ap.add_argument("--out-dir", type=Path, default=None, help="输出目录，默认 <src>/days")
    ap.add_argument("--dry-run", action="store_true", help="只打印将生成的文件，不写盘")
    args = ap.parse_args()

    src: Path = args.src
    out_dir: Path = args.out_dir or (src / "days")

    week_files = sorted(src.glob("W*.md"))
    if not week_files:
        print(f"在 {src} 下没找到 W*.md", file=sys.stderr)
        return 1

    written = 0
    for wf in week_files:
        head, days = split_week(wf.read_text(encoding="utf-8"))
        for day_id, body in days:
            target = out_dir / f"{day_id}.md"
            parts = [
                f"<!-- 由 {wf.name} 拆分生成。改动请改周文件后重跑 tools/split_tasks.py -->",
                "",
                head,
            ]
            if not head.rstrip().endswith("---"):
                parts += ["", "---"]
            parts += ["", body]
            content = "\n".join(parts)
            if args.dry_run:
                print(f"{target}  ({len(content.splitlines())} 行)")
            else:
                out_dir.mkdir(parents=True, exist_ok=True)
                target.write_text(content, encoding="utf-8")
                written += 1
        print(f"{wf.stem}: {len(days)} 天", file=sys.stderr)

    if not args.dry_run:
        print(f"生成 {written} 个日文件到 {out_dir}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())