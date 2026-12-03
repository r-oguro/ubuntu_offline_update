#!/usr/bin/env bash
set -Eeuo pipefail

driver_suffix=''
if [[ ${1-} == --open ]]; then
  driver_suffix=-open
  shift
fi

file_sig=./sig/nvidia-570-server${driver_suffix}.sig
file_bundle=./bundle/nvidia-570-server${driver_suffix}-bundle.zip
driver_version=570.86.15-0ubuntu0.24.04.4
fabric_version=570.86.15-0ubuntu0.24.04.1
snapshot_url=https://snapshot.ubuntu.com/ubuntu/20250402T145959Z
driver_package=nvidia-headless-570-server${driver_suffix}
packages=(
  "linux-headers-$(uname -r)"
  "$driver_package=$driver_version"
  "nvidia-headless-no-dkms-570-server${driver_suffix}=$driver_version"
  "nvidia-dkms-570-server${driver_suffix}=$driver_version"
  "nvidia-kernel-common-570-server=$driver_version"
  "nvidia-kernel-source-570-server${driver_suffix}=$driver_version"
  "nvidia-firmware-570-server-570.86.15=$driver_version"
  "libnvidia-compute-570-server=$driver_version"
  "nvidia-compute-utils-570-server=$driver_version"
  "libnvidia-cfg1-570-server=$driver_version"
  "nvidia-fabricmanager-570=$fabric_version"
  "libnvidia-nscq-570=$fabric_version"
)
update_sig=./sig/nvidia-570-repositories-update.sig
update_dir=./bundle/nvidia-570-repositories-update
update_bundle_name=nvidia-570-repositories-update-bundle.zip
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

confirm_overwrite() {
  local file answer
  for file in "$@"; do
    if [[ -L $file || ( -e $file && ! -f $file ) ]]; then
      echo "通常ファイルではないため中止します: $file" >&2
      exit 1
    fi
    if [[ -e $file ]]; then
      if ! read -r -p "既存ファイルを上書きしますか: $file [y/N]: " answer ||
         [[ $answer != [yY] ]]; then
        echo "処理を中止しました。" >&2
        exit 1
      fi
    fi
  done
}

get_update() (
  if [[ $# -ne 0 ]]; then
    echo "使用方法: $0 [--open] get-update" >&2
    exit 1
  fi
  confirm_overwrite "$update_sig" "$update_dir/$update_bundle_name" "$update_dir/SHA256SUMS"
  local temp_dir
  temp_dir="$(mktemp -d)"
  trap 'rm -f -- "$temp_dir/apt.conf" "$temp_dir/sources.list"; rmdir -- "$temp_dir/lists/partial" "$temp_dir/lists" "$temp_dir/empty" "$temp_dir"' EXIT
  mkdir -p "$temp_dir/lists/partial" "$temp_dir/empty"
  cat > "$temp_dir/sources.list" <<EOF
deb [arch=amd64] $snapshot_url noble-updates restricted multiverse
EOF
  cat > "$temp_dir/apt.conf" <<EOF
Dir::Etc::parts "$temp_dir/empty";
Dir::Etc::main "/dev/null";
Dir::Etc::sourcelist "$temp_dir/sources.list";
Dir::Etc::sourceparts "$temp_dir/empty";
Dir::State::lists "$temp_dir/lists";
Dir::State::status "/dev/null";
Dir::Cache::pkgcache "";
Dir::Cache::srcpkgcache "";
APT::Architecture "amd64";
#clear APT::Architectures;
APT::Architectures { "amd64"; };
EOF
  mkdir -p "$(dirname "$update_sig")" "$update_dir"
  APT_CONFIG="$temp_dir/apt.conf" apt-get --print-uris update > "$update_sig"
  if [[ ! -s $update_sig ]]; then
    echo "索引取得要求が空です: $update_sig" >&2
    exit 1
  fi
  apt-offline get "$update_sig" --bundle "$update_dir/$update_bundle_name"
  (cd "$update_dir" && sha256sum "$update_bundle_name" > SHA256SUMS)
  cat "$update_dir/SHA256SUMS"
  echo "終了コードやハッシュだけでは署名・取得漏れを検証できません。取り込み前に取得内容を検証してください。"
)

copy_update() {
  if [[ $# -ne 0 ]]; then
    echo "使用方法: $0 [--open] copy-update" >&2
    exit 1
  fi
  local expected_sha filename
  if ! read -r expected_sha filename < "$update_dir/SHA256SUMS" ||
     [[ ! $expected_sha =~ ^[0-9a-f]{64}$ || $filename != "$update_bundle_name" ]] ||
     [[ $(cat "$update_dir/SHA256SUMS") != "$expected_sha  $update_bundle_name" ]]; then
    echo "SHA256SUMSを読み取れないか、形式が正しくありません: $update_dir/SHA256SUMS" >&2
    exit 1
  fi
  echo "同梱のSHA256SUMSを使用します。独立した経路による真正性の確認ではありません。"
  (cd "$update_dir" && sha256sum -c SHA256SUMS)
  bash "$SCRIPT_DIR/manage_repo_keys.sh" import-index "$update_dir/$update_bundle_name" ubuntu
}

check_host() {
  if [[ $(uname -r) == *[Mm]icrosoft* ]] || grep -qi microsoft /proc/version; then
    # echo "WSLへのLinux NVIDIAドライバ導入には対応していません。通常のUbuntuホストで実行してください。" >&2
    # return 1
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
  fi
  local ID VERSION_ID
  . /etc/os-release
  if [[ ${ID-} != ubuntu || ${VERSION_ID-} != 24.04 || $(dpkg --print-architecture) != amd64 ]]; then
    echo "Ubuntu 24.04 amd64以外には対応していません。" >&2
    return 1
  fi
}

prepare_apt_config() {
  local dir=$1
  if [[ -e /etc/apt/sources.list ]]; then
    cat /etc/apt/sources.list > "$dir/sources.list"
  else
    : > "$dir/sources.list"
  fi
  printf '\ndeb [arch=amd64 signed-by=/usr/share/keyrings/ubuntu-archive-keyring.gpg check-valid-until=no] %s noble-updates restricted multiverse\n' "$snapshot_url" >> "$dir/sources.list"
  printf 'Dir::Etc::sourcelist "%s/sources.list";\n' "$dir" > "$dir/apt.conf"
}

# 通常のAPT設定で導入済み・候補バージョンと提供元を確認する場合:
# apt-cache policy nvidia-headless-570-server nvidia-headless-570-server-open nvidia-fabricmanager-570 libnvidia-nscq-570
# この表示は一時的なスナップショット設定を含まない。set・installは指定版を要求する。
check_driver_version() {
  if ! LC_ALL=C APT_CONFIG="$1" apt-cache madison "$driver_package" | awk -F '|' -v version="$driver_version" -v url="$snapshot_url" '
    {
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", $2)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", $3)
      if ($2 == version && index($3, url " ") == 1) found = 1
    }
    END { exit !found }
  '; then
    echo "Ubuntuスナップショットの索引に $driver_package=$driver_version がありません。copy-updateを確認してください。" >&2
    return 1
  fi
}

set_570() (
  if [[ $# -ne 0 ]]; then
    echo "使用方法: $0 [--open] set" >&2
    exit 1
  fi
  check_host
  confirm_overwrite "$file_sig"
  mkdir -p "$(dirname "$file_sig")"
  local tmp temp_dir
  temp_dir="$(mktemp -d)"
  tmp="$(mktemp "${file_sig}.XXXXXX")"
  trap 'rm -f -- "$tmp" "$temp_dir/sources.list" "$temp_dir/apt.conf"; rmdir -- "$temp_dir"' EXIT
  prepare_apt_config "$temp_dir"
  check_driver_version "$temp_dir/apt.conf"
  echo "sigファイルを作成します: $file_sig"
  sudo env APT_CONFIG="$temp_dir/apt.conf" apt-get -qq --print-uris --allow-downgrades install "${packages[@]}" > "$tmp"
  if [[ ! -s $tmp ]]; then
    echo "パッケージ取得要求が空です。既に導入済みか、APTの状態を確認してください。" >&2
    exit 1
  fi
  mv -f -- "$tmp" "$file_sig"
  sudo -K
)

install_570() (
  local dry_run=false answer
  if [[ $# -eq 1 && ( $1 == --dry-run || $1 == -n ) ]]; then
    dry_run=true
  elif [[ $# -ne 0 ]]; then
    echo "使用方法: $0 [--open] install [--dry-run|-n]" >&2
    return 1
  fi
  check_host
  local temp_dir
  temp_dir="$(mktemp -d)"
  trap 'rm -f -- "$temp_dir/sources.list" "$temp_dir/apt.conf"; rmdir -- "$temp_dir"' EXIT
  prepare_apt_config "$temp_dir"
  check_driver_version "$temp_dir/apt.conf"
  echo "インストールのシミュレーションを行います"
  sudo env APT_CONFIG="$temp_dir/apt.conf" apt-get install -y -s -V --allow-downgrades "${packages[@]}"
  echo "必要なdebがAPTキャッシュに揃っているか確認します"
  if ! sudo env APT_CONFIG="$temp_dir/apt.conf" apt-get --download-only --no-download -V --allow-downgrades install -y "${packages[@]}" >/dev/null 2>&1; then
    echo "APTキャッシュの確認に失敗しました。インストールを中止します。" >&2
    return 1
  fi
  if [[ $dry_run == true ]]; then
    echo "シミュレーションが成功しました。"
    echo "--dry-run指定のため、シミュレーションのみで終了します。"
    return 0
  fi
  echo "シミュレーションが成功しました。パッケージをインストールします。"
  if ! read -r -p "上記の変更・削除・ダウングレードを確認し、インストールしますか [y/N]: " answer ||
     [[ $answer != [yY] ]]; then
    echo "処理を中止しました。" >&2
    return 1
  fi
  sudo env APT_CONFIG="$temp_dir/apt.conf" apt-get install --no-download -y -V --allow-downgrades "${packages[@]}"
  sudo -K
)

usage() {
  echo ""
  echo "使用方法: $0 [--open] {get-update|copy-update|set|get|copy|install [--dry-run|-n]}"
  echo "標準は非open、--openはserver-openを選択します。--openはコマンドの前に指定してください。"
  echo ""
  echo "  get-update        : Ubuntuスナップショットの索引を取得   (オンラインホストで実行)"
  echo "                      索引bundleディレクトリを対象ホストへ転送"
  echo "  copy-update       : 索引を検証・取り込み                 (対象ホストで実行)"
  echo "  set               : パッケージ取得用sigファイルを作成    (対象ホストで実行)"
  echo "                      sigファイルをオンラインホストへ転送"
  echo "  get               : パッケージbundleファイルを取得       (オンラインホストで実行)"
  echo "                      bundleファイルを対象ホストへ転送"
  echo "  copy              : bundleファイルをキャッシュにコピー   (対象ホストで実行)"
  echo "  install --dry-run : 導入計画とキャッシュを確認           (対象ホストで実行)"
  echo "                      --dry-runは-nでも指定できます"
  echo "  install           : 計画を確認・承認してインストール     (対象ホストで実行)"
  echo ""
  echo "対象ホストはUbuntu 24.04 amd64です。索引は非openとopenで共通です。"
}

case "${1-}" in
  get-keys|install-keys|add-sources)
    echo "この版ではCUDAリポジトリを使用しません。Ubuntuスナップショットの索引をget-update・copy-updateで準備してください。" >&2
    exit 1
    ;;
  get-update)
    shift
    get_update "$@"
    exit 0
    ;;
  copy-update)
    shift
    copy_update "$@"
    exit 0
    ;;
  set)
    shift
    set_570 "$@"
    exit 0
    ;;
  install)
    shift
    install_570 "$@"
    exit 0
    ;;
  get|copy)
    if [[ $# -ne 1 ]]; then
      usage >&2
      exit 1
    fi
    ;;
  -h|--help)
    if [[ $# -ne 1 ]]; then
      usage >&2
      exit 1
    fi
    usage
    exit 0
    ;;
  "")
    usage >&2
    exit 1
    ;;
esac

source "$SCRIPT_DIR/get_sig_common.sh"
