#!/usr/bin/env bash

set -uo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin

readonly PACKAGE=apt-offline_1.8.5-1_all.deb
readonly PACKAGE_VERSION=1.8.5-1
readonly SHA256=06e860c002515fb94b7e0322ea17c583bc4c254660ae3e6ba77722fe77cdaf0f
readonly AUTH_PROMPT='[apt-offline] %p の sudo パスワード: '

usage() {
    cat <<'EOF'
使用方法:
  bash apt-offline-bootstrap.sh prepare <結果保存先ディレクトリ>
  bash apt-offline-bootstrap.sh install <bundleディレクトリ> <SHA256SUMSのSHA-256> <結果保存先ディレクトリ> [--trust-snapshot]
  bash apt-offline-bootstrap.sh capture-known <結果保存先ディレクトリ>

prepare: オンラインのUbuntu 24.04ホストで依存パッケージ一式を取得する。
install: 対象ホストで必要なパッケージを導入してupdate.sigを生成する。
--trust-snapshot: 対応する対象のAPT設定と公開鍵も収集する（任意）。
capture-known: 検証用にcolumbusの既知のAPT設定と公開鍵を非特権で保存する。
結果は指定した保存先の下に新しく作る専用ディレクトリに保存される。
EOF
}

fail() {
    printf 'エラー: %s\n' "$*" >&2
    exit 1
}

check_os() {
    [[ -r /etc/os-release ]] || fail 'OS情報を読み取れません。'
    # shellcheck source=/etc/os-release
    . /etc/os-release
    [[ ${ID-} == ubuntu && ${VERSION_ID-} == 24.04 ]] ||
        fail 'Ubuntu 24.04以外では実行できません。'
    printf 'OS: %s %s\n' "$ID" "$VERSION_ID"
}

check_deb() {
    local file=$1 package version architecture depends
    [[ -f $file && -r $file ]] || fail "debを読み取れません: $file"
    printf '%s  %s\n' "$SHA256" "$file" | sha256sum --check --status ||
        fail 'debのSHA-256が期待値と一致しません。'
    sha256sum -- "$file"
    package=$(dpkg-deb -f "$file" Package)
    version=$(dpkg-deb -f "$file" Version)
    architecture=$(dpkg-deb -f "$file" Architecture)
    depends=$(dpkg-deb -f "$file" Depends)
    printf 'Package: %s\nVersion: %s\nArchitecture: %s\nDepends: %s\n' \
        "$package" "$version" "$architecture" "$depends"
    [[ $package == apt-offline && $version == "$PACKAGE_VERSION" && $architecture == all ]] ||
        fail 'debのパッケージ情報が期待値と一致しません。'
}

check_audit() {
    local output
    output=$(dpkg --audit) || fail 'dpkg --auditの実行に失敗しました。'
    if [[ -n $output ]]; then
        printf '%s\n' "$output"
        fail 'dpkgに未処理の問題があります。管理者に確認してください。'
    fi
    printf 'dpkg --audit: 問題なし\n'
}

confirm() {
    local answer
    [[ -t 0 ]] || fail '対象ホストの対話端末から実行してください。'
    printf '%s [y/N]: ' "$1"
    IFS= read -r answer </dev/tty || fail '操作確認を読み取れませんでした。'
    if [[ $answer != y && $answer != Y ]]; then
        printf '操作確認: 中止\n'
        fail '作業員が処理を中止しました。'
    fi
    printf '操作確認: 承認\n'
}

prepare() {
    local run_dir=$1 bundle=$1/bundle file name version architecture
    local -a packages files apt_options
    check_os
    [[ $(dpkg --print-architecture) == amd64 ]] ||
        fail 'オンライン側のアーキテクチャはamd64である必要があります。'
    mkdir -p "$run_dir/lists/partial"
    cat >"$run_dir/apt-update.conf" <<'EOF'
#clear APT::Update::Pre-Invoke;
#clear APT::Update::Post-Invoke;
#clear APT::Update::Post-Invoke-Success;
EOF
    apt_options=(
        -c "$run_dir/apt-update.conf"
        -o "Dir::State::lists=$run_dir/lists"
        -o Dir::Cache::pkgcache=
        -o Dir::Cache::srcpkgcache=
    )
    printf '\n== オンライン側: 作業領域内のAPT索引を更新 ==\n'
    printf 'システムのAPT索引は更新しません。設定済みリポジトリに接続します。\n'
    if ! apt-get "${apt_options[@]}" --error-on=any update; then
        fail 'APT索引を取得できません。オンライン側のリポジトリ、署名鍵、接続を確認してください。'
    fi
    printf '\n== オンライン側: 依存関係の準備 ==\n'
    apt-cache "${apt_options[@]}" policy apt-offline
    mkdir "$bundle"
    : >"$run_dir/empty-status"
    apt-get "${apt_options[@]}" -s --no-install-recommends \
        -o "Dir::State::status=$run_dir/empty-status" \
        install "apt-offline=$PACKAGE_VERSION" | tee "$run_dir/dependency-plan.log"
    grep -Eq '^0 upgraded, [1-9][0-9]* newly installed, 0 to remove and [0-9]+ not upgraded\.$' \
        "$run_dir/dependency-plan.log" ||
        fail '依存関係の準備計画を確認できません。'
    mapfile -t packages < <(awk '/^Inst / {v=$3; sub(/^\(/,"",v); print $2 "=" v}' "$run_dir/dependency-plan.log")
    [[ ${#packages[@]} -gt 0 ]] || fail '取得するパッケージがありません。'
    printf '空のパッケージ状態から解決した取得対象: %s 個\n' "${#packages[@]}"
    if ! (cd "$bundle" && apt-get "${apt_options[@]}" download "${packages[@]}"); then
        fail '依存パッケージをすべて取得できません。ミラーや接続を確認し、prepareを最初から再実行してください。'
    fi
    shopt -s nullglob
    files=("$bundle"/*.deb)
    shopt -u nullglob
    [[ ${#files[@]} == "${#packages[@]}" ]] ||
        fail '取得したdebの個数が依存関係の計画と一致しません。'
    check_deb "$bundle/$PACKAGE"
    : >"$run_dir/downloaded-packages"
    for file in "${files[@]}"; do
        name=$(dpkg-deb -f "$file" Package)
        version=$(dpkg-deb -f "$file" Version)
        architecture=$(dpkg-deb -f "$file" Architecture)
        [[ $architecture == amd64 || $architecture == all ]] ||
            fail "対象外アーキテクチャのdebです: $file"
        printf '%s=%s\n' "$name" "$version" >>"$run_dir/downloaded-packages"
    done
    printf '%s\n' "${packages[@]}" | sed 's/:amd64=/=/' | sort >"$run_dir/expected-packages"
    sort "$run_dir/downloaded-packages" >"$run_dir/sorted-packages"
    cmp -s "$run_dir/expected-packages" "$run_dir/sorted-packages" ||
        fail '取得したパッケージ名またはバージョンが依存関係の計画と一致しません。'
    (
        cd "$bundle"
        sha256sum -- ./*.deb | sort >SHA256SUMS
    )
    printf 'bundle内のハッシュ一覧のSHA-256:\n'
    sha256sum "$bundle/SHA256SUMS"
    printf '\n取得完了: %s\n' "$bundle"
    printf 'スクリプトとbundle全体を、承認された方法で対象ホストへ受け渡してください。\n'
}

make_upgrade_guard() {
    local guard=$1
    cat >"$guard" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C
cache_dir=$1
manifest=$2
expected_manifest_sha=$3
actual_manifest_sha=$(sha256sum "$manifest")
[[ ${actual_manifest_sha%% *} == "$expected_manifest_sha" ]] ||
    { printf 'ガード: ハッシュ一覧が変更されています。\n' >&2; exit 1; }
while IFS= read -r file; do
    [[ -f $file && ! -L $file && ${file%/*} == "$cache_dir" ]] ||
        { printf 'ガード: 未検証の場所にあるdebです: %s\n' "$file" >&2; exit 1; }
    filename=${file##*/}
    [[ $filename =~ ^[a-zA-Z0-9+_.:%~-]+\.deb$ ]] ||
        { printf 'ガード: 不正なdebのファイル名です: %s\n' "$file" >&2; exit 1; }
    digest=$(sha256sum "$file")
    grep -Fxq "${digest%% *}  ./$filename" "$manifest" ||
        { printf 'ガード: debのハッシュが一覧と一致しません: %s\n' "$file" >&2; exit 1; }
    package=$(dpkg-deb -f "$file" Package)
    architecture=$(dpkg-deb -f "$file" Architecture)
    if result=$(dpkg-query -W -f='${db:Status-Status}' "$package:$architecture" 2>&1); then
        if [[ $result != not-installed && $result != config-files ]]; then
            printf 'ガード: 既存パッケージ %s:%s の変更を禁止します (状態: %s)。\n' \
                "$package" "$architecture" "$result" >&2
            exit 1
        fi
    elif [[ $result != "dpkg-query: no packages found matching "* ]]; then
        printf 'ガード: パッケージ状態を確認できません: %s\n%s\n' "$package" "$result" >&2
        exit 1
    fi
done
printf 'ガード: 既存パッケージの更新はありません。\n'
EOF
    chmod 700 "$guard"
}

restore_install_cache() {
    local cache=$run_dir/cache owner
    cache_needs_ownership_restore=0
    [[ -d $cache && ! -L $cache ]] || {
        printf 'エラー: 結果ディレクトリ内のキャッシュを確認できません: %s\n' "$cache" >&2
        return 1
    }
    owner="$(id -u):$(id -g)"
    printf '\n== 結果キャッシュの所有者を作業員に戻す ==\n'
    printf "+ sudo -p '%s' chown -R -h %s -- %s\n" "$AUTH_PROMPT" "$owner" "$cache"
    if ! sudo -p "$AUTH_PROMPT" chown -R -h "$owner" -- "$cache"; then
        printf 'エラー: 結果キャッシュの所有者を戻せません。管理者に確認してください。\n' >&2
        return 1
    fi
}

capture_columbus_trust() {
    local destination=$1 file packets version policy auth_files
    local -a sources keys actual_sources actual_trusted
    sources=(
        /etc/apt/sources.list
        /etc/apt/sources.list.d/cuda-ubuntu2204-x86_64.list
        /etc/apt/sources.list.d/deadsnakes-ubuntu-ppa-jammy.list
        /etc/apt/sources.list.d/deadsnakes-ubuntu-ppa-noble.sources
        /etc/apt/sources.list.d/docker.list
        /etc/apt/sources.list.d/nvhpc.list
        /etc/apt/sources.list.d/nvidia-container-toolkit.list
    )
    keys=(
        /etc/apt/keyrings/docker.asc
        /etc/apt/trusted.gpg.d/deadsnakes-ubuntu-ppa.gpg
        /etc/apt/trusted.gpg.d/ubuntu-keyring-2012-cdimage.gpg
        /etc/apt/trusted.gpg.d/ubuntu-keyring-2018-archive.gpg
        /usr/share/keyrings/cuda-archive-keyring.gpg
        /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
        /usr/share/keyrings/nvidia-hpcsdk-archive-keyring.gpg
    )
    [[ -z ${APT_CONFIG-} ]] || fail 'APT_CONFIGが設定されています。管理者に確認してください。'
    version=$(dpkg-query -W -f='${Version}' apt) || fail 'aptのバージョンを確認できません。'
    [[ $version == 2.8.3 ]] || fail '対象外のaptバージョンです。管理者に確認してください。'
    [[ ! -e /etc/apt/trusted.gpg && ! -e /etc/apt/auth.conf ]] ||
        fail '未対応のAPT信頼設定または認証設定があります。'
    auth_files=$(find /etc/apt/auth.conf.d -mindepth 1 -maxdepth 1 -print -quit) ||
        fail 'APT認証設定を確認できません。'
    [[ -z $auth_files ]] ||
        fail 'APT認証情報が設定されています。管理者に確認してください。'
    shopt -s nullglob
    actual_sources=(/etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources)
    actual_trusted=(/etc/apt/trusted.gpg.d/*.gpg /etc/apt/trusted.gpg.d/*.asc)
    shopt -u nullglob
    [[ ${#actual_sources[@]} == ${#sources[@]} ]] ||
        fail 'columbusの検証済み構成と異なるAPTソースがあります。'
    [[ ${#actual_trusted[@]} == 3 ]] ||
        fail 'columbusの検証済み構成と異なるAPT信頼鍵があります。'
    for file in "${sources[@]}" "${keys[@]}"; do
        [[ -f $file && -r $file && ! -L $file ]] ||
            fail "APT設定または公開鍵を読み取れません: $file"
    done
    if ! sha256sum --check --status <<'EOF'
6c4f0141eeb878bd0579819c2d64a27cc753ae474c67839c291e9dc954df3ec2  /etc/apt/sources.list
c3edadf5367af06a1f8c9790baf6cb5dc34de8e74ac2c1a45c17eec0da02fd72  /etc/apt/sources.list.d/cuda-ubuntu2204-x86_64.list
5ae8b8e64214f2f52b0019297e53cae734ecfff010c2ce7de8fdb181a12fc55b  /etc/apt/sources.list.d/deadsnakes-ubuntu-ppa-jammy.list
1d2e25cc5a33a50c9d273b0e839d0005618d4b455a179c3cba359605a74e205a  /etc/apt/sources.list.d/deadsnakes-ubuntu-ppa-noble.sources
de6f6836b7c55e382ca75fefa507d010d7c03fa177a69b50d73259938cd0f278  /etc/apt/sources.list.d/docker.list
9dcb4103f1e5fbe52884d3a3c9f461a80d4379c87907202008629fa30c140fc3  /etc/apt/sources.list.d/nvhpc.list
9e1b03115578fdde473b15ded160b54f2699fd4c57ac8b8e3c1d4273e5ddfa56  /etc/apt/sources.list.d/nvidia-container-toolkit.list
EOF
    then
        fail 'APTソースがcolumbusの検証済み構成と異なります。管理者に確認してください。'
    fi
    policy=$(apt-config dump | awk '
        /^APT::Architecture / || /^APT::Architectures(::)? / || /^APT::Key(::[^ ]+)? / || /^Dir "/ ||
        /^Dir::State / || /^Dir::State::(lists|status) / || /^Dir::Etc / ||
        /^Dir::Etc::(sourcelist|sourceparts|main|parts|netrc|netrcparts|trusted|trustedparts) / ||
        tolower($0) ~ /^acquire::(check-date|check-valid-until|min-validtime|max-validtime|max-futuretime|allow|gpgv|force)[^ ]* / {print}
    ') || fail 'APTセキュリティ設定を確認できません。'
    [[ $policy == "$(cat <<'EOF'
APT::Architecture "amd64";
APT::Key "";
APT::Key::Assert-Pubkey-Algo ">=rsa1024,ed25519,ed448,nistp256,nistp384,nistp512,brainpoolP256r1,brainpoolP320r1,brainpoolP384r1,brainpoolP512r1,secp256k1";
APT::Key::Assert-Pubkey-Algo::Next ">=rsa2048,ed25519,ed448,nistp256,nistp384,nistp512";
APT::Key::Assert-Pubkey-Algo::Future ">=rsa3072,ed25519,ed448";
APT::Architectures "";
APT::Architectures:: "amd64";
Dir "/";
Dir::State "var/lib/apt";
Dir::State::lists "lists/";
Dir::State::status "/var/lib/dpkg/status";
Dir::Etc "etc/apt";
Dir::Etc::sourcelist "sources.list";
Dir::Etc::sourceparts "sources.list.d";
Dir::Etc::main "apt.conf";
Dir::Etc::netrc "auth.conf";
Dir::Etc::netrcparts "auth.conf.d";
Dir::Etc::parts "apt.conf.d";
Dir::Etc::trusted "trusted.gpg";
Dir::Etc::trustedparts "trusted.gpg.d";
Acquire::AllowInsecureRepositories "0";
Acquire::AllowWeakRepositories "0";
Acquire::AllowDowngradeToInsecureRepositories "0";
EOF
)" ]] || fail 'APTのセキュリティ設定が検証済み構成と異なります。'
    mkdir -p "$destination/files" "$destination/gnupg"
    chmod 700 "$destination/gnupg"
    for file in "${keys[@]}"; do
        packets=$(gpg --homedir "$destination/gnupg" --batch --list-packets "$file" 2>/dev/null) ||
            fail "公開鍵を確認できません: $file"
        grep -q '^:public key packet:' <<<"$packets" ||
            fail "公開鍵が含まれていません: $file"
        if grep -Eq '^:secret (sub )?key packet:' <<<"$packets"; then
            fail "秘密鍵が含まれているため収集しません: $file"
        fi
    done
    for file in "${sources[@]}" "${keys[@]}"; do
        mkdir -p "$destination/files${file%/*}"
        cp -- "$file" "$destination/files$file"
        cmp -s "$file" "$destination/files$file" ||
            fail "APT設定または公開鍵の収集中に内容が変化しました: $file"
    done
    rm -r -- "$destination/gnupg"
    printf '%s\n' "$version" >"$destination/apt-version"
    printf '%s\n' "$policy" >"$destination/apt-policy"
    (
        cd "$destination"
        find files -type f -print0 | sort -z | xargs -0 sha256sum
        sha256sum apt-policy apt-version
    ) >"$destination/BASE-SHA256SUMS"
}

install_target() {
    local source_bundle=$1 expected_manifest_sha=$2 run_dir=$3 capture_trust=$4 dep status installed_version held file
    local -a files
    [[ $(id -u) -ne 0 ]] || fail 'rootではなく作業員のアカウントで実行してください。'
    check_os
    [[ $(dpkg --print-architecture) == amd64 ]] ||
        fail '対象ホストのアーキテクチャはamd64である必要があります。'
    command -v apt-get >/dev/null ||
        fail 'apt-getが利用できません。apt自体の導入は管理者に依頼してください。'
    status=$(dpkg-query -W -f='${db:Status-Status}' apt 2>/dev/null) ||
        fail 'aptの状態を確認できません。apt自体の導入は管理者に依頼してください。'
    [[ $status == installed ]] ||
        fail 'aptが未導入です。apt自体の導入は管理者に依頼してください。'

    printf '\n== 対象ホスト: bundleの確認 ==\n'
    [[ -d $source_bundle && -f $source_bundle/SHA256SUMS ]] ||
        fail "bundleまたはSHA256SUMSを読み取れません: $source_bundle"
    shopt -s nullglob
    files=("$source_bundle"/*.deb)
    shopt -u nullglob
    [[ ${#files[@]} -gt 0 ]] || fail 'bundleにdebがありません。'
    mkdir -p "$run_dir/cache/partial"
    for file in "${files[@]}"; do
        [[ ${file##*/} =~ ^[a-zA-Z0-9+_.:%~-]+\.deb$ ]] ||
            fail "不正なdebのファイル名です: $file"
        cp -- "$file" "$run_dir/cache/"
    done
    cp -- "$source_bundle/SHA256SUMS" "$run_dir/SHA256SUMS"
    printf '%s  %s\n' "$expected_manifest_sha" "$run_dir/SHA256SUMS" | sha256sum --check --status ||
        fail 'SHA256SUMS自体のハッシュが、指定された信頼できる値と一致しません。'
    (
        cd "$run_dir/cache"
        sha256sum -- ./*.deb | sort >"$run_dir/calculated-SHA256SUMS"
    )
    cmp -s "$run_dir/SHA256SUMS" "$run_dir/calculated-SHA256SUMS" ||
        fail 'bundleのdebとハッシュ一覧が一致しません。'
    sha256sum "$run_dir/SHA256SUMS"
    printf 'bundleのdeb: %s 個。ハッシュ一覧と一致しました。\n' "${#files[@]}"
    check_deb "$run_dir/cache/$PACKAGE"
    check_audit
    held=$(apt-mark showhold) || fail 'hold状態を確認できません。'
    if grep -Fxq apt-offline <<<"$held"; then
        fail 'apt-offlineがholdされています。管理者に確認してください。'
    fi

    status=not-installed
    installed_version=''
    if dpkg-query -W -f='${db:Status-Status} ${Version}\n' apt-offline \
        >"$run_dir/package-status.txt" 2>"$run_dir/package-status-error.txt"; then
        status=$(awk '{print $1}' "$run_dir/package-status.txt")
        installed_version=$(awk '{print $2}' "$run_dir/package-status.txt")
        printf 'apt-offlineの現在の状態: %s %s\n' "$status" "$installed_version"
        if [[ $status == installed && $installed_version != "$PACKAGE_VERSION" ]]; then
            fail '別バージョンのapt-offlineが導入済みです。管理者に確認してください。'
        fi
        if [[ $status != installed && $status != not-installed && $status != config-files ]]; then
            fail 'apt-offlineの状態が正常ではありません。管理者に確認してください。'
        fi
    elif grep -Fq 'no packages found matching apt-offline' "$run_dir/package-status-error.txt"; then
        printf 'apt-offline: 未導入\n'
    else
        cat "$run_dir/package-status-error.txt" >&2
        fail 'apt-offlineの状態を確認できません。'
    fi

    if [[ $status == installed && $installed_version == "$PACKAGE_VERSION" ]]; then
        printf '指定バージョンは導入済みのため、インストールを省略します。\n'
    else
        printf '\n== インストールのシミュレーション ==\n'
        apt-get -s --no-download --no-install-recommends --no-upgrade --no-remove \
            -o "Dir::Cache::archives=$run_dir/cache" \
            install "$run_dir/cache/$PACKAGE" | tee "$run_dir/simulation.log"
        grep -Eq '^0 upgraded, [1-9][0-9]* newly installed, 0 to remove and [0-9]+ not upgraded\.$' \
            "$run_dir/simulation.log" ||
            fail '予定外のパッケージ変更があるか、シミュレーション結果を確認できません。'
        grep -Fq "Inst apt-offline ($PACKAGE_VERSION " "$run_dir/simulation.log" ||
            fail 'apt-offlineのバージョンを確認できません。'
        printf '\n== APTのキャッシュ利用確認 ==\n'
        apt-get -d --no-download --no-install-recommends --no-upgrade --no-remove \
            -o Debug::NoLocking=1 -o "Dir::Cache::archives=$run_dir/cache" \
            install "$run_dir/cache/$PACKAGE"
        [[ $run_dir =~ ^/[a-zA-Z0-9_./-]+$ ]] ||
            fail '結果保存先のパスに使用できない文字があります。英数字、/、.、_、-のみのパスを指定してください。'
        make_upgrade_guard "$run_dir/upgrade-guard"
    fi

    if [[ $capture_trust == 1 ]]; then
        printf '\n== APT信頼設定の収集 ==\n'
        printf 'columbusの検証済み設定と公開鍵のみを収集します。認証情報や秘密鍵は収集しません。\n'
        capture_columbus_trust "$run_dir/trust-before"
    fi

    printf '\n== sudo認証の確認 ==\n'
    printf 'sudoを使用します。認証が必要な場合は端末にパスワード入力が表示されます。\n'
    printf 'パスワードの入力内容はスクリプトのログに記録されません。\n'
    printf '続行するとapt-offlineと必要な未導入の依存パッケージを導入し、update.sigを生成して所有者を変更します。\n'
    printf 'パッケージのアップグレードは行いません。要求生成時にAPTの再検証用ファイルが移動される場合があります。\n'
    confirm 'sudo認証を確認して、apt-offlineの導入とupdate.sigの生成を続行しますか'
    printf "+ sudo -p '%s' -v\n" "$AUTH_PROMPT"
    if ! sudo -p "$AUTH_PROMPT" -v; then
        fail 'sudo認証に失敗しました。sudo権限と認証方法を管理者に確認してください。'
    fi

    if [[ $status != installed || $installed_version != "$PACKAGE_VERSION" ]]; then
        printf '\n== apt-offlineと必要な依存パッケージの導入 ==\n'
        printf 'APTの確認が表示された場合、更新と削除が0個であることを確認してから続行してください。\n'
        printf "+ sudo -p '%s' apt-get --no-download --no-install-recommends --no-upgrade --no-remove -o Dir::Cache::archives=%s/cache -o 'DPkg::Pre-Install-Pkgs::=/bin/bash %s/upgrade-guard %s/cache %s/SHA256SUMS %s' install %s/cache/%s\n" \
            "$AUTH_PROMPT" "$run_dir" "$run_dir" "$run_dir" "$run_dir" "$expected_manifest_sha" "$run_dir" "$PACKAGE"
        cache_needs_ownership_restore=1
        sudo -p "$AUTH_PROMPT" apt-get --no-download --no-install-recommends --no-upgrade --no-remove \
            -o "Dir::Cache::archives=$run_dir/cache" \
            -o "DPkg::Pre-Install-Pkgs::=/bin/bash $run_dir/upgrade-guard $run_dir/cache $run_dir/SHA256SUMS $expected_manifest_sha" \
            install "$run_dir/cache/$PACKAGE"
        restore_install_cache || fail '結果キャッシュの所有者を復元できません。'
    fi
    status=$(dpkg-query -W -f='${db:Status-Status}' apt-offline) ||
        fail '導入後のapt-offlineを確認できません。'
    installed_version=$(dpkg-query -W -f='${Version}' apt-offline)
    [[ $status == installed && $installed_version == "$PACKAGE_VERSION" ]] ||
        fail '導入後のapt-offlineの状態またはバージョンが期待値と異なります。'
    printf 'apt-offline: %s %s\n' "$status" "$installed_version"
    apt-offline --version
    check_audit

    printf '\n== update.sigの生成 ==\n'
    printf "+ sudo -p '%s' apt-offline set %s --update\n" "$AUTH_PROMPT" "$run_dir/update.sig"
    sudo -p "$AUTH_PROMPT" apt-offline set "$run_dir/update.sig" --update
    [[ -s $run_dir/update.sig && ! -L $run_dir/update.sig ]] ||
        fail 'update.sigが生成されなかったか、不正なファイルです。'
    printf "+ sudo -p '%s' chown %s:%s %s\n" "$AUTH_PROMPT" "$(id -u)" "$(id -g)" "$run_dir/update.sig"
    sudo -p "$AUTH_PROMPT" chown "$(id -u):$(id -g)" "$run_dir/update.sig"
    chmod 600 "$run_dir/update.sig"
    apt-get -q --print-uris update >"$run_dir/current-uris.txt"
    cmp -s "$run_dir/update.sig" "$run_dir/current-uris.txt" ||
        fail 'update.sigと現在のAPT取得要求が一致しません。APT状態を確認してください。'
    if [[ $capture_trust == 1 ]]; then
        capture_columbus_trust "$run_dir/trust-snapshot"
        cmp -s "$run_dir/trust-before/BASE-SHA256SUMS" "$run_dir/trust-snapshot/BASE-SHA256SUMS" ||
            fail '要求生成中にAPT設定または公開鍵が変化しました。管理者に確認してください。'
        cp -- "$run_dir/update.sig" "$run_dir/trust-snapshot/update.sig"
        (
            cd "$run_dir/trust-snapshot"
            find . -type f ! -path './SHA256SUMS' -print0 | sort -z | xargs -0 sha256sum >SHA256SUMS
        )
        printf '信頼設定とupdate.sigの一覧SHA-256:\n'
        sha256sum "$run_dir/trust-snapshot/SHA256SUMS"
    fi
    printf 'APT取得要求との照合: 一致\n'
    printf '要求件数: %s\n' "$(wc -l <"$run_dir/update.sig")"
    sha256sum "$run_dir/update.sig"
    printf '\n完了: %s\n' "$run_dir/update.sig"
    if [[ $capture_trust == 1 ]]; then
        printf '信頼設定: %s\n' "$run_dir/trust-snapshot"
        printf 'trust-snapshot全体と一覧SHA-256をそれぞれ信頼できる経路で受け渡してください。\n'
    else
        printf '信頼設定は収集していません。オンライン側で署名・索引の追加検証はできません。\n'
    fi
    printf 'update.sigとログにはリポジトリ情報が含まれます。管理者の指示に従い管理してください。\n'
}

if [[ $# -lt 1 ]]; then
    usage >&2
    exit 2
fi

mode=$1
capture_trust=0
case "$mode" in
    prepare)
        [[ $# == 2 ]] || { usage >&2; exit 2; }
        parent=$2
        ;;
    capture-known)
        [[ $# == 2 ]] || { usage >&2; exit 2; }
        parent=$2
        ;;
    install)
        [[ $# == 4 || ( $# == 5 && $5 == --trust-snapshot ) ]] || { usage >&2; exit 2; }
        [[ $# == 4 ]] || capture_trust=1
        source_bundle=$2
        expected_manifest_sha=$3
        [[ $expected_manifest_sha =~ ^[0-9a-f]{64}$ ]] ||
            { printf 'エラー: SHA256SUMSのSHA-256を小文字の64桁で指定してください。\n' >&2; exit 2; }
        parent=$4
        ;;
    *)
        usage >&2
        exit 2
        ;;
esac

if [[ ! -d $parent || ! -w $parent ]]; then
    printf 'エラー: 結果保存先ディレクトリを使用できません: %s\n' "$parent" >&2
    exit 1
fi

parent=$(cd -- "$parent" && pwd -P) || exit 1
umask 077
start_timestamp=$(date '+%Y%m%d-%H%M%S') ||
    { printf 'エラー: 開始日時を取得できません。\n' >&2; exit 1; }
run_dir=$(mktemp -d "$parent/apt-offline-$mode.$start_timestamp.XXXXXXXX") || exit 1
chmod 700 "$run_dir" || exit 1
log_file=$run_dir/run.log

set +e
(
    set -Eeuo pipefail
    export LC_ALL=C
    cache_needs_ownership_restore=0
    finish_run() {
        local rc=$?
        trap - EXIT
        if [[ $cache_needs_ownership_restore == 1 ]]; then
            if ! restore_install_cache; then
                rc=1
            fi
        fi
        printf '終了コード: %s\n' "$rc"
        exit "$rc"
    }
    trap 'rc=$?; printf "\nエラー: 処理が失敗しました (行 %s、終了コード %s)。\n" "$LINENO" "$rc" >&2' ERR
    trap finish_run EXIT
    printf '開始: %s\nホスト: %s\n操作: %s\n結果ディレクトリ: %s\nログ: %s\n' \
        "$(date -Is)" "$(hostname)" "$mode" "$run_dir" "$log_file"
    case "$mode" in
        prepare) prepare "$run_dir" ;;
        install) install_target "$source_bundle" "$expected_manifest_sha" "$run_dir" "$capture_trust" ;;
        capture-known)
            [[ $(id -u) -ne 0 ]] || fail 'rootではなく一般ユーザーで実行してください。'
            check_os
            capture_columbus_trust "$run_dir/known-config"
            apt-config dump | awk '/^Acquire::IndexTargets(::[^ ]+)? / || /^Acquire::Languages(::)? / {print}' \
                >"$run_dir/known-config/index-targets"
            [[ -s $run_dir/known-config/index-targets ]] || fail 'APT索引種別の設定を収集できません。'
            (
                cd "$run_dir/known-config"
                find files -type f -print0 | sort -z | xargs -0 sha256sum
                sha256sum apt-policy apt-version index-targets
            ) >"$run_dir/known-config/BASE-SHA256SUMS"
            printf '既知の設定: %s\n' "$run_dir/known-config"
            printf 'BASE-SHA256SUMS自体のSHA-256:\n'
            sha256sum "$run_dir/known-config/BASE-SHA256SUMS"
            ;;
    esac
    printf '終了: %s\n' "$(date -Is)"
) 2>&1 | tee "$log_file"
statuses=("${PIPESTATUS[@]}")
if [[ ${statuses[1]} -ne 0 ]]; then
    printf 'エラー: ログを保存できませんでした: %s\n' "$log_file" >&2
    exit 1
fi
exit "${statuses[0]}"
