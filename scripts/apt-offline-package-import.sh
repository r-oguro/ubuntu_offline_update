#!/usr/bin/env bash

set -uo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C

readonly AUTH_PROMPT='[apt-offline] %p の sudo パスワード: '

usage() {
    cat <<'EOF'
使用方法:
  bash apt-offline-package-import.sh check <bundleディレクトリ> <SHA256SUMS自体のSHA-256> <要求ラベル> <結果保存先ディレクトリ>
  bash apt-offline-package-import.sh check-cached <bundleディレクトリ> <SHA256SUMS自体のSHA-256> <要求ラベル> <結果保存先ディレクトリ>
  bash apt-offline-package-import.sh install <bundleディレクトリ> <SHA256SUMS自体のSHA-256> <要求ラベル> <結果保存先ディレクトリ>
  bash apt-offline-package-import.sh portable-check <bundleディレクトリ> <SHA256SUMS自体のSHA-256> <要求ラベル> <結果保存先ディレクトリ>
  bash apt-offline-package-import.sh portable-check-cached <bundleディレクトリ> <SHA256SUMS自体のSHA-256> <要求ラベル> <結果保存先ディレクトリ>
  bash apt-offline-package-import.sh portable-install <bundleディレクトリ> <SHA256SUMS自体のSHA-256> <要求ラベル> <結果保存先ディレクトリ>

check: 選択系列のZIPを準備し、対象状態とキャッシュを非特権で確認する。
check-cached: 取り込み済みdebと対象状態・計画を非特権で確認する。
install: 同じ確認と作業員の承認後、sudo apt-offline installでAPTキャッシュに取り込む。
portable-check系: 固定ドライバーbundleから対象ホスト固有の必要debを選び直す。インストール済み状態が違っても、全依存debとAPT索引のSHA-256が一致しなければ停止する。
portable-install: 対象固有の確認と承認後、必要debだけをAPTキャッシュに取り込む。
どのモードもこのスクリプトだけではパッケージのインストールや更新を行わない。
一覧のSHA-256はbundleとは独立した信頼できる経路で受け取る。
EOF
}

fail() {
    printf 'エラー: %s\n' "$*" >&2
    exit 1
}

run_python() {
    /usr/bin/python3 -c "$(cat <<'APT_OFFLINE_IMPORT_PY'
#!/usr/bin/python3
"""Prepare and verify a single package request without installing packages."""

import argparse
import csv
import hashlib
import os
import pathlib
import re
import subprocess
import sys
import tempfile
import zipfile


import posixpath
import stat
import urllib.parse

import apt_pkg

HEX256 = re.compile(r"[0-9a-f]{64}")
REQUEST = re.compile(
    r"'(https?://[^'\s]+)' ([A-Za-z0-9_.:%+~-]+\.deb) ([1-9][0-9]*)"
    r"(?: (MD5Sum|SHA256|SHA512):([0-9a-fA-F]+))?"
)
def digest_file(path, algorithm="sha256"):
    digest = hashlib.new(algorithm)
    with path.open("rb") as stream:
        for data in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(data)
    return digest.hexdigest()

def check_digest(value):
    value = value.lower()
    if not HEX256.fullmatch(value):
        fail("SHA-256は64桁の16進数で指定してください。")
    return value

def parse_requests(bundle, label):
    text = (bundle / "packages.sig").read_text(encoding="utf-8")
    items = []
    seen = set()
    for line in text.splitlines():
        match = REQUEST.fullmatch(line)
        if not match:
            fail(f"{label}: 未対応の取得要求があります。")
        url, name, size, kind, checksum = match.groups()
        parsed = urllib.parse.urlsplit(url)
        if (not parsed.hostname or parsed.username is not None or parsed.password is not None
                or parsed.query or parsed.fragment or parsed.port is None and ":" in parsed.netloc
                or re.search(r"%(?![0-9a-fA-F]{2})", parsed.path)):
            fail(f"{label}: URLが不正です（認証情報・クエリー等には対応していません）。")
        path = urllib.parse.unquote(parsed.path, errors="strict")
        if "\\" in path or any(ord(char) < 32 or ord(char) == 127 for char in path):
            fail(f"{label}: URLのパスが不正です。")
        if ".." in path.split("/") or name in seen:
            fail(f"{label}: 不正なパスまたは重複ファイル名です: {name}")
        if kind and (len(checksum) != {"MD5Sum": 32, "SHA256": 64, "SHA512": 128}[kind]):
            fail(f"{label}: 要求のハッシュ形式が不正です: {name}")
        seen.add(name)
        items.append({"line": line, "url": url, "path": posixpath.normpath(path),
                      "name": name, "size": int(size), "kind": kind,
                      "checksum": checksum.lower() if checksum else None, "label": label})
    if not items:
        fail(f"{label}: 取得要求が空です。")
    return items

def zip_members(archive):
    members = {}
    for item in archive.infolist():
        mode = item.external_attr >> 16
        if (item.filename != pathlib.PurePosixPath(item.filename).name
                or item.filename in members or item.is_dir()
                or stat.S_ISLNK(mode) or (stat.S_IFMT(mode) not in (0, stat.S_IFREG))):
            fail(f"ZIPに不正または重複したメンバーがあります: {item.filename}")
        members[item.filename] = item
    return members

CACHE = pathlib.Path("/var/cache/apt/archives")
PACKAGE = re.compile(
    r"([a-z0-9]|[a-z0-9][a-z0-9+.-]*[a-z0-9])"
    r"(:[a-z0-9][a-z0-9-]*)?(=[0-9A-Za-z][0-9A-Za-z.+:~_-]*)?"
)
DRIVER_PACKAGE = re.compile(
    r"(?:nvidia|libnvidia)-[a-z0-9][a-z0-9-]*(?:=[0-9A-Za-z][0-9A-Za-z.+:~_-]*)?"
)


def fail(message):
    raise ValueError(message)


def checked_run(command, env=None):
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            env=env, check=False)
    if result.returncode or result.stderr:
        detail = result.stderr.decode("utf-8", errors="replace").strip()
        fail(f"コマンドに失敗または警告がありました: {command[0]} "
             f"(終了コード {result.returncode}): {detail}")
    return result.stdout


def check_environment():
    release = pathlib.Path("/etc/os-release").read_text(encoding="utf-8")
    if ('ID=ubuntu\n' not in release or 'VERSION_ID="24.04"\n' not in release
            or checked_run(["dpkg", "--print-architecture"]) != b"amd64\n"):
        fail("Ubuntu 24.04 amd64が必要です。")
    if checked_run(["dpkg-query", "-W", "-f=${db:Status-Status} ${Version}", "apt-offline"]) != b"installed 1.8.5-1":
        fail("apt-offline 1.8.5-1が必要です。")
    if checked_run(["apt-config", "shell", "ARCHIVES", "Dir::Cache::archives/d"]) != b"ARCHIVES='/var/cache/apt/archives/'\n":
        fail("標準のAPTキャッシュ設定が必要です。")
    if CACHE.is_symlink() or not CACHE.is_dir():
        fail("標準のAPTキャッシュディレクトリを確認できません。")


def verify_manifest(bundle, expected):
    if bundle.is_symlink() or not bundle.is_dir():
        fail("bundleは通常のディレクトリである必要があります。")
    manifest = bundle / "SHA256SUMS"
    if not manifest.is_file() or manifest.is_symlink():
        fail("bundleのSHA256SUMSがありません。")
    if digest_file(manifest) != check_digest(expected):
        fail("bundleのSHA256SUMS自体のSHA-256が一致しません。")
    recorded = {}
    for line in manifest.read_text(encoding="utf-8").splitlines():
        match = re.fullmatch(r"([0-9a-f]{64})  (\./[A-Za-z0-9_./-]+)", line)
        if not match or match[2] in recorded or ".." in pathlib.PurePosixPath(match[2]).parts:
            fail("bundleの一覧形式が不正です。")
        recorded[match[2]] = match[1]
    actual = {}
    for path in bundle.rglob("*"):
        if path.is_symlink() or not (path.is_dir() or path.is_file()):
            fail(f"bundle内にリンクまたは特殊ファイルがあります: {path}")
        if path.is_file() and path != manifest:
            actual["./" + path.relative_to(bundle).as_posix()] = digest_file(path)
    if actual != recorded:
        fail("bundleのファイルとSHA256SUMSが一致しません。")
    for required in ("./packages.zip", "./mapping.tsv", "./combined.sig", "./index-sha256.txt"):
        if required not in recorded:
            fail(f"bundleに必要なファイルがありません: {required}")
    return recorded


def selected_requests(bundle, label):
    request_dir = bundle / "requests" / label
    requests = parse_requests(request_dir, label)
    expected = {item["name"]: item for item in requests}
    found = {}
    with (bundle / "mapping.tsv").open(encoding="utf-8", newline="") as stream:
        reader = csv.DictReader(stream, delimiter="\t")
        if reader.fieldnames != ["request", "deb", "size", "sha256", "index", "inrelease",
                                 "filename", "package", "version", "architecture"]:
            fail("mapping.tsvの形式が不正です。")
        for row in reader:
            if row["request"] != label:
                continue
            name, sha = row["deb"], row["sha256"]
            if (name not in expected or name in found or not HEX256.fullmatch(sha)
                    or not row["size"].isdigit() or int(row["size"]) != expected[name]["size"]):
                fail(f"選択した要求と対応表が一致しません: {name}")
            found[name] = (int(row["size"]), sha)
    if set(found) != set(expected):
        fail("選択した要求と対応表の件数が一致しません。")
    return request_dir, found


def selected_package_records(bundle, label):
    records = {}
    with (bundle / "mapping.tsv").open(encoding="utf-8", newline="") as stream:
        reader = csv.DictReader(stream, delimiter="\t")
        if reader.fieldnames != ["request", "deb", "size", "sha256", "index", "inrelease",
                                 "filename", "package", "version", "architecture"]:
            fail("mapping.tsvの形式が不正です。")
        for row in reader:
            if row["request"] != label:
                continue
            name = row["deb"]
            if (name in records or not HEX256.fullmatch(row["sha256"])
                    or not row["size"].isdigit()
                    or not re.fullmatch(r"[a-z0-9][a-z0-9+.-]*", row["package"])
                    or not re.fullmatch(r"[0-9][A-Za-z0-9.+:~\-]*", row["version"])
                    or not re.fullmatch(r"[a-z0-9][a-z0-9-]*", row["architecture"])):
                fail(f"ドライバーbundleのパッケージ索引情報が不正です: {name}")
            records[name] = row
    return records


def state_snapshot():
    def line(path):
        return f"{digest_file(path)}  {path}\n"

    lists = pathlib.Path("/var/lib/apt/lists")
    list_paths = sorted((p for p in lists.iterdir()
                         if p.name != "lock" and (p.is_file() or p.is_symlink())),
                        key=lambda p: os.fsencode(str(p)))
    if not list_paths:
        fail("APT索引がありません。")
    sources = []
    for path in (pathlib.Path("/etc/apt/sources.list"), pathlib.Path("/etc/apt/preferences")):
        if path.exists():
            sources.append(path)
    for directory in (pathlib.Path("/etc/apt/sources.list.d"),
                      pathlib.Path("/etc/apt/preferences.d")):
        if directory.is_dir():
            sources.extend(sorted((p for p in directory.iterdir() if p.is_file() or p.is_symlink()),
                                  key=lambda p: os.fsencode(str(p))))
    if not sources:
        fail("APTソース設定がありません。")
    config = checked_run(["apt-config", "dump"])
    return {
        "dpkg-status.sha256": line(pathlib.Path("/var/lib/dpkg/status")).encode(),
        "apt-config.sha256": (hashlib.sha256(config).hexdigest() + "  -\n").encode(),
        "apt-lists.sha256": "".join(map(line, list_paths)).encode(),
        "apt-sources-and-preferences.sha256": "".join(map(line, sources)).encode(),
        "held-packages.txt": checked_run(["apt-mark", "showhold"]),
    }


def check_state(request_dir):
    state = state_snapshot()
    for name, value in state.items():
        if (request_dir / "state" / name).read_bytes() != value:
            fail(f"現在の対象状態が要求作成時と一致しません: {name}")
    return state


def check_plan(request_dir, run):
    mode = (request_dir / "mode.txt").read_text(encoding="utf-8").strip()
    if mode == "packages":
        packages = (request_dir / "requested-packages.txt").read_text(encoding="utf-8").splitlines()
        if not packages or any(not PACKAGE.fullmatch(package) for package in packages):
            fail("要求パッケージの形式が不正です。")
        action = ["install", *packages]
    elif mode == "upgrade":
        action = ["upgrade"]
    else:
        fail("要求モードが不正です。")
    cache = run / "apt-cache"
    (cache / "partial").mkdir(parents=True, mode=0o700)
    config = run / "request-apt.conf"
    if not re.fullmatch(r"/[A-Za-z0-9_./-]+", str(run)):
        fail("結果保存先のパスは英数字、/、.、_、-のみ使用できます。")
    config.write_text(f'Dir::Cache::archives "{cache}";\n'
                      'Dir::Cache::pkgcache "";\nDir::Cache::srcpkgcache "";\n',
                      encoding="utf-8")
    env = dict(os.environ, APT_CONFIG=str(config), LC_ALL="C")
    simulation = checked_run(["apt-get", "-s", "-V", *action], env=env)
    (run / "simulation.log").write_bytes(simulation)
    if simulation != (request_dir / "simulation.log").read_bytes():
        fail("現在のAPTシミュレーションが要求作成時と一致しません。")
    uris = checked_run(["apt-get", "-qq", "--print-uris", *action], env=env)
    (run / "expected.sig").write_bytes(uris)
    if uris != (request_dir / "packages.sig").read_bytes():
        fail("現在のAPT取得要求が元の要求と一致しません。")


def portable_plan(bundle, manifest_sha, label, run):
    verify_manifest(bundle, manifest_sha)
    request_dir, selected = selected_requests(bundle, label)
    package_records = selected_package_records(bundle, label)
    if (request_dir / "mode.txt").read_text(encoding="utf-8").strip() != "packages":
        fail("固定ドライバーbundleではパッケージ指定要求だけを使用できます。")
    packages = (request_dir / "requested-packages.txt").read_text(encoding="utf-8").splitlines()
    if len(packages) != 1 or not DRIVER_PACKAGE.fullmatch(packages[0]):
        fail("要求はNVIDIA関連パッケージを1つだけ指定してください。")
    if checked_run(["dpkg", "--audit"]):
        fail("dpkgに未完了の処理があります。")

    before = state_snapshot()
    cache = run / "apt-cache"
    (cache / "partial").mkdir(parents=True, mode=0o700)
    if not re.fullmatch(r"/[A-Za-z0-9_./-]+", str(run)):
        fail("結果保存先のパスは英数字、/、.、_、-のみ使用できます。")
    config = run / "request-apt.conf"
    config.write_text(f'Dir::Cache::archives "{cache}";\n'
                      'Dir::Cache::pkgcache "";\nDir::Cache::srcpkgcache "";\n',
                      encoding="utf-8")
    env = dict(os.environ, APT_CONFIG=str(config), LC_ALL="C")
    action = ["install", *packages]
    simulation = checked_run(["apt-get", "-s", "-V", *action], env=env)
    driver_name = packages[0].split("=", 1)[0]
    if not re.search(rb"^Inst\s+" + re.escape(driver_name.encode()) +
                     rb"(?::[a-z0-9-]+)?(?:\s|\[)", simulation, re.MULTILINE):
        fail("対象ホストのAPT計画に選択したNVIDIAパッケージの導入または更新がありません。")
    (run / "simulation.log").write_bytes(simulation)
    raw_uris = checked_run(["apt-get", "-qq", "--print-uris", *action], env=env)
    needed = {}
    for line in raw_uris.decode("utf-8").splitlines():
        match = REQUEST.fullmatch(line)
        if not match:
            fail("対象ホストのAPT取得要求に未対応の形式があります。")
        _, name, size, kind, checksum = match.groups()
        if name in needed:
            fail(f"対象ホストのAPT取得要求にdebの重複があります: {name}")
        source = selected.get(name)
        if source is None or source[0] != int(size):
            fail(f"固定bundleに対象ホストで必要なdebがありません: {name}")
        record = package_records.get(name)
        if record is None:
            fail(f"対象debの検証済みパッケージ情報がありません: {name}")
        target_record = checked_run(
            ["apt-cache", "show", f"{record['package']}={record['version']}"], env=env)
        matching = []
        fields = {}
        for raw in target_record.decode("utf-8").splitlines() + [""]:
            if not raw:
                if fields and (fields.get("Package"), fields.get("Version"), fields.get("Architecture")) == (
                        record["package"], record["version"], record["architecture"]):
                    matching.append((fields.get("Filename"), fields.get("Size"), fields.get("SHA256", "").lower()))
                fields = {}
            elif raw[:1].isspace():
                continue
            else:
                key, separator, value = raw.partition(":")
                if separator:
                    fields[key] = value.strip()
        expected_record = (record["filename"], record["size"], record["sha256"])
        if not matching or set(matching) != {expected_record}:
            fail(f"対象APT索引のSHA-256がbundle内のdebと一致しません: {name}")
        needed[name] = (int(size), source[1], kind, checksum.lower() if checksum else None)
    if not needed:
        fail("選択したドライバー系列に取得対象debがありません。既に適用済みか確認してください。")
    if state_snapshot() != before:
        fail("確認中に対象のAPTまたはパッケージ状態が変化しました。")
    return request_dir, needed, simulation


def check_target_digest(path, kind, expected):
    if not kind:
        return
    algorithm = {"MD5Sum": "md5", "SHA256": "sha256", "SHA512": "sha512"}[kind]
    if digest_file(path, algorithm) != expected:
        fail(f"対象ホストのAPT索引チェックサムとdebが一致しません: {path.name}")


def prepare_portable(bundle, manifest_sha, label, run):
    _, needed, _ = portable_plan(bundle, manifest_sha, label, run)
    destination = run / "selected.zip"
    with zipfile.ZipFile(bundle / "packages.zip") as source, \
            zipfile.ZipFile(destination, "w", compression=zipfile.ZIP_STORED) as target:
        members = zip_members(source)
        if not set(needed).issubset(members):
            fail("固定bundleの取得ZIPに対象ホストで必要なdebがありません。")
        for name, (size, sha, kind, checksum) in needed.items():
            info = members[name]
            if info.file_size != size:
                fail(f"debのサイズが対象ホストのAPT要求と一致しません: {name}")
            digest = hashlib.sha256()
            temp = run / "deb-check"
            with source.open(info) as inp, temp.open("wb") as out:
                while block := inp.read(1024 * 1024):
                    digest.update(block)
                    out.write(block)
            if digest.hexdigest() != sha:
                fail(f"debのSHA-256が検証済みbundleの索引と一致しません: {name}")
            check_target_digest(temp, kind, checksum)
            temp.unlink()
            cached = CACHE / name
            if cached.exists() or cached.is_symlink():
                if (cached.is_symlink() or not cached.is_file()
                        or cached.stat().st_size != size or digest_file(cached) != sha):
                    fail(f"同名のAPTキャッシュdebがbundleと一致しません: {cached}")
                check_target_digest(cached, kind, checksum)
                continue
            with source.open(info) as inp, target.open(name, "w") as out:
                while block := inp.read(1024 * 1024):
                    out.write(block)
    os.chmod(destination, 0o600)
    ready_or_verify(destination, digest_file(destination), False, allow_empty=True)
    print(f"対象ホストで必要なdeb: {len(needed)} 件")
    with zipfile.ZipFile(destination) as selected:
        print(f"新たに取り込むdeb: {len(selected.namelist())} 件")
    print(f"選択ZIP: {destination}")
    print(f"選択ZIPのSHA-256: {digest_file(destination)}")
    print("対象ホストの依存関係とAPT取得要求を確認しました。")


def check_portable_cached(bundle, manifest_sha, label, run):
    _, needed, _ = portable_plan(bundle, manifest_sha, label, run)
    for name, (size, sha, kind, checksum) in needed.items():
        target = CACHE / name
        if target.is_symlink() or not target.is_file():
            fail(f"キャッシュに必要な通常のdebがありません: {target}")
        if target.stat().st_size != size or digest_file(target) != sha:
            fail(f"キャッシュのdebが検証済みbundleと一致しません: {target}")
        check_target_digest(target, kind, checksum)
    print(f"対象ホストで必要なdebとAPTキャッシュを確認しました: {len(needed)} 件")


def prepare(bundle, expected, label, run):
    verify_manifest(bundle, expected)
    request_dir, selected = selected_requests(bundle, label)
    if checked_run(["dpkg", "--audit"]):
        fail("dpkgに未完了の処理があります。")
    original_state = check_state(request_dir)
    check_plan(request_dir, run)
    if check_state(request_dir) != original_state:
        fail("確認中に対象状態が変化しました。")
    destination = run / "selected.zip"
    with zipfile.ZipFile(bundle / "packages.zip") as source, \
            zipfile.ZipFile(destination, "w", compression=zipfile.ZIP_STORED) as target:
        members = zip_members(source)
        if not set(selected).issubset(members):
            fail("取得ZIPに選択した要求のdebがありません。")
        for name, (size, sha) in selected.items():
            info = members[name]
            if info.file_size != size:
                fail(f"debのサイズが一致しません: {name}")
            digest = hashlib.sha256()
            with source.open(info) as inp, target.open(name, "w") as out:
                while block := inp.read(1024 * 1024):
                    digest.update(block)
                    out.write(block)
            if digest.hexdigest() != sha:
                fail(f"debのSHA-256が一致しません: {name}")
    os.chmod(destination, 0o600)
    if check_state(request_dir) != original_state:
        fail("準備中に対象状態が変化しました。")
    ready_or_verify(destination, digest_file(destination), False)
    print(f"選択要求: {label}、deb: {len(selected)} 件")
    print(f"選択ZIP: {destination}")
    print(f"選択ZIPのSHA-256: {digest_file(destination)}")
    print("パッケージの導入・更新やシステムキャッシュへの取り込みは行っていません。")


def check_cached(bundle, expected, label, run):
    verify_manifest(bundle, expected)
    request_dir, selected = selected_requests(bundle, label)
    if checked_run(["dpkg", "--audit"]):
        fail("dpkgに未完了の処理があります。")
    original_state = check_state(request_dir)
    check_plan(request_dir, run)
    for name, (size, sha) in selected.items():
        target = CACHE / name
        if target.is_symlink() or not target.is_file():
            fail(f"キャッシュに通常のdebがありません: {target}")
        if target.stat().st_size != size or digest_file(target) != sha:
            fail(f"キャッシュのdebが一致しません: {target}")
    if check_state(request_dir) != original_state:
        fail("確認中に対象状態が変化しました。")
    print(f"選択要求: {label}、キャッシュの照合: {len(selected)} 件")


def ready_or_verify(path, expected, verify, allow_empty=False):
    if path.is_symlink() or not path.is_file():
        fail("選択ZIPが通常のファイルではありません。")
    if digest_file(path) != check_digest(expected):
        fail("選択ZIPのSHA-256が一致しません。")
    with zipfile.ZipFile(path) as archive:
        members = zip_members(archive)
        if not members and not allow_empty:
            fail("選択ZIPが空です。")
        for name, info in members.items():
            if not re.fullmatch(r"[A-Za-z0-9_.:%+~-]+\.deb", name):
                fail(f"ZIPにdeb以外があります: {name}")
            digest = hashlib.sha256()
            with archive.open(info) as stream:
                while block := stream.read(1024 * 1024):
                    digest.update(block)
            target = CACHE / name
            if verify:
                if target.is_symlink() or not target.is_file():
                    fail(f"キャッシュに通常のdebがありません: {target}")
                if target.stat().st_size != info.file_size or digest_file(target) != digest.hexdigest():
                    fail(f"キャッシュのdebが一致しません: {target}")
            elif target.exists() or target.is_symlink():
                fail(f"同名のキャッシュが既にあります。上書きしません: {target}")
    print(f"{'キャッシュの照合' if verify else '取り込み前の同名ファイル不在確認'}: {len(members)} 件")
    return len(members)


class Tee:
    def __init__(self, stream, log):
        self.stream, self.log = stream, log

    def write(self, text):
        self.stream.write(text)
        self.stream.flush()
        self.log.write(text)
        self.log.flush()

    def flush(self):
        self.stream.flush()
        self.log.flush()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="operation", required=True)
    for mode in ("prepare", "check-cached", "prepare-portable", "check-portable-cached"):
        command = sub.add_parser(mode)
        command.add_argument("--bundle", type=pathlib.Path, required=True)
        command.add_argument("--manifest-sha256", required=True)
        command.add_argument("--request", required=True, help="例: nvidia-driver-535")
    for mode in ("ready", "verify-cache"):
        command = sub.add_parser(mode)
        command.add_argument("--zip", type=pathlib.Path, required=True)
        command.add_argument("--zip-sha256", required=True)
        if mode == "ready":
            command.add_argument("--allow-empty", action="store_true")
        if mode == "ready":
            command.add_argument("--bundle", type=pathlib.Path)
            command.add_argument("--manifest-sha256")
            command.add_argument("--request")
    for command in sub.choices.values():
        command.add_argument("--output-dir", type=pathlib.Path, required=True)
    args = parser.parse_args()
    os.environ["PATH"] = "/usr/sbin:/usr/bin:/sbin:/bin"
    os.environ["LC_ALL"] = "C"
    if os.geteuid() == 0 or os.environ.get("APT_CONFIG"):
        parser.error("一般ユーザーで実行し、APT_CONFIGは設定しないでください。")
    if not args.output_dir.is_dir():
        parser.error("結果保存先ディレクトリがありません。")
    if args.operation in ("prepare", "check-cached", "prepare-portable", "check-portable-cached") and not re.fullmatch(r"[a-z0-9][a-z0-9-]{0,127}", args.request):
        parser.error("要求ラベルには小文字英数字とハイフンを使用してください。")
    os.umask(0o077)
    run = pathlib.Path(tempfile.mkdtemp(prefix="apt-offline-package-import.",
                                        dir=args.output_dir.resolve()))
    os.chmod(run, 0o700)
    print(f"結果ディレクトリ: {run}", flush=True)
    with (run / "run.log").open("w", encoding="utf-8") as log:
        stdout, stderr = sys.stdout, sys.stderr
        sys.stdout, sys.stderr = Tee(stdout, log), Tee(stderr, log)
        try:
            print(f"操作: {args.operation}")
            check_environment()
            if args.operation == "prepare":
                prepare(args.bundle, args.manifest_sha256, args.request, run)
            elif args.operation == "check-cached":
                check_cached(args.bundle, args.manifest_sha256, args.request, run)
            elif args.operation == "prepare-portable":
                prepare_portable(args.bundle, args.manifest_sha256, args.request, run)
            elif args.operation == "check-portable-cached":
                check_portable_cached(args.bundle, args.manifest_sha256, args.request, run)
            else:
                if args.operation == "ready":
                    supplied = (args.bundle, args.manifest_sha256, args.request)
                    if any(supplied) and not all(supplied):
                        fail("対象状態の再確認にはbundle、一覧のSHA-256、要求のすべてが必要です。")
                    if all(supplied):
                        if not re.fullmatch(r"[a-z0-9][a-z0-9-]{0,127}", args.request):
                            fail("要求ラベルには小文字英数字とハイフンを使用してください。")
                        verify_manifest(args.bundle, args.manifest_sha256)
                        request_dir, _ = selected_requests(args.bundle, args.request)
                        original_state = check_state(request_dir)
                        check_plan(request_dir, run)
                        if check_state(request_dir) != original_state:
                            fail("確認中に対象状態が変化しました。")
                ready_or_verify(args.zip, args.zip_sha256, args.operation == "verify-cache",
                                getattr(args, "allow_empty", False))
            print("終了コード: 0")
            return 0
        except (ValueError, OSError, UnicodeError, zipfile.BadZipFile, EOFError) as error:
            print(f"エラー: {error}", file=sys.stderr)
            print("終了コード: 1")
            return 1
        finally:
            sys.stdout, sys.stderr = stdout, stderr


if __name__ == "__main__":
    sys.exit(main())
APT_OFFLINE_IMPORT_PY
)" "$@"
}

run_import() {
    local mode=$1 bundle=$2 manifest_sha=$3 request=$4 run_dir=$5
    local prepare_dir selected_sha selected answer tmp rc=0 recheck_dir recheck_zip
    local recheck_sha selected_count
    local -a prepare_dirs recheck_dirs
    [[ $(id -u) -ne 0 ]] || fail 'rootではなく一般ユーザーで実行してください。'
    [[ -z ${APT_CONFIG-} ]] || fail 'APT_CONFIGを指定した環境には対応していません。'
    if [[ $mode == check-cached || $mode == portable-check-cached ]]; then
        local operation=check-cached
        [[ $mode != portable-check-cached ]] || operation=check-portable-cached
        run_python "$operation" \
            --bundle "$bundle" --manifest-sha256 "$manifest_sha" \
            --request "$request" --output-dir "$run_dir"
        return
    fi
    mkdir "$run_dir/prepare"
    printf '\n== 選択系列の準備と対象状態の確認 ==\n'
    local prepare_operation=prepare
    [[ $mode != portable-check && $mode != portable-install ]] || prepare_operation=prepare-portable
    run_python "$prepare_operation" \
        --bundle "$bundle" --manifest-sha256 "$manifest_sha" \
        --request "$request" --output-dir "$run_dir/prepare" ||
        fail '選択系列の準備に失敗しました。途中のZIPは使用しないでください。'
    find "$run_dir/prepare" -mindepth 1 -maxdepth 1 \
        -type d -name 'apt-offline-package-import.*' -print0 >"$run_dir/prepare-dirs.nul" ||
        fail '準備結果ディレクトリの一覧を作成できません。'
    mapfile -d '' -t prepare_dirs <"$run_dir/prepare-dirs.nul"
    ((${#prepare_dirs[@]} == 1)) || fail '準備結果ディレクトリを特定できません。'
    prepare_dir=${prepare_dirs[0]}
    selected=$prepare_dir/selected.zip
    [[ -f $selected && ! -L $selected && -f $prepare_dir/run.log ]] ||
        fail '選択ZIPまたは準備ログがありません。'
    selected_sha=$(sed -n 's/^選択ZIPのSHA-256: //p' "$prepare_dir/run.log")
    [[ $selected_sha =~ ^[0-9a-f]{64}$ ]] ||
        fail '選択ZIPのSHA-256を準備ログから確認できません。'
    printf 'シミュレーション: %s\n選択ZIP: %s\n選択ZIPのSHA-256: %s\n' \
        "$prepare_dir/simulation.log" "$selected" "$selected_sha"

    if [[ $mode == check || $mode == portable-check ]]; then
        printf 'check: システムキャッシュへの取り込みは行っていません。\n'
        return
    fi
    [[ -t 0 ]] || fail '対象ホストの対話端末から実行してください。'
    printf '\n== 対象ホスト: debのキャッシュ取り込み ==\n'
    printf 'sudo apt-offline installを実行し、/var/cache/apt/archives/に選択したdebをコピーします。\n'
    printf 'パッケージのインストール・アップグレードは行いません。\n'
    printf '他のAPT・dpkg操作やキャッシュ、索引、設定、鍵の変更を同時に行わないでください。\n'
    printf '失敗・中断時はキャッシュと一時領域が部分的に変更され、自動では戻りません。\n'
    printf '準備結果のsimulation.log、削除対象、互換性を確認し、続行しますか [y/N]: '
    IFS= read -r answer </dev/tty || fail '操作確認を読み取れませんでした。'
    [[ $answer == y || $answer == Y ]] || fail '作業員が処理を中止しました。'
    printf '操作確認: 承認\n'
    mkdir "$run_dir/ready"
    if [[ $mode == portable-install ]]; then
        run_python ready --zip "$selected" --zip-sha256 "$selected_sha" \
            --allow-empty --output-dir "$run_dir/ready" ||
            fail '取り込み直前の確認に失敗しました。'
        mkdir "$run_dir/portable-recheck"
        run_python prepare-portable --bundle "$bundle" --manifest-sha256 "$manifest_sha" \
            --request "$request" --output-dir "$run_dir/portable-recheck" ||
            fail '取り込み直前の対象別再確認に失敗しました。'
        find "$run_dir/portable-recheck" -mindepth 1 -maxdepth 1 \
            -type d -name 'apt-offline-package-import.*' -print0 >"$run_dir/recheck-dirs.nul" ||
            fail '再確認結果ディレクトリの一覧を作成できません。'
        mapfile -d '' -t recheck_dirs <"$run_dir/recheck-dirs.nul"
        ((${#recheck_dirs[@]} == 1)) || fail '再確認結果ディレクトリを特定できません。'
        recheck_dir=${recheck_dirs[0]}
        recheck_zip=$recheck_dir/selected.zip
        recheck_sha=$(sha256sum <"$recheck_zip")
        recheck_sha=${recheck_sha%% *}
        [[ $recheck_sha == "$selected_sha" ]] &&
            cmp -s "$prepare_dir/simulation.log" "$recheck_dir/simulation.log" ||
            fail '確認後に対象ホストのAPT計画または必要debが変化しました。'
    else
        run_python ready \
            --zip "$selected" --zip-sha256 "$selected_sha" --bundle "$bundle" \
            --manifest-sha256 "$manifest_sha" --request "$request" --output-dir "$run_dir/ready" ||
            fail '取り込み直前の確認に失敗しました。'
    fi
    if [[ $mode == portable-install ]]; then
        selected_count=$(/usr/bin/python3 -c \
            'import sys, zipfile; print(len(zipfile.ZipFile(sys.argv[1]).namelist()))' "$selected") ||
            fail '選択ZIPのdeb件数を確認できません。'
        if [[ $selected_count == 0 ]]; then
            mkdir "$run_dir/verify-cache"
            run_python check-portable-cached --bundle "$bundle" \
                --manifest-sha256 "$manifest_sha" --request "$request" \
                --output-dir "$run_dir/verify-cache" ||
                fail '取り込み対象debが既にあることを確認できません。'
            printf '必要なdebはすべてAPTキャッシュに存在します。追加取り込みはありません。\n'
            return
        fi
    fi
    tmp=$(mktemp -d "$run_dir/apt-offline-tmp.XXXXXXXX") ||
        fail '一時ディレクトリを作成できません。'
    chmod 700 "$tmp"
    printf "+ sudo -p '%s' /usr/bin/env LC_ALL=C TMPDIR=%q /usr/bin/apt-offline install --skip-bug-reports --skip-changelog %q\n" \
        "$AUTH_PROMPT" "$tmp" "$selected"
    printf '以降、失敗・中断してもキャッシュが部分的に変更される可能性があります。\n'
    if sudo -p "$AUTH_PROMPT" /usr/bin/env LC_ALL=C TMPDIR="$tmp" /usr/bin/apt-offline install \
        --skip-bug-reports --skip-changelog "$selected" 2>&1 | tee "$run_dir/install.log"; then
        printf 'apt-offline installの終了コード: 0\n'
    else
        printf 'エラー: apt-offline installまたはログの保存に失敗しました。\n' >&2
        rc=1
    fi
    local grep_rc=0
    grep -Eq 'ERROR:|Traceback \(most recent call last\)|Interrupted by user' "$run_dir/install.log" || grep_rc=$?
    if (( grep_rc == 0 )); then
        printf 'エラー: apt-offlineのログにエラーがあります。\n' >&2
        rc=1
    elif (( grep_rc != 1 )); then
        printf 'エラー: apt-offlineのログを確認できません。\n' >&2
        rc=1
    fi
    mkdir "$run_dir/verify-cache"
    if [[ $mode == portable-install ]]; then
        run_python check-portable-cached --bundle "$bundle" \
            --manifest-sha256 "$manifest_sha" --request "$request" \
            --output-dir "$run_dir/verify-cache" ||
            rc=1
    elif ! run_python verify-cache \
            --zip "$selected" --zip-sha256 "$selected_sha" --output-dir "$run_dir/verify-cache"; then
        printf 'エラー: キャッシュの照合に失敗しました。\n' >&2
        rc=1
    fi
    printf 'apt-offlineの一時領域: %s\n' "$tmp"
    if (( rc != 0 )); then
        fail 'キャッシュが部分的に変更された可能性があります。ログを確認し、無条件に再実行しないでください。'
    fi
    printf '選択した全debのキャッシュへの取り込みを確認しました。パッケージの導入は行っていません。\n'
}

[[ $# == 5 && ( $1 == check || $1 == check-cached || $1 == install ||
    $1 == portable-check || $1 == portable-check-cached || $1 == portable-install ) ]] || { usage >&2; exit 2; }
mode=$1
bundle=$2
manifest_sha=$3
request=$4
parent=$5
[[ $manifest_sha =~ ^[0-9a-f]{64}$ ]] ||
    { printf 'エラー: SHA256SUMS自体のSHA-256を小文字の64桁で指定してください。\n' >&2; exit 2; }
[[ $request =~ ^[a-z0-9][a-z0-9-]{0,127}$ ]] ||
    { printf 'エラー: 要求ラベルには小文字英数字とハイフンを使用してください。\n' >&2; exit 2; }
[[ -d $parent && -w $parent ]] ||
    { printf 'エラー: 結果保存先ディレクトリを使用できません: %s\n' "$parent" >&2; exit 1; }
parent=$(cd -- "$parent" && pwd -P) || exit 1
umask 077
start_timestamp=$(date '+%Y%m%d-%H%M%S') || exit 1
run_dir=$(mktemp -d "$parent/apt-offline-package-import.$start_timestamp.XXXXXXXX") || exit 1
chmod 700 "$run_dir" || exit 1
log_file=$run_dir/run.log

set +e
(
    set -Eeuo pipefail
    trap 'rc=$?; printf "\nエラー: 処理が失敗しました (行 %s、終了コード %s)。\n" "$LINENO" "$rc" >&2' ERR
    trap 'rc=$?; printf "終了コード: %s\n" "$rc"' EXIT
    printf '開始: %s\nホスト: %s\n操作: %s\n結果ディレクトリ: %s\nログ: %s\n' \
        "$(date -Is)" "$(hostname)" "$mode" "$run_dir" "$log_file"
    run_import "$mode" "$bundle" "$manifest_sha" "$request" "$run_dir"
    printf '終了: %s\n' "$(date -Is)"
) 2>&1 | tee "$log_file"
statuses=("${PIPESTATUS[@]}")
if [[ ${statuses[1]} -ne 0 ]]; then
    printf 'エラー: ログを保存できませんでした: %s\n' "$log_file" >&2
    exit 1
fi
exit "${statuses[0]}"
