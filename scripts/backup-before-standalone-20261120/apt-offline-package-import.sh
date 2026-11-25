#!/usr/bin/env bash

set -uo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C

readonly AUTH_PROMPT='[apt-offline] %p の sudo パスワード: '

usage() {
    cat <<'EOF'
使用方法:
  bash apt-offline-package-import.sh check <bundleディレクトリ> <SHA256SUMS自体のSHA-256> <request-NNNN> <結果保存先ディレクトリ>
  bash apt-offline-package-import.sh install <bundleディレクトリ> <SHA256SUMS自体のSHA-256> <request-NNNN> <結果保存先ディレクトリ>

check: 選択系列のZIPを準備し、対象状態とキャッシュを非特権で確認する。
install: 同じ確認と作業員の承認後、sudo apt-offline installでAPTキャッシュに取り込む。
どちらもパッケージのインストールや更新は行わない。
一覧のSHA-256はbundleとは独立した信頼できる経路で受け取る。
EOF
}

fail() {
    printf 'エラー: %s\n' "$*" >&2
    exit 1
}

run_import() {
    local mode=$1 bundle=$2 manifest_sha=$3 request=$4 run_dir=$5
    local script_dir prepare_dir selected_sha selected answer tmp rc=0
    local -a prepare_dirs
    [[ $(id -u) -ne 0 ]] || fail 'rootではなく一般ユーザーで実行してください。'
    [[ -z ${APT_CONFIG-} ]] || fail 'APT_CONFIGを指定した環境には対応していません。'
    script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P) ||
        fail 'スクリプトのディレクトリを確認できません。'
    [[ -f $script_dir/apt-offline-package-import.py &&
       -f $script_dir/apt-offline-package-download.py ]] ||
        fail '同じディレクトリに必要なPythonスクリプトがありません。'
    mkdir "$run_dir/prepare"
    printf '\n== 選択系列の準備と対象状態の確認 ==\n'
    /usr/bin/python3 "$script_dir/apt-offline-package-import.py" prepare \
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

    if [[ $mode == check ]]; then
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
    /usr/bin/python3 "$script_dir/apt-offline-package-import.py" ready \
        --zip "$selected" --zip-sha256 "$selected_sha" --bundle "$bundle" \
        --manifest-sha256 "$manifest_sha" --request "$request" --output-dir "$run_dir/ready" ||
        fail '取り込み直前の確認に失敗しました。'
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
    if ! /usr/bin/python3 "$script_dir/apt-offline-package-import.py" verify-cache \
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

[[ $# == 5 && ( $1 == check || $1 == install ) ]] || { usage >&2; exit 2; }
mode=$1
bundle=$2
manifest_sha=$3
request=$4
parent=$5
[[ $manifest_sha =~ ^[0-9a-f]{64}$ ]] ||
    { printf 'エラー: SHA256SUMS自体のSHA-256を小文字の64桁で指定してください。\n' >&2; exit 2; }
[[ $request =~ ^request-[0-9]{4}$ ]] ||
    { printf 'エラー: 要求はrequest-0001の形式で指定してください。\n' >&2; exit 2; }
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
