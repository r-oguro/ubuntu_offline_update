#!/usr/bin/env python3

import argparse
import hashlib
import os
import re
import stat
import sys
from pathlib import Path


SOURCE_FILES = {
    "etc/apt/sources.list",
    "etc/apt/sources.list.d/cuda-ubuntu2204-x86_64.list",
    "etc/apt/sources.list.d/deadsnakes-ubuntu-ppa-jammy.list",
    "etc/apt/sources.list.d/deadsnakes-ubuntu-ppa-noble.sources",
    "etc/apt/sources.list.d/docker.list",
    "etc/apt/sources.list.d/nvhpc.list",
    "etc/apt/sources.list.d/nvidia-container-toolkit.list",
}
KEY_FILES = {
    "etc/apt/keyrings/docker.asc",
    "etc/apt/trusted.gpg.d/deadsnakes-ubuntu-ppa.gpg",
    "etc/apt/trusted.gpg.d/ubuntu-keyring-2012-cdimage.gpg",
    "etc/apt/trusted.gpg.d/ubuntu-keyring-2018-archive.gpg",
    "usr/share/keyrings/cuda-archive-keyring.gpg",
    "usr/share/keyrings/nvidia-container-toolkit-keyring.gpg",
    "usr/share/keyrings/nvidia-hpcsdk-archive-keyring.gpg",
}
METADATA_FILES = {"apt-policy", "apt-version", "index-targets"}
EXPECTED_FILES = (
    {f"files/{path}" for path in SOURCE_FILES | KEY_FILES}
    | METADATA_FILES
    | {"BASE-SHA256SUMS"}
)
HASH_LINE = re.compile(r"^([0-9a-f]{64})  ([A-Za-z0-9_./-]+)$")


def fail(message):
    raise ValueError(message)


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def verify_snapshot(snapshot, expected_sha256):
    snapshot = Path(snapshot)
    if not re.fullmatch(r"[0-9a-f]{64}", expected_sha256):
        fail("BASE-SHA256SUMS自体のSHA-256は小文字の64桁で指定してください。")
    if snapshot.is_symlink() or not snapshot.is_dir():
        fail("オンライン側の信頼設定ディレクトリが不正です。")

    actual_files = set()
    for root, directories, files in os.walk(snapshot, followlinks=False):
        for name in directories + files:
            path = Path(root) / name
            mode = path.lstat().st_mode
            if stat.S_ISLNK(mode):
                fail(f"信頼設定にシンボリックリンクがあります: {path.relative_to(snapshot)}")
            if name in files and not stat.S_ISREG(mode):
                fail(f"信頼設定に通常ファイル以外があります: {path.relative_to(snapshot)}")
            if name in directories and not stat.S_ISDIR(mode):
                fail(f"信頼設定に通常ディレクトリ以外があります: {path.relative_to(snapshot)}")
        for name in files:
            actual_files.add((Path(root) / name).relative_to(snapshot).as_posix())
    if actual_files != EXPECTED_FILES:
        fail("信頼設定のファイル構成が想定と異なります。")

    manifest = snapshot / "BASE-SHA256SUMS"
    if sha256(manifest) != expected_sha256:
        fail("BASE-SHA256SUMS自体のSHA-256が一致しません。")

    entries = {}
    for line in manifest.read_text(encoding="ascii").splitlines():
        match = HASH_LINE.fullmatch(line)
        if not match:
            fail("BASE-SHA256SUMSの形式が不正です。")
        digest, relative_path = match.groups()
        if relative_path not in EXPECTED_FILES or relative_path == "BASE-SHA256SUMS":
            fail(f"BASE-SHA256SUMSに未対応のパスがあります: {relative_path}")
        if relative_path in entries:
            fail(f"BASE-SHA256SUMSに重複があります: {relative_path}")
        entries[relative_path] = digest
    expected_entries = EXPECTED_FILES - {"BASE-SHA256SUMS"}
    if entries.keys() != expected_entries:
        fail("BASE-SHA256SUMSの項目が不足または過剰です。")
    for relative_path, expected in entries.items():
        if sha256(snapshot / relative_path) != expected:
            fail(f"信頼設定のSHA-256が一致しません: {relative_path}")

    if (snapshot / "apt-version").read_text(encoding="ascii").strip() != "2.8.3":
        fail("APTバージョンが検証済み構成と異なります。")
    return snapshot


def main():
    parser = argparse.ArgumentParser(description="オンライン側APT信頼設定の検証")
    parser.add_argument("snapshot")
    parser.add_argument("expected_sha256")
    args = parser.parse_args()
    try:
        snapshot = verify_snapshot(args.snapshot, args.expected_sha256)
    except (OSError, UnicodeError, ValueError) as error:
        print(f"エラー: {error}", file=sys.stderr)
        return 1
    print(f"オンライン側の信頼設定を検証しました: {snapshot}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
