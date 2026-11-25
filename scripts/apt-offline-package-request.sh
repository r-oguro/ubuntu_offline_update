#!/usr/bin/env bash

set -uo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C

readonly AUTH_PROMPT='[apt-offline] %p の sudo パスワード: '

usage() {
    cat <<'EOF'
使用方法:
  bash apt-offline-package-request.sh packages <結果保存先ディレクトリ> <パッケージ名[=バージョン]>...
  bash apt-offline-package-request.sh upgrade <結果保存先ディレクトリ>

packages: 明示したパッケージと依存関係の取得要求を作成する。
upgrade: 現在のAPT状態で通常アップグレードに必要な取得要求を作成する。
どちらもパッケージのインストールや更新は行わない。
EOF
}

fail() {
    printf 'エラー: %s\n' "$*" >&2
    exit 1
}

capture_state() {
    local destination=$1 path file
    local -a files
    mkdir "$destination"
    [[ -r /var/lib/dpkg/status && -d /var/lib/apt/lists ]] ||
        fail 'dpkg状態またはAPT索引を読み取れません。'
    sha256sum -- /var/lib/dpkg/status >"$destination/dpkg-status.sha256"
    apt-config dump | sha256sum >"$destination/apt-config.sha256"
    find /var/lib/apt/lists -maxdepth 1 \( -type f -o -type l \) ! -name lock -print0 |
        LC_ALL=C sort -z | xargs -0 -r sha256sum >"$destination/apt-lists.sha256"
    [[ -s $destination/apt-lists.sha256 ]] || fail 'APT索引がありません。'
    files=()
    for path in /etc/apt/sources.list /etc/apt/preferences; do
        [[ ! -e $path ]] || files+=("$path")
    done
    for path in /etc/apt/sources.list.d /etc/apt/preferences.d; do
        if [[ -d $path ]]; then
            find "$path" -maxdepth 1 \( -type f -o -type l \) -print0 |
                LC_ALL=C sort -z >"$destination/paths.nul" ||
                fail "APT設定の一覧を作成できません: $path"
            while IFS= read -r -d '' file; do files+=("$file"); done <"$destination/paths.nul"
        fi
    done
    [[ ! -e $destination/paths.nul ]] || rm -- "$destination/paths.nul"
    ((${#files[@]} > 0)) || fail 'APTソース設定がありません。'
    sha256sum -- "${files[@]}" >"$destination/apt-sources-and-preferences.sha256"
    apt-mark showhold >"$destination/held-packages.txt"
}

check_state_unchanged() {
    local before=$1 after=$2 file
    for file in dpkg-status.sha256 apt-config.sha256 apt-lists.sha256 \
        apt-sources-and-preferences.sha256 held-packages.txt; do
        cmp -s "$before/$file" "$after/$file" ||
            fail "APTまたはパッケージ状態が処理中に変化しました: $file"
    done
}

check_signature() {
    local signature=$1
    if ! awk -v quote="'" '
        NF != 3 && NF != 4 { exit 1 }
        {
            if (substr($1, 1, 1) != quote || substr($1, length($1), 1) != quote)
                exit 1
            url = substr($1, 2, length($1) - 2)
            if (url !~ /^https?:\/\// || url ~ /[[:cntrl:]]/) exit 1
            authority = url
            sub(/^https?:\/\//, "", authority)
            sub(/\/.*/, "", authority)
            if (authority == "" || index(authority, "@")) exit 1
            if ($2 !~ /^[A-Za-z0-9_.:%+~-]+\.deb$/ || seen[$2]++) exit 1
            if ($3 !~ /^[0-9]+$/ || $3 == 0) exit 1
            if (NF == 4) {
                if ($4 !~ /^(MD5Sum|SHA256|SHA512):[0-9a-fA-F]+$/) exit 1
                split($4, digest, ":")
                if ((digest[1] == "MD5Sum" && length(digest[2]) != 32) ||
                    (digest[1] == "SHA256" && length(digest[2]) != 64) ||
                    (digest[1] == "SHA512" && length(digest[2]) != 128)) exit 1
            }
        }
        END { if (NR == 0) exit 1 }
    ' "$signature"; then
        fail '取得要求の形式が未対応です。HTTP(S)のdeb要求だけを使用できます。'
    fi
}

make_request() {
    local mode=$1 run_dir=$2
    shift 2
    local status audit answer signature_sha
    local -a apt_action set_action packages
    packages=("$@")
    [[ $(id -u) -ne 0 ]] || fail 'rootではなく一般ユーザーで実行してください。'
    [[ -z ${APT_CONFIG-} ]] || fail 'APT_CONFIGを指定した環境には対応していません。'
    [[ $run_dir =~ ^/[a-zA-Z0-9_./-]+$ ]] ||
        fail '結果保存先には英数字、/、.、_、-のみ使用できます。'
    [[ -r /etc/os-release ]] || fail 'OS情報を読み取れません。'
    . /etc/os-release
    [[ ${ID-} == ubuntu && ${VERSION_ID-} == 24.04 && $(dpkg --print-architecture) == amd64 ]] ||
        fail 'Ubuntu 24.04 amd64が必要です。'
    status=$(dpkg-query -W -f='${db:Status-Status} ${Version}' apt-offline) ||
        fail 'apt-offlineの導入状態を確認できません。'
    [[ $status == 'installed 1.8.5-1' ]] || fail 'apt-offline 1.8.5-1が必要です。'
    audit=$(dpkg --audit) || fail 'dpkgの状態を確認できません。'
    [[ -z $audit ]] || { printf '%s\n' "$audit" >&2; fail 'dpkgに未完了の処理があります。'; }

    if [[ $mode == packages ]]; then
        apt_action=(install "${packages[@]}")
        set_action=(--install-packages "${packages[@]}")
        printf '%s\n' "${packages[@]}" >"$run_dir/requested-packages.txt"
    else
        apt_action=(upgrade)
        set_action=(--upgrade)
    fi

    mkdir -p "$run_dir/cache/partial"
    cat >"$run_dir/request-apt.conf" <<EOF
Dir::Cache::archives "$run_dir/cache";
Dir::Cache::pkgcache "";
Dir::Cache::srcpkgcache "";
EOF
    capture_state "$run_dir/state-before"
    printf '\n== 変更を行わないAPTシミュレーション ==\n'
    printf 'パッケージの追加・更新・削除・保留を確認してください。\n'
    if ! APT_CONFIG="$run_dir/request-apt.conf" apt-get -s -V "${apt_action[@]}" \
        >"$run_dir/simulation.log" 2>"$run_dir/simulation-errors.log"; then
        cat "$run_dir/simulation-errors.log" >&2
        fail 'APTのシミュレーションに失敗しました。'
    fi
    cat "$run_dir/simulation.log"
    if [[ -s $run_dir/simulation-errors.log ]]; then
        cat "$run_dir/simulation-errors.log" >&2
    fi
    printf '\n== パッケージ取得要求の事前確認 ==\n'
    if ! APT_CONFIG="$run_dir/request-apt.conf" apt-get -qq --print-uris "${apt_action[@]}" \
        >"$run_dir/expected.sig" 2>"$run_dir/expected-errors.log"; then
        cat "$run_dir/expected-errors.log" >&2
        fail 'APTによる取得要求の事前生成に失敗しました。'
    fi
    if [[ -s $run_dir/expected-errors.log ]]; then
        cat "$run_dir/expected-errors.log" >&2
    fi
    [[ -s $run_dir/expected.sig ]] ||
        fail '取得すべきdebがありません。シミュレーションを確認してください。'
    check_signature "$run_dir/expected.sig"
    capture_state "$run_dir/state-before-sudo"
    check_state_unchanged "$run_dir/state-before" "$run_dir/state-before-sudo"
    printf '取得要求: %s 件\n' "$(wc -l <"$run_dir/expected.sig")"
    printf 'apt-offline setは取得要求のみを生成し、パッケージを変更しません。\n'
    printf 'APTの標準索引・dpkg状態を読み取り、指定した作業領域に要求を生成します。\n'
    printf "+ sudo -p '%s' /usr/bin/env LC_ALL=C APT_CONFIG=%q /usr/bin/apt-offline set %q" \
        "$AUTH_PROMPT" "$run_dir/request-apt.conf" "$run_dir/generated.sig"
    printf ' %q' "${set_action[@]}"
    printf '\n'
    printf 'シミュレーションを確認し、要求生成を続行しますか [y/N]: '
    if ! IFS= read -r answer; then
        fail '確認を読み取れません。対話端末で実行してください。'
    fi
    [[ $answer == y || $answer == Y ]] || fail '要求生成は承認されませんでした。'
    if ! sudo -p "$AUTH_PROMPT" /usr/bin/env LC_ALL=C APT_CONFIG="$run_dir/request-apt.conf" \
        /usr/bin/apt-offline set "$run_dir/generated.sig" "${set_action[@]}"; then
        fail 'apt-offline setに失敗しました。'
    fi
    [[ -f $run_dir/generated.sig && ! -L $run_dir/generated.sig ]] ||
        fail 'apt-offlineの要求ファイルがありません。'
    printf "+ sudo -p '%s' chown --no-dereference %s:%s -- %q\n" \
        "$AUTH_PROMPT" "$(id -u)" "$(id -g)" "$run_dir/generated.sig"
    if ! sudo -p "$AUTH_PROMPT" chown --no-dereference "$(id -u):$(id -g)" -- "$run_dir/generated.sig"; then
        fail '生成した要求ファイルの所有者を変更できません。'
    fi
    chmod 600 "$run_dir/generated.sig"
    check_signature "$run_dir/generated.sig"
    cmp -s "$run_dir/expected.sig" "$run_dir/generated.sig" ||
        fail 'apt-offlineの要求が事前に確認したAPT取得要求と一致しません。'
    capture_state "$run_dir/state-after"
    check_state_unchanged "$run_dir/state-before" "$run_dir/state-after"
    mkdir "$run_dir/bundle"
    cp -- "$run_dir/generated.sig" "$run_dir/bundle/packages.sig"
    cp -- "$run_dir/simulation.log" "$run_dir/bundle/simulation.log"
    cp -R -- "$run_dir/state-before" "$run_dir/bundle/state"
    [[ $mode != packages ]] || cp -- "$run_dir/requested-packages.txt" "$run_dir/bundle/"
    printf '%s\n' "$mode" >"$run_dir/bundle/mode.txt"
    (
        cd "$run_dir/bundle"
        find . -type f ! -name SHA256SUMS -print0 | LC_ALL=C sort -z | xargs -0 sha256sum >SHA256SUMS
    )
    signature_sha=$(sha256sum <"$run_dir/bundle/packages.sig")
    printf '\n取得要求のSHA-256: %s\n' "${signature_sha%% *}"
    printf '一覧ファイルのSHA-256:\n'
    sha256sum "$run_dir/bundle/SHA256SUMS"
    printf 'オンライン側への受け渡し: %s\n' "$run_dir/bundle"
    printf '要求のMD5等はdebの真正性の保証にはなりません。署名済み索引との照合が別途必要です。\n'
}

[[ $# -ge 2 ]] || { usage >&2; exit 2; }
mode=$1
parent=$2
shift 2
case "$mode" in
    packages)
        (($# > 0)) || { usage >&2; exit 2; }
        declare -A seen_packages=()
        for package in "$@"; do
            [[ $package =~ ^([a-z0-9]|[a-z0-9][a-z0-9+.-]*[a-z0-9])(:[a-z0-9][a-z0-9-]*)?(=[0-9A-Za-z][0-9A-Za-z.+:~_-]*)?$ ]] ||
                { printf 'エラー: 未対応のパッケージ指定です: %s\n' "$package" >&2; exit 2; }
            package_key=${package%%=*}
            case "$package_key" in
                *:amd64|*:native) package_key=${package_key%:*} ;;
            esac
            [[ ! ${seen_packages[$package_key]+present} ]] ||
                { printf 'エラー: 同じパッケージを複数回指定できません: %s。バージョン別に要求を作成してください。\n' "$package" >&2; exit 2; }
            seen_packages[$package_key]=1
        done
        ;;
    upgrade) (($# == 0)) || { usage >&2; exit 2; } ;;
    *) usage >&2; exit 2 ;;
esac
[[ -d $parent && -w $parent ]] || { printf 'エラー: 結果保存先を使用できません。\n' >&2; exit 1; }
parent=$(cd -- "$parent" && pwd -P) || exit 1
umask 077
start_timestamp=$(date '+%Y%m%d-%H%M%S') || exit 1
run_dir=$(mktemp -d "$parent/apt-offline-package-request.$start_timestamp.XXXXXXXX") || exit 1
chmod 700 "$run_dir"
log_file=$run_dir/run.log

set +e
(
    set -Eeuo pipefail
    trap 'rc=$?; printf "\nエラー: 処理が失敗しました (行 %s、終了コード %s)。\n" "$LINENO" "$rc" >&2' ERR
    trap 'rc=$?; printf "終了コード: %s\n" "$rc"' EXIT
    printf '開始: %s\nホスト: %s\n操作: %s\n結果ディレクトリ: %s\nログ: %s\n' \
        "$(date -Is)" "$(hostname)" "$mode" "$run_dir" "$log_file"
    make_request "$mode" "$run_dir" "$@"
    printf '終了: %s\n' "$(date -Is)"
) 2>&1 | tee "$log_file"
statuses=("${PIPESTATUS[@]}")
if [[ ${statuses[1]} -ne 0 ]]; then
    printf 'エラー: ログを保存できませんでした: %s\n' "$log_file" >&2
    exit 1
fi
exit "${statuses[0]}"
