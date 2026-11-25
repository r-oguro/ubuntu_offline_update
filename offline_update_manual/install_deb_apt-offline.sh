#!/usr/bin/env bash
set -Eeuo pipefail
export LC_ALL=C

fail() {
    printf 'エラー: %s\n' "$*" >&2
    exit 1
}

(( $# <= 1 )) || { printf '使用方法: %s [tar.gzファイル]\n' "$0" >&2; exit 2; }

archive=${1:-./apt-offline-pkg.tar.gz}
[[ -f $archive && -r $archive ]] || fail "アーカイブを読み取れません: $archive"

download_dir=$(mktemp -d) || fail '一時ディレクトリを作成できません。'
install_started=0
cleanup() {
    local status=$?
    trap - EXIT
    if (( install_started )); then
        sudo rm -rf -- "$download_dir" || { printf 'エラー: 一時ディレクトリを削除できません: %s\n' "$download_dir" >&2; exit 1; }
    else
        rm -rf -- "$download_dir" || { printf 'エラー: 一時ディレクトリを削除できません: %s\n' "$download_dir" >&2; exit 1; }
    fi
    exit "$status"
}
trap cleanup EXIT

tar -xzf "$archive" -C "$download_dir" || fail "アーカイブを展開できません: $archive"

shopt -s nullglob
apt_offline_debs=("$download_dir"/apt-offline_*.deb)
[[ ${#apt_offline_debs[@]} -eq 1 ]] ||
    fail "apt-offlineのdebが1個必要です: $download_dir"

apt_options=(
    --no-download
    --no-install-recommends
    --no-upgrade
    --no-remove
    -o "Dir::Cache::archives=$download_dir/"
)

printf '依存関係と変更内容をシミュレーションします。\n'
apt-get -s "${apt_options[@]}" install "${apt_offline_debs[@]}" ||
    fail '依存関係を解決できません。deb一式と対象ホストのAPT情報を確認してください。'

printf '\nシミュレーションに問題がなければ、APTの確認に従ってインストールしてください。\n'
install_started=1
sudo apt-get "${apt_options[@]}" install -y "${apt_offline_debs[@]}" ||
    fail 'インストールに失敗しました。'

printf 'APTの処理が完了しました。\n'
