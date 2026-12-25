"""#Preview { ... } だけを外した Swift の写しを作る。typecheck.sh が使う。

引数: リポジトリ 出力先
行番号を保つため、外した分だけ空行を残す。中身が同じファイルは書き直さず、元が消えた写しは消す。
"""
import pathlib
import re
import sys

root, out = map(pathlib.Path, sys.argv[1:3])
FOLDERS = ["TimeManager", "TimeManagerTests", "TimeManagerWidget", "TimeManagerScreenTimeMonitor", "TimeManagerActivityReport"]
kept = set()
for folder in FOLDERS:
    for source in (root / folder).rglob("*.swift"):
        text = source.read_text(encoding="utf-8")
        while match := re.search(r"^#Preview", text, re.M):
            depth = 0
            for end in range(text.index("{", match.start()), len(text)):
                depth += (text[end] == "{") - (text[end] == "}")
                if depth == 0:
                    break
            blank = "\n" * text.count("\n", match.start(), end + 1)
            text = text[: match.start()] + blank + text[end + 1 :]
        copy = out / source.relative_to(root)
        kept.add(copy)
        copy.parent.mkdir(parents=True, exist_ok=True)
        if not copy.exists() or copy.read_text(encoding="utf-8") != text:
            copy.write_text(text, encoding="utf-8")
for copy in out.rglob("*.swift"):
    if copy not in kept:
        copy.unlink()
