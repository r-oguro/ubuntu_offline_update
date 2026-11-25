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

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P) ||
    { printf 'エラー: スクリプトのディレクトリを確認できません。\n' >&2; exit 1; }
[[ -f $script_dir/apt-offline-package-download.py ]] ||
    { printf 'エラー: 同じディレクトリに取得用Pythonスクリプトがありません。\n' >&2; exit 1; }

exec /usr/bin/python3 "$script_dir/apt-offline-package-download.py" "$mode" \
    --index-zip "$index" --index-sha256 "$index_sha" --output-dir "$parent" "${args[@]}"
