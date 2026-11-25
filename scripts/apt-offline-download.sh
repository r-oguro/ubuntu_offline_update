#!/usr/bin/env bash

set -uo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin

usage() {
    cat <<'EOF'
使用方法:
  bash apt-offline-download.sh get <update.sig> <update.sigのSHA-256> <結果保存先ディレクトリ> [--trust-snapshot <ディレクトリ> --trust-sha256 <SHA256SUMSのSHA-256>]
  bash apt-offline-download.sh get-known <既知設定ディレクトリ> <BASE-SHA256SUMSのSHA-256> <結果保存先ディレクトリ>

get: APT索引を取得する。信頼設定を指定した場合のみ署名と索引を追加検証する。
get-known: 既知のcolumbus設定から索引要求を生成し、取得・検証する。
信頼設定を指定しない場合、署名と索引の完全性・取得漏れは未検証。
結果は指定した保存先の下に新しく作る専用ディレクトリに保存される。
EOF
}

fail() {
    printf 'エラー: %s\n' "$*" >&2
    exit 1
}

check_columbus_sources() {
    local snapshot=$1
    if ! (cd "$snapshot/files" && sha256sum --check --status <<'EOF'
6c4f0141eeb878bd0579819c2d64a27cc753ae474c67839c291e9dc954df3ec2  etc/apt/sources.list
c3edadf5367af06a1f8c9790baf6cb5dc34de8e74ac2c1a45c17eec0da02fd72  etc/apt/sources.list.d/cuda-ubuntu2204-x86_64.list
5ae8b8e64214f2f52b0019297e53cae734ecfff010c2ce7de8fdb181a12fc55b  etc/apt/sources.list.d/deadsnakes-ubuntu-ppa-jammy.list
1d2e25cc5a33a50c9d273b0e839d0005618d4b455a179c3cba359605a74e205a  etc/apt/sources.list.d/deadsnakes-ubuntu-ppa-noble.sources
de6f6836b7c55e382ca75fefa507d010d7c03fa177a69b50d73259938cd0f278  etc/apt/sources.list.d/docker.list
9dcb4103f1e5fbe52884d3a3c9f461a80d4379c87907202008629fa30c140fc3  etc/apt/sources.list.d/nvhpc.list
9e1b03115578fdde473b15ded160b54f2699fd4c57ac8b8e3c1d4273e5ddfa56  etc/apt/sources.list.d/nvidia-container-toolkit.list
EOF
    ); then
        fail '信頼設定がcolumbusの検証済みAPTソースと異なります。'
    fi
}

check_columbus_layout() {
    local snapshot=$1 mode=$2
    if ! cmp -s <(find "$snapshot" -type f -printf '%P\n' | LC_ALL=C sort) <(
        {
            printf '%s\n' BASE-SHA256SUMS apt-policy apt-version
            if [[ $mode == known ]]; then
                printf '%s\n' index-targets
            else
                printf '%s\n' SHA256SUMS update.sig
            fi
            cat <<'EOF'
files/etc/apt/keyrings/docker.asc
files/etc/apt/sources.list
files/etc/apt/sources.list.d/cuda-ubuntu2204-x86_64.list
files/etc/apt/sources.list.d/deadsnakes-ubuntu-ppa-jammy.list
files/etc/apt/sources.list.d/deadsnakes-ubuntu-ppa-noble.sources
files/etc/apt/sources.list.d/docker.list
files/etc/apt/sources.list.d/nvhpc.list
files/etc/apt/sources.list.d/nvidia-container-toolkit.list
files/etc/apt/trusted.gpg.d/deadsnakes-ubuntu-ppa.gpg
files/etc/apt/trusted.gpg.d/ubuntu-keyring-2012-cdimage.gpg
files/etc/apt/trusted.gpg.d/ubuntu-keyring-2018-archive.gpg
files/usr/share/keyrings/cuda-archive-keyring.gpg
files/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
files/usr/share/keyrings/nvidia-hpcsdk-archive-keyring.gpg
EOF
        } | LC_ALL=C sort
    ); then
        fail '信頼設定のファイル構成が検証済み構成と異なります。'
    fi
}

verify_indexes() {
    local run_dir=$1 snapshot=$2 root=$1/apt-check unpacked=$1/unpacked
    local file name status algorithm expected size request actual bytes
    local verified=0 not_advertised=0 release_count=0 problems=0
    [[ $run_dir =~ ^/[a-zA-Z0-9_./-]+$ ]] ||
        fail '結果保存先のパスは英数字、/、.、_、-のみ使用できます。'
    mkdir -p "$root" "$unpacked"
    python3 -m zipfile -e "$run_dir/bundle/update-bundle.zip" "$unpacked" ||
        fail 'ZIPを専用領域に展開できません。'
    cp -R -P -- "$snapshot/files/." "$root/"
    mkdir -p "$root/etc/apt/apt.conf.d" "$root/usr/lib/apt" "$root/usr/bin" \
        "$root/usr/share" "$root/var/lib/apt/lists/partial" "$root/var/cache/apt/archives/partial"
    ln -s /usr/lib/apt/methods "$root/usr/lib/apt/methods"
    ln -s /usr/bin/apt-key "$root/usr/bin/apt-key"
    ln -s /usr/share/dpkg "$root/usr/share/dpkg"
    : >"$root/var/lib/dpkg-status"
    # apt-key receives Signed-By paths literally, without applying RootDir.
    for file in "$root"/etc/apt/sources.list.d/*.list; do
        sed -i \
            -e "s|signed-by=/usr/share/keyrings/|signed-by=$root/usr/share/keyrings/|g" \
            -e "s|signed-by=/etc/apt/keyrings/|signed-by=$root/etc/apt/keyrings/|g" \
            "$file"
    done
    cat >"$run_dir/apt-check.conf" <<EOF
RootDir "$root";
Dir::State::status "/var/lib/dpkg-status";
Dir::Cache::pkgcache "/var/cache/apt/pkgcache.bin";
Dir::Cache::srcpkgcache "/var/cache/apt/srcpkgcache.bin";
Acquire::Languages "none";
Acquire::AllowInsecureRepositories "false";
Acquire::AllowWeakRepositories "false";
Acquire::AllowDowngradeToInsecureRepositories "false";
Acquire::Check-Date "true";
Acquire::Check-Valid-Until "true";
#clear APT::Update::Pre-Invoke;
#clear APT::Update::Post-Invoke;
#clear APT::Update::Post-Invoke-Success;
EOF
    if ! diff -u <(grep '^APT::Key' "$snapshot/apt-policy") \
        <(APT_CONFIG="$run_dir/apt-check.conf" apt-config dump | grep '^APT::Key'); then
        fail '隔離APTの公開鍵アルゴリズム設定が対象と異なります。'
    fi
    printf '\n== 対象の公開鍵による隔離APT検証 ==\n'
    printf 'オンライン側でリポジトリに再接続し、専用領域でAPTの署名・期限検証を行います。\n'
    if ! APT_CONFIG="$run_dir/apt-check.conf" apt-get --error-on=any update 2>&1 |
        tee "$run_dir/apt-verification.log"; then
        fail '対象の信頼設定によるAPT検証または検証ログの保存に失敗しました。'
    fi
    while IFS= read -r name; do
        [[ $name == *_InRelease ]] || continue
        release_count=$((release_count + 1))
        [[ -f $unpacked/$name && -f $root/var/lib/apt/lists/$name ]] ||
            fail "APT検証に必要なInReleaseがありません: $name"
        cmp -s "$unpacked/$name" "$root/var/lib/apt/lists/$name" ||
            fail "取得後にリポジトリのInReleaseが変化しました。再取得してください: $name"
    done <"$run_dir/requested-items.txt"
    (( release_count > 0 )) || fail '検証するInReleaseがありません。'
    printf 'APTの検証結果とZIP内のInRelease: %s 件一致\n' "$release_count"

    cat >"$run_dir/verify-indexes.awk" <<'AWK'
FILENAME == ARGV[1] {
    url = substr($1, 2, length($1) - 2)
    urls[$2] = url
    if ($2 ~ /_InRelease$/ && url ~ /InRelease$/) {
        sub(/InRelease$/, "", url)
        releases[url] = $2
    }
    next
}
FILENAME == ARGV[2] { members[$0] = 1; next }
{
    name = $2
    if (name ~ /_InRelease$/) next
    url = urls[name]
    best = ""
    for (base in releases)
        if (index(url, base) == 1 && length(base) > length(best))
            best = base
    if (best == "") { print "NO_RELEASE\t" name; next }
    path = substr(url, length(best) + 1)
    sub(/\.(xz|gz|bz2|lzma)$/, "", path)
    suffixes[1] = ""; suffixes[2] = ".xz"; suffixes[3] = ".gz"
    suffixes[4] = ".bz2"; suffixes[5] = ".lzma"
    suffixes[6] = ".zst"; suffixes[7] = ".lz4"
    count = 0
    member = ""
    for (i = 1; i <= 7; i++)
        if (members[name suffixes[i]]) {
            member = name suffixes[i]
            suffix = suffixes[i]
            count++
        }
    if (count > 1) { print "AMBIGUOUS\t" name; next }
    delete hashes
    delete sizes
    bad_release = 0
    section = ""
    release = root "/" releases[best]
    while ((getline line < release) > 0) {
        if (line == "SHA256:" || line == "SHA512:") {
            section = substr(line, 1, length(line) - 1)
            continue
        }
        if (line !~ /^ /) { section = ""; continue }
        if (section == "") continue
        sub(/^[[:space:]]+/, "", line)
        n = split(line, a, /[[:space:]]+/)
        if (n != 3 || a[1] !~ /^[0-9a-f]+$/ || a[2] !~ /^[0-9]+$/ ||
            (section == "SHA256" && length(a[1]) != 64) ||
            (section == "SHA512" && length(a[1]) != 128)) {
            bad_release = 1
            continue
        }
        if ((section SUBSEP a[3]) in hashes) bad_release = 1
        hashes[section SUBSEP a[3]] = a[1]
        sizes[section SUBSEP a[3]] = a[2]
    }
    close(release)
    if (bad_release) { print "INVALID_RELEASE\t" releases[best]; next }
    if (count == 0) {
        advertised = 0
        for (i = 1; i <= 7; i++)
            if (hashes["SHA256" SUBSEP path suffixes[i]] ||
                hashes["SHA512" SUBSEP path suffixes[i]])
                advertised = 1
        print (advertised ? "ADVERTISED_MISSING" : "NOT_ADVERTISED") "\t" name
        next
    }
    key512 = "SHA512" SUBSEP path suffix
    key256 = "SHA256" SUBSEP path suffix
    if (hashes[key512])
        print "CHECK\t" member "\tSHA512\t" hashes[key512] "\t" sizes[key512] "\t" name
    else if (hashes[key256])
        print "CHECK\t" member "\tSHA256\t" hashes[key256] "\t" sizes[key256] "\t" name
    else
        print "UNLISTED\t" member
}
AWK
    awk -v root="$unpacked" -f "$run_dir/verify-indexes.awk" \
        "$run_dir/update.sig" "$run_dir/archive-members.txt" "$run_dir/request-check.tsv" \
        >"$run_dir/index-verification.tsv" || fail '索引の検証計画を作成できません。'
    : >"$run_dir/index-hash-check.log"
    while IFS=$'\t' read -r status name algorithm expected size request; do
        case "$status" in
            CHECK)
                if [[ $algorithm == SHA512 ]]; then
                    actual=$(sha512sum <"$unpacked/$name") || fail "SHA-512を計算できません: $name"
                else
                    actual=$(sha256sum <"$unpacked/$name") || fail "SHA-256を計算できません: $name"
                fi
                actual=${actual%% *}
                bytes=$(wc -c <"$unpacked/$name")
                if [[ $actual != "$expected" || $bytes != "$size" ]]; then
                    printf 'MISMATCH\t%s\n' "$name" | tee -a "$run_dir/index-hash-check.log"
                    problems=$((problems + 1))
                else
                    printf 'MATCH\t%s\t%s\n' "$algorithm" "$name" >>"$run_dir/index-hash-check.log"
                    verified=$((verified + 1))
                fi
                ;;
            NOT_ADVERTISED) not_advertised=$((not_advertised + 1)) ;;
            *)
                printf 'エラー: 索引を検証できません: %s %s\n' "$status" "$name" >&2
                problems=$((problems + 1))
                ;;
        esac
    done <"$run_dir/index-verification.tsv"
    printf 'ハッシュとサイズが一致した索引: %s 件\n' "$verified"
    printf '署名済みReleaseに掲載されていない要求: %s 件\n' "$not_advertised"
    printf '検証結果: %s\n' "$run_dir/index-verification.tsv"
    (( problems == 0 )) || fail '索引の欠落またはハッシュ不一致があります。'
}

get_indexes() {
    local signature=$1 signature_sha=$2 run_dir=$3 source_snapshot=$4 expected_sha=$5
    local known=${6:-0}
    local actual_sha version snapshot='' special command
    local download_failed=0 request_count missing_count zip_test

    [[ $(id -u) -ne 0 ]] || fail 'rootではなく作業員のアカウントで実行してください。'
    for command in apt-offline dpkg python3 sha256sum awk sort uniq; do
        command -v "$command" >/dev/null || fail "必要なコマンドがありません: $command"
    done
    if [[ -n $source_snapshot ]]; then
        for command in apt-get apt-config dpkg-query sha512sum diff; do
            command -v "$command" >/dev/null || fail "信頼設定の検証に必要なコマンドがありません: $command"
        done
    fi
    version=$(apt-offline --version) || fail 'apt-offlineのバージョンを確認できません。'
    printf 'apt-offlineバージョン: %s\n' "$version"
    [[ $version == 1.8.5 ]] || fail '検証対象のapt-offline 1.8.5を使用してください。'
    [[ -r /etc/os-release ]] || fail 'OS情報を読み取れません。'
    . /etc/os-release
    [[ ${ID-} == ubuntu && ${VERSION_ID-} == 24.04 && $(dpkg --print-architecture) == amd64 ]] ||
        fail 'オンライン側はUbuntu 24.04 amd64である必要があります。'
    [[ -f $signature && -r $signature && -s $signature ]] ||
        fail 'update.sigを読み取れないか空です。'
    cp -- "$signature" "$run_dir/update.sig"
    actual_sha=$(sha256sum <"$run_dir/update.sig") ||
        fail 'update.sigのSHA-256を計算できません。'
    actual_sha=${actual_sha%% *}
    [[ $actual_sha == "$signature_sha" ]] ||
        fail 'update.sigのSHA-256が信頼できる経路で受け取った値と一致しません。'
    printf 'update.sigのSHA-256: %s\n' "$actual_sha"
    if [[ -n $source_snapshot ]]; then
    [[ -d $source_snapshot && ! -L $source_snapshot && -f $source_snapshot/SHA256SUMS ]] ||
        fail '対象ホストが生成したtrust-snapshotディレクトリを指定してください。'
    special=$(find "$source_snapshot" ! -type f ! -type d -print -quit) ||
        fail '入力の信頼設定を確認できません。'
    [[ -z $special ]] || fail '信頼設定にシンボリックリンクまたは特殊ファイルがあります。'
    snapshot=$run_dir/trust-snapshot
    mkdir "$snapshot"
    cp -R -P -- "$source_snapshot/." "$snapshot/"
    special=$(find "$snapshot" ! -type f ! -type d -print -quit) ||
        fail 'コピーした信頼設定を確認できません。'
    [[ -z $special ]] || fail 'コピーした信頼設定に特殊ファイルがあります。'
    actual_sha=$(sha256sum <"$snapshot/SHA256SUMS") ||
        fail '信頼設定の一覧ハッシュを計算できません。'
    actual_sha=${actual_sha%% *}
    printf '信頼設定の一覧SHA-256: %s\n' "$actual_sha"
    [[ $actual_sha == "$expected_sha" ]] ||
        fail '信頼設定の一覧SHA-256が信頼できる経路で受け取った値と一致しません。'
    (
        cd "$snapshot"
        find . -type f ! -path './SHA256SUMS' -print0 | sort -z | xargs -0 sha256sum
    ) >"$run_dir/calculated-trust-SHA256SUMS"
    cmp -s "$snapshot/SHA256SUMS" "$run_dir/calculated-trust-SHA256SUMS" ||
        fail '信頼設定のファイルとハッシュ一覧が一致しません。'
    find "$snapshot" -type f -printf '%P\n' | LC_ALL=C sort >"$run_dir/trust-files.txt"
    check_columbus_layout "$snapshot" snapshot
    [[ -s $snapshot/update.sig && -f $snapshot/apt-version ]] ||
        fail '信頼設定にupdate.sigまたはaptバージョンがありません。'
    [[ -f $snapshot/apt-policy && $(<"$snapshot/apt-policy") == "$(cat <<'EOF'
APT::Architecture "amd64";
APT::Key "";
APT::Key::Assert-Pubkey-Algo ">=rsa1024,ed25519,ed448,nistp256,nistp384,nistp512,brainpoolP256r1,brainpoolP320r1,brainpoolP384r1,brainpoolP512r1,secp256k1";
APT::Key::Assert-Pubkey-Algo::Next ">=rsa2048,ed25519,ed448,nistp256,nistp384,nistp512";
APT::Key::Assert-Pubkey-Algo::Future ">=rsa3072,ed25519,ed448";
APT::Architectures "";
APT::Architectures:: "amd64";
Dir "/";
Dir::State "var/lib/apt";
Dir::State::lists "lists/";
Dir::State::status "/var/lib/dpkg/status";
Dir::Etc "etc/apt";
Dir::Etc::sourcelist "sources.list";
Dir::Etc::sourceparts "sources.list.d";
Dir::Etc::main "apt.conf";
Dir::Etc::netrc "auth.conf";
Dir::Etc::netrcparts "auth.conf.d";
Dir::Etc::parts "apt.conf.d";
Dir::Etc::trusted "trusted.gpg";
Dir::Etc::trustedparts "trusted.gpg.d";
Acquire::AllowInsecureRepositories "0";
Acquire::AllowWeakRepositories "0";
Acquire::AllowDowngradeToInsecureRepositories "0";
EOF
)" ]] || fail '信頼設定のAPTポリシーが検証済み構成と異なります。'
    version=$(dpkg-query -W -f='${Version}' apt) || fail 'オンライン側のaptを確認できません。'
    [[ $version == 2.8.3 && $(<"$snapshot/apt-version") == "$version" ]] ||
        fail 'オンライン側と対象側のaptは検証済みの2.8.3である必要があります。'
    cmp -s "$snapshot/update.sig" "$run_dir/update.sig" ||
        fail 'update.sigが信頼設定と同時に収集された要求と一致しません。'
    check_columbus_sources "$snapshot"
    else
        printf '警告: 信頼設定がないため、署名・索引の完全性と取得漏れは検証しません。\n'
    fi

    if ! awk -v quote="'" '
        NF != 3 || $3 != "0" { exit 1 }
        {
            if (substr($1, 1, 1) != quote || substr($1, length($1), 1) != quote)
                exit 1
            url = substr($1, 2, length($1) - 2)
            if (url !~ /^https?:\/\// || url ~ /[[:cntrl:]]/)
                exit 1
            authority = url
            sub(/^https?:\/\//, "", authority)
            sub(/\/.*/, "", authority)
            if (authority == "" || index(authority, "@") || url ~ /\.deb([?#].*)?$/)
                exit 1
            if ($2 !~ /^[A-Za-z0-9_.:%+~-]+$/ || $2 == "." || $2 == ".." ||
                $2 ~ /\.deb$/ || seen[$2]++)
                exit 1
            print $2
        }
        END { if (NR == 0) exit 1 }
    ' "$run_dir/update.sig" >"$run_dir/requested-items.txt"; then
        fail 'update.sigの形式が未対応です。HTTP(S)の索引取得要求のみ使用できます。'
    fi
    request_count=$(wc -l <"$run_dir/requested-items.txt")
    printf '索引の要求件数: %s\n' "$request_count"

    mkdir "$run_dir/bundle" "$run_dir/downloads" "$run_dir/cache"
    printf '\n== オンライン側: 索引の取得 ==\n'
    printf 'apt-offline getを非特権で実行します。オンライン側のシステムAPTキャッシュは使用しません。\n'
    if apt-offline get "$run_dir/update.sig" \
        --bundle "$run_dir/bundle/update-bundle.zip" \
        --download-dir "$run_dir/downloads" --cache-dir "$run_dir/cache" \
        --threads 1 2>&1 | tee "$run_dir/download.log"; then
        printf 'apt-offline getの終了コード: 0\n'
    else
        printf 'エラー: apt-offline getまたは取得ログの保存に失敗しました。\n' >&2
        download_failed=1
    fi
    if grep -Eiq 'ERROR:|Traceback \(most recent call last\)|Interrupted by user|Some items failed to download' "$run_dir/download.log"; then
        printf 'エラー: 取得ログにエラーまたは中断が記録されています。\n' >&2
        download_failed=1
    fi
    [[ -s $run_dir/bundle/update-bundle.zip ]] ||
        fail '取得したZIPがないか空です。取得ログを確認してください。'

    printf '\n== ZIPと要求の照合 ==\n'
    if ! zip_test=$(python3 -m zipfile -t "$run_dir/bundle/update-bundle.zip" 2>&1); then
        printf '%s\n' "$zip_test" >&2
        fail 'ZIPの読み取りまたはCRC確認に失敗しました。'
    fi
    printf '%s\n' "$zip_test"
    [[ $zip_test == 'Done testing' ]] ||
        fail 'ZIPのCRC確認で異常が報告されました。'
    python3 -m zipfile -l "$run_dir/bundle/update-bundle.zip" >"$run_dir/archive-list.txt" ||
        fail 'ZIPのファイル一覧を取得できません。'
    if ! python3 - "$run_dir/bundle/update-bundle.zip" <<'PY' | LC_ALL=C sort >"$run_dir/archive-members.txt"
import re
import stat
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1]) as archive:
    for info in archive.infolist():
        name = info.filename
        mode = (info.external_attr >> 16) & 0xFFFF
        if (not re.fullmatch(r"[A-Za-z0-9_.:%+~-]+", name)
                or name in (".", "..") or info.is_dir()
                or stat.S_IFMT(mode) not in (0, stat.S_IFREG)):
            raise SystemExit("ZIP内に未対応のファイル名または特殊ファイルがあります: " + repr(name))
        print(name)
PY
    then
        fail 'ZIP内のファイルを確認できません。'
    fi
    [[ -s $run_dir/archive-members.txt ]] || fail 'ZIP内にファイルがありません。'
    uniq -d "$run_dir/archive-members.txt" >"$run_dir/duplicate-members.txt"
    [[ ! -s $run_dir/duplicate-members.txt ]] || fail 'ZIP内に重複したファイル名があります。'
    awk '
        NR == FNR { files[$0] = 1; next }
        {
            name = $0
            if (files[name] || files[name ".gz"] || files[name ".bz2"] ||
                files[name ".xz"] || files[name ".lzma"] ||
                files[name ".zst"] || files[name ".lz4"])
                print "PRESENT\t" name
            else
                print "MISSING\t" name
        }
    ' "$run_dir/archive-members.txt" "$run_dir/requested-items.txt" >"$run_dir/request-check.tsv"
    missing_count=$(awk '$1 == "MISSING" { n++ } END { print n+0 }' "$run_dir/request-check.tsv")
    printf '要求: %s 件、ZIPに対応する名前がない要求: %s 件\n' "$request_count" "$missing_count"
    printf '照合結果: %s\n' "$run_dir/request-check.tsv"
    (
        cd "$run_dir/bundle"
        sha256sum -- update-bundle.zip >SHA256SUMS
    )
    if [[ $known == 1 ]]; then
        printf '取得直後のZIPのSHA-256（最終結果ではありません）:\n'
    else
        printf 'ZIPのSHA-256:\n'
    fi
    cat "$run_dir/bundle/SHA256SUMS"
    (( download_failed == 0 )) || fail '取得エラーがあるため、bundleを使用しないでください。'
    if [[ -n $snapshot ]]; then
        verify_indexes "$run_dir" "$snapshot"
        if [[ $known == 1 ]]; then
            create_verified_bundle "$run_dir"
        fi
        printf '\n索引の検証が完了しました: %s\n' "$run_dir/bundle/update-bundle.zip"
    else
        printf '\n取得処理とZIPの基本確認が完了しました: %s\n' "$run_dir/bundle/update-bundle.zip"
        printf '検証状態: 未検証。署名・索引の完全性と取得漏れは確認できていません。\n'
    fi
    printf '\n対象ホストへの受け渡し用ディレクトリ: %s\n' "$run_dir/bundle"
    printf '受け渡し用ファイル: update-bundle.zip、SHA256SUMS\n'
    printf 'ZIPのSHA-256はZIPとは独立した信頼できる経路でも伝えてください。\n'
    if [[ $known == 1 ]]; then
        printf '対象ホストへの取り込み処理は未検証です。取り込みには別途検証と承認が必要です。\n'
    else
        printf 'ZIP内の追加ファイルと対象ホストへの取り込み処理は未検証です。取り込みには別途検証と承認が必要です。\n'
    fi
}

create_verified_bundle() {
    local run_dir=$1
    if ! awk '
        NR == FNR {
            if ($0 ~ /_Packages$/ && $0 !~ /_binary-all_Packages$/) required[$0] = 1
            next
        }
        $1 == "CHECK" { delete required[$6] }
        END {
            for (name in required) {
                print "必須のパッケージ索引を検証できません: " name > "/dev/stderr"
                missing = 1
            }
            if (missing) exit 1
        }
    ' "$run_dir/requested-items.txt" "$run_dir/index-verification.tsv"; then
        fail '必須のパッケージ索引が不足しています。'
    fi
    if ! python3 - "$run_dir" <<'PY'
import hashlib
import pathlib
import shutil
import sys
import zipfile

root = pathlib.Path(sys.argv[1])
requested = (root / "requested-items.txt").read_text().splitlines()
names = {name for name in requested if name.endswith("_InRelease")}
for line in (root / "index-verification.tsv").read_text().splitlines():
    fields = line.split("\t")
    if fields[0] == "CHECK":
        names.add(fields[1])
if not names:
    raise SystemExit("検証済みの索引がありません。")

original = root / "bundle" / "update-bundle.zip"
filtered = root / "verified-index.zip"
with zipfile.ZipFile(original) as source, zipfile.ZipFile(filtered, "w") as target:
    available = set(source.namelist())
    if not names <= available:
        raise SystemExit("検証済みファイルがZIPにありません。")
    for name in sorted(names):
        data = (root / "unpacked" / name).read_bytes()
        if hashlib.sha256(data).digest() != hashlib.sha256(source.read(name)).digest():
            raise SystemExit("検証後にZIPの内容が変化しました: " + name)
        target.writestr(name, data, compress_type=zipfile.ZIP_DEFLATED)
shutil.move(filtered, original)
print(f"署名またはハッシュを検証したファイルのみを残しました: {len(names)} 件")
PY
    then
        fail '検証済み索引のbundleを作成できません。'
    fi
    (
        cd "$run_dir/bundle"
        sha256sum -- update-bundle.zip >SHA256SUMS
    )
    printf '最終ZIPのSHA-256:\n'
    cat "$run_dir/bundle/SHA256SUMS"
}

get_known() {
    local source=$1 expected=$2 run_dir=$3
    local snapshot=$run_dir/generated-snapshot root=$run_dir/request-root actual signature_sha snapshot_sha special
    [[ $(id -u) -ne 0 ]] || fail 'rootではなく作業員のアカウントで実行してください。'
    [[ $run_dir =~ ^/[a-zA-Z0-9_./-]+$ ]] ||
        fail '結果保存先のパスは英数字、/、.、_、-のみ使用できます。'
    [[ -d $source && ! -L $source && -f $source/BASE-SHA256SUMS && ! -L $source/BASE-SHA256SUMS ]] ||
        fail '既知設定ディレクトリまたはBASE-SHA256SUMSを読み取れません。'
    special=$(find "$source" ! -type f ! -type d -print -quit) ||
        fail '既知設定のファイル形式を確認できません。'
    [[ -z $special ]] || fail '既知設定にシンボリックリンクまたは特殊ファイルがあります。'
    mkdir "$snapshot"
    cp -R -P -- "$source/." "$snapshot/"
    special=$(find "$snapshot" ! -type f ! -type d -print -quit) ||
        fail 'コピーした既知設定のファイル形式を確認できません。'
    [[ -z $special ]] || fail 'コピーした既知設定に特殊ファイルがあります。'
    check_columbus_layout "$snapshot" known
    actual=$(sha256sum <"$snapshot/BASE-SHA256SUMS")
    [[ ${actual%% *} == "$expected" ]] || fail '既知設定の一覧ハッシュが期待値と一致しません。'
    (
        cd "$snapshot"
        find files -type f -print0 | sort -z | xargs -0 sha256sum
        sha256sum apt-policy apt-version index-targets
    ) >"$run_dir/calculated-BASE-SHA256SUMS"
    cmp -s "$snapshot/BASE-SHA256SUMS" "$run_dir/calculated-BASE-SHA256SUMS" ||
        fail '既知設定のファイルとハッシュ一覧が一致しません。'
    [[ ! -e $snapshot/update.sig && ! -e $snapshot/SHA256SUMS ]] ||
        fail '既知設定に予期しない要求または一覧があります。'
    check_columbus_sources "$snapshot"
    if ! awk '
        !/^Acquire::IndexTargets(::[A-Za-z0-9-]+)* "[^"\\]*";$/ &&
        !/^Acquire::Languages(::)? "[^"\\]*";$/ {exit 1}
        END {if (NR == 0) exit 1}
    ' "$snapshot/index-targets"; then
        fail '索引種別設定に未対応の項目があります。'
    fi

    mkdir -p "$root/etc/apt/apt.conf.d" "$root/var/lib/apt/lists/partial" \
        "$root/var/cache/apt/archives/partial" "$root/usr/share" "$root/usr/lib/apt"
    cp -R -P -- "$snapshot/files/." "$root/"
    ln -s /usr/share/dpkg "$root/usr/share/dpkg"
    ln -s /usr/lib/apt/methods "$root/usr/lib/apt/methods"
    : >"$root/var/lib/dpkg-status"
    cat >"$run_dir/request-apt.conf" <<EOF
RootDir "$root";
Dir::State::status "/var/lib/dpkg-status";
Dir::Cache::pkgcache "/var/cache/apt/pkgcache.bin";
Dir::Cache::srcpkgcache "/var/cache/apt/srcpkgcache.bin";
APT::Architecture "amd64";
#clear APT::Architectures;
APT::Architectures { "amd64"; };
#clear APT::Update::Pre-Invoke;
#clear APT::Update::Post-Invoke;
#clear APT::Update::Post-Invoke-Success;
#clear Acquire::IndexTargets;
#clear Acquire::Languages;
EOF
    mv "$snapshot/index-targets" "$run_dir/target-index-config"
    cat "$run_dir/target-index-config" >>"$run_dir/request-apt.conf"
    (
        cd "$snapshot"
        find files -type f -print0 | sort -z | xargs -0 sha256sum
        sha256sum apt-policy apt-version
    ) >"$snapshot/BASE-SHA256SUMS"
    printf '既知のAPTソースから隔離APTで索引取得要求を生成します。\n'
    if ! APT_CONFIG="$run_dir/request-apt.conf" apt-get -q --print-uris update \
        >"$snapshot/update.sig" 2>"$run_dir/request-errors.log"; then
        fail '隔離APTによる索引要求の生成に失敗しました。request-errors.logを確認してください。'
    fi
    [[ -s $snapshot/update.sig ]] || fail '索引取得要求が空です。'
    (
        cd "$snapshot"
        find . -type f ! -path './SHA256SUMS' -print0 | sort -z | xargs -0 sha256sum
    ) >"$snapshot/SHA256SUMS"
    signature_sha=$(sha256sum <"$snapshot/update.sig")
    snapshot_sha=$(sha256sum <"$snapshot/SHA256SUMS")
    get_indexes "$snapshot/update.sig" "${signature_sha%% *}" "$run_dir" "$snapshot" "${snapshot_sha%% *}" 1
}

if [[ ( $# != 4 && $# != 8 ) || ( ${1-} != get && ${1-} != get-known ) ||
      ( ${1-} == get-known && $# != 4 ) ]]; then
    usage >&2
    exit 2
fi

mode=$1
signature=$2
signature_sha=$3
parent=$4
source_snapshot=''
expected_sha=''
[[ $signature_sha =~ ^[0-9a-f]{64}$ ]] ||
    { printf 'エラー: update.sigのSHA-256を小文字の64桁で指定してください。\n' >&2; exit 2; }
if [[ $# == 8 ]]; then
    [[ $5 == --trust-snapshot && $7 == --trust-sha256 && -n $6 ]] ||
        { usage >&2; exit 2; }
    source_snapshot=$6
    expected_sha=$8
    [[ $expected_sha =~ ^[0-9a-f]{64}$ ]] ||
        { printf 'エラー: 信頼設定一覧のSHA-256を小文字の64桁で指定してください。\n' >&2; exit 2; }
fi
if [[ ! -d $parent || ! -w $parent ]]; then
    printf 'エラー: 結果保存先ディレクトリを使用できません: %s\n' "$parent" >&2
    exit 1
fi

parent=$(cd -- "$parent" && pwd -P) || exit 1
umask 077
start_timestamp=$(date '+%Y%m%d-%H%M%S') ||
    { printf 'エラー: 開始日時を取得できません。\n' >&2; exit 1; }
run_dir=$(mktemp -d "$parent/apt-offline-get.$start_timestamp.XXXXXXXX") || exit 1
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
    if [[ $mode == get-known ]]; then
        get_known "$signature" "$signature_sha" "$run_dir"
    else
        get_indexes "$signature" "$signature_sha" "$run_dir" "$source_snapshot" "$expected_sha"
    fi
    printf '終了: %s\n' "$(date -Is)"
) 2>&1 | tee "$log_file"
statuses=("${PIPESTATUS[@]}")
if [[ ${statuses[1]} -ne 0 ]]; then
    printf 'エラー: ログを保存できませんでした: %s\n' "$log_file" >&2
    exit 1
fi
exit "${statuses[0]}"
