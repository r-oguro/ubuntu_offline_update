#!/usr/bin/env bash

set -uo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin

readonly AUTH_PROMPT='[apt-offline] %p の sudo パスワード: '
readonly TRUST_DIR=/etc/apt/trusted.gpg.d
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P) || exit 1
readonly SCRIPT_DIR

usage() {
    cat <<'EOF'
使用方法:
  bash apt-offline-import.sh check <bundleディレクトリ> <ZIPのSHA-256> <結果保存先ディレクトリ>
  bash apt-offline-import.sh install <bundleディレクトリ> <ZIPのSHA-256> <結果保存先ディレクトリ>
  bash apt-offline-import.sh install <bundleディレクトリ> <ZIPのSHA-256> <結果保存先ディレクトリ> --online-trust-snapshot <オンライン側信頼設定> <BASE-SHA256SUMSのSHA-256>

check: ZIPと対象のAPTソースに指定された鍵を非特権で確認する。
install: 同じ確認の後、一時的に鍵へのリンクを作成してapt-offline installを実行する。
--online-trust-snapshot: オンライン側の公開鍵を、検証後に今回の索引取り込みだけで使用する。
通常終了・エラー・中断時にリンクを削除して確認する。強制終了時は手動確認が必要。
ZIPのSHA-256はZIPとは独立した信頼できる経路で受け取る。
オンライン側の信頼設定のSHA-256も独立した信頼できる経路で受け取る。
結果は指定した保存先の下に新しく作る専用ディレクトリに保存される。
EOF
}

fail() {
    printf 'エラー: %s\n' "$*" >&2
    exit 1
}

check_bundle() {
    local bundle=$1 expected_sha=$2 run_dir=$3 command actual_sha version
    [[ $(id -u) -ne 0 ]] || fail 'rootではなく作業員のアカウントで実行してください。'
    for command in apt-offline dpkg file python3 sha256sum; do
        command -v "$command" >/dev/null || fail "必要なコマンドがありません: $command"
    done
    [[ -r /etc/os-release ]] || fail 'OS情報を読み取れません。'
    . /etc/os-release
    [[ ${ID-} == ubuntu && ${VERSION_ID-} == 24.04 && $(dpkg --print-architecture) == amd64 ]] ||
        fail '対象ホストはUbuntu 24.04 amd64である必要があります。'
    version=$(dpkg-query -W -f='${db:Status-Status} ${Version}' apt-offline) ||
        fail 'apt-offlineの導入状態を確認できません。'
    [[ $version == 'installed 1.8.5-1' ]] ||
        fail '検証対象のapt-offline 1.8.5-1が必要です。'
    printf 'apt-offline: %s\n' "$version"

    [[ -d $bundle && -f $bundle/update-bundle.zip && ! -L $bundle/update-bundle.zip &&
       -r $bundle/update-bundle.zip && -s $bundle/update-bundle.zip &&
       -f $bundle/SHA256SUMS && ! -L $bundle/SHA256SUMS && -r $bundle/SHA256SUMS ]] ||
        fail 'bundle内のZIPまたはSHA256SUMSを読み取れません。'
    cp -- "$bundle/update-bundle.zip" "$run_dir/update-bundle.zip"
    cp -- "$bundle/SHA256SUMS" "$run_dir/SHA256SUMS"
    actual_sha=$(sha256sum <"$run_dir/update-bundle.zip") ||
        fail 'ZIPのSHA-256を計算できません。'
    actual_sha=${actual_sha%% *}
    [[ $actual_sha == "$expected_sha" ]] ||
        fail 'ZIPのSHA-256が独立した経路で受け取った値と一致しません。'
    printf '%s  update-bundle.zip\n' "$expected_sha" >"$run_dir/expected-SHA256SUMS"
    cmp -s "$run_dir/SHA256SUMS" "$run_dir/expected-SHA256SUMS" ||
        fail 'SHA256SUMSの内容がZIPの期待値と一致しません。'
    printf 'ZIPのSHA-256: %s\n' "$actual_sha"

    mkdir "$run_dir/inspection"
    if ! python3 - "$run_dir/update-bundle.zip" "$run_dir/inspection" >"$run_dir/archive-members.txt" <<'PY'
import pathlib
import re
import stat
import sys
import zipfile

archive_path, destination = sys.argv[1:]
seen = set()
with zipfile.ZipFile(archive_path) as archive:
    for info in archive.infolist():
        name = info.filename
        mode = (info.external_attr >> 16) & 0xFFFF
        if (not re.fullmatch(r"[A-Za-z0-9_.:%+~-]+", name)
                or name in (".", "..") or name in seen or info.is_dir()
                or stat.S_IFMT(mode) not in (0, stat.S_IFREG)
                or name.lower().endswith((".deb", ".dsc", ".changes", ".buildinfo"))
                or name.endswith(("__apt__bug__report", ".changelog"))):
            raise SystemExit("ZIP内に未対応のファイルがあります: " + repr(name))
        seen.add(name)
        with archive.open(info) as source, (pathlib.Path(destination) / name).open("wb") as target:
            while block := source.read(1024 * 1024):
                target.write(block)
        print(name)
if not seen or not any(name.endswith("_InRelease") for name in seen):
    raise SystemExit("ZIPにInReleaseがありません。")
PY
    then
        fail 'ZIPの構造またはCRCの確認に失敗しました。'
    fi
    local name mime
    while IFS= read -r name; do
        mime=$(file -b --mime-type -- "$run_dir/inspection/$name") ||
            fail "ZIP内のファイル形式を確認できません: $name"
        case "$mime" in
            application/x-bzip2|application/gzip|application/x-xz|text/plain|text/PGP|message/rfc822|application/pgp-signature|application/x-gnupg-keyring) ;;
            *) fail "ZIP内に未対応のファイル形式があります: $name ($mime)" ;;
        esac
        printf '%s\t%s\n' "$name" "$mime"
    done <"$run_dir/archive-members.txt" >"$run_dir/archive-types.tsv"
    grep '_InRelease$' "$run_dir/archive-members.txt" >"$run_dir/inrelease-members.txt"
    printf 'ZIPの構造・CRC・ファイル形式を確認しました。InRelease: %s 件\n' \
        "$(wc -l <"$run_dir/inrelease-members.txt")"
    printf 'この確認はリポジトリの署名、索引の完全性や取得漏れを検証しません。\n'
}

verify_online_trust_snapshot() {
    local snapshot=$1 expected_sha=$2 run_dir=$3 source policy index_targets apt_version packets key
    local index
    local -a keys=(
        "$snapshot/files/etc/apt/keyrings/docker.asc"
        "$snapshot/files/etc/apt/trusted.gpg.d/deadsnakes-ubuntu-ppa.gpg"
        "$snapshot/files/etc/apt/trusted.gpg.d/ubuntu-keyring-2012-cdimage.gpg"
        "$snapshot/files/etc/apt/trusted.gpg.d/ubuntu-keyring-2018-archive.gpg"
        "$snapshot/files/usr/share/keyrings/cuda-archive-keyring.gpg"
        "$snapshot/files/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg"
        "$snapshot/files/usr/share/keyrings/nvidia-hpcsdk-archive-keyring.gpg"
    )
    [[ -z ${APT_CONFIG-} ]] || fail 'APT_CONFIGを指定した環境には対応していません。'
    /usr/bin/python3 "$SCRIPT_DIR/apt-offline-trust-snapshot.py" "$snapshot" "$expected_sha"
    command -v gpg >/dev/null || fail '公開鍵の処理に必要なgpgがありません。'
    mkdir "$run_dir/online-trust-gnupg"
    chmod 700 "$run_dir/online-trust-gnupg"
    for key in "${keys[@]}"; do
        packets=$(gpg --homedir "$run_dir/online-trust-gnupg" --batch --list-packets "$key" 2>/dev/null) ||
            fail "オンライン側の公開鍵を確認できません: $key"
        grep -q '^:public key packet:' <<<"$packets" ||
            fail "オンライン側の鍵に公開鍵が含まれていません: $key"
        if grep -Eq '^:secret (sub )?key packet:' <<<"$packets"; then
            fail "秘密鍵が含まれています: $key"
        fi
    done
    rm -r -- "$run_dir/online-trust-gnupg"

    local -a sources=(
        /etc/apt/sources.list
        /etc/apt/sources.list.d/cuda-ubuntu2204-x86_64.list
        /etc/apt/sources.list.d/deadsnakes-ubuntu-ppa-jammy.list
        /etc/apt/sources.list.d/deadsnakes-ubuntu-ppa-noble.sources
        /etc/apt/sources.list.d/docker.list
        /etc/apt/sources.list.d/nvhpc.list
        /etc/apt/sources.list.d/nvidia-container-toolkit.list
    )
    shopt -s nullglob
    local -a actual_sources=(
        /etc/apt/sources.list
        /etc/apt/sources.list.d/*.list
        /etc/apt/sources.list.d/*.sources
    )
    shopt -u nullglob
    [[ ${#actual_sources[@]} == ${#sources[@]} ]] ||
        fail '対象とオンラインのAPTソース構成が一致しません。'
    for index in "${!sources[@]}"; do
        [[ ${actual_sources[index]} == "${sources[index]}" ]] ||
            fail '対象とオンラインのAPTソース構成が一致しません。'
    done
    for source in "${sources[@]}"; do
        [[ -f $source && ! -L $source && -f $snapshot/files/${source#/} ]] ||
            fail "対象とオンラインのAPTソース構成が一致しません: $source"
        cmp -s -- "$source" "$snapshot/files/${source#/}" ||
            fail "対象とオンラインのAPTソース構成が一致しません: $source"
    done
    apt_version=$(dpkg-query -W -f='${Version}' apt) ||
        fail '対象ホストのaptバージョンを確認できません。'
    [[ $apt_version == "$(<"$snapshot/apt-version")" ]] ||
        fail '対象とオンラインのaptバージョンが一致しません。'
    policy=$(apt-config dump | awk '
        /^APT::Architecture / || /^APT::Architectures(::)? / || /^APT::Key(::[^ ]+)? / || /^Dir "/ ||
        /^Dir::State / || /^Dir::State::(lists|status) / || /^Dir::Etc / ||
        /^Dir::Etc::(sourcelist|sourceparts|main|parts|netrc|netrcparts|trusted|trustedparts) / ||
        tolower($0) ~ /^acquire::(check-date|check-valid-until|min-validtime|max-validtime|max-futuretime|allow|gpgv|force)[^ ]* / {print}
    ') || fail '対象のAPTセキュリティ設定を確認できません。'
    [[ $policy == "$(<"$snapshot/apt-policy")" ]] ||
        fail '対象とオンラインのAPTセキュリティ設定が一致しません。'
    index_targets=$(apt-config dump | awk '
        /^Acquire::IndexTargets(::[^ ]+)? / || /^Acquire::Languages(::)? / {print}
    ') || fail '対象のAPT索引設定を確認できません。'
    [[ $index_targets == "$(<"$snapshot/index-targets")" ]] ||
        fail '対象とオンラインの索引取得設定が一致しません。'
    printf 'APTソース、バージョン、セキュリティ設定、索引取得設定が一致しました。\n'
}

prepare_keys() {
    local run_dir=$1 online_trust_snapshot=$2
    [[ -z ${APT_CONFIG-} ]] || fail 'APT_CONFIGを指定した環境には対応していません。'
    command -v gpg >/dev/null || fail '公開鍵の処理に必要なgpgがありません。'
    mkdir "$run_dir/embedded-keys"
    if ! /usr/bin/python3 - "$run_dir" "$online_trust_snapshot" <<'PY'
import os
import pathlib
import re
import shlex
import sys

try:
    import apt_pkg
except ImportError as exc:
    raise SystemExit("python3-aptが必要です: " + str(exc))

run_dir = pathlib.Path(sys.argv[1])
online_trust_snapshot = pathlib.Path(sys.argv[2]) if sys.argv[2] else None
online_files = online_trust_snapshot / "files" if online_trust_snapshot else None
apt_pkg.init()
expected = {
    "Dir::Etc::sourcelist": "/etc/apt/sources.list",
    "Dir::Etc::sourceparts": "/etc/apt/sources.list.d",
    "Dir::Etc::trustedparts": "/etc/apt/trusted.gpg.d",
    "Dir::Etc::trusted": "/etc/apt/trusted.gpg",
}
for setting, path in expected.items():
    actual = (apt_pkg.config.find_file(setting) if setting in ("Dir::Etc::sourcelist", "Dir::Etc::trusted")
              else apt_pkg.config.find_dir(setting))
    if os.path.normpath(actual) != path:
        raise SystemExit("未対応のAPT設定です: " + setting + "=" + actual)
sources = apt_pkg.SourceList()
if not sources.read_main_list():
    raise SystemExit("APTソースの読み取りに失敗しました。")
source_dir = pathlib.Path(expected["Dir::Etc::sourceparts"])
trust_dir = pathlib.Path(expected["Dir::Etc::trustedparts"])
stale = sorted(p.name for p in trust_dir.iterdir()
               if p.name.startswith("apt-offline-import-"))
if stale:
    raise SystemExit("以前の一時リンクが残っています。管理者に確認してください: " + ", ".join(stale))

keys = []
seen = set()

def add_file(value, origin):
    for token in re.split(r"[\s,]+", value.strip()):
        if not token:
            continue
        path = pathlib.Path(token)
        if not path.is_absolute() or path.suffix not in (".asc", ".gpg"):
            raise SystemExit("未対応のSigned-Byです: " + origin + ": " + token)
        source_path = online_files / str(path).lstrip("/") if online_files else path
        try:
            resolved = source_path.resolve(strict=True)
        except OSError as exc:
            raise SystemExit("公開鍵を解決できません: " + str(source_path) + ": " + str(exc))
        if not resolved.is_file() or not os.access(resolved, os.R_OK) or resolved.stat().st_size == 0:
            raise SystemExit("公開鍵を読み取れないか空です: " + str(source_path))
        if any(c in str(resolved) for c in "\t\r\n"):
            raise SystemExit("公開鍵のパスに未対応の文字があります: " + str(source_path))
        ident = (str(resolved), path.suffix)
        if ident not in seen:
            seen.add(ident)
            keys.append((str(resolved), path.suffix, origin))

def add_embedded(value, origin):
    if online_files:
        raise SystemExit("オンライン側信頼設定では埋め込みSigned-By鍵に対応していません: " + origin)
    lines = value.splitlines()
    normalized = [lines[0]]
    for line in lines[1:]:
        if not line.startswith(" "):
            raise SystemExit("埋め込み鍵の形式が未対応です: " + origin)
        line = line[1:]
        normalized.append("" if line == "." else line)
    if (normalized[0] != "-----BEGIN PGP PUBLIC KEY BLOCK-----"
            or normalized[-1] != "-----END PGP PUBLIC KEY BLOCK-----"
            or normalized.count("-----BEGIN PGP PUBLIC KEY BLOCK-----") != 1):
        raise SystemExit("埋め込み鍵の形式が未対応です: " + origin)
    content = "\n".join(normalized) + "\n"
    ident = ("embedded", content)
    if ident not in seen:
        seen.add(ident)
        path = run_dir / "embedded-keys" / f"key-{len(keys) + 1:04d}.asc"
        path.write_text(content, encoding="ascii")
        keys.append((str(path), ".asc", origin))

def parse_list(path):
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        match = re.match(r"^(deb|deb-src)\s+(.*)$", line)
        if not match:
            raise SystemExit(f"未対応のAPTソースです: {path}:{number}")
        rest = match.group(2)
        if not rest.startswith("["):
            continue
        end = rest.find("]")
        if end < 0:
            raise SystemExit(f"APTソースのオプションが不正です: {path}:{number}")
        options = shlex.split(rest[1:end])
        if any(option.lower().startswith("signed-by") and not option.lower().startswith("signed-by=")
               for option in options):
            raise SystemExit(f"Signed-Byが未対応です: {path}:{number}")
        signed = [option.split("=", 1)[1] for option in options
                  if option.lower().startswith("signed-by=")]
        if len(signed) > 1 or any(not item for item in signed):
            raise SystemExit(f"Signed-Byが不正です: {path}:{number}")
        if signed:
            add_file(signed[0], f"{path}:{number}")

def parse_sources(path):
    with path.open(encoding="utf-8") as source:
        for section in apt_pkg.TagFile(source):
            enabled = section.get("Enabled", "yes").strip().lower()
            if enabled in ("no", "false", "0"):
                continue
            if enabled not in ("yes", "true", "1"):
                raise SystemExit("Enabledの値が未対応です: " + str(path))
            value = section.get("Signed-By", "").strip()
            if not value:
                if "Signed-By" in section:
                    raise SystemExit("Signed-Byが空です: " + str(path))
                continue
            if value.startswith("-----BEGIN PGP PUBLIC KEY BLOCK-----"):
                add_embedded(value, str(path))
            else:
                add_file(value, str(path))

main = pathlib.Path(expected["Dir::Etc::sourcelist"])
if main.exists():
    parse_list(main)
for path in sorted(source_dir.iterdir()):
    if not re.fullmatch(r"[A-Za-z0-9_.-]+", path.name):
        continue
    if path.suffix == ".list":
        parse_list(path)
    elif path.suffix == ".sources":
        parse_sources(path)

if online_files:
    global_trust = online_files / "etc/apt/trusted.gpg.d"
    for path in sorted(global_trust.iterdir()):
        if path.suffix in (".asc", ".gpg"):
            add_file("/etc/apt/trusted.gpg.d/" + path.name, "online trusted keyring")

with (run_dir / "trust-links.tsv").open("w", encoding="utf-8") as plan:
    for index, (source, suffix, origin) in enumerate(keys, 1):
        name = f"apt-offline-import-{run_dir.name}-{index:04d}{suffix}"
        plan.write(f"{trust_dir / name}\t{source}\n")
        print(f"公開鍵: {source} (設定: {origin})")
print(f"一時リンク予定: {len(keys)} 件")
PY
    then
        fail 'APTソースまたは公開鍵を確認できません。'
    fi
}

cleanup_key_copy_dir() {
    local status=$?
    trap - EXIT
    if [[ -n ${key_copy_dir-} && -d $key_copy_dir ]] && ! rm -r -- "$key_copy_dir"; then
        printf 'エラー: 一時公開鍵コピーを削除できません: %s\n' "$key_copy_dir" >&2
        status=1
    fi
    exit "$status"
}

privileged_install() {
    local run_dir=$1 expected_sha=$2 online_trust_snapshot=$3 online_trust_sha=$4
    local link source extra actual_sha rc=0 i interrupted=0 key_copy_dir='' manifest_sha relative key_sha key_copy
    local -a links=() sources=() created=()
    [[ $(id -u) -eq 0 ]] || fail '特権処理にはsudoが必要です。'
    [[ $run_dir == /* && ${run_dir##*/} =~ ^apt-offline-import\.[0-9]{8}-[0-9]{6}\.[A-Za-z0-9]{8}$ ]] ||
        fail '結果ディレクトリの形式が不正です。'
    [[ -f $run_dir/update-bundle.zip && ! -L $run_dir/update-bundle.zip &&
       -f $run_dir/trust-links.tsv && ! -L $run_dir/trust-links.tsv ]] ||
        fail '取り込み用ZIPまたは一時リンク一覧がありません。'
    actual_sha=$(sha256sum <"$run_dir/update-bundle.zip") || fail 'ZIPのハッシュを計算できません。'
    [[ ${actual_sha%% *} == "$expected_sha" ]] || fail '取り込み直前のZIPハッシュが一致しません。'
    if [[ -n $online_trust_snapshot ]]; then
        [[ $online_trust_sha =~ ^[0-9a-f]{64}$ ]] ||
            fail 'オンライン側信頼設定のSHA-256が不正です。'
        verify_online_trust_snapshot "$online_trust_snapshot" "$online_trust_sha" "$run_dir"
        key_copy_dir=$(mktemp -d "/run/apt-offline-import-${run_dir##*/}-keys.XXXXXXXX") ||
            fail '一時公開鍵ディレクトリを作成できません。'
        trap cleanup_key_copy_dir EXIT
        chmod 700 "$key_copy_dir" || fail '一時公開鍵ディレクトリを保護できません。'
        install -o root -g root -m 0600 -- \
            "$online_trust_snapshot/BASE-SHA256SUMS" "$key_copy_dir/BASE-SHA256SUMS" ||
            fail 'オンライン側信頼設定の一覧を保護領域へコピーできません。'
        actual_sha=$(sha256sum <"$key_copy_dir/BASE-SHA256SUMS") ||
            fail 'オンライン側信頼設定の一覧ハッシュを確認できません。'
        [[ ${actual_sha%% *} == "$online_trust_sha" ]] ||
            fail 'オンライン側信頼設定の一覧ハッシュが一致しません。'
        manifest_sha=$(<"$key_copy_dir/BASE-SHA256SUMS")
    fi
    while IFS=$'\t' read -r link source extra; do
        [[ -z ${extra-} && $link == "$TRUST_DIR/apt-offline-import-${run_dir##*/}-"* &&
           ( $link == *.asc || $link == *.gpg ) && ${link#"$TRUST_DIR/"} != */* &&
           $source == /* && -f $source && -r $source ]] ||
            fail '一時リンク一覧の形式が不正です。'
        if [[ -n $online_trust_snapshot ]]; then
            [[ $source == "$online_trust_snapshot/files/"* ]] ||
                fail '一時リンク元がオンライン側信頼設定の外にあります。'
            relative=${source#"$online_trust_snapshot/"}
            case "$relative" in
                files/etc/apt/keyrings/docker.asc|\
                files/etc/apt/trusted.gpg.d/deadsnakes-ubuntu-ppa.gpg|\
                files/etc/apt/trusted.gpg.d/ubuntu-keyring-2012-cdimage.gpg|\
                files/etc/apt/trusted.gpg.d/ubuntu-keyring-2018-archive.gpg|\
                files/usr/share/keyrings/cuda-archive-keyring.gpg|\
                files/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg|\
                files/usr/share/keyrings/nvidia-hpcsdk-archive-keyring.gpg) ;;
                *) fail "未対応のオンライン側公開鍵です: $relative" ;;
            esac
            key_sha=$(awk -v path="$relative" '$2 == path { print $1 }' <<<"$manifest_sha")
            [[ $key_sha =~ ^[0-9a-f]{64}$ ]] ||
                fail "オンライン側信頼設定に公開鍵のハッシュがありません: $relative"
        fi
        [[ ! -e $link && ! -L $link ]] || fail "一時リンクの作成先が既に存在します: $link"
        links+=("$link")
        sources+=("$source")
    done <"$run_dir/trust-links.tsv"
    cleanup_links() {
        local status=$? cleanup_failed=0 current target
        trap - EXIT INT TERM HUP
        trap '' PIPE
        for i in "${created[@]}"; do
            current=${links[i]}
            target=${sources[i]}
            if [[ -L $current && $(readlink -- "$current") == "$target" ]]; then
                if ! rm -- "$current"; then
                    printf 'エラー: 一時リンクを削除できません: %s\n' "$current" >&2 || cleanup_failed=1
                    cleanup_failed=1
                fi
            elif [[ -e $current || -L $current ]]; then
                printf 'エラー: 一時リンクが別のファイルに変わっています。削除しません: %s\n' "$current" >&2 || cleanup_failed=1
                cleanup_failed=1
            fi
            if [[ -e $current || -L $current ]]; then
                printf 'エラー: 一時リンクの作成先が残っています: %s\n' "$current" >&2 || cleanup_failed=1
                cleanup_failed=1
            else
                printf '一時リンクの不在を確認: %s\n' "$current" || cleanup_failed=1
            fi
        done
        if [[ -n $key_copy_dir && -d $key_copy_dir ]]; then
            if ! rm -r -- "$key_copy_dir"; then
                printf 'エラー: 一時公開鍵コピーを削除できません: %s\n' "$key_copy_dir" >&2
                cleanup_failed=1
            fi
        fi
        if (( cleanup_failed )); then status=1; fi
        exit "$status"
    }
    trap cleanup_links EXIT
    trap 'interrupted=130' INT
    trap 'interrupted=143' TERM
    trap 'interrupted=129' HUP
    trap 'interrupted=141' PIPE
    if [[ -n $online_trust_snapshot ]]; then
        for ((i=0; i<${#links[@]}; i++)); do
            (( interrupted == 0 )) || exit "$interrupted"
            relative=${sources[i]#"$online_trust_snapshot/"}
            key_sha=$(awk -v path="$relative" '$2 == path { print $1 }' <<<"$manifest_sha")
            key_copy=$key_copy_dir/key-$((i + 1)).${links[i]##*.}
            install -o root -g root -m 0644 -- "${sources[i]}" "$key_copy" ||
                fail "一時公開鍵を保護領域へコピーできません: $relative"
            actual_sha=$(sha256sum <"$key_copy") || fail "一時公開鍵を確認できません: $relative"
            [[ ${actual_sha%% *} == "$key_sha" ]] ||
                fail "一時公開鍵が認証済み信頼設定と一致しません: $relative"
            sources[i]=$key_copy
        done
    fi
    for ((i=0; i<${#links[@]}; i++)); do
        (( interrupted == 0 )) || exit "$interrupted"
        printf '一時リンクを作成: %s -> %s\n' "${links[i]}" "${sources[i]}"
        ln -s -- "${sources[i]}" "${links[i]}" || fail '一時リンクを作成できません。'
        created+=("$i")
        (( interrupted == 0 )) || exit "$interrupted"
    done
    printf '+ apt-offline install %s/update-bundle.zip\n' "$run_dir"
    apt-offline install "$run_dir/update-bundle.zip" || rc=$?
    (( interrupted == 0 )) || exit "$interrupted"
    exit "$rc"
}

install_bundle() {
    local run_dir=$1 expected_sha=$2 online_trust_snapshot=$3 online_trust_sha=$4
    local answer name missing=0 rc=0 script_path
    [[ -t 0 ]] || fail '対象ホストの対話端末から実行してください。'
    printf '\n== 対象ホスト: 索引の取り込み ==\n'
    printf 'sudo apt-offline installを実行し、システムのAPT索引を書き換えます。\n'
    if [[ -n $online_trust_snapshot ]]; then
        printf 'オンライン側の公開鍵への一時リンクを%sに作成します。\n' "$TRUST_DIR"
    else
        printf '対象のAPTソースで指定された鍵への一時リンクを%sに作成します。\n' "$TRUST_DIR"
    fi
    printf '他のAPT操作やAPT設定・鍵の変更を同時に行わないでください。\n'
    printf '署名が検証できないリポジトリは取り込まれず、一部のみ更新されることがあります。\n'
    printf 'apt-offlineの鍵検証はAPTのリポジトリ別Signed-Byと同一ではありません。\n'
    printf 'パッケージのインストール・アップグレードは行いません。失敗しても変更は自動で戻りません。\n'
    printf '続行しますか [y/N]: '
    IFS= read -r answer </dev/tty || fail '操作確認を読み取れませんでした。'
    [[ $answer == y || $answer == Y ]] || fail '作業員が処理を中止しました。'
    printf '操作確認: 承認\n'
    printf '以降、エラーが発生した場合もAPT索引が部分的に変更される可能性があります。\n'
    script_path=$(readlink -f -- "${BASH_SOURCE[0]}") || fail 'スクリプトのパスを確認できません。'
    if [[ -n $online_trust_snapshot ]]; then
        printf "+ sudo -p '%s' /bin/bash %s --privileged-install %s %s %s %s\n" \
            "$AUTH_PROMPT" "$script_path" "$run_dir" "$expected_sha" "$online_trust_snapshot" "$online_trust_sha"
        if sudo -p "$AUTH_PROMPT" /bin/bash "$script_path" --privileged-install \
            "$run_dir" "$expected_sha" "$online_trust_snapshot" "$online_trust_sha" 2>&1 |
            tee "$run_dir/install.log"; then
            printf 'apt-offline installの終了コード: 0\n'
        else
            rc=1
            printf 'エラー: apt-offline installまたはログの保存に失敗しました。\n' >&2
        fi
    else
        printf "+ sudo -p '%s' /bin/bash %s --privileged-install %s %s\n" \
            "$AUTH_PROMPT" "$script_path" "$run_dir" "$expected_sha"
        if sudo -p "$AUTH_PROMPT" /bin/bash "$script_path" --privileged-install \
            "$run_dir" "$expected_sha" 2>&1 | tee "$run_dir/install.log"; then
            printf 'apt-offline installの終了コード: 0\n'
        else
            rc=1
            printf 'エラー: apt-offline installまたはログの保存に失敗しました。\n' >&2
        fi
    fi
    sed $'s/\033\\[[0-9;]*m//g' "$run_dir/install.log" >"$run_dir/install-plain.log"
    : >"$run_dir/inrelease-status.tsv"
    while IFS= read -r name; do
        if grep -Fxq -- "$name synced." "$run_dir/install-plain.log"; then
            printf 'SYNC_REPORTED\t%s\n' "$name" >>"$run_dir/inrelease-status.tsv"
        else
            printf 'NOT_REPORTED\t%s\n' "$name" >>"$run_dir/inrelease-status.tsv"
            missing=$((missing + 1))
        fi
    done <"$run_dir/inrelease-members.txt"
    printf 'InReleaseのsync表示なし: %s 件。結果: %s\n' "$missing" "$run_dir/inrelease-status.tsv"
    if (( missing > 0 )) || grep -Eq 'ERROR:|Traceback \(most recent call last\)' "$run_dir/install-plain.log"; then
        rc=1
        printf 'エラー: 署名・取り込みのエラーまたはsync表示のないInReleaseがあります。\n' >&2
    fi
    if (( rc != 0 )); then
        fail '一部のAPT索引が変更された可能性があります。ログを確認し、無条件に再実行しないでください。'
    fi
    printf 'apt-offlineの出力にエラーは検出されませんでした。\n'
    printf 'sync表示は全索引の完全な取り込みやAPTのSigned-By・期限検証を保証しません。ログと対象側の状態を確認してください。\n'
}

if [[ ${1-} == --privileged-install ]]; then
    if [[ $# == 3 && $3 =~ ^[0-9a-f]{64}$ ]]; then
        set -Eeuo pipefail
        privileged_install "$2" "$3" '' ''
    elif [[ $# == 5 && $3 =~ ^[0-9a-f]{64}$ && $5 =~ ^[0-9a-f]{64}$ ]]; then
        set -Eeuo pipefail
        privileged_install "$2" "$3" "$4" "$5"
    else
        usage >&2
        exit 2
    fi
fi

if [[ ( $# != 4 && $# != 7 ) || ( $1 != check && $1 != install ) ||
      ( $# == 7 && ( $1 != install || $5 != --online-trust-snapshot ) ) ]]; then
    usage >&2
    exit 2
fi
mode=$1
bundle=$2
expected_sha=$3
parent=$4
online_trust_snapshot=''
online_trust_sha=''
if [[ $# == 7 ]]; then
    online_trust_snapshot=$6
    online_trust_sha=$7
    [[ $online_trust_sha =~ ^[0-9a-f]{64}$ ]] ||
        { printf 'エラー: BASE-SHA256SUMS自体のSHA-256を小文字の64桁で指定してください。\n' >&2; exit 2; }
fi
[[ $expected_sha =~ ^[0-9a-f]{64}$ ]] ||
    { printf 'エラー: ZIPのSHA-256を小文字の64桁で指定してください。\n' >&2; exit 2; }
[[ -d $parent && -w $parent ]] ||
    { printf 'エラー: 結果保存先ディレクトリを使用できません: %s\n' "$parent" >&2; exit 1; }
parent=$(cd -- "$parent" && pwd -P) || exit 1
umask 077
start_timestamp=$(date '+%Y%m%d-%H%M%S') ||
    { printf 'エラー: 開始日時を取得できません。\n' >&2; exit 1; }
run_dir=$(mktemp -d "$parent/apt-offline-import.$start_timestamp.XXXXXXXX") || exit 1
chmod 700 "$run_dir" || exit 1
log_file=$run_dir/run.log

set +e
(
    set -Eeuo pipefail
    export LC_ALL=C
    trap 'rc=$?; printf "\nエラー: 処理が失敗しました (行 %s、終了コード %s)。\n" "$LINENO" "$rc" >&2' ERR
    trap 'rc=$?; printf "終了コード: %s\n" "$rc"' EXIT
    printf '開始: %s\nホスト: %s\n操作: %s\n結果ディレクトリ: %s\nログ: %s\n' \
        "$(date -Is)" "$(hostname)" "$mode" "$run_dir" "$log_file"
    check_bundle "$bundle" "$expected_sha" "$run_dir"
    if [[ -n $online_trust_snapshot ]]; then
        verify_online_trust_snapshot "$online_trust_snapshot" "$online_trust_sha" "$run_dir"
    fi
    prepare_keys "$run_dir" "$online_trust_snapshot"
    if [[ $mode == install ]]; then
        install_bundle "$run_dir" "$expected_sha" "$online_trust_snapshot" "$online_trust_sha"
    fi
    printf '終了: %s\n' "$(date -Is)"
) 2>&1 | tee "$log_file"
statuses=("${PIPESTATUS[@]}")
if [[ ${statuses[1]} -ne 0 ]]; then
    printf 'エラー: ログを保存できませんでした: %s\n' "$log_file" >&2
    exit 1
fi
exit "${statuses[0]}"
