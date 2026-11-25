#!/usr/bin/env bash

set -uo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C

usage() {
    cat <<'EOF'
使用方法:
  bash apt-offline-package-download.sh check <索引ZIP> <索引ZIPのSHA-256> <結果保存先ディレクトリ> <要求bundle> <SHA256SUMS自体のSHA-256> [<要求bundle> <SHA256SUMS自体のSHA-256> ...]
  bash apt-offline-package-download.sh get   <索引ZIP> <索引ZIPのSHA-256> <結果保存先ディレクトリ> <要求bundle> <SHA256SUMS自体のSHA-256> [<要求bundle> <SHA256SUMS自体のSHA-256> ...]

check: 署名検証済み索引とパッケージ取得要求を非特権で照合する。
get: 同じ確認の後、debを取得して検証し、bundleを作成する。
どちらもsudoやパッケージのインストール・更新は行わない。
ハッシュは入力ファイルとは独立した信頼できる経路で受け取る。
EOF
}

if (( $# < 6 )) || [[ $1 != check && $1 != get ]] || (( ($# - 4) % 2 != 0 )); then
    usage >&2
    exit 2
fi

mode=$1
index=$2
index_sha=$3
parent=$4
shift 4
[[ $index_sha =~ ^[0-9a-f]{64}$ ]] ||
    { printf 'エラー: 索引ZIPのSHA-256を小文字の64桁で指定してください。\n' >&2; exit 2; }

args=()
while (( $# )); do
    [[ $2 =~ ^[0-9a-f]{64}$ ]] ||
        { printf 'エラー: 要求bundleのSHA256SUMS自体のSHA-256を小文字の64桁で指定してください。\n' >&2; exit 2; }
    args+=(--request "$1" "$2")
    shift 2
done

exec /usr/bin/python3 -c "$(cat <<'APT_OFFLINE_DOWNLOAD_PY'
#!/usr/bin/python3
"""Combine package requests using a previously verified APT index bundle."""

import argparse
import bz2
import datetime
import email.utils
import gzip
import hashlib
import lzma
import os
import pathlib
import posixpath
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import urllib.parse
import zipfile

import apt_pkg

HEX256 = re.compile(r"[0-9a-f]{64}")
REQUEST = re.compile(
    r"'(https?://[^'\s]+)' ([A-Za-z0-9_.:%+~-]+\.deb) ([1-9][0-9]*)"
    r"(?: (MD5Sum|SHA256|SHA512):([0-9a-fA-F]+))?"
)
STATE_FILES = (
    "apt-config.sha256", "apt-lists.sha256", "apt-sources-and-preferences.sha256",
    "dpkg-status.sha256", "held-packages.txt",
)


def fail(message):
    raise ValueError(message)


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


def copy_input_bundle(source, destination, expected):
    source = pathlib.Path(source)
    if source.is_symlink() or not source.is_dir():
        fail(f"要求bundleが通常のディレクトリではありません: {source}")
    for path in source.rglob("*"):
        if path.is_symlink() or not (path.is_dir() or path.is_file()):
            fail(f"要求bundleにリンクまたは特殊ファイルがあります: {path}")
    shutil.copytree(source, destination)
    manifest = destination / "SHA256SUMS"
    if not manifest.is_file() or digest_file(manifest) != check_digest(expected):
        fail(f"要求bundleの一覧SHA-256が一致しません: {source}")
    actual = {}
    for path in destination.rglob("*"):
        if path.is_file() and path != manifest:
            actual["./" + path.relative_to(destination).as_posix()] = digest_file(path)
    recorded = {}
    for line in manifest.read_text(encoding="utf-8").splitlines():
        match = re.fullmatch(r"([0-9a-f]{64})  (\./[A-Za-z0-9_./-]+)", line)
        if not match or match[2] in recorded or ".." in pathlib.PurePosixPath(match[2]).parts:
            fail(f"要求bundleの一覧形式が不正です: {source}")
        recorded[match[2]] = match[1]
    if actual != recorded:
        fail(f"要求bundleのファイルと一覧が一致しません: {source}")
    required = {"./packages.sig", "./simulation.log", "./mode.txt"}
    required.update("./state/" + name for name in STATE_FILES)
    if not required.issubset(recorded):
        fail(f"要求bundleに必須ファイルがありません: {source}")
    mode = (destination / "mode.txt").read_text(encoding="utf-8").strip()
    if mode not in ("packages", "upgrade"):
        fail(f"要求モードが不正です: {source}")
    if mode == "packages" and "./requested-packages.txt" not in recorded:
        fail(f"パッケージ指定の記録がありません: {source}")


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


def state_lists(bundle):
    result = {}
    for line in (bundle / "state/apt-lists.sha256").read_text(encoding="utf-8").splitlines():
        match = re.fullmatch(r"([0-9a-f]{64})  /var/lib/apt/lists/([^/]+)", line)
        if not match or match[2] in result:
            fail("索引状態の記録形式が不正です。")
        result[match[2]] = match[1]
    return result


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


def release_fresh(data, name):
    fields = {}
    for line in data.decode("utf-8").splitlines():
        if line.startswith(("Date:", "Valid-Until:")):
            key, value = line.split(":", 1)
            if key in fields:
                fail(f"Releaseの日付が重複しています: {name}")
            fields[key] = value.strip()
    now = datetime.datetime.now(datetime.timezone.utc)
    if "Date" not in fields:
        fail(f"ReleaseにDateがありません: {name}")
    for key, value in fields.items():
        try:
            date = email.utils.parsedate_to_datetime(value)
            if date.tzinfo is None:
                raise ValueError("timezone missing")
        except (ValueError, TypeError, OverflowError):
            fail(f"Releaseの日付が不正です: {name} {key}")
        if key == "Date" and date > now + datetime.timedelta(seconds=10):
            fail(f"Releaseの日付が未来です: {name}")
        if key == "Valid-Until" and date < now:
            fail(f"Releaseの有効期限が切れています: {name}")
    return "Valid-Until" in fields


def paragraphs(stream):
    fields = {}
    for raw in stream:
        if len(raw) > 1024 * 1024:
            fail("Packages索引の行が大きすぎます。")
        if raw in (b"\n", b"\r\n"):
            if fields:
                yield fields
                fields = {}
            continue
        if raw.startswith((b" ", b"\t")):
            continue
        key, sep, value = raw.rstrip(b"\r\n").partition(b":")
        if not sep:
            fail("Packages索引の形式が不正です。")
        key = key.decode("ascii")
        if key in fields:
            fail(f"Packages索引に重複フィールドがあります: {key}")
        fields[key] = value.strip().decode("utf-8")
    if fields:
        yield fields


def index_release(index_name, base_url):
    prefix = apt_pkg.uri_to_filename(base_url)
    if not index_name.startswith(prefix):
        return None
    suffix = index_name[len(prefix):]
    if suffix == "Packages":
        return prefix + "InRelease"
    match = re.fullmatch(r"dists_([^_]+)_.+_binary-[A-Za-z0-9-]+_Packages", suffix)
    return prefix + "dists_" + match[1] + "_InRelease" if match else None


def inspect_indexes(index_zip, state, requests, work):
    needed = {}
    for request in requests:
        needed.setdefault(posixpath.basename(request["path"]), []).append(request)
    found = {id(request): [] for request in requests}
    freshness = set()
    with zipfile.ZipFile(index_zip) as archive:
        members = zip_members(archive)
        for name, info in members.items():
            match = re.fullmatch(r"(.+_Packages)\.(gz|xz|bz2)", name)
            if not match:
                continue
            index_name, extension = match.groups()
            if index_name not in state:
                continue
            if info.file_size > 256 * 1024 * 1024:
                fail(f"圧縮索引が大きすぎます: {name}")
            target = work / "packages-index"
            opener = {"gz": lambda stream: gzip.GzipFile(fileobj=stream),
                      "xz": lzma.LZMAFile, "bz2": bz2.BZ2File}[extension]
            digest = hashlib.sha256()
            total = 0
            with archive.open(info) as compressed, opener(compressed) as source, target.open("wb") as out:
                for block in iter(lambda: source.read(1024 * 1024), b""):
                    total += len(block)
                    if total > 2 * 1024 * 1024 * 1024:
                        fail(f"展開した索引が大きすぎます: {name}")
                    digest.update(block)
                    out.write(block)
            if digest.hexdigest() != state[index_name]:
                continue
            with target.open("rb") as stream:
                for fields in paragraphs(stream):
                    filename = fields.get("Filename")
                    if not filename:
                        continue
                    file_path = posixpath.normpath(filename)
                    if (file_path.startswith("/") or file_path == ".."
                            or file_path.startswith("../") or "\\" in file_path):
                        fail(f"Packages索引に不正なFilenameがあります: {filename}")
                    for request in needed.get(posixpath.basename(file_path), []):
                        suffix = "/" + file_path
                        if not request["path"].endswith(suffix):
                            continue
                        base_path = request["path"][:-len(file_path)]
                        parsed = urllib.parse.urlsplit(request["url"])
                        base_url = urllib.parse.urlunsplit((parsed.scheme, parsed.netloc, base_path, "", ""))
                        release = index_release(index_name, base_url)
                        if not release or release not in members or release not in state:
                            continue
                        release_info = members[release]
                        if release_info.file_size > 8 * 1024 * 1024:
                            fail(f"InReleaseが大きすぎます: {release}")
                        data = archive.read(release_info)
                        if hashlib.sha256(data).hexdigest() != state[release]:
                            continue
                        if release not in freshness:
                            has_expiry = release_fresh(data, release)
                            print(f"索引の期限: {release} " + ("Valid-Until確認済み" if has_expiry else "Valid-Untilなし"))
                            freshness.add(release)
                        sha = fields.get("SHA256", "").lower()
                        if not HEX256.fullmatch(sha) or not fields.get("Size", "").isdigit():
                            fail(f"Packages索引にSHA-256またはサイズがありません: {filename}")
                        package = fields.get("Package", "")
                        version = fields.get("Version", "")
                        architecture = fields.get("Architecture", "")
                        if (not re.fullmatch(r"[a-z0-9][a-z0-9+.-]*", package)
                                or not re.fullmatch(r"[0-9][A-Za-z0-9.+:~\-]*", version)
                                or not re.fullmatch(r"[a-z0-9][a-z0-9-]*", architecture)):
                            fail(f"Packages索引のパッケージ情報が不正です: {filename}")
                        expected_name = f"{package}_{version.replace(':', '%3a')}_{architecture}.deb"
                        if request["name"] != expected_name:
                            continue
                        if int(fields["Size"]) != request["size"]:
                            continue
                        kind = request["kind"]
                        if kind:
                            key = {"MD5Sum": "MD5sum", "SHA256": "SHA256", "SHA512": "SHA512"}[kind]
                            if fields.get(key, "").lower() != request["checksum"]:
                                continue
                        found[id(request)].append((sha, index_name, release, filename,
                                                   package, version, architecture))
        target = work / "packages-index"
        if target.exists():
            target.unlink()
    for request in requests:
        matches = found[id(request)]
        if not matches:
            fail(f"要求に一致する検証済み索引と対象状態がありません: {request['label']} {request['name']}")
        if len({match[0] for match in matches}) != 1:
            fail(f"要求に対応する索引のSHA-256が競合します: {request['name']}")
        (request["sha256"], request["index"], request["release"], request["filename"],
         request["package"], request["version"], request["architecture"]) = matches[0]


def verify_download(path, selected, work):
    with zipfile.ZipFile(path) as archive:
        members = zip_members(archive)
        if set(members) != set(selected):
            fail("取得ZIPのメンバーが要求の和集合と一致しません。")
        for name, item in members.items():
            request = selected[name]
            if item.file_size != request["size"]:
                fail(f"取得debのサイズが一致しません: {name}")
            digest = hashlib.sha256()
            temp = work / "deb-check"
            with archive.open(item) as stream, temp.open("wb") as out:
                for block in iter(lambda: stream.read(1024 * 1024), b""):
                    digest.update(block)
                    out.write(block)
            if digest.hexdigest() != request["sha256"]:
                fail(f"取得debのSHA-256が索引と一致しません: {name}")
            result = subprocess.run(["dpkg-deb", "--field", str(temp), "Package", "Version", "Architecture"],
                                    stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False)
            if result.returncode:
                fail(f"deb形式を確認できません: {name}: {result.stderr.decode('utf-8', errors='replace').strip()}")
            expected = (f"Package: {request['package']}\nVersion: {request['version']}\n"
                        f"Architecture: {request['architecture']}\n").encode()
            if result.stdout != expected:
                fail(f"debのパッケージ情報が索引と一致しません: {name}")
            temp.unlink()


def verify_bundle_manifest(bundle, work):
    with (work / "bundle-verification.log").open("wb") as log:
        result = subprocess.run(["sha256sum", "-c", "SHA256SUMS"], cwd=bundle,
                                stdout=log, stderr=subprocess.STDOUT,
                                env=dict(os.environ, LC_ALL="C"), check=False)
    if result.returncode:
        fail("成果物のSHA256SUMS照合に失敗しました。bundle-verification.logを確認してください。")
    print("成果物のSHA256SUMS照合: 成功")


def process(args, run):
    if os.geteuid() == 0:
        fail("rootではなく一般ユーザーで実行してください。")
    index = pathlib.Path(args.index_zip)
    if index.is_symlink() or not index.is_file():
        fail("索引ZIPが通常のファイルではありません。")
    index_copy = run / "index.zip"
    shutil.copyfile(index, index_copy)
    index_sha = digest_file(index_copy)
    if index_sha != check_digest(args.index_sha256):
        fail("索引ZIPのSHA-256が一致しません。")
    print(f"索引ZIPのSHA-256: {index_sha}")
    inputs = run / "inputs"
    inputs.mkdir()
    requests = []
    bundles = []
    baseline = None
    labels = set()
    for number, (path, sha) in enumerate(args.request, 1):
        bundle = inputs / f"input-{number:04d}"
        copy_input_bundle(path, bundle, sha)
        mode = (bundle / "mode.txt").read_text(encoding="utf-8").strip()
        if mode == "upgrade":
            label = "system-upgrade"
        else:
            packages = (bundle / "requested-packages.txt").read_text(encoding="utf-8").splitlines()
            if len(packages) == 1 and re.fullmatch(
                    r"(?:nvidia|libnvidia)-[a-z0-9][a-z0-9-]*(?:=[0-9A-Za-z][0-9A-Za-z.+:~_-]*)?",
                    packages[0]):
                label = packages[0].split("=", 1)[0]
            else:
                label = "packages-" + sha[:16]
        if label in labels:
            label += "-" + sha[:16]
        if len(label) > 128:
            fail("要求ラベルが長すぎます。")
        if label in labels:
            fail(f"要求ラベルが重複しています: {label}")
        labels.add(label)
        bundle.rename(inputs / label)
        bundle = inputs / label
        print(f"要求ラベル: {label}")
        current = [(bundle / "state" / name).read_bytes() for name in STATE_FILES]
        if baseline is not None and current != baseline:
            fail(f"要求間で対象状態が一致しません: {label}")
        baseline = current
        bundles.append(bundle)
        requests.extend(parse_requests(bundle, label))
    state = state_lists(bundles[0])
    inspect_indexes(index_copy, state, requests, run)
    selected = {}
    for request in requests:
        old = selected.get(request["name"])
        if old and (old["sha256"], old["size"]) != (request["sha256"], request["size"]):
            fail(f"同一ファイル名の内容が競合します: {request['name']}")
        selected.setdefault(request["name"], request)
    (run / "combined.sig").write_text("".join(item["line"] + "\n" for item in selected.values()), encoding="utf-8")
    with (run / "mapping.tsv").open("w", encoding="utf-8") as out:
        print("request\tdeb\tsize\tsha256\tindex\tinrelease\tfilename\tpackage\tversion\tarchitecture", file=out)
        for item in requests:
            print(item["label"], item["name"], item["size"], item["sha256"],
                  item["index"], item["release"], item["filename"],
                  item["package"], item["version"], item["architecture"], sep="\t", file=out)
    print(f"要求 {len(requests)} 件、重複除去後 {len(selected)} 件。")
    if args.operation == "check":
        print("check: 取得は行っていません。")
        return
    version = subprocess.run(["apt-offline", "--version"], text=True, stdout=subprocess.PIPE,
                             stderr=subprocess.PIPE, check=False)
    if version.returncode != 0 or version.stdout.strip() != "1.8.5":
        fail("オンライン側のapt-offline 1.8.5が必要です。")
    downloads, cache = run / "downloads", run / "cache"
    downloads.mkdir()
    cache.mkdir()
    download = run / "download.zip"
    command = ["apt-offline", "get", str(run / "combined.sig"), "--bundle", str(download),
               "--download-dir", str(downloads), "--cache-dir", str(cache), "--threads", "1"]
    print("apt-offline getを一般ユーザーで実行します。", flush=True)
    with (run / "download.log").open("wb") as log:
        result = subprocess.run(command, stdout=log, stderr=subprocess.STDOUT, check=False)
    if result.returncode != 0:
        fail(f"apt-offline getが失敗しました: {result.returncode}。download.logを確認してください。")
    log_text = (run / "download.log").read_text(encoding="utf-8", errors="replace")
    if re.search(r"ERROR:|Traceback \(most recent call last\)|Interrupted by user|Some items failed to download",
                 log_text, re.IGNORECASE):
        fail("取得ログにエラーがあります。download.logを確認してください。")
    if not download.is_file():
        fail("取得ZIPがありません。download.logを確認してください。")
    verify_download(download, selected, run)
    bundle = run / "bundle-staging"
    bundle.mkdir()
    shutil.move(download, bundle / "packages.zip")
    shutil.copytree(inputs, bundle / "requests")
    shutil.copyfile(run / "mapping.tsv", bundle / "mapping.tsv")
    shutil.copyfile(run / "combined.sig", bundle / "combined.sig")
    (bundle / "index-sha256.txt").write_text(index_sha + "\n", encoding="ascii")
    with (bundle / "SHA256SUMS").open("w", encoding="utf-8") as out:
        for path in sorted(bundle.rglob("*")):
            if path.is_file() and path != bundle / "SHA256SUMS":
                print(f"{digest_file(path)}  ./{path.relative_to(bundle).as_posix()}", file=out)
    verify_bundle_manifest(bundle, run)
    zip_sha = digest_file(bundle / "packages.zip")
    manifest_sha = digest_file(bundle / "SHA256SUMS")
    with zipfile.ZipFile(index_copy) as archive:
        for release in sorted({item["release"] for item in requests}):
            release_fresh(archive.read(release), release)
    bundle.rename(run / "bundle")
    print(f"ZIPのSHA-256: {zip_sha}")
    print(f"一覧のSHA-256: {manifest_sha}")
    print(f"成果物: {run / 'bundle'}")


def main():
    os.environ["PATH"] = "/usr/sbin:/usr/bin:/sbin:/bin"
    os.environ["LC_ALL"] = "C"
    parser = argparse.ArgumentParser(description="検証済み索引に基づくパッケージ要求の統合・取得")
    parser.add_argument("operation", choices=("check", "get"))
    parser.add_argument("--index-zip", required=True)
    parser.add_argument("--index-sha256", required=True)
    parser.add_argument("--output-dir", required=True)
    parser.add_argument("--request", nargs=2, action="append", required=True, metavar=("BUNDLE", "SHA256"))
    args = parser.parse_args()
    os.umask(0o077)
    parent = pathlib.Path(args.output_dir)
    if not parent.is_dir():
        parser.error("結果保存先ディレクトリがありません。")
    run = pathlib.Path(tempfile.mkdtemp(prefix="apt-offline-package-download." +
                       datetime.datetime.now().strftime("%Y%m%d-%H%M%S") + ".", dir=parent))
    os.chmod(run, 0o700)
    print(f"結果ディレクトリ: {run}", flush=True)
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
    with (run / "run.log").open("w", encoding="utf-8") as log:
        stdout, stderr = sys.stdout, sys.stderr
        sys.stdout, sys.stderr = Tee(stdout, log), Tee(stderr, log)
        try:
            print(f"開始: {datetime.datetime.now().astimezone().isoformat()}")
            print(f"操作: {args.operation}\nログ: {run / 'run.log'}")
            try:
                process(args, run)
            except (ValueError, OSError, UnicodeError, zipfile.BadZipFile, EOFError) as error:
                print(f"エラー: {error}", file=sys.stderr)
                print("終了コード: 1")
                return 1
            print("終了コード: 0")
            return 0
        finally:
            for name in ("index.zip", "packages-index", "deb-check"):
                temporary = run / name
                if temporary.is_file():
                    temporary.unlink()
            sys.stdout, sys.stderr = stdout, stderr


if __name__ == "__main__":
    sys.exit(main())
APT_OFFLINE_DOWNLOAD_PY
)" "$mode" --index-zip "$index" --index-sha256 "$index_sha" --output-dir "$parent" "${args[@]}"
