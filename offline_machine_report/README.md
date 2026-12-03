# オフライン Ubuntu のパッケージ調査

担当者ごとに、次の二つのスクリプトを使い分けます。

| 担当者 | スクリプト | 動作 |
|---|---|---|
| 現地作業者 | `collect_report.sh` | オフラインホストの情報収集（必要に応じてキャッシュ内の deb も収集） |
| パッケージ管理者 | `download_report_debs.sh` | `download` で deb を取得、`copy` で内部の sudo により APT キャッシュへコピー |

`collect_report.sh` は単独で動作し、`download_report_debs.sh` を呼び出したり読み込んだりしません。対象の Ubuntu 24.04 サーバーで、インストール済みパッケージと、ローカル APT 索引に残っている情報を収集します。ネットワーク通信、パッケージのインストール、APT 索引の更新は行いません。`apt-offline` 自体は不要です。

管理者向けスクリプトの `collect` 引数による収集呼び出しも残しています。この場合だけ、同じディレクトリに `collect_report.sh` が必要です。依存方向は `download_report_debs.sh` → `collect_report.sh` のみで、逆方向の依存はありません。

## 現地作業者向け手順

1. `collect_report.sh` 一つだけを対象サーバーにコピーします。`download_report_debs.sh` は不要です。通常の Ubuntu 標準コマンド（bash、dpkg、APT、tar、gzip など）が必要です。情報収集だけなら curl や sudo は不要です。
2. 十分な空き容量がある作業ディレクトリに移動して、以下のいずれかを実行します。カレントディレクトリに `offline-machine-report.<短いホスト名>-<年月日時分>` を作成します。日時は対象ホストのローカル時刻です。例えば `offline-machine-report.columbus-202612031505` となります。同名のディレクトリまたはアーカイブが既にある場合は、上書きせず停止します。翌分以降に実行するか、別の作業ディレクトリを使用してください。

   ```bash
   # パッケージ情報のみ
   bash /path/to/collect_report.sh

   # 上記に加えて APT キャッシュ中の一致する .deb を収集
   bash /path/to/collect_report.sh --with-cache
   ```

   通常は一般ユーザーで実行できます。APT の設定・索引またはキャッシュを読み取れない場合は、管理者権限で実行してください。`--with-cache` ではキャッシュのサイズに応じた空き容量と処理時間が必要です。実行中はパッケージの追加・削除、APT 索引の更新、キャッシュの削除を避けてください。エラー時は不完全な出力が残ることがあります。成功と表示された結果だけを返送してください。
3. スクリプトは収集ファイルの `SHA256SUMS` を作成・照合し、ディレクトリ全体を同名の `.tar.gz` にまとめます。アーカイブの検証に成功した後、今回作成したディレクトリを削除します。`report.tar.gz` は作成しません。完成例：

   ```text
   offline-machine-report.columbus-202612031505.tar.gz
   ```

4. **表示された `.tar.gz` 一つだけ**を返送してください。受領側は空の作業ディレクトリで展開して整合性を確認します。

   ```bash
   tar -xzf /path/to/offline-machine-report.columbus-202612031505.tar.gz
   cd offline-machine-report.columbus-202612031505
   sha256sum -c SHA256SUMS
   ```

   同梱のハッシュは転送時の破損確認用であり、送信者や内容の真正性を保証しません。処理失敗時は調査用にディレクトリや不完全なアーカイブが残ります。

出力にはパッケージ名、OS・カーネル情報、リポジトリ URL 等の環境情報が含まれます。URL に認証情報が含まれる可能性もあります。返送前に内容と組織の情報持ち出し規則を確認し、承認された安全な方法で送ってください。キャッシュにはサードパーティ製や社内製のパッケージが含まれる可能性があるため、配布権限も確認してください。

## 収集内容と注意点

完成したアーカイブは、名前付きのディレクトリ一つを含みます。`--with-cache` 指定時の構造は次のとおりです（指定しない場合、キャッシュ関連ファイルはありません）。

```text
offline-machine-report.columbus-202612031505/
├── report/
│   ├── system.txt
│   ├── installed-packages.tsv
│   ├── apt-policy.txt
│   ├── installed-metadata.tsv
│   ├── cached-packages.tsv
│   └── cache-summary.txt
├── cached-debs.tar.gz
└── SHA256SUMS
```

`SHA256SUMS` は `report/` 内のファイルと、指定時の `cached-debs.tar.gz` を対象とします。`report/` 内の各ファイルの説明：

| ファイル | 内容 |
|---|---|
| `system.txt` | 収集時刻、OS、カーネル、APT アーキテクチャ |
| `installed-packages.tsv` | インストール済みのパッケージ名、完全なバージョン（epoch を含む）、アーキテクチャ。ヘッダー付き、タブ区切り |
| `apt-policy.txt` | インストール済みパッケージに対する `apt-cache policy`。版ごとのリポジトリ URL、スイート、コンポーネント、優先度 |
| `installed-metadata.tsv` | インストール済みの版・アーキテクチャと一致する APT メタデータの Origin、Filename、Size、SHA256。情報がない欄は空欄 |
| `cached-packages.tsv` | `--with-cache` 指定時のみ。アーカイブした deb の名前、完全な版、アーキテクチャ、SHA256、キャッシュ内ファイル名 |
| `cache-summary.txt` | `--with-cache` 指定時のみ。検索したキャッシュディレクトリ、調べた deb 数、収集した deb 数 |

`apt-policy.txt` の `Installed` と `Version table` を照合し、同じ版に表示されるリポジトリを参照します。`installed-metadata.tsv` の `Filename` はリポジトリのベース URL からの相対パスです。候補が複数ある場合や、対応する索引が削除・更新済みの場合があります。`/var/lib/dpkg/status` しか表示されない版や、Filename が空の版については取得先を特定できません。APT の索引は最後の更新時点の情報で、現在もダウンロードできる保証はありません。

**APT は通常、実際にインストールした deb の過去のダウンロード元 URL を記録しません。** この報告は現在のローカル索引にある取得先候補であり、実際の取得元を証明するものではありません。手動でインストールしたパッケージ等でも同様です。

`--with-cache` は通常 `/var/cache/apt/archives/`（APT が別のキャッシュディレクトリを設定している場合はそのディレクトリ）の直下の通常ファイル `.deb` を調べ、deb 内の Package・Version・Architecture がインストール済みリストと完全一致したものだけを一つの `cached-debs.tar.gz` に格納します。シンボリックリンクは対象外です。ファイル名だけで判断しません。キャッシュが空、削除済み、または異なる版しかない場合、一致する deb は含まれません。一致数が 0 でも空のアーカイブを作ります。`cached-packages.tsv` で内容を確認してください。キャッシュは完全なバックアップではなく、整合性や信頼性の検証済みパッケージを保証しません。

これらは `apt-offline set` が生成する **sig ファイルそのものではありません**。一覧から対象パッケージと版・取得先を調査できますが、`apt-offline get` に直接渡すことはできません。`apt-offline` で取得する場合は、対象ホストの APT 状態と索引に基づく別途の `apt-offline set` による sig 作成が必要です。収集スクリプトは sig を作成しません。報告内の取得先候補から直接取得する方法は後述します。

## deb アーカイブが非常に小さい場合

空の `cached-debs.tar.gz` は約 45 バイトになることがあります。収集数が 0 の場合、スクリプトは警告を表示します。`cache-summary.txt` の `Scanned .deb files` が 0 ならキャッシュに対象ファイルがなく、検索数が 1 以上でも収集数が 0 なら、インストール済みの名前・版・アーキテクチャと一致しません。

`apt install` は通常、インストール後にダウンロードした deb を保持しません。`apt clean` 等でも削除されます。インストール済みパッケージの存在と、元の deb がキャッシュに残っていることは別です。このスクリプトは存在しない deb の再ダウンロードや再構築を行いません。今後のキャッシュ保持設定を変更しても、既に消えた deb は復元されません。

## パッケージ管理者向け手順：報告にある deb をオンラインで取得する

処理は **一般ユーザーによるダウンロード** と **管理者権限によるキャッシュへのコピー** の二段階です。`download_report_debs.sh download` は展開済みの `report/` を読み、記録された完全な版・アーキテクチャの deb をダウンロードします。実行ホストの現在の索引ではなく、報告内の `apt-policy.txt` と `installed-metadata.tsv` を照合して HTTP/HTTPS の取得先候補を作ります。オンライン接続と bash、curl、dpkg-deb、coreutils 等が必要です。パッケージのインストールや索引更新は行いません。ダウンロードとコピーは `download_report_debs.sh` 一つで実行できます。情報収集の `collect` も使う場合だけ、同じディレクトリに `collect_report.sh` を配置してください。

まず一般ユーザーで取得計画を確認してください（リポジトリ URL は表示されますが、ネットワーク通信しません）。

```bash
bash offline_machine_report/download_report_debs.sh download \
  offline_machine_report/offline-machine-report.columbus-202612031534/report \
  --dry-run
```

### 1. 一般ユーザーでダウンロードする

```bash
bash offline_machine_report/download_report_debs.sh download \
  offline_machine_report/offline-machine-report.columbus-202612031534/report
```

デフォルトの保存先は、指定した `report/` の親ディレクトリ内の `downloaded-debs` です。上記の場合は `offline_machine_report/offline-machine-report.columbus-202612031534/downloaded-debs` になります。実行したカレントディレクトリには依存しません。別の保存先にする場合は `--output-dir DIR` を指定してください。ディレクトリがなければ作成します。この段階では APT キャッシュに書き込まず、sudo も使用しません。

取得処理はパッケージ単位で最大 8 件を並列実行します。同じパッケージの複数の取得先候補は順番に試します。一時ファイルと検証結果はパッケージごとに分離し、全処理の終了後に取得一覧をまとめます。表示の順序は前後することがあります。回線や配布サーバーの制限によっては、8 倍の速度になるとは限りません。

取得した deb はサイズ・SHA256・内部の Package/Version/Architecture を報告と照合してから保存します。同名ファイルが既にあれば検証して再利用し、不一致なら上書きせずエラーにします。失敗した候補の代わりに別の報告内の候補を試す場合がありますが、異なる版には置き換えません。

報告に Filename/Size/SHA256 または対応する取得先 URL がないパッケージは取得できません。古い版の削除、HTTP エラー、検証不一致なども明示的に報告します。一つでも取得不能・失敗があれば終了コードは 1 です（`--dry-run` でも取得先不明があれば 1）。その場合も、取得済み・検証済みの deb は残します。計画に URL があることは、現在も取得できる保証ではありません。

処理終了時に `downloaded-packages.tsv` を保存先に作成します。今回の報告に対して検証に成功した deb の名前・版・アーキテクチャ・ファイル名・サイズ・SHA256 だけを記録します。再実行時はこの一覧を更新します。取得不能なパッケージがあっても、処理が最後まで進めば成功した分の一覧を作ります。中断時は古い一覧が残る場合があるため、出力を確認してください。

### 2. sudo で APT キャッシュにコピーする

取得結果を確認した後、一般ユーザーで同じ `download_report_debs.sh` に `copy` を指定してコピー処理を開始します。実行コマンドの先頭に sudo を付ける必要はありません。引数を確認した後、内部で `sudo` を使って同じスクリプトの検証・コピー処理だけを管理者権限で実行します。パスワードが必要な場合は sudo の端末プロンプトに入力してください。コピー専用モードは `report/` を必要とせず、ダウンロードやネットワーク通信を行いません。sudo が拒否された場合は、その終了コードで停止します。

```bash
bash offline_machine_report/download_report_debs.sh copy \
  offline_machine_report/offline-machine-report.columbus-202612031534/downloaded-debs
```

保存先はコピー先ホストの APT 設定に従い、通常は `/var/cache/apt/archives` です（`/var/cache/atp/archives` や `/var/apt/cache/archives` ではありません）。別の既存の絶対パスを使う場合は `copy ./downloaded-debs --cache-dir /absolute/path` と指定できます。`copy` とダウンロード用の `--dry-run`・`--output-dir` は併用できません。APT の操作やキャッシュ削除と同時に実行しないでください。

コピー対象は `downloaded-packages.tsv` にある deb だけです。コピーしたデータをサイズ・SHA256・内部のパッケージ情報で再検証し、成功したものだけをキャッシュに配置します。配置したファイルのモードは 0644 です。既存ファイルが一致する場合は再利用し、不一致なら上書きせずエラーにします。コピー元は削除しません。対象が空またはエラーがあれば終了コードは 1 です。この段階の成功は、最初の報告の全パッケージが揃ったことを意味しません。

オンラインホストで取得した場合、`downloaded-debs` 全体（一覧を含む）と `download_report_debs.sh` 一つを対象のオフラインホストに転送し、そこでコピー処理を実行してください。コピー処理と共通の検証処理は統合済みなので、`copy_report_debs.sh` や `deb_common.sh` は不要です。

報告や取得一覧を改ざんすると URL・ハッシュも変更できます。照合だけで配布元の真正性は保証されません。信頼できる方法で入手した報告・一覧・スクリプトを使い、管理者が確認してから `copy` による権限昇格を承認してください。リポジトリの信頼性・配布権限も確認してください。

### キャッシュから再インストールする

deb を置くだけでは再インストールされません。対象の版を APT 索引が認識でき、必要な依存パッケージもインストール済みまたはキャッシュに揃っていれば、対象ホストで次のように明示的に再インストールできます。

```bash
# 例：版は報告と対象ホストで確認して指定
sudo apt-get --no-download --reinstall install 'bash:amd64=5.2.21-2ubuntu4'
```

`--no-download` はネットワークからの取得を禁止します。まず同じコマンドに `--simulate` を追加し、変更内容を確認してください。ただしシミュレーションだけでは deb の存在は保証されません。索引が対象の版を認識できない場合は、ローカル deb のパスを指定する方法もありますが、依存関係は別途満たす必要があります。全パッケージの一括再インストールは自動では行いません。
