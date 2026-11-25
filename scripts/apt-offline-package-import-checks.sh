#!/usr/bin/env bash

set -uo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C

usage() {
    cat <<'EOF'
使用方法:
  bash apt-offline-package-import-checks.sh check <結果保存先ディレクトリ> <bundleディレクトリ> <SHA256SUMS自体のSHA-256> <要求ラベル> [<bundleディレクトリ> <SHA256SUMS自体のSHA-256> <要求ラベル> ...]

check: 指定した各要求を順に非特権で確認する。失敗時は残りを実行しない。
sudo、キャッシュへの取り込み、パッケージのインストール・更新は行わない。
一覧のSHA-256はbundleとは独立した信頼できる経路で受け取る。
EOF
}

if (( $# < 5 )) || [[ $1 != check ]] || (( ($# - 2) % 3 != 0 )); then
    usage >&2
    exit 2
fi

parent=$2
shift 2
[[ -d $parent && -w $parent ]] ||
    { printf 'エラー: 結果保存先ディレクトリを使用できません: %s\n' "$parent" >&2; exit 1; }
parent=$(cd -- "$parent" && pwd -P) || exit 1
[[ $parent =~ ^/[A-Za-z0-9_./-]+$ ]] ||
    { printf 'エラー: 結果保存先のパスは英数字、/、.、_、-のみ使用できます。\n' >&2; exit 1; }

args=("$@")
for ((i = 0; i < ${#args[@]}; i += 3)); do
    [[ ${args[i+1]} =~ ^[0-9a-f]{64}$ ]] ||
        { printf 'エラー: SHA256SUMS自体のSHA-256を小文字の64桁で指定してください。\n' >&2; exit 2; }
    [[ ${args[i+2]} =~ ^[a-z0-9][a-z0-9-]{0,127}$ ]] ||
        { printf 'エラー: 要求ラベルには小文字英数字とハイフンを使用してください。\n' >&2; exit 2; }
done

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P) || exit 1
import_script=$script_dir/apt-offline-package-import.sh
[[ -f $import_script ]] ||
    { printf 'エラー: 取り込みスクリプトがありません: %s\n' "$import_script" >&2; exit 1; }

umask 077
start_timestamp=$(date '+%Y%m%d-%H%M%S') || exit 1
run_dir=$(mktemp -d "$parent/apt-offline-package-import-checks.$start_timestamp.XXXXXXXX") || exit 1
chmod 700 "$run_dir" || exit 1
log_file=$run_dir/run.log

(
    set -Eeuo pipefail
    trap 'rc=$?; printf "\nエラー: 処理が失敗しました (行 %s、終了コード %s)。\n" "$LINENO" "$rc" >&2' ERR
    trap 'rc=$?; printf "終了コード: %s\n" "$rc"' EXIT
    printf '開始: %s\nホスト: %s\n操作: check\n結果ディレクトリ: %s\nログ: %s\n' \
        "$(date -Is)" "$(hostname)" "$run_dir" "$log_file"
    for ((i = 0; i < ${#args[@]}; i += 3)); do
        printf -v label 'check-%04d' "$((i / 3 + 1))"
        mkdir "$run_dir/$label"
        printf '\n== %s: %s ==\nbundle: %s\n' "$label" "${args[i+2]}" "${args[i]}"
        bash "$import_script" check "${args[i]}" "${args[i+1]}" "${args[i+2]}" "$run_dir/$label"
    done
    printf '\n全%d件のcheckが成功しました。キャッシュの取り込みやパッケージ更新は行っていません。\n' "$(( ${#args[@]} / 3 ))"
    printf '終了: %s\n' "$(date -Is)"
) 2>&1 | tee "$log_file"
statuses=("${PIPESTATUS[@]}")
if [[ ${statuses[1]} -ne 0 ]]; then
    printf 'エラー: ログを保存できませんでした: %s\n' "$log_file" >&2
    exit 1
fi
exit "${statuses[0]}"
