#!/usr/bin/env bash
set -Eeuo pipefail

fail() {
  printf 'エラー: %s\n' "$*" >&2
  exit 1
}

(( $# == 0 )) || { printf '使用方法: bash %s\n' "$0" >&2; exit 2; }

file=/usr/lib/python3/dist-packages/apt_offline_core/AptOfflineCoreLib.py
backup="$file.before-user-agent"

[[ -f $file && ! -L $file && -r $file ]] || fail "通常ファイルを読み取れません: $file"
[[ ! -e $backup && ! -L $backup ]] || fail "既存のバックアップがあります: $backup"
grep -Fq 'urllib.request.urlopen(url)' "$file" ||
  fail '想定した取得処理がありません。変更せず終了します。'

sudo cp -p -- "$file" "$backup" || fail 'バックアップの作成に失敗しました。'
sudo sed -i \
  's|urllib.request.urlopen(url)|urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "apt-offline/1.8.5"}))|g' \
  "$file" || fail "修正に失敗しました。バックアップを確認してください: $backup"

grep -nF '"User-Agent": "apt-offline/1.8.5"' "$file" ||
  fail "修正結果を確認できません。バックアップを確認してください: $backup"
printf 'User-Agentを修正しました。バックアップ: %s\n' "$backup"
