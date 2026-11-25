#!/usr/bin/env bash

set -Eeuo pipefail
export LC_ALL=C
umask 077

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
HELPER_DIR=$SCRIPT_DIR
readonly SCRIPT_DIR HELPER_DIR

usage() {
    cat <<'EOF'
使用方法:
  bash apt-offline-work.sh online-prepare
  bash apt-offline-work.sh offline-request [<package>[=<version>] ...]
  bash apt-offline-work.sh online-download
  bash apt-offline-work.sh offline-apply
  bash apt-offline-work.sh offline-driver-request <nvidia-package[=version]>...
  bash apt-offline-work.sh offline-driver-prepare
  bash apt-offline-work.sh online-driver-download
  bash apt-offline-work.sh offline-driver-apply <要求ラベル>

各処理に必要なJOB_ID・SHA-256値は実行時に入力します。
offline-requestは引数なしで通常アップグレード、パッケージ指定ありで指定パッケージの導入要求を作成します。
offline-driver-requestはNVIDIA関連パッケージごとの要求を同じUbuntu 24.04 amd64基準ホストから作成します。
EOF
}

fail() {
    printf 'エラー: %s\n' "$*" >&2
    exit 1
}

require_user() {
    [[ $(id -u) -ne 0 ]] || fail 'rootではなく一般ユーザーで実行してください。'
    [[ -n ${HOME-} && $HOME =~ ^/[a-zA-Z0-9_./-]+$ ]] ||
        fail 'HOMEのパスには英数字、/、.、_、-のみ使用できます。'
}

read_value() {
    local prompt=$1 target=$2 input
    printf '%s' "$prompt"
    IFS= read -r input || fail '入力を読み取れません。'
    [[ -n $input ]] || fail '入力が空です。'
    printf -v "$target" '%s' "$input"
}

read_job_id() {
    read_value 'JOB_ID: ' JOB_ID
    [[ $JOB_ID =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]*$ ]] ||
        fail 'JOB_IDには英数字、.、_、-のみ使用できます。'
}

read_sha256() {
    local prompt=$1 target=$2 value
    read_value "$prompt" value
    [[ $value =~ ^[0-9a-f]{64}$ ]] ||
        fail 'SHA-256は小文字の16進数64桁で入力してください。'
    printf -v "$target" '%s' "$value"
}

set_job_paths() {
    JOB_DIR="$HOME/offline-update/$JOB_ID"
    WORK="$JOB_DIR/work"
    BUNDLE_TO_OFFLINE="$JOB_DIR/0_online_to_offline"
    REQUEST_TO_ONLINE="$JOB_DIR/1_offline_to_online"
    PACKAGES_TO_OFFLINE="$JOB_DIR/2_online_to_offline"
}

make_result_parent() {
    mktemp -d "$WORK/$1.XXXXXXXX"
}

result_dir() {
    local parent=$1
    local -a dirs
    mapfile -d '' dirs < <(find "$parent" -mindepth 1 -maxdepth 1 -type d -print0)
    ((${#dirs[@]} == 1)) || fail "処理結果のディレクトリを特定できません: $parent"
    printf '%s\n' "${dirs[0]}"
}

copy_bundle() {
    local source=$1 destination=$2
    [[ -d $source && ! -e $destination ]] ||
        fail "bundleがないか、コピー先がすでに存在します: $destination"
    cp -R -- "$source" "$destination"
}

file_sha256() {
    local digest
    digest=$(sha256sum <"$1") || fail "SHA-256を計算できません: $1"
    printf '%s' "${digest%% *}"
}

make_job() {
    local online_host offline_host
    online_host=$(hostname -s) || fail 'オンラインホスト名を取得できません。'
    [[ $online_host =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]*$ ]] ||
        fail 'オンラインホスト名に使用できない文字があります。'
    read_value '対象ホスト名: ' offline_host
    [[ $offline_host =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]*$ ]] ||
        fail '対象ホスト名には英数字、.、_、-のみ使用できます。'
    JOB_ID="${online_host}_to_${offline_host}_$(date +%Y%m%d_%H%M%S)"
    set_job_paths
    [[ ! -e $JOB_DIR ]] || fail "JOB_DIRがすでに存在します: $JOB_DIR"
    mkdir -p "$WORK" "$BUNDLE_TO_OFFLINE" "$REQUEST_TO_ONLINE" "$PACKAGES_TO_OFFLINE"
    chmod 700 "$JOB_DIR" "$WORK" "$BUNDLE_TO_OFFLINE" "$REQUEST_TO_ONLINE" "$PACKAGES_TO_OFFLINE"
    printf 'JOB_ID: %s\n' "$JOB_ID"
}

online_prepare() {
    make_job

    local capture_parent capture_dir known_config known_sha prepare_parent prepare_dir
    local index_parent index_dir installer_sha index_sha online_trust_sha
    capture_parent=$(make_result_parent capture-known)
    bash "$HELPER_DIR/apt-offline-bootstrap.sh" capture-known "$capture_parent"
    capture_dir=$(result_dir "$capture_parent")
    known_config=$capture_dir/known-config
    known_sha=$(file_sha256 "$known_config/BASE-SHA256SUMS")

    prepare_parent=$(make_result_parent prepare)
    bash "$HELPER_DIR/apt-offline-bootstrap.sh" prepare "$prepare_parent"
    prepare_dir=$(result_dir "$prepare_parent")
    copy_bundle "$prepare_dir/bundle" "$BUNDLE_TO_OFFLINE/apt-offline-bundle"

    index_parent=$(make_result_parent get-known)
    bash "$HELPER_DIR/apt-offline-download.sh" get-known \
        "$known_config" "$known_sha" "$index_parent"
    index_dir=$(result_dir "$index_parent")
    copy_bundle "$index_dir/bundle" "$BUNDLE_TO_OFFLINE/index-bundle"
    copy_bundle "$known_config" "$BUNDLE_TO_OFFLINE/online-trust"

    installer_sha=$(file_sha256 "$BUNDLE_TO_OFFLINE/apt-offline-bundle/SHA256SUMS")
    index_sha=$(file_sha256 "$BUNDLE_TO_OFFLINE/index-bundle/update-bundle.zip")
    online_trust_sha=$(file_sha256 "$BUNDLE_TO_OFFLINE/online-trust/BASE-SHA256SUMS")
    printf '\n対象側へ渡すフォルダー: %s\n' "$BUNDLE_TO_OFFLINE"
    printf '別経路で伝える導入bundleのSHA-256: %s\n' "$installer_sha"
    printf '別経路で伝える索引ZIPのSHA-256: %s\n' "$index_sha"
    printf '別経路で伝えるオンライン側信頼設定のSHA-256: %s\n' "$online_trust_sha"
}

offline_request() {
    local installer_sha index_sha online_trust_sha request_parent request_dir request_sha
    local request_mode=upgrade
    if (($# > 0)); then
        request_mode=packages
    fi
    read_job_id
    set_job_paths
    [[ -d $BUNDLE_TO_OFFLINE/apt-offline-bundle &&
       -d $BUNDLE_TO_OFFLINE/index-bundle &&
       -d $BUNDLE_TO_OFFLINE/online-trust ]] ||
        fail "受け渡しフォルダーがありません: $BUNDLE_TO_OFFLINE"
    read_sha256 '別経路で受け取った導入bundleのSHA-256: ' installer_sha
    read_sha256 '別経路で受け取った索引ZIPのSHA-256: ' index_sha
    read_sha256 '別経路で受け取ったオンライン側信頼設定のSHA-256: ' online_trust_sha
    mkdir -p "$WORK" "$REQUEST_TO_ONLINE"
    chmod 700 "$JOB_DIR" "$WORK" "$REQUEST_TO_ONLINE"

    bash "$HELPER_DIR/apt-offline-bootstrap.sh" install \
        "$BUNDLE_TO_OFFLINE/apt-offline-bundle" "$installer_sha" "$WORK" --trust-snapshot
    bash "$HELPER_DIR/apt-offline-import.sh" install \
        "$BUNDLE_TO_OFFLINE/index-bundle" "$index_sha" "$WORK" \
        --online-trust-snapshot "$BUNDLE_TO_OFFLINE/online-trust" "$online_trust_sha"

    request_parent=$(make_result_parent package-request)
    bash "$HELPER_DIR/apt-offline-package-request.sh" "$request_mode" "$request_parent" "$@"
    request_dir=$(result_dir "$request_parent")
    copy_bundle "$request_dir/bundle" "$REQUEST_TO_ONLINE/package-request"
    request_sha=$(file_sha256 "$REQUEST_TO_ONLINE/package-request/SHA256SUMS")
    printf '\nオンライン側へ渡すフォルダー: %s\n' "$REQUEST_TO_ONLINE/package-request"
    printf '別経路で伝える要求bundleの一覧SHA-256: %s\n' "$request_sha"
}

online_download() {
    local index_sha request_sha download_parent download_dir package_sha
    read_job_id
    set_job_paths
    [[ -s $BUNDLE_TO_OFFLINE/index-bundle/update-bundle.zip &&
       -d $REQUEST_TO_ONLINE/package-request ]] ||
        fail '索引ZIPまたは更新要求bundleがありません。JOB_IDと受け渡し先を確認してください。'
    read_sha256 '別経路で受け取った索引ZIPのSHA-256: ' index_sha
    read_sha256 '別経路で受け取った要求bundleの一覧SHA-256: ' request_sha
    mkdir -p "$WORK" "$PACKAGES_TO_OFFLINE"
    chmod 700 "$JOB_DIR" "$WORK" "$PACKAGES_TO_OFFLINE"

    download_parent=$(make_result_parent package-download)
    bash "$HELPER_DIR/apt-offline-package-download.sh" get \
        "$BUNDLE_TO_OFFLINE/index-bundle/update-bundle.zip" "$index_sha" "$download_parent" \
        "$REQUEST_TO_ONLINE/package-request" "$request_sha"
    download_dir=$(result_dir "$download_parent")
    copy_bundle "$download_dir/bundle" "$PACKAGES_TO_OFFLINE/package-bundle"
    package_sha=$(file_sha256 "$PACKAGES_TO_OFFLINE/package-bundle/SHA256SUMS")
    printf '\n対象側へ渡すフォルダー: %s\n' "$PACKAGES_TO_OFFLINE/package-bundle"
    printf '別経路で伝えるパッケージbundleの一覧SHA-256: %s\n' "$package_sha"
}

offline_driver_request() {
    (($# >= 2 && $# <= 9999)) ||
        fail '少なくとも2つのNVIDIA関連パッケージを指定してください。'
    local request_parent request_dir request_sha
    local package label destination series
    local -A seen=()
    for package in "$@"; do
        [[ $package =~ ^(nvidia|libnvidia)-[a-z0-9][a-z0-9-]*(=[0-9A-Za-z][0-9A-Za-z.+:~_-]*)?$ ]] ||
            fail "対応するNVIDIAパッケージ名を指定してください: $package"
        series=${package%%=*}
        [[ ! ${seen[$series]+present} ]] || fail "同じパッケージを複数回指定できません: $series"
        seen[$series]=1
    done
    offline_driver_prepare
    mkdir -p "$REQUEST_TO_ONLINE/package-request/requests"
    chmod 700 "$JOB_DIR" "$WORK" "$REQUEST_TO_ONLINE" \
        "$REQUEST_TO_ONLINE/package-request" "$REQUEST_TO_ONLINE/package-request/requests"

    for package in "$@"; do
        label=${package%%=*}
        request_parent=$(make_result_parent "driver-request-$label")
        bash "$HELPER_DIR/apt-offline-package-request.sh" packages "$request_parent" "$package"
        request_dir=$(result_dir "$request_parent")
        destination=$REQUEST_TO_ONLINE/package-request/requests/$label
        copy_bundle "$request_dir/bundle" "$destination"
        request_sha=$(file_sha256 "$destination/SHA256SUMS")
        printf '%s: %s\n' "$label" "$package"
        printf '別経路で伝える%sの一覧SHA-256: %s\n' "$label" "$request_sha"
    done
    printf '\nオンライン側へ渡すフォルダー: %s\n' \
        "$REQUEST_TO_ONLINE/package-request"
}

offline_driver_prepare() {
    local installer_sha index_sha online_trust_sha
    read_job_id
    set_job_paths
    [[ -d $BUNDLE_TO_OFFLINE/apt-offline-bundle &&
       -d $BUNDLE_TO_OFFLINE/index-bundle &&
       -d $BUNDLE_TO_OFFLINE/online-trust ]] ||
        fail "受け渡しフォルダーがありません: $BUNDLE_TO_OFFLINE"
    read_sha256 '別経路で受け取った導入bundleのSHA-256: ' installer_sha
    read_sha256 '別経路で受け取った索引ZIPのSHA-256: ' index_sha
    read_sha256 '別経路で受け取ったオンライン側信頼設定のSHA-256: ' online_trust_sha
    mkdir -p "$WORK" "$REQUEST_TO_ONLINE/package-request/requests"
    chmod 700 "$JOB_DIR" "$WORK" "$REQUEST_TO_ONLINE" \
        "$REQUEST_TO_ONLINE/package-request" "$REQUEST_TO_ONLINE/package-request/requests"

    bash "$HELPER_DIR/apt-offline-bootstrap.sh" install \
        "$BUNDLE_TO_OFFLINE/apt-offline-bundle" "$installer_sha" "$WORK" --trust-snapshot
    bash "$HELPER_DIR/apt-offline-import.sh" install \
        "$BUNDLE_TO_OFFLINE/index-bundle" "$index_sha" "$WORK" \
        --online-trust-snapshot "$BUNDLE_TO_OFFLINE/online-trust" "$online_trust_sha"
    printf 'apt-offlineとAPT索引の準備が完了しました。\n'
}

online_driver_download() {
    local index_sha request_sha expected_sha download_parent download_dir package_sha
    local request_root
    local -a request_dirs request_args
    read_job_id
    set_job_paths
    request_root=$REQUEST_TO_ONLINE/package-request/requests
    [[ -s $BUNDLE_TO_OFFLINE/index-bundle/update-bundle.zip &&
       -d $request_root ]] ||
        fail '索引ZIPまたは複数系列要求がありません。JOB_IDと受け渡し先を確認してください。'
    mapfile -d '' -t request_dirs < <(
        find "$request_root" -mindepth 1 -maxdepth 1 -type d -print0 |
            LC_ALL=C sort -z
    )
    ((${#request_dirs[@]} >= 2)) || fail '複数のパッケージ要求bundleがありません。'
    read_sha256 '別経路で受け取った索引ZIPのSHA-256: ' index_sha
    request_args=()
    for request_dir in "${request_dirs[@]}"; do
        request_sha=$(file_sha256 "$request_dir/SHA256SUMS")
        read_sha256 "別経路で受け取った$(basename "$request_dir")の一覧SHA-256: " expected_sha
        [[ $request_sha == "$expected_sha" ]] ||
            fail "要求bundleの一覧SHA-256が一致しません: $(basename "$request_dir")"
        request_args+=("$request_dir" "$request_sha")
    done
    mkdir -p "$WORK" "$PACKAGES_TO_OFFLINE"
    chmod 700 "$JOB_DIR" "$WORK" "$PACKAGES_TO_OFFLINE"

    download_parent=$(make_result_parent driver-package-download)
    bash "$HELPER_DIR/apt-offline-package-download.sh" get \
        "$BUNDLE_TO_OFFLINE/index-bundle/update-bundle.zip" "$index_sha" "$download_parent" \
        "${request_args[@]}"
    download_dir=$(result_dir "$download_parent")
    copy_bundle "$download_dir/bundle" "$PACKAGES_TO_OFFLINE/package-bundle"
    package_sha=$(file_sha256 "$PACKAGES_TO_OFFLINE/package-bundle/SHA256SUMS")
    printf '\n対象ホスト群へ渡すフォルダー: %s\n' "$PACKAGES_TO_OFFLINE/package-bundle"
    printf '別経路で伝えるパッケージbundleの一覧SHA-256: %s\n' "$package_sha"
}

offline_driver_apply() {
    local request=$1 package_sha
    [[ $request =~ ^[a-z0-9][a-z0-9-]{0,127}$ ]] ||
        fail '要求ラベルには小文字英数字とハイフンを使用してください。'
    read_job_id
    set_job_paths
    [[ -d $PACKAGES_TO_OFFLINE/package-bundle ]] ||
        fail "パッケージbundleがありません: $PACKAGES_TO_OFFLINE/package-bundle"
    read_sha256 '別経路で受け取ったパッケージbundleの一覧SHA-256: ' package_sha
    mkdir -p "$WORK"
    chmod 700 "$JOB_DIR" "$WORK"
    bash "$HELPER_DIR/apt-offline-package-import.sh" portable-install \
        "$PACKAGES_TO_OFFLINE/package-bundle" "$package_sha" "$request" "$WORK"
    bash "$HELPER_DIR/apt-offline-package-apply.sh" driver-install \
        "$PACKAGES_TO_OFFLINE/package-bundle" "$package_sha" "$request" "$WORK"
}

offline_apply() {
    local package_sha request
    local -a requests
    read_job_id
    set_job_paths
    [[ -d $PACKAGES_TO_OFFLINE/package-bundle ]] ||
        fail "パッケージbundleがありません: $PACKAGES_TO_OFFLINE/package-bundle"
    [[ -d $PACKAGES_TO_OFFLINE/package-bundle/requests ]] ||
        fail 'bundleに要求ディレクトリがありません。'
    mapfile -d '' -t requests < <(find "$PACKAGES_TO_OFFLINE/package-bundle/requests" \
        -mindepth 1 -maxdepth 1 -type d -print0)
    ((${#requests[@]} == 1)) || fail '通常更新には要求が1件のbundleを使用してください。'
    request=${requests[0]##*/}
    read_sha256 '別経路で受け取ったパッケージbundleの一覧SHA-256: ' package_sha
    mkdir -p "$WORK"
    chmod 700 "$JOB_DIR" "$WORK"

    bash "$HELPER_DIR/apt-offline-package-import.sh" install \
        "$PACKAGES_TO_OFFLINE/package-bundle" "$package_sha" "$request" "$WORK"
    bash "$HELPER_DIR/apt-offline-package-apply.sh" install \
        "$PACKAGES_TO_OFFLINE/package-bundle" "$package_sha" "$request" "$WORK"
}

main() {
    require_user
    case ${1-} in
        online-prepare) [[ $# == 1 ]] || { usage >&2; exit 2; }; online_prepare ;;
        offline-request) offline_request "${@:2}" ;;
        online-download) [[ $# == 1 ]] || { usage >&2; exit 2; }; online_download ;;
        offline-apply) [[ $# == 1 ]] || { usage >&2; exit 2; }; offline_apply ;;
        offline-driver-request) (($# >= 3)) || { usage >&2; exit 2; }; offline_driver_request "${@:2}" ;;
        offline-driver-prepare) [[ $# == 1 ]] || { usage >&2; exit 2; }; offline_driver_prepare ;;
        online-driver-download) [[ $# == 1 ]] || { usage >&2; exit 2; }; online_driver_download ;;
        offline-driver-apply) [[ $# == 2 ]] || { usage >&2; exit 2; }; offline_driver_apply "$2" ;;
        -h|--help) usage ;;
        *) usage >&2; exit 2 ;;
    esac
}

main "$@"
