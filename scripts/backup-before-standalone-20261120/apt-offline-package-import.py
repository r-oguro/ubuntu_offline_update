#!/usr/bin/python3
"""Prepare and verify a single package request without installing packages."""

import argparse
import csv
import hashlib
import importlib.util
import os
import pathlib
import re
import subprocess
import sys
import tempfile
import zipfile


sys.dont_write_bytecode = True
MODULE_PATH = pathlib.Path(__file__).with_name("apt-offline-package-download.py")
SPEC = importlib.util.spec_from_file_location("package_download", MODULE_PATH)
if SPEC is None or SPEC.loader is None:
    raise RuntimeError("パッケージ取得スクリプトを読み込めません。")
download = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(download)

CACHE = pathlib.Path("/var/cache/apt/archives")
PACKAGE = re.compile(
    r"([a-z0-9]|[a-z0-9][a-z0-9+.-]*[a-z0-9])"
    r"(:[a-z0-9][a-z0-9-]*)?(=[0-9A-Za-z][0-9A-Za-z.+:~_-]*)?"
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
    if download.digest_file(manifest) != download.check_digest(expected):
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
            actual["./" + path.relative_to(bundle).as_posix()] = download.digest_file(path)
    if actual != recorded:
        fail("bundleのファイルとSHA256SUMSが一致しません。")
    for required in ("./packages.zip", "./mapping.tsv", "./combined.sig", "./index-sha256.txt"):
        if required not in recorded:
            fail(f"bundleに必要なファイルがありません: {required}")
    return recorded


def selected_requests(bundle, label):
    request_dir = bundle / "requests" / label
    requests = download.parse_requests(request_dir, label)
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
            if (name not in expected or name in found or not download.HEX256.fullmatch(sha)
                    or not row["size"].isdigit() or int(row["size"]) != expected[name]["size"]):
                fail(f"選択した要求と対応表が一致しません: {name}")
            found[name] = (int(row["size"]), sha)
    if set(found) != set(expected):
        fail("選択した要求と対応表の件数が一致しません。")
    return request_dir, found


def state_snapshot():
    def line(path):
        return f"{download.digest_file(path)}  {path}\n"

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
        members = download.zip_members(source)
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
    ready_or_verify(destination, download.digest_file(destination), False)
    print(f"選択要求: {label}、deb: {len(selected)} 件")
    print(f"選択ZIP: {destination}")
    print(f"選択ZIPのSHA-256: {download.digest_file(destination)}")
    print("パッケージの導入・更新やシステムキャッシュへの取り込みは行っていません。")


def ready_or_verify(path, expected, verify):
    if path.is_symlink() or not path.is_file():
        fail("選択ZIPが通常のファイルではありません。")
    if download.digest_file(path) != download.check_digest(expected):
        fail("選択ZIPのSHA-256が一致しません。")
    with zipfile.ZipFile(path) as archive:
        members = download.zip_members(archive)
        if not members:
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
                if target.stat().st_size != info.file_size or download.digest_file(target) != digest.hexdigest():
                    fail(f"キャッシュのdebが一致しません: {target}")
            elif target.exists() or target.is_symlink():
                fail(f"同名のキャッシュが既にあります。上書きしません: {target}")
    print(f"{'キャッシュの照合' if verify else '取り込み前の同名ファイル不在確認'}: {len(members)} 件")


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
    prep = sub.add_parser("prepare")
    prep.add_argument("--bundle", type=pathlib.Path, required=True)
    prep.add_argument("--manifest-sha256", required=True)
    prep.add_argument("--request", required=True, help="例: request-0001")
    for mode in ("ready", "verify-cache"):
        command = sub.add_parser(mode)
        command.add_argument("--zip", type=pathlib.Path, required=True)
        command.add_argument("--zip-sha256", required=True)
        if mode == "ready":
            command.add_argument("--bundle", type=pathlib.Path)
            command.add_argument("--manifest-sha256")
            command.add_argument("--request")
    for command in (prep, sub.choices["ready"], sub.choices["verify-cache"]):
        command.add_argument("--output-dir", type=pathlib.Path, required=True)
    args = parser.parse_args()
    os.environ["PATH"] = "/usr/sbin:/usr/bin:/sbin:/bin"
    os.environ["LC_ALL"] = "C"
    if os.geteuid() == 0 or os.environ.get("APT_CONFIG"):
        parser.error("一般ユーザーで実行し、APT_CONFIGは設定しないでください。")
    if not args.output_dir.is_dir():
        parser.error("結果保存先ディレクトリがありません。")
    if args.operation == "prepare" and not re.fullmatch(r"request-[0-9]{4}", args.request):
        parser.error("要求は request-0001 の形式で指定してください。")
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
            else:
                if args.operation == "ready":
                    supplied = (args.bundle, args.manifest_sha256, args.request)
                    if any(supplied) and not all(supplied):
                        fail("対象状態の再確認にはbundle、一覧のSHA-256、要求のすべてが必要です。")
                    if all(supplied):
                        if not re.fullmatch(r"request-[0-9]{4}", args.request):
                            fail("要求はrequest-0001の形式で指定してください。")
                        verify_manifest(args.bundle, args.manifest_sha256)
                        request_dir, _ = selected_requests(args.bundle, args.request)
                        original_state = check_state(request_dir)
                        check_plan(request_dir, run)
                        if check_state(request_dir) != original_state:
                            fail("確認中に対象状態が変化しました。")
                ready_or_verify(args.zip, args.zip_sha256, args.operation == "verify-cache")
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
