#!/usr/bin/env bash
set -Eeuo pipefail

# apt-get update 済みで、オフライン側と同じ Ubuntu リリース・アーキテクチャの環境で実行してください。
download_dir="./apt-offline-pkg"
mkdir -p "$download_dir"

status_file="$(mktemp)"
trap 'rm -f -- "$status_file" "${archive_tmp:-}"' EXIT
archive_tmp="$(mktemp "$PWD/.apt-offline-pkg.tar.gz.XXXXXX")"
pushd "$download_dir" >/dev/null

# 空の dpkg status を使い、取得元にインストール済みの依存パッケージも取得対象にします。
sudo apt-get install -y --download-only \
    -o "Dir::State::status=$status_file" \
    -o "Dir::Cache::archives=$PWD/" \
    apt-offline media-types

shopt -s nullglob
debs=(*.deb)
if (( ${#debs[@]} == 0 )); then
    printf 'エラー: ダウンロードしたdebがありません。\n' >&2
    exit 1
fi
tar -czf "$archive_tmp" -- "${debs[@]}"
mv -f -- "$archive_tmp" ../apt-offline-pkg.tar.gz
popd >/dev/null
sudo rm -rf -- ./apt-offline-pkg
printf '作成しました: ./apt-offline-pkg.tar.gz（作業ディレクトリを削除しました）\n'
printf 'apt-offline-pkg.tar.gzを対象ホストに転送して、install_deb_apt-offline.shでインストールしてください。\n'
