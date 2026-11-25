#!/usr/bin/env bash

set -uo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C

readonly AUTH_PROMPT='[apt-offline] %p の sudo パスワード: '

usage() {
    cat <<'EOF'
使用方法:
  bash apt-offline-package-apply.sh check   <bundleディレクトリ> <SHA256SUMS自体のSHA-256> <要求ラベル> <結果保存先ディレクトリ>
  bash apt-offline-package-apply.sh install <bundleディレクトリ> <SHA256SUMS自体のSHA-256> <要求ラベル> <結果保存先ディレクトリ>
  bash apt-offline-package-apply.sh driver-check   <bundleディレクトリ> <SHA256SUMS自体のSHA-256> <要求ラベル> <結果保存先ディレクトリ>
  bash apt-offline-package-apply.sh driver-install <bundleディレクトリ> <SHA256SUMS自体のSHA-256> <要求ラベル> <結果保存先ディレクトリ>

check: キャッシュと対象状態・計画を非特権で照合する。
install: 照合と明示的な承認後、sudo apt-getで実際にパッケージを変更する。
driver-check: 対象の異なるインストール済み状態から計画を再解決し、キャッシュを確認する。
driver-install: ドライバーbundleの対象別計画を表示し、承認後にsudo apt-getで適用する。
事前に選択した要求のdebをapt-offline-package-import.sh installで取り込む。
EOF
}

fail() {
    printf 'エラー: %s\n' "$*" >&2
    exit 1
}

[[ $# == 5 && ( $1 == check || $1 == install || $1 == driver-check || $1 == driver-install ) ]] || { usage >&2; exit 2; }
mode=$1
bundle=$2
manifest_sha=$3
request=$4
parent=$5
[[ $manifest_sha =~ ^[0-9a-f]{64}$ ]] ||
    { printf 'エラー: SHA256SUMS自体のSHA-256を小文字の64桁で指定してください。\n' >&2; exit 2; }
[[ $request =~ ^[a-z0-9][a-z0-9-]{0,127}$ ]] ||
    { printf 'エラー: 要求ラベルには小文字英数字とハイフンを使用してください。\n' >&2; exit 2; }
[[ -d $parent && -w $parent ]] ||
    { printf 'エラー: 結果保存先ディレクトリを使用できません: %s\n' "$parent" >&2; exit 1; }
[[ $(id -u) -ne 0 && -z ${APT_CONFIG-} ]] ||
    { printf 'エラー: 一般ユーザーで実行し、APT_CONFIGは設定しないでください。\n' >&2; exit 1; }
if [[ ( $mode == install || $mode == driver-install ) && ! -t 0 ]]; then
    printf 'エラー: installは対話端末から実行してください。\n' >&2
    exit 1
fi
parent=$(cd -- "$parent" && pwd -P) || exit 1
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P) || exit 1
import_script=$script_dir/apt-offline-package-import.sh
[[ -f $import_script ]] || fail "取り込みスクリプトがありません: $import_script"

umask 077
start_timestamp=$(date '+%Y%m%d-%H%M%S') || exit 1
run_dir=$(mktemp -d "$parent/apt-offline-package-apply.$start_timestamp.XXXXXXXX") || exit 1
chmod 700 "$run_dir" || exit 1
log_file=$run_dir/run.log

(
    set -Eeuo pipefail
    trap 'rc=$?; printf "\nエラー: 処理が失敗しました (行 %s、終了コード %s)。\n" "$LINENO" "$rc" >&2' ERR
    trap 'rc=$?; printf "終了コード: %s\n" "$rc"' EXIT
    printf '開始: %s\nホスト: %s\n操作: %s\n結果ディレクトリ: %s\nログ: %s\n' \
        "$(date -Is)" "$(hostname)" "$mode" "$run_dir" "$log_file"
    mkdir "$run_dir/check"
    portable=false
    [[ $mode != driver-check && $mode != driver-install ]] || portable=true
    import_check=check-cached
    $portable && import_check=portable-check-cached
    bash "$import_script" "$import_check" "$bundle" "$manifest_sha" "$request" "$run_dir/check"
    if [[ $mode == check || $mode == driver-check ]]; then
        printf 'check: パッケージの導入・更新は行っていません。\n'
        exit 0
    fi

    request_dir=$bundle/requests/$request
    action_mode=$(<"$request_dir/mode.txt")
    declare -a packages=() simulations=()
    case "$action_mode" in
        packages)
            mapfile -t packages <"$request_dir/requested-packages.txt"
            ((${#packages[@]} > 0)) || fail '要求パッケージが空です。'
            for package in "${packages[@]}"; do
                [[ $package =~ ^([a-z0-9]|[a-z0-9][a-z0-9+.-]*[a-z0-9])(:[a-z0-9][a-z0-9-]*)?(=[0-9A-Za-z][0-9A-Za-z.+:~_-]*)?$ ]] ||
                    fail "要求パッケージの形式が不正です: $package"
            done
            action=(install "${packages[@]}")
            ;;
        upgrade) action=(upgrade) ;;
        *) fail '要求モードが不正です。' ;;
    esac
    if $portable && [[ $action_mode != packages || ${#packages[@]} != 1 ]]; then
        fail 'driver-installは単一のNVIDIA関連パッケージ要求だけに対応します。'
    fi
    if $portable; then
        mapfile -d '' -t simulations < <(find "$run_dir/check" -type f -name simulation.log -print0)
        ((${#simulations[@]} == 1)) || fail '対象ホストのシミュレーションを特定できません。'
        expected_simulation=${simulations[0]}
    else
        expected_simulation=$request_dir/simulation.log
    fi

    printf '\n実際にパッケージを変更します。削除、サービス停止、再起動や失敗時の部分変更が発生し得ます。\n'
    printf '他のAPT・dpkg操作とキャッシュ・索引・設定・鍵の変更を行わないでください。\n'
    printf '確認済み計画: %s\n' "$expected_simulation"
    printf '予定: sudo -p %q /usr/bin/env LC_ALL=C /usr/bin/apt-get --no-download -V' "$AUTH_PROMPT"
    printf ' %q' "${action[@]}"
    printf '\n'
    printf '計画、削除対象、互換性、復旧手順を確認し、実行する場合だけ APPLY と入力してください: '
    IFS= read -r answer </dev/tty || fail '操作確認を読み取れませんでした。'
    [[ $answer == APPLY ]] || fail '作業員が処理を中止しました。'

    mkdir "$run_dir/recheck"
    bash "$import_script" "$import_check" "$bundle" "$manifest_sha" "$request" "$run_dir/recheck"
    printf '+ sudo -p %q /usr/bin/env LC_ALL=C /usr/bin/apt-get --no-download -s -V' "$AUTH_PROMPT"
    printf ' %q' "${action[@]}"
    printf '\n'
    sudo -p "$AUTH_PROMPT" /usr/bin/env LC_ALL=C /usr/bin/apt-get --no-download -s -V \
        "${action[@]}" >"$run_dir/root-simulation.log" 2>"$run_dir/root-simulation-errors.log" ||
        fail '特権シミュレーションに失敗しました。'
    [[ ! -s $run_dir/root-simulation-errors.log ]] ||
        { cat "$run_dir/root-simulation-errors.log" >&2; fail '特権シミュレーションに警告があります。'; }
    sed -n '/^Reading package lists\.\.\.$/,$p' "$expected_simulation" >"$run_dir/expected-plan.log"
    sed -n '/^Reading package lists\.\.\.$/,$p' "$run_dir/root-simulation.log" >"$run_dir/root-plan.log"
    [[ -s $run_dir/expected-plan.log && -s $run_dir/root-plan.log ]] ||
        fail 'シミュレーションから計画を取得できません。'
    cmp -s "$run_dir/expected-plan.log" "$run_dir/root-plan.log" ||
        fail '特権シミュレーションが元の計画と一致しません。'
    printf '特権シミュレーションの計画は元の計画と一致しました。\n'
    mkdir "$run_dir/final-check"
    bash "$import_script" "$import_check" "$bundle" "$manifest_sha" "$request" "$run_dir/final-check"
    printf '+ sudo -p %q /usr/bin/env LC_ALL=C /usr/bin/apt-get --no-download -V' "$AUTH_PROMPT"
    printf ' %q' "${action[@]}"
    printf '\n'
    printf '失敗・中断時はパッケージ状態が部分的に変更され、自動で戻りません。\n'
    sudo -p "$AUTH_PROMPT" /usr/bin/env LC_ALL=C /usr/bin/apt-get --no-download -V \
        "${action[@]}"
    printf 'apt-getが終了しました。サービス・カーネル・GPU等の確認が別途必要です。\n'
) 2>&1 | tee "$log_file"
statuses=("${PIPESTATUS[@]}")
if [[ ${statuses[1]} -ne 0 ]]; then
    printf 'エラー: ログを保存できませんでした: %s\n' "$log_file" >&2
    exit 1
fi
exit "${statuses[0]}"
