# WSLのCA証明書エラーと対処報告

発生日: 2026年12月2日

## 原因と今回の確認結果

`curl: (60) SSL certificate problem: unable to get local issuer certificate`
は、接続先の証明書を信頼できるCAまで検証できないエラーです。
今回、Dockerサイトから提示された証明書の発行者は
`O=Fortinet, CN=FG2H0GT926901250` でした。ネットワーク上のFortinetによるTLS検査で
発行された証明書に対し、WSLのUbuntuにはそのCAが登録されていませんでした。
CA登録後、証明書検証を有効にした `curl` でDocker公開鍵の取得に成功しました。

WindowsとWSLのCA信頼ストアは別です。Windowsが社内CAを信頼していても、WSLには
別途登録が必要な場合があります。WSL固有の不具合ではなく、通常のUbuntuでも
社内CAが未登録なら同じ問題が起きます。別のWSLディストリビューションも個別に確認してください。
HTTPのUser-Agentによる403とは別問題で、[fix_apt_offline_user_agent.sh](./fix_apt_offline_user_agent.sh) では解消しません。

## 証明書の発行者を確認する

WSLで次を実行します。診断だけで、システムの信頼設定は変更しません。

```bash
openssl s_client \
  -connect download.docker.com:443 \
  -servername download.docker.com \
  -showcerts \
  -CAfile /etc/ssl/certs/ca-certificates.crt \
  </dev/null 2>&1 |
  grep -E 'depth=|subject=|issuer=|Verification error|Verify return code|^[[:space:]]*[0-9]+ [si]:'
```

## Windowsから正規のCAを取得する

優先する入手元は管理者や社内のCA配布手順です。Windowsに配布済みの場合は、
ブラウザーの証明書ビューアーの「証明のパス／証明書階層」で、実際に使われている
発行者CAを確認します。`Win + R` から `certlm.msc`（ローカルコンピューター）または
`certmgr.msc`（現在のユーザー）を開き、対応する証明書を探すこともできます。
表示名だけでなく、サブジェクト・SHA-256フィンガープリントを照合してください。

今回使用したEdgeの証明書ビューアーでは、「詳細」タブの「証明書の階層」で
発行者CA `FG2H0GT926901250` を選択し、右下の「エクスポート」ボタンから
CA証明書を保存しました。下位の `*.docker.com` ではなく、発行者CAを選択してください。

![Edgeの証明書ビューアーで発行者CAを選択し、右下のエクスポートボタンから保存する画面](./CA証明書のエクスポートでダウンロードできる.png)

今回のCAは `CN=FG2H0GT926901250`、`O=Fortinet` で、`CA:TRUE` でした。
確認されたSHA-256フィンガープリントは次のとおりです。
これは今回の環境の記録であり、別環境や証明書更新後の信頼根拠にはしないでください。

```text
82:3C:4F:E2:EB:D5:C7:0B:32:CD:83:11:1D:C4:1B:98:AB:F4:90:30:99:A9:A7:47:C1:1F:84:AD:F7:EB:49:40
```

公開CA証明書を「Base-64 encoded X.509 (.CER)」形式でエクスポートします。
拡張子は `.cer` または `.crt` でも、内容はPEM形式にしてください。
秘密鍵は不要です。`*.docker.com` のサイト証明書をCAとして登録しないでください。
名前や `CA:TRUE` だけでは真正性は保証されません。正規のWindowsストアや管理者の
配布情報と照合し、組織の方針で登録が許可されていることを確認してください。

## WSLへ登録して再確認する

保存場所に合わせて `cert` を変更します。作業ディレクトリへ証明書をコピー済みなら
`cert=./FG2H0GT926901250.crt` と指定できます。
[get_sig_docker_nvidia.sh](./get_sig_docker_nvidia.sh) は、その配置ディレクトリから実行してください。

```bash
cert='/mnt/c/Users/<Windowsユーザー名>/Downloads/FG2H0GT926901250.crt'
openssl x509 -in "$cert" -noout \
  -subject -issuer -dates -fingerprint -sha256 -ext basicConstraints
```

PEM形式のCAであること、有効期間、フィンガープリントを確認・承認した場合のみ登録します。
読み取りエラーの場合は形式を確認し、失敗したまま登録しないでください。

```bash
sudo -A install -m 0644 "$cert" \
  /usr/local/share/ca-certificates/FG2H0GT926901250.crt
sudo -A update-ca-certificates
curl -fSL -o /dev/null https://download.docker.com/linux/ubuntu/gpg
bash ./get_sig_docker_nvidia.sh get-keys
```

登録先に同名ファイルがある場合は事前に内容を確認し、必要ならバックアップしてください。
この登録はDockerだけでなく、WSL全体でこのCAを信頼する変更です。
`curl -k` などで証明書検証を無効化して公開鍵を取得する方法は使用しません。
新規に登録したCAを削除する場合は、次を実行します（既存ファイルを置き換えた場合は
バックアップを戻してください）。

```bash
sudo -A rm -- /usr/local/share/ca-certificates/FG2H0GT926901250.crt
sudo -A update-ca-certificates
```

## Windows側で発生した失効確認エラー

Windowsの `curl.exe`（Schannel）では、今回別途
`CRYPT_E_NO_REVOCATION_CHECK` が発生しました。これは失効確認の問題です。
診断時の `--ssl-revoke-best-effort` で取得成功しましたが、このオプションは失効情報を
取得できない場合のエラーを許容します。恒久対応は管理者に失効情報の提供・到達性を
確認してください。WSLのCA登録と混同しないでください。

## CA証明書をGitへ登録する場合の注意

公開CA証明書は秘密鍵ではなく、証明書だけで署名やTLS検査を行うことはできません。
ただし、このCAは社内環境固有の識別情報を含むため、公開リポジトリへの登録は
原則避け、組織の配布・公開方針を確認してください。社内限定リポジトリでも承認が必要です。
秘密鍵（`BEGIN ... PRIVATE KEY`）や秘密鍵を含むPFX/P12は登録しません。
証明書をGitに保存することと、システムへ信頼CAとして登録することは別操作です。
Git内の証明書を自動的に信頼せず、更新・期限・真正性をその都度確認してください。
