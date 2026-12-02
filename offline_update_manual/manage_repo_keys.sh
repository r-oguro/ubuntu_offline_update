#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
  cat <<'EOF'
使用方法:
  manage_repo_keys.sh get-keys <Ubuntuコード名> <APTアーキテクチャ> <鍵>... (オンラインホスト)
  manage_repo_keys.sh install-keys <鍵>...         (対象ホスト)
  manage_repo_keys.sh add-sources <鍵>...          (対象ホスト)
  manage_repo_keys.sh import-index <ZIP> <鍵>...  (対象ホスト)

鍵: docker, nvidia-container, cuda2404
import-index では ubuntu も選択できます。
get-keys は公開鍵とAPTソース定義をrepo-keys/に取得・作成します。
cuda2404 は NVIDIA Driver/CUDA Toolkit 共通のubuntu2404/x86_64リポジトリ用です。
EOF
}

fail() {
  printf 'エラー: %s\n' "$*" >&2
  exit 1
}

confirm() {
  local answer
  if ! read -r -p "$1 [y/N]: " answer || [[ $answer != [yY] ]]; then
    fail '処理を中止しました。'
  fi
}

confirm_overwrite() {
  local file
  for file in "$@"; do
    [[ ! -L $file && ( ! -e $file || -f $file ) ]] ||
      fail "通常ファイルではありません: $file"
    if [[ -e $file ]]; then
      confirm "既存ファイルを上書きしますか: $file"
    fi
  done
}

key_dir=./repo-keys
cuda_url=https://developer.download.nvidia.com/compute/cuda/repos/ubuntu2404/x86_64
docker_key=/etc/apt/keyrings/docker.asc
container_key=/etc/apt/keyrings/nvidia-container-toolkit.gpg
cuda_key=/usr/share/keyrings/cuda-archive-keyring.gpg
ubuntu_key=/usr/share/keyrings/ubuntu-archive-keyring.gpg
docker_source=/etc/apt/sources.list.d/docker.sources
container_source=/etc/apt/sources.list.d/nvidia-container-toolkit.list
cuda_source=/etc/apt/sources.list.d/cuda-ubuntu2404-x86_64.list
docker_source_file=$key_dir/docker.sources
container_source_file=$key_dir/nvidia-container-toolkit.list
cuda_source_file=$key_dir/cuda-ubuntu2404-x86_64.list

action=${1-}
case "$action" in
  -h|--help) usage; exit 0 ;;
  get-keys|install-keys|add-sources|import-index) shift ;;
  *) usage >&2; exit 2 ;;
esac
bundle=''
if [[ $action == import-index ]]; then
  (( $# >= 2 )) || { usage >&2; exit 2; }
  bundle=$1
  shift
  [[ -f $bundle && -r $bundle ]] || fail "ZIPを読み取れません: $bundle"
fi
target_codename=''
target_arch=''
if [[ $action == get-keys ]]; then
  (( $# >= 3 )) || { usage >&2; exit 2; }
  target_codename=$1
  target_arch=$2
  shift 2
  [[ $target_codename =~ ^[a-z][a-z0-9]*$ ]] || fail "Ubuntuコード名が不正です: $target_codename"
  [[ $target_arch =~ ^[a-z0-9][a-z0-9-]*$ ]] || fail "APTアーキテクチャが不正です: $target_arch"
fi
(( $# > 0 )) || { usage >&2; exit 2; }
keys=("$@")
declare -A seen=()
for key in "${keys[@]}"; do
  case "$key" in
    docker|nvidia-container|cuda2404) ;;
    ubuntu) [[ $action == import-index ]] || fail "ubuntuはimport-indexでのみ使用できます。" ;;
    *) fail "未対応の鍵: $key" ;;
  esac
  [[ ! ${seen[$key]+set} ]] || fail "鍵が重複しています: $key"
  seen[$key]=1
done
if [[ $action == get-keys && ${seen[cuda2404]+set} &&
      ( $target_arch != amd64 || $target_codename != noble ) ]]; then
  fail 'cuda2404はUbuntu 24.04 (noble) amd64専用です。'
fi

case "$action" in
  get-keys)
    targets=()
    for key in "${keys[@]}"; do
      case "$key" in
        docker) targets+=("$key_dir/docker.asc" "$docker_source_file") ;;
        nvidia-container) targets+=("$key_dir/nvidia.asc" "$key_dir/nvidia-container-toolkit.gpg" "$container_source_file") ;;
        cuda2404) targets+=("$key_dir/cuda-archive-keyring.gpg" "$cuda_source_file") ;;
      esac
    done
    confirm_overwrite "${targets[@]}"
    mkdir -p -m 700 "$key_dir"
    for key in "${keys[@]}"; do
      case "$key" in
        docker)
          curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o "$key_dir/docker.asc"
          gpg --show-keys --with-fingerprint "$key_dir/docker.asc"
          cat > "$docker_source_file" <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $target_codename
Components: stable
Architectures: $target_arch
Signed-By: $docker_key
EOF
          ;;
        nvidia-container)
          curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey -o "$key_dir/nvidia.asc"
          gpg --show-keys --with-fingerprint "$key_dir/nvidia.asc"
          gpg --batch --yes --dearmor --output "$key_dir/nvidia-container-toolkit.gpg" "$key_dir/nvidia.asc"
          download_tmp=$(mktemp)
          trap 'rm -f -- "$download_tmp"' EXIT
          curl -fsSL https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list -o "$download_tmp"
          grep -Eq '^deb https://nvidia\.github\.io/libnvidia-container/' "$download_tmp" ||
            fail 'NVIDIA Container Toolkitの公式ソース定義を確認できません。'
          sed "s#^deb https://#deb [signed-by=$container_key] https://#" \
            "$download_tmp" > "$container_source_file"
          rm -f -- "$download_tmp"
          trap - EXIT
          ;;
        cuda2404)
          [[ $target_arch == amd64 && $target_codename == noble ]] ||
            fail 'cuda2404はUbuntu 24.04 (noble) amd64専用です。'
          curl -fsSL "$cuda_url/cuda-archive-keyring.gpg" -o "$key_dir/cuda-archive-keyring.gpg"
          gpg --show-keys --with-fingerprint "$key_dir/cuda-archive-keyring.gpg"
          printf 'deb [signed-by=%s] %s/ /\n' "$cuda_key" "$cuda_url" > "$cuda_source_file"
          ;;
      esac
    done
    echo "各フィンガープリントを独立した信頼できる経路で確認してください。"
    echo "repo-keys/の公開鍵とAPTソース定義を対象ホストへ転送してください。"
    ;;
  install-keys)
    targets=()
    for key in "${keys[@]}"; do
      case "$key" in
        docker) input=$key_dir/docker.asc; targets+=("$docker_key") ;;
        nvidia-container) input=$key_dir/nvidia-container-toolkit.gpg; targets+=("$container_key") ;;
        cuda2404) input=$key_dir/cuda-archive-keyring.gpg; targets+=("$cuda_key") ;;
      esac
      [[ -f $input && ! -L $input && -s $input ]] || fail "鍵を読み取れません: $input"
      gpg --show-keys --with-fingerprint "$input"
    done
    confirm "表示された全てのフィンガープリントを独立した信頼できる経路で確認しましたか"
    confirm_overwrite "${targets[@]}"
    sudo install -d -m 0755 /etc/apt/keyrings /usr/share/keyrings
    for key in "${keys[@]}"; do
      case "$key" in
        docker) sudo install -m 0644 "$key_dir/docker.asc" "$docker_key" ;;
        nvidia-container) sudo install -m 0644 "$key_dir/nvidia-container-toolkit.gpg" "$container_key" ;;
        cuda2404) sudo install -m 0644 "$key_dir/cuda-archive-keyring.gpg" "$cuda_key" ;;
      esac
    done
    ;;
  add-sources)
    . /etc/os-release
    [[ ${ID-} == ubuntu ]] || fail 'Ubuntu以外のOSには対応していません。'
    codename=${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}
    [[ $codename =~ ^[a-z][a-z0-9]*$ ]] || fail 'Ubuntuコード名を取得できません。'
    arch=$(dpkg --print-architecture)
    [[ $arch =~ ^[a-z0-9][a-z0-9-]*$ ]] || fail 'アーキテクチャを取得できません。'
    targets=()
    inputs=()
    for key in "${keys[@]}"; do
      case "$key" in
        docker)
          input=$docker_source_file
          targets+=("$docker_source")
          [[ -f $docker_key && -r $docker_key ]] || fail "先に公開鍵を配置してください: $docker_key"
          grep -Fqx "Suites: $codename" "$input" 2>/dev/null &&
            grep -Fqx "Architectures: $arch" "$input" 2>/dev/null &&
            grep -Fqx "URIs: https://download.docker.com/linux/ubuntu" "$input" 2>/dev/null &&
            grep -Fqx "Signed-By: $docker_key" "$input" 2>/dev/null ||
            fail "Dockerソース定義が対象ホスト($codename/$arch)用ではありません: $input"
          ;;
        nvidia-container)
          input=$container_source_file
          targets+=("$container_source")
          [[ -f $container_key && -r $container_key ]] || fail "先に公開鍵を配置してください: $container_key"
          grep -Fq "signed-by=$container_key" "$input" 2>/dev/null &&
            grep -Fq 'https://nvidia.github.io/libnvidia-container/' "$input" 2>/dev/null ||
            fail "NVIDIA Container Toolkitのソース定義を確認できません: $input"
          ;;
        cuda2404)
          [[ $arch == amd64 && $codename == noble ]] ||
            fail 'cuda2404はUbuntu 24.04 (noble) amd64専用です。'
          input=$cuda_source_file
          targets+=("$cuda_source")
          [[ -f $cuda_key && -r $cuda_key ]] || fail "先に公開鍵を配置してください: $cuda_key"
          grep -Fq "signed-by=$cuda_key" "$input" 2>/dev/null &&
            grep -Fq "$cuda_url/" "$input" 2>/dev/null ||
            fail "CUDAソース定義を確認できません: $input"
          ;;
      esac
      [[ -f $input && ! -L $input && -r $input && -s $input ]] || fail "ソース定義を読み取れません: $input"
      inputs+=("$input")
    done
    printf 'Ubuntu: %s, architecture: %s\n' "$codename" "$arch"
    confirm "転送したソース定義と対象OS・アーキテクチャ、既存ソースとの重複・互換性を確認しましたか"
    confirm_overwrite "${targets[@]}"
    sudo install -d -m 0755 /etc/apt/sources.list.d
    for i in "${!keys[@]}"; do
      sudo install -m 0644 "${inputs[$i]}" "${targets[$i]}"
    done
    echo "repo-keys/のソース定義を配置しました。索引は別途オフラインで取得・検証してください。"
    ;;
  import-index)
    [[ $bundle != -* ]] || fail 'ZIPのパスは ./ または絶対パスで指定してください。'
    sources=()
    for key in "${keys[@]}"; do
      case "$key" in
        docker) input=$docker_key ;;
        nvidia-container) input=$container_key ;;
        cuda2404) input=$cuda_key ;;
        ubuntu) input=$ubuntu_key ;;
      esac
      [[ -f $input && -r $input && -s $input ]] || fail "鍵を読み取れません: $input"
      sources+=("$input")
    done
    echo "指定した全ての鍵をZIP全体に信頼します。リポジトリごとのSigned-By分離ではありません。"
    echo "信頼できる索引だけが含まれることと、転送前後の整合性を確認してください。"
    confirm "選択した鍵で署名を検証し、APT索引を取り込みますか"
    temp_dir=$(mktemp -d)
    cleanup() {
      local status=$?
      trap - EXIT
      rm -f -- "$temp_dir/keys/"* "$temp_dir/apt.conf" "$temp_dir/install.log"
      rmdir -- "$temp_dir/keys" "$temp_dir"
      exit "$status"
    }
    mkdir "$temp_dir/keys"
    trap cleanup EXIT
    for input in "${sources[@]}"; do
      cp -- "$input" "$temp_dir/keys/"
    done
    cat > "$temp_dir/apt.conf" <<EOF
Dir::Etc::trusted "/dev/null";
Dir::Etc::trustedparts "$temp_dir/keys";
EOF
    if ! sudo env APT_CONFIG="$temp_dir/apt.conf" apt-offline install "$bundle" 2>&1 | tee "$temp_dir/install.log"; then
      fail '索引の取り込みに失敗しました。部分的な変更が残る可能性があります。'
    fi
    if grep -Eq 'ERROR|bad signature|NO_PUBKEY' "$temp_dir/install.log"; then
      fail '索引取り込み中にエラーが報告されました。取り込み結果を確認してください。'
    fi
    echo '終了コード0だけでは取得漏れや索引の完全性を保証しません。APT候補とログを確認してください。'
    ;;
esac
