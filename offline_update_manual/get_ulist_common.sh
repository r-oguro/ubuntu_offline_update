#!/usr/bin/env bash
set -Eeuo pipefail

function set_ulist() {
  echo "ulistファイルを作成します: $file_ulist"
  mkdir -p "$(dirname $file_ulist)"
  if [ -f "$file_ulist" ]; then
    echo "ulistファイルを削除して再作成します"
    rm -i "$file_ulist"
  fi
  # sudo apt-get install --dry-run "${packages[@]}"  # パッケージの依存関係を確認するためのシミュレーション
  sudo apt-offline set "$file_ulist" --install-packages "${packages[@]}"
  sudo -K
}

function get_bundle() {
  echo "debパッケージをダウンロードし、bundleファイルを作成します: $file_bundle"
  mkdir -p "$(dirname $file_bundle)"
  if [ -f "$file_bundle" ]; then
    echo "bundleファイルを削除して再作成します"
    rm -i "$file_bundle"
  fi
  sudo apt-offline get --bundle "$file_bundle" "$file_ulist"
  sudo -K
}

function copy_to_cache() {
  echo "bundleファイルの中のdebパッケージをキャッシュにコピーします: $file_bundle"
  sudo apt-offline install "$file_bundle"
  sudo -K
}

function install_packages() {
  echo "インストールのシミュレーションを行います"
  sudo apt-get install -y -s -V "${packages[@]}"
  if [ $? -eq 0 ]; then
    echo "シミュレーションが成功しました。パッケージをインストールします。"
    sudo apt-get install -y -V "${packages[@]}"
  else
    echo "シミュレーションが失敗しました。インストールを中止します。"
  fi
  sudo -K
}

case "${1-}" in
  set)
    sudo -K
    set_ulist
    exit 0
    ;;
  get)
    sudo -K
    get_bundle
    exit 0
    ;;
  "copy")
    sudo -K
    copy_to_cache
    exit 0
    ;;
  "install")
    sudo -K
    install_packages
    exit 0
    ;;
esac

echo ""
echo "使用方法: $0 {set|get|copy|install}"
echo "  set     : ulistファイルを作成                (対象ホストで実行)"
echo "  get     : bundleファイルを取得               (オンラインホストで実行)"
echo "  copy    : bundleファイルをキャッシュにコピー (対象ホストで実行)"
echo "  install : パッケージをインストール           (対象ホストで実行)"

exit 1
