#!/usr/bin/env python3
"""Download and verify 12 months of Jersey City bike-share trip histories.

Files come from the public Citi Bike System Data bucket. Each archive and the CSV
inside it are checked against the SHA-256 checksums, schema and row counts in
data/reference/source_manifest.json. Raw files are excluded from Git.
"""
from __future__ import annotations

import csv
import hashlib
import io
import json
import urllib.request
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RAW_DIR = ROOT / "data" / "raw"
MANIFEST = ROOT / "data" / "reference" / "source_manifest.json"


def load_manifest() -> dict:
    return json.loads(MANIFEST.read_text(encoding="utf-8"))


def sha256(content: bytes) -> str:
    return hashlib.sha256(content).hexdigest()


def verify_csv(content: bytes, entry: dict, columns: list[str]) -> int:
    """Check checksum, header and row count of one monthly CSV; return its row count."""
    digest = sha256(content)
    if digest != entry["csv_sha256"]:
        raise ValueError(f"{entry['csv_file']}: checksum mismatch (expected {entry['csv_sha256']}, got {digest})")
    reader = csv.reader(io.StringIO(content.decode("utf-8")))
    header = next(reader)
    rows = sum(1 for _ in reader)
    if header != columns:
        raise ValueError(f"{entry['csv_file']}: unexpected columns {header}")
    if rows != entry["rows"]:
        raise ValueError(f"{entry['csv_file']}: expected {entry['rows']:,} rows, found {rows:,}")
    return rows


def csv_paths() -> list[Path]:
    return [RAW_DIR / entry["csv_file"] for entry in load_manifest()["files"]]


def verify_all() -> int:
    """Verify every CSV already on disk; raise if any is missing or changed."""
    manifest = load_manifest()
    total = 0
    for entry in manifest["files"]:
        path = RAW_DIR / entry["csv_file"]
        if not path.exists():
            raise FileNotFoundError(f"{path} is missing. Run: python scripts/download_data.py")
        total += verify_csv(path.read_bytes(), entry, manifest["columns"])
    if total != manifest["total_rows"]:
        raise ValueError(f"Expected {manifest['total_rows']:,} rows in total, found {total:,}")
    return total


def download(entry: dict, columns: list[str]) -> int:
    request = urllib.request.Request(entry["url"], headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(request, timeout=120) as response:
        archive = response.read()
    if sha256(archive) != entry["zip_sha256"]:
        raise ValueError(f"{entry['zip_file']}: archive checksum mismatch")
    with zipfile.ZipFile(io.BytesIO(archive)) as zf:
        content = zf.read(entry["csv_file"])  # ignores __MACOSX metadata entries
    rows = verify_csv(content, entry, columns)
    target = RAW_DIR / entry["csv_file"]
    tmp = target.with_suffix(".tmp")
    tmp.write_bytes(content)
    tmp.replace(target)
    return rows


def main() -> None:
    manifest = load_manifest()
    RAW_DIR.mkdir(parents=True, exist_ok=True)
    total = 0
    for entry in manifest["files"]:
        path = RAW_DIR / entry["csv_file"]
        try:
            rows = verify_csv(path.read_bytes(), entry, manifest["columns"]) if path.exists() else None
        except ValueError:
            rows = None
        if rows is None:
            rows = download(entry, manifest["columns"])
            print(f"{entry['month']}: downloaded and verified {rows:,} rows")
        else:
            print(f"{entry['month']}: existing file verified ({rows:,} rows)")
        total += rows
    print(f"Total: {total:,} rows across {len(manifest['files'])} files")


if __name__ == "__main__":
    main()
