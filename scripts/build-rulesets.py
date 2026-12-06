#!/usr/bin/env python3
"""Download, validate, and package sing-box .srs, Loyalsoldier, and Clash geo bundles.

Zero external dependencies (Python 3 stdlib only).
Used identically for initial release bootstrap and weekly GitHub Actions sync.
"""

from __future__ import annotations

import argparse
import datetime as dt
import gzip
import hashlib
import json
import os
import re
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path

FORBIDDEN_URL_SUBSTRINGS = ("gh-proxy.com", "jsdelivr.net")
HTML_PREFIXES = (b"<!doctype", b"<html", b"<?xml", b"<head", b"<body")
MMDB_MARKER = b"\xab\xcd\xefMaxMind.com"

GEO_MIN_BYTES = {
    "geoip.dat": 1_000_000,
    "geosite.dat": 500_000,
    "geoip.metadb": 1_000_000,
}


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def parse_manifest(path: Path, expected_count: int) -> list[tuple[str, str]]:
    entries: list[tuple[str, str]] = []
    seen_names: set[str] = set()
    for lineno, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split()
        if len(parts) != 2:
            raise ValueError(f"{path}:{lineno}: expected '<filename> <url>', got: {raw!r}")
        name, url = parts
        if "/" in name or "\\" in name or name in (".", ".."):
            raise ValueError(f"{path}:{lineno}: invalid flat filename {name!r}")
        if not url.startswith("https://"):
            raise ValueError(f"{path}:{lineno}: non-HTTPS URL {url!r}")
        for bad in FORBIDDEN_URL_SUBSTRINGS:
            if bad in url:
                raise ValueError(f"{path}:{lineno}: forbidden proxy/CDN {bad!r} in {url!r}")
        if name in seen_names:
            raise ValueError(f"{path}:{lineno}: duplicate filename {name!r}")
        seen_names.add(name)
        entries.append((name, url))
    if len(entries) != expected_count:
        raise ValueError(f"{path}: expected {expected_count} entries, found {len(entries)}")
    return entries


def download_file(url: str, dest: Path, retries: int = 4, timeout: int = 60) -> None:
    req = urllib.request.Request(
        url,
        headers={"User-Agent": "gpu4ai-proxy-assets-sync/1.0"},
    )
    last_err: Exception | None = None
    for attempt in range(1, retries + 1):
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                status = getattr(resp, "status", 200)
                if status != 200:
                    raise RuntimeError(f"HTTP {status} for {url}")
                ctype = (resp.headers.get("Content-Type") or "").lower()
                if "text/html" in ctype:
                    raise RuntimeError(f"Refusing text/html Content-Type ({ctype}) for {url}")
                tmp = dest.with_suffix(dest.suffix + ".part")
                with tmp.open("wb") as out:
                    while True:
                        chunk = resp.read(256 * 1024)
                        if not chunk:
                            break
                        out.write(chunk)
                tmp.replace(dest)
                return
        except Exception as exc:  # noqa: BLE001
            last_err = exc
            if attempt < retries:
                time.sleep(2 * attempt)
    raise RuntimeError(f"Failed downloading {url} after {retries} attempts: {last_err}")


def assert_not_html(path: Path) -> None:
    head = path.read_bytes()[:512].lstrip().lower()
    for prefix in HTML_PREFIXES:
        if head.startswith(prefix):
            raise RuntimeError(f"{path.name}: looks like HTML/XML error response")


def get_sing_box_version(sing_box_bin: Path) -> str:
    proc = subprocess.run(
        [str(sing_box_bin), "version"],
        capture_output=True,
        text=True,
        check=True,
    )
    first_line = proc.stdout.strip().splitlines()[0]
    m = re.search(r"sing-box version\s+(\S+)", first_line)
    if not m:
        raise RuntimeError(f"Unexpected sing-box version output: {first_line!r}")
    return m.group(1)


def validate_srs_files(
    srs_dir: Path,
    entries: list[tuple[str, str]],
    sing_box_bin: Path,
    prev_files: dict[str, dict],
) -> list[dict]:
    results: list[dict] = []
    with tempfile.TemporaryDirectory(prefix="srs-validate-") as tmpdir:
        tmp = Path(tmpdir)
        rule_sets = []
        tags = []
        for name, url in entries:
            fpath = srs_dir / name
            size = fpath.stat().st_size
            if size < 32:
                raise RuntimeError(f"{name}: file too small ({size} bytes)")
            assert_not_html(fpath)

            # Gate A: decompile with pinned sing-box binary
            decompiled = tmp / f"{name}.json"
            proc = subprocess.run(
                [str(sing_box_bin), "rule-set", "decompile", str(fpath), "-o", str(decompiled)],
                capture_output=True,
                text=True,
            )
            if proc.returncode != 0:
                raise RuntimeError(
                    f"{name}: sing-box rule-set decompile failed (rc={proc.returncode}): {proc.stderr.strip()}"
                )
            parsed = json.loads(decompiled.read_text(encoding="utf-8"))
            if not isinstance(parsed.get("version"), int) or not isinstance(parsed.get("rules"), list) or not parsed["rules"]:
                raise RuntimeError(f"{name}: decompiled rule-set missing version or non-empty rules")

            if name in prev_files and prev_files[name].get("size_bytes", 0) > 0:
                prev_size = prev_files[name]["size_bytes"]
                if size < int(prev_size * 0.4):
                    raise RuntimeError(
                        f"{name}: size dropped drastically ({size} < 40% of previous {prev_size})"
                    )

            tag = name[:-4] if name.endswith(".srs") else name
            tags.append(tag)
            rule_sets.append(
                {
                    "tag": tag,
                    "type": "local",
                    "format": "binary",
                    "path": str(fpath.resolve()),
                }
            )
            results.append(
                {
                    "name": name,
                    "tag": tag,
                    "upstream_url": url,
                    "sha256": sha256_file(fpath),
                    "size_bytes": size,
                    "srs_version": parsed["version"],
                    "rule_objects": len(parsed["rules"]),
                }
            )

        # Gate B: sing-box check dummy config referencing all 18 local .srs files
        dummy_cfg = {
            "inbounds": [
                {
                    "type": "direct",
                    "tag": "direct-in",
                    "listen": "127.0.0.1",
                    "listen_port": 18080,
                }
            ],
            "outbounds": [{"type": "direct", "tag": "direct"}],
            "route": {
                "final": "direct",
                "rules": [{"rule_set": tags, "action": "route", "outbound": "direct"}],
                "rule_set": rule_sets,
            },
        }
        cfg_path = tmp / "check-all-srs.json"
        cfg_path.write_text(json.dumps(dummy_cfg, indent=2), encoding="utf-8")
        proc = subprocess.run(
            [str(sing_box_bin), "check", "-c", str(cfg_path)],
            capture_output=True,
            text=True,
        )
        if proc.returncode != 0:
            raise RuntimeError(
                f"sing-box check failed across 18 .srs files (rc={proc.returncode}): {proc.stderr.strip()}"
            )

    return results


def validate_loyalsoldier_files(
    rules_dir: Path,
    entries: list[tuple[str, str]],
    prev_files: dict[str, dict],
) -> list[dict]:
    results: list[dict] = []
    for name, url in entries:
        fpath = rules_dir / name
        size = fpath.stat().st_size
        if size < 100:
            raise RuntimeError(f"{name}: file too small ({size} bytes)")
        assert_not_html(fpath)

        text = fpath.read_text(encoding="utf-8")
        lines = text.splitlines()
        has_payload = any(line.strip() == "payload:" for line in lines[:20])
        if not has_payload:
            raise RuntimeError(f"{name}: missing YAML 'payload:' header")

        item_count = sum(1 for line in lines if re.match(r"^\s*-\s+\S+", line))
        if item_count < 5:
            raise RuntimeError(f"{name}: too few rule entries ({item_count} < 5)")

        if name in prev_files and prev_files[name].get("entry_count", 0) > 0:
            prev_count = prev_files[name]["entry_count"]
            if item_count < int(prev_count * 0.5):
                raise RuntimeError(
                    f"{name}: entry count dropped below 50% floor ({item_count} < 50% of {prev_count})"
                )

        results.append(
            {
                "name": name,
                "upstream_url": url,
                "sha256": sha256_file(fpath),
                "size_bytes": size,
                "line_count": len(lines),
                "entry_count": item_count,
            }
        )
    return results


def validate_geo_files(
    geo_dir: Path,
    entries: list[tuple[str, str]],
    prev_files: dict[str, dict],
) -> list[dict]:
    results: list[dict] = []
    for name, url in entries:
        fpath = geo_dir / name
        size = fpath.stat().st_size
        min_bytes = GEO_MIN_BYTES.get(name, 100_000)
        if size < min_bytes:
            raise RuntimeError(f"{name}: size {size} below minimum floor {min_bytes}")
        assert_not_html(fpath)

        if name.endswith(".metadb"):
            tail_len = min(size, 128 * 1024)
            with fpath.open("rb") as f:
                f.seek(size - tail_len)
                tail = f.read(tail_len)
            if MMDB_MARKER not in tail:
                raise RuntimeError(f"{name}: missing MaxMind DB metadata marker")

        if name in prev_files and prev_files[name].get("size_bytes", 0) > 0:
            prev_size = prev_files[name]["size_bytes"]
            if size < int(prev_size * 0.5):
                raise RuntimeError(
                    f"{name}: size dropped below 50% floor ({size} < 50% of {prev_size})"
                )

        results.append(
            {
                "name": name,
                "upstream_url": url,
                "sha256": sha256_file(fpath),
                "size_bytes": size,
            }
        )
    return results


def build_reproducible_tar_gz(src_dir: Path, filenames: list[str], out_path: Path) -> None:
    """Create a deterministic, flat, Linux-clean .tar.gz (0644 files, root:root, no xattrs)."""
    with out_path.open("wb") as raw_f:
        with gzip.GzipFile(filename="", mode="wb", fileobj=raw_f, compresslevel=9, mtime=0) as gz_f:
            with tarfile.open(fileobj=gz_f, mode="w", format=tarfile.GNU_FORMAT) as tf:
                for fname in sorted(filenames):
                    fpath = src_dir / fname
                    info = tf.gettarinfo(str(fpath), arcname=fname)
                    info.uid = 0
                    info.gid = 0
                    info.uname = "root"
                    info.gname = "root"
                    info.mode = 0o644
                    info.mtime = 0
                    with fpath.open("rb") as member_f:
                        tf.addfile(info, member_f)


def load_prev_manifest(path_str: str | None) -> dict[str, dict[str, dict]]:
    empty: dict[str, dict[str, dict]] = {"singbox_srs": {}, "clash_loyalsoldier": {}, "clash_geo": {}}
    if not path_str:
        return empty
    p = Path(path_str)
    if not p.is_file():
        return empty
    data = json.loads(p.read_text(encoding="utf-8"))
    bundles = data.get("bundles", {})
    out = {}
    for key in ("singbox_srs", "clash_loyalsoldier", "clash_geo"):
        files = bundles.get(key, {}).get("files", [])
        out[key] = {item["name"]: item for item in files if "name" in item}
    return out


def main() -> int:
    parser = argparse.ArgumentParser(description="Build & validate proxy-assets ruleset release bundles")
    parser.add_argument("--manifests-dir", required=True, type=Path)
    parser.add_argument("--output-dir", required=True, type=Path)
    parser.add_argument("--sing-box", required=True, type=Path)
    parser.add_argument("--tag", required=True, help="Immutable release tag, e.g. ruleset-20261206")
    parser.add_argument("--repo", default="gpu4ai/proxy-assets")
    parser.add_argument("--prev-manifest", default=None, help="Optional path to previous manifest.json")
    args = parser.parse_args()

    sing_box_ver = get_sing_box_version(args.sing_box)
    print(f"[info] Validator sing-box version: {sing_box_ver}")

    srs_entries = parse_manifest(args.manifests_dir / "singbox-srs.txt", expected_count=18)
    loyal_entries = parse_manifest(args.manifests_dir / "clash-loyalsoldier.txt", expected_count=9)
    geo_entries = parse_manifest(args.manifests_dir / "clash-geo.txt", expected_count=3)
    prev = load_prev_manifest(args.prev_manifest)

    args.output_dir.mkdir(parents=True, exist_ok=True)
    pointer_dir = args.output_dir / "pointer"
    pointer_dir.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory(prefix="rulesets-build-") as tmpdir:
        tmp = Path(tmpdir)
        srs_dir = tmp / "srs"
        loyal_dir = tmp / "loyalsoldier"
        geo_dir = tmp / "geo"
        srs_dir.mkdir()
        loyal_dir.mkdir()
        geo_dir.mkdir()

        print("[step] Downloading 18 sing-box .srs files...")
        for name, url in srs_entries:
            download_file(url, srs_dir / name)

        print("[step] Downloading 9 Loyalsoldier Clash rule files...")
        for name, url in loyal_entries:
            download_file(url, loyal_dir / name)

        print("[step] Downloading 3 ClashMeta geo files...")
        for name, url in geo_entries:
            download_file(url, geo_dir / name)

        print("[step] Validating 18 .srs files (decompile + sing-box check)...")
        srs_meta = validate_srs_files(srs_dir, srs_entries, args.sing_box, prev["singbox_srs"])

        print("[step] Validating 9 Loyalsoldier files (non-HTML + YAML payload + count floor)...")
        loyal_meta = validate_loyalsoldier_files(loyal_dir, loyal_entries, prev["clash_loyalsoldier"])

        print("[step] Validating 3 ClashMeta geo files (non-HTML + size floor + MMDB header)...")
        geo_meta = validate_geo_files(geo_dir, geo_entries, prev["clash_geo"])

        print("[step] Building deterministic tar.gz archives...")
        srs_tar = args.output_dir / "singbox-srs.tar.gz"
        loyal_tar = args.output_dir / "clash-loyalsoldier.tar.gz"
        geo_tar = args.output_dir / "clash-geo.tar.gz"

        build_reproducible_tar_gz(srs_dir, [n for n, _ in srs_entries], srs_tar)
        build_reproducible_tar_gz(loyal_dir, [n for n, _ in loyal_entries], loyal_tar)
        build_reproducible_tar_gz(geo_dir, [n for n, _ in geo_entries], geo_tar)

    now_iso = dt.datetime.now(dt.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")
    base_dl = f"https://github.com/{args.repo}/releases/download/{args.tag}"

    srs_sha = sha256_file(srs_tar)
    loyal_sha = sha256_file(loyal_tar)
    geo_sha = sha256_file(geo_tar)

    manifest = {
        "schema_version": 1,
        "tag": args.tag,
        "published_at": now_iso,
        "repo": args.repo,
        "validated_with": {
            "sing_box_version": sing_box_ver,
        },
        "bundles": {
            "singbox_srs": {
                "filename": srs_tar.name,
                "url": f"{base_dl}/{srs_tar.name}",
                "sha256": srs_sha,
                "size_bytes": srs_tar.stat().st_size,
                "file_count": len(srs_meta),
                "files": srs_meta,
            },
            "clash_loyalsoldier": {
                "filename": loyal_tar.name,
                "url": f"{base_dl}/{loyal_tar.name}",
                "sha256": loyal_sha,
                "size_bytes": loyal_tar.stat().st_size,
                "file_count": len(loyal_meta),
                "files": loyal_meta,
            },
            "clash_geo": {
                "filename": geo_tar.name,
                "url": f"{base_dl}/{geo_tar.name}",
                "sha256": geo_sha,
                "size_bytes": geo_tar.stat().st_size,
                "file_count": len(geo_meta),
                "files": geo_meta,
            },
        },
    }

    manifest_path = args.output_dir / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2, sort_keys=False) + "\n", encoding="utf-8")
    manifest_sha = sha256_file(manifest_path)

    release_files = [
        ("clash-geo.tar.gz", geo_sha),
        ("clash-loyalsoldier.tar.gz", loyal_sha),
        ("manifest.json", manifest_sha),
        ("singbox-srs.tar.gz", srs_sha),
    ]
    sha_sums_path = args.output_dir / "SHA256SUMS"
    sha_sums_path.write_text(
        "".join(f"{digest}  {fname}\n" for fname, digest in sorted(release_files)),
        encoding="utf-8",
    )
    sha_sums_sha = sha256_file(sha_sums_path)

    latest_pointer = {
        "schema_version": 1,
        "tag": args.tag,
        "published_at": now_iso,
        "repo": args.repo,
        "release_url": f"https://github.com/{args.repo}/releases/tag/{args.tag}",
        "validated_with": {
            "sing_box_version": sing_box_ver,
        },
        "artifacts": {
            "singbox_srs": {
                "filename": srs_tar.name,
                "url": f"{base_dl}/{srs_tar.name}",
                "sha256": srs_sha,
                "size_bytes": srs_tar.stat().st_size,
                "file_count": len(srs_meta),
            },
            "clash_loyalsoldier": {
                "filename": loyal_tar.name,
                "url": f"{base_dl}/{loyal_tar.name}",
                "sha256": loyal_sha,
                "size_bytes": loyal_tar.stat().st_size,
                "file_count": len(loyal_meta),
            },
            "clash_geo": {
                "filename": geo_tar.name,
                "url": f"{base_dl}/{geo_tar.name}",
                "sha256": geo_sha,
                "size_bytes": geo_tar.stat().st_size,
                "file_count": len(geo_meta),
            },
            "manifest": {
                "filename": manifest_path.name,
                "url": f"{base_dl}/{manifest_path.name}",
                "sha256": manifest_sha,
                "size_bytes": manifest_path.stat().st_size,
            },
            "sha256sums": {
                "filename": sha_sums_path.name,
                "url": f"{base_dl}/{sha_sums_path.name}",
                "sha256": sha_sums_sha,
                "size_bytes": sha_sums_path.stat().st_size,
            },
        },
    }

    latest_path = pointer_dir / "latest-ruleset.json"
    latest_path.write_text(json.dumps(latest_pointer, indent=2, sort_keys=False) + "\n", encoding="utf-8")
    latest_sha = sha256_file(latest_path)
    (pointer_dir / "SHA256SUMS").write_text(f"{latest_sha}  latest-ruleset.json\n", encoding="utf-8")

    print("[done] All 30 upstream files validated and packaged successfully:")
    for fname, digest in sorted(release_files):
        print(f"  {digest}  {fname}")
    print(f"  {latest_sha}  pointer/latest-ruleset.json")
    return 0


if __name__ == "__main__":
    sys.exit(main())
