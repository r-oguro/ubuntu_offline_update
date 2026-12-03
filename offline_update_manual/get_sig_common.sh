#!/usr/bin/env bash
set -Eeuo pipefail

filtered_packages=()
for package in "${packages[@]}"; do
  if [[ $package == linux-headers-*-microsoft-standard-WSL2 ]]; then
    printf 'WSL2用カーネルヘッダーを対象から除外します: %s\n' "$package"
  else
    filtered_packages+=("$package")
  fi
done
packages=("${filtered_packages[@]}")
unset filtered_packages package

function set_sig() {
  echo "sigファイルを作成します: $file_sig"
  mkdir -p "$(dirname $file_sig)"
  if [ -f "$file_sig" ]; then
    echo "sigファイルを削除して再作成します"
    rm -i "$file_sig"
  fi
  # sudo apt-get install --dry-run "${packages[@]}"  # パッケージの依存関係を確認するためのシミュレーション
  sudo apt-offline set "$file_sig" --install-packages "${packages[@]}"
  sudo -K
}

function get_bundle() {
  echo "debパッケージをダウンロードし、bundleファイルを作成します: $file_bundle"
  mkdir -p "$(dirname $file_bundle)"
  if [ -f "$file_bundle" ]; then
    echo "bundleファイルを削除して再作成します"
    rm -i "$file_bundle"
  fi
  sudo apt-offline get --bundle "$file_bundle" "$file_sig"
  sudo -K
}

function copy_to_cache() {
  echo "bundleファイルの中のdebパッケージをキャッシュにコピーします: $file_bundle"
  sudo apt-offline install "$file_bundle"
  sudo -K
}

function install_packages() {
  local dry_run=${1-}
  echo "インストールのシミュレーションを行います"
  if ! sudo apt-get install -y -s -V "${packages[@]}"; then
    echo "シミュレーションが失敗しました。インストールを中止します。" >&2
    sudo -K
    return 1
  fi
  echo "必要なdebがAPTキャッシュに揃っているか確認します"
  if ! sudo apt-get --download-only --no-download -V install -y "${packages[@]}" >/dev/null 2>&1; then
    echo "APTキャッシュの確認に失敗しました。インストールを中止します。" >&2
    sudo -K
    return 1
  fi
  if [[ $dry_run == true ]]; then
    echo "シミュレーションが成功しました。"
    echo "--dry-run指定のため、シミュレーションのみで終了します。"
    sudo -K
    return 0
  fi
  echo "シミュレーションが成功しました。パッケージをインストールします。"
  sudo apt-get install --no-download -y -V "${packages[@]}"
  sudo -K
}

case "${1-}" in
  set)
    sudo -K
    set_sig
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
    case "$#" in
      1)
        sudo -K
        install_packages
        exit 0
        ;;
      2)
        case "$2" in
          --dry-run|-n)
            sudo -K
            install_packages true
            exit 0
            ;;
          *)
            echo "installのオプションが不正です: $2" >&2
            ;;
        esac
        ;;
      *)
        echo "installの引数が不正です。" >&2
        ;;
    esac
    echo "使用方法: $0 install [--dry-run|-n]" >&2
    exit 2
    ;;
esac

echo ""
echo "使用方法: $0 {set|get|copy|install [--dry-run|-n]}"
echo "  set     : sigファイルを作成                  (対象ホストで実行)"
echo "  get     : bundleファイルを取得               (オンラインホストで実行)"
echo "  copy    : bundleファイルをキャッシュにコピー (対象ホストで実行)"
echo "  install : パッケージをシミュレーション・導入 (対象ホストで実行)"
echo "    --dry-run, -n : シミュレーションだけ実行"

exit 1
