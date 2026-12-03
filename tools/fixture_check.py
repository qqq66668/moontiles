"""校验测试里内嵌的 fixture 字节串与可再生成的来源一致。

测试文件里的长字节串是 fixture，不是手写常量。本脚本用 tools/fixtures.py
重新生成一遍，与内嵌字节逐条比对哈希：

- 命中某个 builder：该 fixture 有可复现来源；
- 未命中：标为不可再生成（参考实现产物），只做防漂移；
- 任何漂移都返回非零退出码，避免测试悄悄跑在过期 fixture 上。
"""
import hashlib
import json
import pathlib
import re
import sqlite3
import sys

sys.stdout.reconfigure(encoding="utf-8")

import fixtures

ROOT = pathlib.Path(__file__).resolve().parent.parent
MANIFEST = ROOT / "tools" / "fixtures.json"
LITERAL = re.compile(r'b"((?:\\x[0-9a-fA-F]{2})*)"')
PLUS = re.compile(r"\s*\+\s*")
HEX = re.compile(r"\\x([0-9a-fA-F]{2})")
SKIP_DIRS = {"_build", "target", ".git", "__pycache__"}


def scan():
    """扫描全部 .mbt，把相邻用 + 连接的字节串合并成一条 fixture。

    单条字节串与多段拼接都支持；合并后长度不小于 64 字节才记录。
    """
    found = []
    for path in sorted(ROOT.rglob("*.mbt")):
        if set(path.parts) & SKIP_DIRS:
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        rel = path.relative_to(ROOT).as_posix()
        matches = list(LITERAL.finditer(text))
        groups = []
        i = 0
        while i < len(matches):
            parts = [matches[i]]
            j = i + 1
            while j < len(matches) and PLUS.fullmatch(
                text[matches[j - 1].end():matches[j].start()]
            ):
                parts.append(matches[j])
                j += 1
            groups.append(b"".join(
                bytes(int(h, 16) for h in HEX.findall(part.group(1)))
                for part in parts
            ))
            i = j
        for data in groups:
            if len(data) < 64:
                continue
            found.append({
                "file": rel,
                "index": len([item for item in found if item["file"] == rel]),
                "bytes": len(data),
                "sha256": hashlib.sha256(data).hexdigest(),
            })
    return found


def collect():
    found = scan()
    by_hash = {}
    for name, info in fixtures.build_all(ROOT / "_build" / "demo" / "fixtures").items():
        by_hash[info["sha256"]] = name
    for item in found:
        item["generator"] = by_hash.get(item["sha256"])
    return found


def bootstrap(found):
    payload = {
        "note": "内嵌 fixture 清单：由 python tools/fixture_check.py --bootstrap 生成，勿手改",
        "page_size": fixtures.PAGE_SIZE,
        "sqlite_version": sqlite3.sqlite_version,
        "entries": [
            {
                "file": item["file"],
                "index": item["index"],
                "bytes": item["bytes"],
                "sha256": item["sha256"],
                "generator": item["generator"],
            }
            for item in found
        ],
    }
    MANIFEST.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + chr(10), encoding="utf-8")
    matched = len([item for item in found if item["generator"]])
    print("清单已写入 " + str(MANIFEST.relative_to(ROOT)) + "：" + str(len(found)) + " 条，可再生成 " + str(matched) + " 条")
    return 0


def check(found, manifest):
    previous = {(e["file"], e["index"]): e for e in manifest.get("entries", [])}
    same_sqlite = sqlite3.sqlite_version == manifest.get("sqlite_version")
    failures = []
    for item in found:
        key = (item["file"], item["index"])
        label = item["file"] + " #" + str(item["index"])
        old = previous.get(key)
        if old is None:
            failures.append(label + "：清单里没有这条 fixture")
            continue
        if old["sha256"] != item["sha256"]:
            failures.append(label + "：哈希漂移（清单 " + old["sha256"][:12] + "，实际 " + item["sha256"][:12] + "）")
            continue
        if same_sqlite and old.get("generator") and item["generator"] != old["generator"]:
            failures.append(label + "：再生成结果与清单记录不一致")
    current = {(item["file"], item["index"]) for item in found}
    for key in previous:
        if key not in current:
            failures.append(key[0] + " #" + str(key[1]) + "：清单里有但仓库里找不到")
    matched = len([item for item in found if item["generator"]])
    print("fixture 共 " + str(len(found)) + " 条；可再生成 " + str(matched) + " 条，不可再生成 " + str(len(found) - matched) + " 条")
    if not same_sqlite:
        print(
            "注意：当前 SQLite " + sqlite3.sqlite_version
            + " 与清单记录的 " + str(manifest.get("sqlite_version"))
            + " 不一致，跳过来源再生成比对，只校验内嵌字节与清单哈希"
        )
    for item in found:
        mark = item["generator"] if item["generator"] else "不可再生成"
        print("  " + item["file"] + " #" + str(item["index"]) + " " + str(item["bytes"]) + "B " + item["sha256"][:16] + " <- " + mark)
    if failures:
        for line in failures:
            print("FAIL " + line)
        return 1
    print("PASS 全部 fixture 哈希与来源一致")
    return 0


def main():
    found = collect()
    if "--bootstrap" in sys.argv or not MANIFEST.exists():
        return bootstrap(found)
    manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))
    return check(found, manifest)


if __name__ == "__main__":
    sys.exit(main())
