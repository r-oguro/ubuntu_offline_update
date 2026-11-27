#!/usr/bin/env bash
set -Eeuo pipefail

file_sig=./sig/docker_nvidia.sig
file_bundle=./bundle/docker_nvidia-bundle.zip
packages=(
  docker-ce
  docker-ce-cli
  containerd.io
  docker-buildx-plugin
  docker-compose-plugin
  nvidia-container-toolkit
  nvidia-container-toolkit-base
  libnvidia-container-tools
  libnvidia-container1
)
key_dir=./repo-keys
update_sig=./sig/repositories-update.sig
update_dir=./bundle/repositories-update
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

confirm() {
  local answer
  if ! read -r -p "$1 [y/N]: " answer || [[ "$answer" != [yY] ]]; then
    echo "処理を中止しました。" >&2
    exit 1
  fi
}

confirm_overwrite() {
  local file
  for file in "$@"; do
    if [ -L "$file" ] || { [ -e "$file" ] && [ ! -f "$file" ]; }; then
      echo "通常ファイルではないため中止します: $file" >&2
      exit 1
    fi
    if [ -e "$file" ]; then
      confirm "既存ファイルを上書きしますか: $file"
    fi
  done
}

function set_update() (
  echo "Docker・NVIDIA Container Toolkitの索引取得用sigファイルを作成します: $update_sig"
  confirm_overwrite "$update_sig"
  local source_dir=/etc/apt/sources.list.d
  local temp_dir
  temp_dir="$(mktemp -d)"
  trap 'rm -f -- "$temp_dir/sources/docker.sources" "$temp_dir/sources/nvidia-container-toolkit.list" "$temp_dir/apt.conf"; rmdir -- "$temp_dir/sources" "$temp_dir"' EXIT
  mkdir "$temp_dir/sources"
  cp -- "$source_dir/docker.sources" "$source_dir/nvidia-container-toolkit.list" \
    "$temp_dir/sources/"
  cat > "$temp_dir/apt.conf" <<EOF
Dir::Etc::sourcelist "/dev/null";
Dir::Etc::sourceparts "$temp_dir/sources";
EOF
  mkdir -p "$(dirname "$update_sig")"
  sudo env APT_CONFIG="$temp_dir/apt.conf" apt-offline set "$update_sig" --update
  sudo -K
)

function get_update() (
  if [ "$#" -eq 0 ]; then
    set -- noble amd64
  fi
  if [ "$#" -ne 2 ] || [[ ! "$1" =~ ^[a-z][a-z0-9]*$ || ! "$2" =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
    echo "使用方法: $0 get-update [<Ubuntuコード名> <APTアーキテクチャ>] (省略時: noble amd64)" >&2
    exit 1
  fi
  local codename="$1" arch="$2" temp_dir
  echo "既存のソース・索引を使用せず取得要求を作成します: Ubuntu=$codename, architecture=$arch"
  confirm_overwrite "$update_sig"
  temp_dir="$(mktemp -d)"
  trap 'rm -f -- "$temp_dir/apt.conf" "$temp_dir/sources.list"; rmdir -- "$temp_dir/lists/partial" "$temp_dir/lists" "$temp_dir/empty" "$temp_dir"' EXIT
  mkdir -p "$temp_dir/lists/partial" "$temp_dir/empty"
  cat > "$temp_dir/sources.list" <<EOF
deb [arch=$arch] https://download.docker.com/linux/ubuntu $codename stable
deb [arch=$arch] https://nvidia.github.io/libnvidia-container/stable/deb/$arch /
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
APT::Architecture "$arch";
#clear APT::Architectures;
APT::Architectures { "$arch"; };
EOF
  mkdir -p "$(dirname "$update_sig")"
  APT_CONFIG="$temp_dir/apt.conf" apt-get --print-uris update > "$update_sig"
  if [ ! -s "$update_sig" ]; then
    echo "索引取得要求が空です: $update_sig" >&2
    exit 1
  fi
  get_update_from_sig
)

function get_update_from_sig() {
  echo "APT索引をダウンロードし、bundleファイルを作成します: $update_dir/update-bundle.zip"
  confirm_overwrite "$update_dir/update-bundle.zip" "$update_dir/SHA256SUMS"
  mkdir -p "$update_dir"
  apt-offline get "$update_sig" --bundle "$update_dir/update-bundle.zip"
  (cd "$update_dir" && sha256sum update-bundle.zip > SHA256SUMS)
  cat "$update_dir/SHA256SUMS"
  echo "終了コード0だけでは署名・取得漏れを検証できません。取り込み前に取得内容を検証してください。"
  echo "ZIPとSHA256SUMSを含むディレクトリ全体を対象ホストへ転送してください。"
}

function copy_update() (
  if [ "$#" -ne 0 ]; then
    echo "使用方法: $0 copy-update" >&2
    exit 1
  fi
  local expected_sha filename
  if ! read -r expected_sha filename < "$update_dir/SHA256SUMS" ||
     [[ ! "$expected_sha" =~ ^[0-9a-f]{64}$ || "$filename" != update-bundle.zip ]]; then
    echo "SHA256SUMSを読み取れないか、形式が正しくありません: $update_dir/SHA256SUMS" >&2
    exit 1
  fi
  echo "bundleファイルの中のAPT索引を取り込みます: $update_dir/update-bundle.zip"
  echo "同梱のSHA256SUMSを使用します。独立した経路による真正性の確認ではありません。"
  if [ "$(cat "$update_dir/SHA256SUMS")" != "$expected_sha  update-bundle.zip" ]; then
    echo "SHA256SUMSの内容が正しくありません。" >&2
    exit 1
  fi
  (cd "$update_dir" && sha256sum -c SHA256SUMS)
  local temp_dir
  temp_dir="$(mktemp -d)"
  trap 'rm -f -- "$temp_dir/keys/docker.asc" "$temp_dir/keys/nvidia-container-toolkit.gpg" "$temp_dir/apt.conf" "$temp_dir/install.log"; rmdir -- "$temp_dir/keys" "$temp_dir"' EXIT
  mkdir "$temp_dir/keys"
  cp -- /etc/apt/keyrings/docker.asc /etc/apt/keyrings/nvidia-container-toolkit.gpg \
    "$temp_dir/keys/"
  cat > "$temp_dir/apt.conf" <<EOF
Dir::Etc::trusted "/dev/null";
Dir::Etc::trustedparts "$temp_dir/keys";
EOF
  confirm "Docker・NVIDIAの鍵で署名を検証し、APT索引を取り込みますか"
  if ! sudo env APT_CONFIG="$temp_dir/apt.conf" apt-offline install \
    "$update_dir/update-bundle.zip" 2>&1 | tee "$temp_dir/install.log"; then
    echo "索引の取り込みに失敗しました。部分的な変更が残る可能性があります。" >&2
    exit 1
  fi
  if grep -Eq 'ERROR|bad signature|NO_PUBKEY' "$temp_dir/install.log"; then
    echo "索引取り込み中にエラーが報告されました。取り込み結果を確認してください。" >&2
    exit 1
  fi
  sudo -K
)

function get_keys() {
  echo "Docker・NVIDIAの公開鍵をダウンロードします: $key_dir"
  confirm_overwrite "$key_dir/docker.asc" "$key_dir/nvidia.asc" \
    "$key_dir/nvidia-container-toolkit.gpg"
  mkdir -p -m 700 "$key_dir"
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o "$key_dir/docker.asc"
  curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey -o "$key_dir/nvidia.asc"
  gpg --show-keys --with-fingerprint "$key_dir/docker.asc"
  gpg --show-keys --with-fingerprint "$key_dir/nvidia.asc"
  gpg --batch --yes --dearmor --output "$key_dir/nvidia-container-toolkit.gpg" "$key_dir/nvidia.asc"
  echo "各フィンガープリントを独立した信頼できる経路で確認してください。"
}

function install_keys() {
  echo "Docker・NVIDIAの公開鍵を配置します: /etc/apt/keyrings"
  gpg --show-keys --with-fingerprint "$key_dir/docker.asc"
  gpg --show-keys --with-fingerprint "$key_dir/nvidia-container-toolkit.gpg"
  confirm "両方のフィンガープリントを独立した信頼できる経路で確認しましたか"
  confirm_overwrite /etc/apt/keyrings/docker.asc \
    /etc/apt/keyrings/nvidia-container-toolkit.gpg
  sudo install -d -m 0755 /etc/apt/keyrings
  sudo install -m 0644 "$key_dir/docker.asc" /etc/apt/keyrings/docker.asc
  sudo install -m 0644 "$key_dir/nvidia-container-toolkit.gpg" \
    /etc/apt/keyrings/nvidia-container-toolkit.gpg
  sudo -K
}

function add_sources() {
  echo "Docker・NVIDIAのAPTソース設定ファイルを作成します: /etc/apt/sources.list.d"
  . /etc/os-release
  local codename="${UBUNTU_CODENAME:-$VERSION_CODENAME}"
  local arch
  arch="$(dpkg --print-architecture)"
  printf 'Ubuntu: %s, architecture: %s\n' "$codename" "$arch"
  confirm "OS・アーキテクチャと、別名の既存ソースとの重複がないことを確認しましたか"
  confirm_overwrite /etc/apt/sources.list.d/docker.sources \
    /etc/apt/sources.list.d/nvidia-container-toolkit.list
  sudo tee /etc/apt/sources.list.d/docker.sources > /dev/null <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $codename
Components: stable
Architectures: $arch
Signed-By: /etc/apt/keyrings/docker.asc
EOF
  sudo tee /etc/apt/sources.list.d/nvidia-container-toolkit.list > /dev/null <<'EOF'
deb [signed-by=/etc/apt/keyrings/nvidia-container-toolkit.gpg] https://nvidia.github.io/libnvidia-container/stable/deb/$(ARCH) /
EOF
  echo "ソースを追加しました。パッケージ取得要求の作成前に索引をオフラインで取り込んでください。"
  sudo -K
}

case "${1-}" in
  set-update)
    set_update
    exit 0
    ;;
  get-update)
    shift
    get_update "$@"
    exit 0
    ;;
  get-update-from-sig)
    get_update_from_sig
    exit 0
    ;;
  copy-update)
    shift
    copy_update "$@"
    exit 0
    ;;
  get-keys)
    sudo -K
    get_keys
    exit 0
    ;;
  install-keys)
    sudo -K
    install_keys
    exit 0
    ;;
  add-sources)
    sudo -K
    add_sources
    exit 0
    ;;
  ""|-h|--help)
    echo ""
    echo "使用方法: $0 {get-keys|get-update [<コード名> <アーキテクチャ>]|install-keys|add-sources|copy-update|set-update|get-update-from-sig}"
    echo "  get-keys     : 公開鍵を取得                       (オンラインホストで実行)"
    echo "  get-update   : 指定したOS・CPU用の索引を新規取得  (オンラインホストで実行)"
    echo "                 例: $0 get-update noble amd64"
    echo "                 引数省略時: noble amd64"
    echo "  install-keys : 公開鍵を配置                       (対象ホストで実行)"
    echo "  add-sources  : APTソースを追加                    (対象ホストで実行)"
    echo "  copy-update  : 索引のbundleファイルを取り込み     (対象ホストで実行)"
    echo ""
    echo "  対象ホストで取得要求を作成する従来方式:"
    echo "    set-update → sigを転送 → get-update-from-sig → bundleを転送 → copy-update"
    echo "  set-update   : 索引取得用のsigファイルを作成      (対象ホストで実行)"
    echo "  get-update-from-sig : 既存sigから索引を取得（従来方式） (オンラインホストで実行)"
    ;;
esac

source "$SCRIPT_DIR/get_sig_common.sh"
