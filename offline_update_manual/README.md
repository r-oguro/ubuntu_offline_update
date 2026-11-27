# オフラインホストへの apt-offline / NVIDIA ドライバ導入手順

このディレクトリのスクリプトとツールを使用して、インターネットに接続できる作業用ホスト（以下「オンラインホスト」）でパッケージを取得し、オフラインの対象ホストへ転送してインストールします。

---

## 📋 スクリプト概要

| スクリプト | 実行場所 | 役割 |
|-----------|--------|------|
| `download_deb_apt-offline.sh` | オンラインホスト | apt-offline 本体とその依存パッケージを取得し、`apt-offline-pkg.tar.gz` を作成 |
| `install_deb_apt-offline.sh` | 対象ホスト | `apt-offline-pkg.tar.gz` を展開してインストール |
| `get_ulist_nvidia-driver-595-server-open.sh` | 対象ホスト | NVIDIA Driver 595 server-open のパッケージ取得要求を作成 |
| `get_ulist_nvidia-driver-615-server-open.sh` | 対象ホスト | NVIDIA Driver 615 server-open のパッケージ取得要求を作成 |
| `get_ulist_nvidia-driver-580-server-open.sh` | 対象ホスト | NVIDIA Driver 580 server-open のパッケージ取得要求を作成 |
| `get_ulist_etckeeper.sh` | 対象ホスト | etckeeper パッケージの取得要求を作成 |
| `get_ulist_common.sh` | 対象ホスト | 上記の get_ulist_* スクリプトが使用する共通処理 |

---

## 🔄 ワークフロー

```
【オンラインホスト】              【対象ホスト】
   ├─ apt-offline をダウンロード
   │   ↓ apt-offline-pkg.tar.gz
   │   ════════════════════════════════→ インストール
   │                                      ├─ ulistを作成
   │                                      └─ ostream転送
   │                              ulist file
   │   ←════════════════════════════════
   ├─ bundleを作成
   │   ↓ nvidia-*.ulist-bundle.zip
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
chmod +x ./get_ulist_nvidia-driver-595-server-open.sh
./get_ulist_nvidia-driver-595-server-open.sh set
```

**実行内容:**
- 実行カーネルのヘッダー
- `nvidia-driver-595-server-open`
- `nvidia-fabricmanager-595`
- `libnvidia-nscq-595`

**出力:** `./ulist/nvidia-595-server-open.ulist`

**他のドライバを選択する場合:**

```bash
# NVIDIA Driver 615 server-open
./get_ulist_nvidia-driver-615-server-open.sh set

# NVIDIA Driver 580 server-open
./get_ulist_nvidia-driver-580-server-open.sh set
```

---

### **Step 3: 取得要求をオンラインホストへ転送**

**対象ホストから転送:**

```bash
scp ./ulist/nvidia-595-server-open.ulist user@download-host:/tmp/
```

---

### **Step 4: オンラインホストでバンドルを作成**

**オンラインホスト上で:**

apt-offline がインストールされ、対象ホストと同じリポジトリにアクセスできることを確認してから：

```bash
sudo apt-offline get --bundle /tmp/nvidia-595-server-open-bundle.zip \
  /tmp/nvidia-595-server-open.ulist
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
./get_ulist_nvidia-driver-595-server-open.sh install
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
./get_ulist_nvidia-driver-595-server-open.sh install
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

### **get_ulist_* スクリプトの共通インターフェース**

すべての `get_ulist_*` スクリプトは以下のコマンドをサポートします：

```bash
./get_ulist_nvidia-driver-595-server-open.sh {set|get|copy|install}
```

| 引数 | 実行場所 | 処理内容 |
|------|--------|---------|
| `set` | 対象ホスト | ulist ファイルを作成 |
| `get` | オンラインホスト | ulist からバンドルを作成（`bundle/` ディレクトリに出力） |
| `copy` | 対象ホスト | バンドルを APT キャッシュに追加 |
| `install` | 対象ホスト | `-s` でシミュレーション後、成功時に実インストール |

**使用例:**

```bash
# Step 2 相当：対象ホストで ulist 作成
./get_ulist_nvidia-driver-595-server-open.sh set

# Step 4 相当：オンラインホストでバンドル作成
./get_ulist_nvidia-driver-595-server-open.sh get

# Step 6 相当：対象ホストでキャッシュ追加
./get_ulist_nvidia-driver-595-server-open.sh copy

# Step 7-8 相当：対象ホストでインストール
./get_ulist_nvidia-driver-595-server-open.sh install
```

---

## ⚠️ トラブルシューティング

### `apt-offline set` が失敗する場合

```
確認項目:
- apt-offline がインストール済みか
- ulist/ ディレクトリが存在するか
- 対象ホストの APT 索引が最新か（apt-get update を実行）
- パッケージ名が正しいか（apt-cache search で確認）
```

### `apt-offline get` が失敗する場合

```
確認項目:
- オンラインホストが対象ホストのリポジトリに接続できるか
- 対象パッケージがリポジトリに存在するか
- ulist ファイルの内容が正しいか（apt-offline set を再実行）
```

### `apt-get install` が依存パッケージ不足で失敗する場合

```
対応:
1. 不足したパッケージ名をメモ
2. 対象ホストの apt-get update を再実行
3. get_ulist_* set コマンドを再実行してバンドルを再作成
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
   - ulist に複数の NVIDIA ドライババージョンが混在する場合がある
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

