#!/usr/bin/env python3
"""Download, validate, and package the 13 frozen blackmatrix7 Clash YAML rule files.

NEVER clones the 4.45 GB archived upstream repo; downloads only the exact 13 files
listed in manifests/clash-blackmatrix7.txt and validates YAML payload structure.
"""

from __future__ import annotations

import argparse
import gzip
import hashlib
import re
import sys
import tarfile
import tempfile
import time
import urllib.request
from pathlib import Path

HTML_PREFIXES = (b"<!doctype", b"<html", b"<?xml", b"<head", b"<body")


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def parse_manifest(path: Path) -> list[tuple[str, str]]:
    entries: list[tuple[str, str]] = []
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        name, url = line.split()
        if "gh-proxy" in url or "jsdelivr" in url:
            raise ValueError(f"Forbidden URL {url}")
        entries.append((name, url))
    if len(entries) != 13:
        raise ValueError(f"Expected 13 blackmatrix7 entries, got {len(entries)}")
    return entries


def download(url: str, dest: Path) -> None:
    req = urllib.request.Request(url, headers={"User-Agent": "gpu4ai-proxy-assets/1.0"})
    for attempt in range(1, 5):
        try:
            with urllib.request.urlopen(req, timeout=60) as resp:
                if getattr(resp, "status", 200) != 200:
                    raise RuntimeError(f"HTTP {resp.status}")
                dest.write_bytes(resp.read())
                return
        except Exception:
            if attempt == 4:
                raise
            time.sleep(2 * attempt)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()

    entries = parse_manifest(args.manifest)
    with tempfile.TemporaryDirectory(prefix="bm7-frozen-") as tmpdir:
        tmp = Path(tmpdir)
        for name, url in entries:
            fpath = tmp / name
            download(url, fpath)
            raw = fpath.read_bytes()
            if len(raw) < 100:
                raise RuntimeError(f"{name}: too small ({len(raw)} bytes)")
            head = raw[:512].lstrip().lower()
            if any(head.startswith(p) for p in HTML_PREFIXES):
                raise RuntimeError(f"{name}: HTML error page detected")
            text = raw.decode("utf-8")
            lines = text.splitlines()
            if not any(line.strip() == "payload:" for line in lines[:40]):
                raise RuntimeError(f"{name}: missing 'payload:' key")
            items = sum(1 for line in lines if re.match(r"^\s*-\s+\S+", line))
            if items < 1:
                raise RuntimeError(f"{name}: no rule entries found")
            print(f"  ok {name:28s} {len(raw):10d} bytes  ({items} rules)")

        args.output.parent.mkdir(parents=True, exist_ok=True)
        with args.output.open("wb") as raw_f:
            with gzip.GzipFile(filename="", mode="wb", fileobj=raw_f, compresslevel=9, mtime=0) as gz_f:
                with tarfile.open(fileobj=gz_f, mode="w", format=tarfile.GNU_FORMAT) as tf:
                    for name, _ in sorted(entries):
                        fpath = tmp / name
                        info = tf.gettarinfo(str(fpath), arcname=name)
                        info.uid = 0
                        info.gid = 0
                        info.uname = "root"
                        info.gname = "root"
                        info.mode = 0o644
                        info.mtime = 0
                        with fpath.open("rb") as mf:
                            tf.addfile(info, mf)

    print(f"[done] {args.output.name}: {sha256_file(args.output)} ({args.output.stat().st_size} bytes)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
