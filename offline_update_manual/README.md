# オフラインホストへの apt-offline / NVIDIA ドライバ導入手順

このディレクトリのスクリプトとツールを使用して、インターネットに接続できる作業用ホスト（以下「オンラインホスト」）でパッケージを取得し、オフラインの対象ホストへ転送してインストールします。

---

## 📋 スクリプト概要

| スクリプト | 実行場所 | 役割 |
|-----------|--------|------|
| `download_deb_apt-offline.sh` | オンラインホスト | apt-offline 本体とその依存パッケージを取得し、`apt-offline-pkg.tar.gz` を作成 |
| `install_deb_apt-offline.sh` | 対象ホスト | `apt-offline-pkg.tar.gz` を展開してインストール |
| `get_sig_nvidia-driver-595-server-open.sh` | 対象ホスト | NVIDIA Driver 595 server-open のパッケージ取得要求を作成 |
| `get_sig_nvidia-driver-615-server-open.sh` | 対象ホスト | NVIDIA Driver 615 server-open のパッケージ取得要求を作成 |
| `get_sig_nvidia-driver-580-server-open.sh` | 対象ホスト | NVIDIA Driver 580 server-open のパッケージ取得要求を作成 |
| `get_sig_etckeeper.sh` | 対象ホスト | etckeeper パッケージの取得要求を作成 |
| `get_sig_docker_nvidia.sh` | 両ホスト | Docker・NVIDIA の公開鍵の取得・配置、ソース追加と、Docker パッケージの取得要求を作成 |
| `get_sig_common.sh` | 対象ホスト | 上記の get_sig_* スクリプトが使用する共通処理 |

---

## Docker・NVIDIA の公開鍵

オンラインホストと対象ホストにスクリプトを配置し、それぞれ作業ディレクトリから `bash` で実行します。オンラインホストに `curl` と `gpg`、対象ホストに `gpg` と `sudo` が必要です。

```bash
# オンラインホスト
bash ./get_sig_docker_nvidia.sh get-keys
```

`./repo-keys/docker.asc` と `./repo-keys/nvidia.asc` を取得し、フィンガープリントを表示して、NVIDIA 鍵を `./repo-keys/nvidia-container-toolkit.gpg` に変換します。各フィンガープリントの正しさは、鍵の取得とは独立した信頼できる経路で確認してください。表示値をそのまま信頼するだけでは真正性を確認できません。

`repo-keys/` を承認済みの方法で対象ホストの作業ディレクトリへ転送し、対象ホスト上で実行します。

```bash
bash ./get_sig_docker_nvidia.sh install-keys
bash ./get_sig_docker_nvidia.sh add-sources
```

`install-keys` はフィンガープリントを表示し、利用者の確認後に `/etc/apt/keyrings/docker.asc` と `/etc/apt/keyrings/nvidia-container-toolkit.gpg` に配置します。フィンガープリントの自動照合は行いません。

`add-sources` は対象ホストの Ubuntu コード名とアーキテクチャを使用し、`/etc/apt/sources.list.d/docker.sources` と `/etc/apt/sources.list.d/nvidia-container-toolkit.list` を作成します。事前に OS と、別名の既存ソースとの重複がないことを確認してください。各ソースの `Signed-By` は上記の鍵を指定します。

各操作は、既存ファイルがある場合、書き込みを開始する前にファイルごとに上書きの確認を求めます。`y` または `Y` のみ承認し、Enter・拒否・入力終了では中止します。シンボリックリンクや通常ファイル以外は拒否します。作業中は他の利用者が入力・配置先を変更しないようにしてください。途中で失敗した場合、ダウンロード途中のファイルや一部の配置・設定が残ることがあります。無条件に再実行せず確認してください。

鍵とソースの操作では索引を自動更新しません。パッケージ取得要求の作成前に、次の索引更新を行います。

```bash
# オンラインホスト: 対象のUbuntuコード名とAPTアーキテクチャを指定
bash ./get_sig_docker_nvidia.sh get-update noble amd64

# ./bundle/repositories-update/ 全体を対象ホストの同じ相対パスへ転送
# 同梱のSHA256SUMSを使用して取り込み
bash ./get_sig_docker_nvidia.sh copy-update

# 対象ホスト: 取り込み結果と候補を確認してからパッケージ要求を作成
apt-cache policy docker-ce containerd.io nvidia-container-toolkit
bash ./get_sig_docker_nvidia.sh set
```

`get-update [<Ubuntuコード名> <APTアーキテクチャ>]` はオンラインホストで独立した APT 設定と空の索引・パッケージ状態を使用し、指定した環境用の取得要求を生成してダウンロードします。両引数を省略すると `noble amd64` を使用します。変更する場合は2つとも指定してください。既存の APT ソース・索引・追加設定は使用せず、システム全体の設定も変更しません。対象ホストからの sig 搬出は不要です。オンライン側に `apt-get` と `apt-offline` が必要です。対象側の鍵配置・ソース設定は別途必要で、`copy-update` は自動でそれらを追加しません。

従来の取得処理は `get-update-from-sig` として残しています。対象で `set-update` を実行し、生成した `sig/repositories-update.sig` をオンライン側へ転送した後、`bash ./get_sig_docker_nvidia.sh get-update-from-sig` で取得できます。

`set-update` は `add-sources` で作成した `docker.sources` と `nvidia-container-toolkit.list` だけを一時的な APT 設定で参照し、Docker・NVIDIA Container Toolkit の索引取得要求を作成します。システム全体のソース設定は変更せず、一時設定は終了時に削除します。どちらかのソースファイルを読み取れない場合は停止します。CUDA・GPU ドライバ用や Ubuntu のリポジトリは対象外です。Ubuntu 提供の依存パッケージの解決には、既存の Ubuntu 索引が別途必要です。

両方式とも `bundle/repositories-update/update-bundle.zip` と転送照合用の `SHA256SUMS` を作成します。取得終了コードや ZIP のハッシュだけでは、署名・索引の完全性・取得漏れを保証しません。取り込み前に取得内容を検証してください。Ubuntu の索引更新は含まれません。

`copy-update` は引数不要です。同梱の `SHA256SUMS` と ZIP の一致を検査します。一覧が欠落・不正な場合や ZIP と一致しない場合は停止します。独立した経路でのハッシュ確認ではないため、ZIP と一覧が同時に改変された場合はハッシュ照合では検出できません。

`scripts/` のファイルは使用せず、確認後に `apt-offline install` を直接実行します。`install-keys` で配置した2つの公開鍵だけを一時的な APT 設定の信頼鍵として指定し、署名検証を有効にしたまま取り込みます。システム全体の信頼鍵設定は変更しません。この鍵指定は apt-offline 1.8.5 の実装を前提とし、リポジトリごとの `Signed-By` と同じ分離は行いません。両方の鍵が今回の bundle 全体に対して信頼されるため、検証済みの Docker・NVIDIA Container Toolkit 用索引だけを渡してください。

処理が失敗した場合やログにエラーが報告された場合は停止しますが、索引の部分変更が残る場合があります。成功しても全索引の完全性や利用可能性を保証しないため、画面出力と `apt-cache policy` の候補を確認してください。システム索引を変更する実機テストは未実施です。

パッケージ指定は Docker Engine 一式（`docker-ce`、`docker-ce-cli`、`containerd.io`、`docker-buildx-plugin`、`docker-compose-plugin`）と NVIDIA Container Toolkit 一式（`nvidia-container-toolkit`、`nvidia-container-toolkit-base`、`libnvidia-container-tools`、`libnvidia-container1`）です。共通処理の `set`・`install` はこの指定を使用します。GPU ドライバは導入済みを前提とし、Toolkit の Docker ランタイム設定は別途必要です。

---

## 🔄 ワークフロー

```
【オンラインホスト】              【対象ホスト】
   ├─ apt-offline をダウンロード
   │   ↓ apt-offline-pkg.tar.gz
   │   ════════════════════════════════→ インストール
   │                                      ├─ sigを作成
   │                                      └─ ostream転送
   │                              sig file
   │   ←════════════════════════════════
   ├─ bundleを作成
   │   ↓ nvidia-*.sig-bundle.zip
   │   ════════════════════════════════→ APTキャッシュに追加
   │                                      ├─ シミュレーション
   │                                      └─ インストール
```

---

## 前提条件と確認事項

1. **対象ホストの準備**
   - Ubuntu が実行されていること
   - `sudo` コマンドが使用可能であること
   - 一時的にインターネットに接続できることが望ましい（apt-offline のインストール用）

2. **作業用ホストと対象ホストの一致**
   - Ubuntu リリース（Noble, Jammy など）が同じであること
   - CPU アーキテクチャが同じであること（amd64, arm64 など）
   - NVIDIA ドライバを提供するリポジトリが設定されていること

3. **APT リポジトリの設定**
   - 対象ホストの APT リポジトリ設定が、必要なドライババージョンを提供していること
   - 必要に応じて `sudo apt-get update` で索引を更新すること

4. **承認と確認**
   - パッケージ名、ドライババージョン、インストール/削除対象を事前に確認すること
   - NVIDIA ドライバ更新がカーネルや既存ドライバに影響を与える可能性を認識すること

5. **セキュリティ**
   - USB などでファイルを移す場合、組織で承認された転送方法を使用すること

---

## 📖 詳細手順

### **Step 1: apt-offline をインストール**

apt-offline がまだ対象ホストにインストールされていない場合、この手順を実行します。

**オンラインホスト上で:**

```bash
cd /path/to/ubuntu_offline_update_test/offline_update_manual
sudo apt-get update
./download_deb_apt-offline.sh
```

成功すると、実行したディレクトリに `apt-offline-pkg.tar.gz` が作成されます。

**対象ホストへ転送:**

```bash
scp apt-offline-pkg.tar.gz install_deb_apt-offline.sh user@offline-host:/tmp/
```

**対象ホスト上で:**

```bash
cd /tmp
chmod +x install_deb_apt-offline.sh
./install_deb_apt-offline.sh
```

別の場所にアーカイブを置いた場合は引数で指定：

```bash
./install_deb_apt-offline.sh /path/to/apt-offline-pkg.tar.gz
```

このスクリプトは以下を実行します：
- `apt-get -s` でインストール計画を確認
- 成功した場合のみ実際にインストール
- 展開した一時ファイルを削除

---

### **Step 2: 対象ホストでパッケージ取得要求を作成**

対象ホスト上で、どのドライバをインストールするかを指定します。ここでは **NVIDIA Driver 595 server-open** の例を示します。

**対象ホスト上で:**

```bash
cd /path/to/ubuntu_offline_update_test/offline_update_manual
chmod +x ./get_sig_nvidia-driver-595-server-open.sh
./get_sig_nvidia-driver-595-server-open.sh set
```

**実行内容:**
- 実行カーネルのヘッダー
- `nvidia-driver-595-server-open`
- `nvidia-fabricmanager-595`
- `libnvidia-nscq-595`

**出力:** `./sig/nvidia-595-server-open.sig`

**他のドライバを選択する場合:**

```bash
# NVIDIA Driver 615 server-open
./get_sig_nvidia-driver-615-server-open.sh set

# NVIDIA Driver 580 server-open
./get_sig_nvidia-driver-580-server-open.sh set
```

---

### **Step 3: 取得要求をオンラインホストへ転送**

**対象ホストから転送:**

```bash
scp ./sig/nvidia-595-server-open.sig user@download-host:/tmp/
```

---

### **Step 4: オンラインホストでバンドルを作成**

**オンラインホスト上で:**

apt-offline がインストールされ、対象ホストと同じリポジトリにアクセスできることを確認してから：

```bash
sudo apt-offline get --bundle /tmp/nvidia-595-server-open-bundle.zip \
  /tmp/nvidia-595-server-open.sig
```

**出力:** `/tmp/nvidia-595-server-open-bundle.zip`

---

### **Step 5: バンドルを対象ホストへ転送**

**オンラインホストから転送:**

```bash
scp /tmp/nvidia-595-server-open-bundle.zip user@offline-host:/tmp/
```

---

### **Step 6: 対象ホストでバンドルをAPTキャッシュに追加**

**対象ホスト上で:**

```bash
sudo apt-offline install /tmp/nvidia-595-server-open-bundle.zip
```

このコマンドは、バンドル内の `.deb` ファイルを APT のローカルキャッシュに追加します。ドライバを実際にインストールするわけではありません。

---

### **Step 7: インストール計画をシミュレーション**

**対象ホスト上で:**

```bash
./get_sig_nvidia-driver-595-server-open.sh install
```

このコマンドは以下を実行します：
1. `apt-get install -s` でインストール計画をシミュレーション
2. 成功した場合のみ実際のインストールを提案

**または手動で実行:**

```bash
sudo apt-get install -y -s -V \
  linux-headers-$(uname -r) \
  nvidia-driver-595-server-open \
  nvidia-fabricmanager-595 \
  libnvidia-nscq-595
```

**確認項目:**
- 削除されるパッケージがないか（または意図した削除か）
- 意図しないドライババージョンへの変更がないか
- 未解決の依存関係がないか

---

### **Step 8: パッケージをインストール**

計画を確認・承認した場合のみ実行：

```bash
./get_sig_nvidia-driver-595-server-open.sh install
```

通常実行モード（前のシミュレーション成功後）：

```bash
sudo apt-get install -y -V \
  linux-headers-$(uname -r) \
  nvidia-driver-595-server-open \
  nvidia-fabricmanager-595 \
  libnvidia-nscq-595
```

**注意:**
- `--no-download` は自動的には使用されません
- インストール前にシミュレーションで内容を必ず確認してください
- 依存パッケージがすべてローカルキャッシュに揃っていることを確認してください

---

### **Step 9: Fabric Manager を有効化して再起動**

**対象ホスト上で:**

```bash
sudo systemctl enable --now nvidia-fabricmanager.service
sudo reboot
```

---

### **Step 10: インストール後の確認**

**再起動後:**

```bash
nvidia-smi
systemctl status nvidia-fabricmanager.service
```

---

## 🔧 スクリプトの詳細

### **get_sig_* スクリプトの共通インターフェース**

すべての `get_sig_*` スクリプトは以下のコマンドをサポートします：

```bash
./get_sig_nvidia-driver-595-server-open.sh {set|get|copy|install}
```

| 引数 | 実行場所 | 処理内容 |
|------|--------|---------|
| `set` | 対象ホスト | sig ファイルを作成 |
| `get` | オンラインホスト | sig からバンドルを作成（`bundle/` ディレクトリに出力） |
| `copy` | 対象ホスト | バンドルを APT キャッシュに追加 |
| `install` | 対象ホスト | `-s` でシミュレーション後、成功時に実インストール |

**使用例:**

```bash
# Step 2 相当：対象ホストで sig 作成
./get_sig_nvidia-driver-595-server-open.sh set

# Step 4 相当：オンラインホストでバンドル作成
./get_sig_nvidia-driver-595-server-open.sh get

# Step 6 相当：対象ホストでキャッシュ追加
./get_sig_nvidia-driver-595-server-open.sh copy

# Step 7-8 相当：対象ホストでインストール
./get_sig_nvidia-driver-595-server-open.sh install
```

---

## ⚠️ トラブルシューティング

### `apt-offline set` が失敗する場合

```
確認項目:
- apt-offline がインストール済みか
- sig/ ディレクトリが存在するか
- 対象ホストの APT 索引が最新か（apt-get update を実行）
- パッケージ名が正しいか（apt-cache search で確認）
```

### `apt-offline get` が失敗する場合

```
確認項目:
- オンラインホストが対象ホストのリポジトリに接続できるか
- 対象パッケージがリポジトリに存在するか
- sig ファイルの内容が正しいか（apt-offline set を再実行）
```

### `apt-get install` が依存パッケージ不足で失敗する場合

```
対応:
1. 不足したパッケージ名をメモ
2. 対象ホストの apt-get update を再実行
3. get_sig_* set コマンドを再実行してバンドルを再作成
4. copy と install を再実行

注意: 不足パッケージを手動で個別インストールしないこと
```

### ドライバ導入後に問題がある場合

```
対応:
1. nvidia-smi で GPU 認識を確認
2. systemctl status nvidia-fabricmanager.service でサービス状態を確認
3. ログを確認：journalctl -xe
4. システム管理者へ相談

注意: 再起動やサービス操作を繰り返す前に確認
```

---

## 📌 注意事項

1. **バージョン混在について**
   - sig に複数の NVIDIA ドライババージョンが混在する場合がある
   - これは Ubuntu の自動アップグレード機構（トランジショナルパッケージ）の正常な動作
   - エラーや競合は発生しない
   - インストール後に `sudo apt autoremove` で不要な旧バージョンを削除可能

2. **APT キャッシュの管理**
   - bundle をインストール後、ローカルキャッシュに `.deb` が保存される
   - ディスク容量を確認してから実行すること

3. **セキュリティ**
   - すべての操作に `sudo` が必要
   - 本番環境での実行前に開発環境でテストすること

4. **バックアップ**
   - ドライバ更新前にシステムのバックアップを取ること
   - `/etc/` の重要な設定ファイルを保存すること

