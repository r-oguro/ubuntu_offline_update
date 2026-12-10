# オフラインホストへの apt-offline / Docker / NVIDIA 導入手順

このディレクトリのスクリプトとツールを使用して、インターネットに接続できる作業用ホスト（以下「オンラインホスト」）でパッケージを取得し、オフラインの対象ホストへ転送してインストールします。

この手順の主な対象は、NVIDIA Driver 570 が導入済みの Ubuntu 24.04（noble）amd64 ホストを NVIDIA Driver 595 server-open へ更新する作業です。570 は旧版のため、通常の導入先としてではなく、必要な場合のロールバック用としてのみ扱います。

現地で行う apt-offline の導入から595用の取得要求の作成・返送までに限定した手順とサーバーへの影響は、[現地作業者向け手順書](./手順書.md)を参照してください。

`bundle/`、`repo-keys/`、`sig/` はクローン時に作成され、それぞれディレクトリ保持用の `.gitkeep` だけが含まれます。バンドル、鍵、要求ファイルは別途作成・取得してください。

---

## 📋 スクリプト概要

| スクリプト | 実行場所 | 役割 |
|-----------|--------|------|
| `create_apt-offlnie-pkg.sh` | オンラインホスト | 事前準備として `apt-offline-pkg.tar.gz`、`sig/update.sig`、`bundle/update.zip`、`repo-keys/*` を一括作成 |
| `download_deb_apt-offline.sh` | オンラインホスト | apt-offline 本体とその依存パッケージを取得し、`apt-offline-pkg.tar.gz` を作成 |
| `install_deb_apt-offline.sh` | 対象ホスト | `apt-offline-pkg.tar.gz` を展開してインストール |
| `get_sig_nvidia-driver-595-server-open.sh` | 両ホスト | NVIDIA Driver 595 server-open の要求作成・取得・取り込み・導入 |
| `get_sig_nvidia-driver-615-server-open.sh` | 両ホスト | NVIDIA Driver 615 server-open の要求作成・取得・取り込み・導入 |
| `get_sig_nvidia-driver-580-server-open.sh` | 両ホスト | NVIDIA Driver 580 server-open の要求作成・取得・取り込み・導入 |
| `get_sig_nvidia-driver-570-server.sh` | 両ホスト | ロールバック時に限り、Ubuntu 2025年4月2日の570 server・server-openを取得・導入 |
| `get_sig_etckeeper.sh` | 両ホスト | etckeeper の要求作成・取得・取り込み・導入 |
| `get_sig_docker_nvidia.sh` | 両ホスト | Docker・NVIDIA の鍵・ソース・索引の準備と、Docker Engine・Container Toolkit の要求作成・取得・取り込み・導入 |
| `manage_repo_keys.sh` | 両ホスト | 選択したリポジトリの公開鍵取得・配置・ソース設定と、鍵を指定した索引取り込み |
| `get_sig_common.sh` | 両ホスト | 上記の get_sig_* スクリプトから読み込む共通処理（単独実行用ではありません） |

---

---

## 🔄 ワークフロー

```
【オンラインホスト】              【対象ホスト】
   ├─ 事前準備（create_apt-offlnie-pkg.sh）
   │   ↓ apt-offline-pkg.tar.gz, bundle/update.zip, repo-keys/*
   │   ════════════════════════════════→ apt-offline をインストール
   │                                      ├─ 索引を取り込み（update.zip）
   │                                      ├─ sigを作成
   │                                      └─ sigを転送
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
   - 対象ホストのインターネット接続は不要。必要な鍵・索引・deb をオンラインホストから搬入すること

2. **作業用ホストと対象ホストの役割**
   - `download_deb_apt-offline.sh` は対象と同じ Ubuntu リリース・CPU アーキテクチャの環境で実行すること
   - sig に基づく `apt-offline get` は、要求された URL への接続が必要。オンライン側の OS・CPU が対象と同じであることは必須ではない
   - Docker の `get-update` は対象のコード名・APT アーキテクチャを指定すること。ドライバ用のリポジトリ・索引・鍵は対象側で別途準備すること

3. **APT リポジトリの設定**
   - 対象ホストの APT リポジトリ設定が、必要なドライババージョンを提供していること
   - オフライン対象では索引を取得・検証して取り込むこと。`apt-get update` を直接実行してもインターネット上の索引は取得できない

4. **承認と確認**
   - パッケージ名、ドライババージョン、インストール/削除対象を事前に確認すること
   - NVIDIA ドライバ更新がカーネルや既存ドライバに影響を与える可能性を認識すること

5. **セキュリティ**
   - USB などでファイルを移す場合、組織で承認された転送方法を使用すること

---

## 📖 詳細手順

### **事前準備: オンラインホストで配布物を作成**

対象ホストでの作業を始める前に、オンラインホストで `create_apt-offlnie-pkg.sh` を実行し、対象ホストへ渡す apt-offline 本体、APT 索引バンドル、リポジトリ公開鍵をまとめて作成します。

**オンラインホスト上で:**

```bash
cd /path/to/ubuntu_offline_update_test/offline_update_manual
bash ./create_apt-offlnie-pkg.sh
```

このスクリプトは次の処理を順に実行します。

| 処理 | 実行コマンド | 作成されるファイル |
|---|---|---|
| オンラインホストの APT 索引を更新 | `sudo apt-get update` | （オンラインホストの `/var/lib/apt/lists/` を更新） |
| apt-offline 本体と依存パッケージを取得 | `bash download_deb_apt-offline.sh` | `apt-offline-pkg.tar.gz` |
| 索引更新用の要求を作成 | `sudo apt-offline set sig/update.sig --update` | `sig/update.sig` |
| 索引をダウンロードしてバンドル化 | `sudo apt-offline get sig/update.sig --bundle bundle/update.zip` | `bundle/update.zip` |
| リポジトリの公開鍵とソース定義を取得（予防的な処置） | `bash manage_repo_keys.sh get-keys noble amd64 docker nvidia-container cuda2404` | `repo-keys/` 配下の鍵とソース定義 |

`sig/update.sig` は**オンラインホスト自身の APT ソース設定**から作られるため、`bundle/update.zip` に含まれる索引もオンラインホストのソース設定に従います。オンラインホストは対象ホストと同じ Ubuntu リリース・CPU アーキテクチャとし、Ubuntu 公式リポジトリ（`noble`、`noble-updates`、`noble-security` の `multiverse` を含む）を対象ホストと同じように設定しておいてください。NVIDIA Driver 595 server-open（`nvidia-driver-595-server-open`、`nvidia-fabricmanager-595`、`libnvidia-nscq-595`）は Ubuntu 公式リポジトリの `noble-updates` / `noble-security` の `multiverse` から取得します。

`repo-keys/` に取得する Docker・NVIDIA Container Toolkit・CUDA の公開鍵とソース定義は、今回の NVIDIA Driver 更新には使用しません。今後 Docker、NVIDIA Container Toolkit、CUDA を更新する場合に備えた予防的な処置です。対象ホストには Docker と NVIDIA Container Toolkit が導入済みですが、今回は更新しません。対象ホストのコード名・アーキテクチャが `noble` / `amd64` 以外の場合は、スクリプト内の `get-keys` の引数を変更してください。

スクリプトが正常に終了したら、現地作業者には **`offline_update_manual/` のファイルすべて**（`*.sh` のスクリプト、`手順書.md` などを含む）を、事前準備で作成した次のファイルと一緒に渡します。事前準備で作成したファイルは、`offline_update_manual/` 内の同じ相対パスに置いたまま渡してください。

- `apt-offline-pkg.tar.gz`
- `sig/update.sig`
- `bundle/update.zip`
- `repo-keys/*`

`offline_update_manual/` ディレクトリ全体を `offline_update_manual.tar.gz` にまとめ、承認済みの方法で渡します。

```bash
# 例：現地作業者向けの配布アーカイブを作成
cd /path/to/ubuntu_offline_update_test
tar -czf offline_update_manual.tar.gz offline_update_manual
# 必要なファイルが1つずつ含まれていることを確認（「不足」が表示されたら渡さない）
listing=$(tar -tzf offline_update_manual.tar.gz)
for f in 手順書.md install_deb_apt-offline.sh get_sig_common.sh \
    get_sig_nvidia-driver-595-server-open.sh \
    apt-offline-pkg.tar.gz sig/update.sig bundle/update.zip; do
  grep -qxF "offline_update_manual/$f" <<<"$listing" && echo "OK: $f" || echo "不足: $f"
done
grep -v '/\.gitkeep$' <<<"$listing" | grep -qE '^offline_update_manual/repo-keys/[^/]+$' \
  && echo "OK: repo-keys/*" || echo "不足: repo-keys/*"
```

---

### **Step 1: apt-offline をインストールし、APT 索引を取り込む**

事前準備で作成したファイルを対象ホストへ転送済みであることを前提とします。

**対象ホスト上で（apt-offline が未導入の場合のみ）:**

```bash
bash ./install_deb_apt-offline.sh
```

別の場所にアーカイブを置いた場合は引数で指定：

```bash
bash ./install_deb_apt-offline.sh /path/to/apt-offline-pkg.tar.gz
```

このスクリプトは以下を実行します：
- `apt-get -s` でインストール計画を確認
- 成功した場合のみ `--no-download`・`--no-upgrade`・`--no-remove` 付きで実際にインストール（`-y` により追加確認はありません）
- 展開した一時ファイルを削除

NVIDIA Driver 595 は Ubuntu 公式リポジトリから取得するため、索引の取り込み前に公開鍵やソースを追加する必要はありません。`repo-keys/` の鍵とソース定義は、今回の作業では対象ホストへ設定しません。

**対象ホスト上で（APT 索引の取り込み）:**

```bash
sudo apt-offline install bundle/update.zip
```

この `install` はパッケージを導入するものではなく、`bundle/update.zip` の索引を対象ホストの APT 索引（通常 `/var/lib/apt/lists/`）へ取り込みます。オンラインで `apt update` を実行した場合と同様に、候補バージョンや取得元が変わります。ログに署名エラーや取得漏れがないことを確認し、595 の候補と提供元を確認してから Step 2 へ進んでください。

```bash
apt-cache policy nvidia-driver-595-server-open nvidia-fabricmanager-595 libnvidia-nscq-595
```

署名エラーが出た場合は、署名検証を無効にせず、公開鍵とソース設定を確認してください。

---

### **Step 2: 対象ホストでパッケージ取得要求を作成**

この手順は、NVIDIA Driver 570 が導入済みの対象ホストを **NVIDIA Driver 595 server-open** へ更新する例です。595の候補と提供元を確認し、必要な索引が取り込まれていることを確認してから要求を作成します。

**対象ホスト上で:**

```bash
bash ./get_sig_nvidia-driver-595-server-open.sh set
```

候補バージョンと提供元が意図したものか確認してください。

**要求するパッケージ（この時点ではインストールしません）:**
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
scp ./sig/nvidia-595-server-open.sig \
  user@download-host:/path/to/ubuntu_offline_update_test/offline_update_manual/sig/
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
scp /tmp/nvidia-595-server-open-bundle.zip \
  user@offline-host:/path/to/ubuntu_offline_update_test/offline_update_manual/bundle/
```

---

### **Step 6: 対象ホストでバンドルをAPTキャッシュに追加**

**対象ホスト上で:**

```bash
bash ./get_sig_nvidia-driver-595-server-open.sh copy
```

このコマンドは、バンドル内の `.deb` ファイルを APT のローカルキャッシュに追加します。ドライバを実際にインストールするわけではありません。

---

### **Step 7: インストール計画をシミュレーション**

**対象ホスト上で、共通処理の `install` をシミュレーションだけで実行:**

`--dry-run` または `-n` を指定すると、`apt-get` のシミュレーションと必要なdebのAPTキャッシュ確認後に終了し、実インストールには進みません。両方が成功した場合のみ正常完了とします。

```bash
cd /path/to/ubuntu_offline_update_test/offline_update_manual
bash ./get_sig_nvidia-driver-595-server-open.sh install --dry-run
```

**確認項目:**
- 595への更新に伴う570系パッケージの更新・削除が意図どおりか
- 削除されるパッケージがないか（または意図した削除か）
- 意図しないドライババージョンへの変更がないか
- 未解決の依存関係がないか

---

### **Step 8: パッケージをインストール**

計画を確認・承認した場合のみ実行：

```bash
bash ./get_sig_nvidia-driver-595-server-open.sh install
```

または、ダウンロードを禁止し、APT の対話確認を残して手動で実行：

```bash
sudo apt-get install --no-download -V \
  linux-headers-$(uname -r) \
  nvidia-driver-595-server-open \
  nvidia-fabricmanager-595 \
  libnvidia-nscq-595
```

**注意:**
- スクリプトの実インストールには `--no-download` が付き、不足debをネットワークから取得しません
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

## リポジトリ公開鍵の選択

この作業は、Ubuntu 公式リポジトリ以外からパッケージを導入する場合に、そのリポジトリの署名を検証する公開鍵を登録し、APT のソースを設定するためです。Ubuntu 公式リポジトリだけを利用する場合は、Ubuntu の公開鍵が標準で登録済みのため、公開鍵を追加登録する必要はありません。Ubuntu 公式以外のリポジトリから Docker Engine・NVIDIA Container Toolkit・CUDA Toolkit などを導入するときは、そのリポジトリ用の公開鍵が必要です。今回の NVIDIA Driver 595 server-open への更新は Ubuntu 公式リポジトリ（`multiverse`）から取得するため、この節の作業は不要です。事前準備で取得する `docker`・`nvidia-container`・`cuda2404` の鍵とソース定義は、今後の更新に備えた予防的な処置です。対象ホストに必要な鍵とリポジトリがすでに正しく設定されている場合は、重複して追加せず、必要なものだけ選択してください。鍵とソースの設定だけではパッケージ候補は得られません。署名済み索引と deb は別途取得し、対象ホストへ搬入する必要があります。

`manage_repo_keys.sh get-keys <コード名> <APTアーキテクチャ> <鍵>...` は、`docker`、`nvidia-container`、`cuda2404` の公開鍵とAPTソース定義をオンラインホストの `repo-keys/` に用意します。NVIDIA Container Toolkit の `.list` は公式URLから取得します。Docker と CUDA の定義は公式手順に記載された内容を、対象のコード名・アーキテクチャに合わせて作成します（両者とも単独で取得できる完成済み定義ファイルの配布URLはありません）。`cuda2404` は NVIDIA が提供する CUDA 用の Ubuntu 24.04（`ubuntu2404/x86_64`）リポジトリで、`noble` / `amd64` 専用です。今回の NVIDIA Driver 595 の取得には使用しません。既存のリポジトリは自動で削除・変更しませんので、重複や APT の優先順位を確認してください。鍵とリポジトリの設定だけでは、パッケージ候補やバージョンを保証しません。

```bash
# オンラインホスト: 対象のUbuntuコード名・APTアーキテクチャと、必要なリポジトリを指定
bash ./manage_repo_keys.sh get-keys noble amd64 docker nvidia-container cuda2404
# repo-keys/ の公開鍵とソース定義を対象ホストへ転送

# 対象ホスト: フィンガープリントを独立した信頼できる経路で確認
bash ./manage_repo_keys.sh install-keys docker nvidia-container cuda2404
# repo-keys/ のソース定義を /etc/apt/sources.list.d/ にコピー
bash ./manage_repo_keys.sh add-sources docker nvidia-container cuda2404
```

`get-keys` は対象ホスト向けの Docker 設定（`docker.sources`）、NVIDIA Container Toolkit 設定（`nvidia-container-toolkit.list`）、および CUDA 設定（`cuda-ubuntu2404-x86_64.list`）を `repo-keys/` に置きます。CUDA 設定は将来 CUDA Toolkit などを更新する場合に使用するもので、Ubuntu 公式リポジトリから取得する NVIDIA Driver 595 には不要です。対象ホストの `add-sources` はそれらを編集せず、指定されたファイルを `/etc/apt/sources.list.d/` へコピーします。取得・配置は既存ファイルの上書き確認を行い、既存ソースとの重複確認を求めます。署名済み索引は別途取得し、内容と転送前後の整合性を確認してください。`apt-offline` 1.8.5 で索引を取り込む場合は、必要な鍵だけを指定できます。

```bash
bash ./manage_repo_keys.sh import-index ./bundle/update.zip ubuntu docker nvidia-container cuda2404
```

`ubuntu` は対象ホストの `/usr/share/keyrings/ubuntu-archive-keyring.gpg` を使用し、`import-index` でのみ指定できます。選択した鍵は一時的に ZIP 全体へ信頼され、APT のリポジトリごとの `Signed-By` と同じ分離は行いません。信頼する索引だけを指定し、取り込みログと `apt-cache policy` を確認してください。`get_sig_docker_nvidia.sh` の各コマンドも Docker と NVIDIA Container Toolkit を対象とします。`get-keys` のコード名とAPTアーキテクチャは両方省略でき、省略時は `noble amd64` を使用します。変更する場合は2つとも指定してください。

公式手順: [Docker Engine](https://docs.docker.com/engine/install/ubuntu/)、[NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html)、[NVIDIA Driver](https://docs.nvidia.com/datacenter/tesla/driver-installation-guide/latest/ubuntu.html)。

---

## Docker・NVIDIA Container Toolkit のスクリプト操作と索引準備

この章では鍵・索引の準備と、スクリプトの各操作を説明します。最初から最後までの導入手順は、後半の「Docker Engine・NVIDIA Container Toolkit のオフライン導入手順」を参照してください。

オンラインホストと対象ホストに `get_sig_docker_nvidia.sh`、`get_sig_common.sh`、`manage_repo_keys.sh` を同じディレクトリに配置し、そのディレクトリをカレントディレクトリとして `bash` で実行します。すべての `sig/`・`bundle/`・`repo-keys/` はカレントディレクトリからの相対パスです。オンラインホストに `curl`・`gpg`・`apt-get`・`apt-offline`、対象ホストに `gpg`・`sudo`・`apt-offline` が必要です。

```bash
# オンラインホスト
bash ./get_sig_docker_nvidia.sh get-keys noble amd64
# 対象がUbuntu 24.04系・amd64の場合（引数省略時も同じ）
bash ./get_sig_docker_nvidia.sh get-update noble amd64
```

`./repo-keys/docker.asc` と `./repo-keys/nvidia.asc` を取得し、フィンガープリントを表示して、NVIDIA 鍵を `./repo-keys/nvidia-container-toolkit.gpg` に変換します。また、対象ホスト用の `docker.sources` と、公式配布の NVIDIA Container Toolkit リスト `nvidia-container-toolkit.list` を `repo-keys/` に用意します。Docker 設定は公式ドキュメントの記載に基づき、指定したコード名・アーキテクチャを反映します。各フィンガープリントの正しさは、鍵の取得とは独立した信頼できる経路で確認してください。表示値をそのまま信頼するだけでは真正性を確認できません。

`repo-keys/` と `bundle/repositories-update/` を承認済みの方法で対象ホストの作業ディレクトリへ転送します。`get-keys` に渡すコード名とAPTアーキテクチャは、対象ホストで `/etc/os-release` の `UBUNTU_CODENAME` または `VERSION_CODENAME` と `dpkg --print-architecture` を確認して指定してください。`24.04.3` 等のポイントリリース番号の指定は不要です。対象ホスト上で実行します。

```bash
bash ./get_sig_docker_nvidia.sh install-keys
bash ./get_sig_docker_nvidia.sh add-sources
bash ./get_sig_docker_nvidia.sh copy-update
```

`install-keys` はフィンガープリントを表示し、利用者の確認後に `/etc/apt/keyrings/docker.asc` と `/etc/apt/keyrings/nvidia-container-toolkit.gpg` に配置します。フィンガープリントの自動照合は行いません。

`add-sources` は、オンラインホストから転送した `repo-keys/docker.sources` と `repo-keys/nvidia-container-toolkit.list` を、それぞれ `/etc/apt/sources.list.d/` へコピーします。Docker 定義のコード名・アーキテクチャが対象ホストと一致しない場合は停止します。事前に OS と、別名の既存ソースとの重複がないことを確認してください。各ソースの `Signed-By` は上記の鍵を指定します。

鍵・ソース・索引取得の各操作は、出力先に既存ファイルがある場合、書き込みを開始する前にファイルごとに上書きの確認を求めます。内容の同一性は比較しません。`y` または `Y` のみ承認し、Enter・拒否・入力終了では中止します。シンボリックリンクや通常ファイル以外は拒否します。`copy-update` は別途、索引取り込みの承認を求めます。作業中は他の利用者が入力・配置先を変更しないようにしてください。途中で失敗した場合、ダウンロード途中のファイルや一部の配置・設定が残ることがあります。無条件に再実行せず確認してください。

鍵とソースの操作では索引を自動更新しません。上記の `copy-update` 後に候補を確認してから、パッケージ取得要求を作成します。

```bash
# 対象ホスト: 取り込み結果と候補を確認してからパッケージ要求を作成
apt-cache policy docker-ce containerd.io nvidia-container-toolkit
bash ./get_sig_docker_nvidia.sh set
```

`get-update [<Ubuntuコード名> <APTアーキテクチャ>]` はオンラインホストで独立した APT 設定と空の索引・パッケージ状態を使用し、指定した環境用の取得要求を生成してダウンロードします。両引数を省略すると `noble amd64` を使用します。変更する場合は2つとも指定してください。既存の APT ソース・索引・追加設定は使用せず、システム全体の設定も変更しません。対象ホストからの sig 搬出は不要です。オンライン側に `apt-get` と `apt-offline` が必要です。対象側の鍵配置・ソース設定は別途必要で、`copy-update` は自動でそれらを追加しません。

従来の取得処理は `get-update-from-sig` として残しています。対象で `set-update` を実行し、生成した `sig/repositories-update.sig` をオンライン側へ転送した後、`bash ./get_sig_docker_nvidia.sh get-update-from-sig` で取得できます。

`set-update` は `add-sources` で配置した `docker.sources` と `nvidia-container-toolkit.list` だけを一時的な APT 設定で参照し、Docker・NVIDIA Container Toolkit の索引取得要求を作成します。システム全体のソース設定は変更せず、一時設定は終了時に削除します。どちらかのソースファイルを読み取れない場合は停止します。CUDA・GPU ドライバ用や Ubuntu のリポジトリは対象外です。Ubuntu 提供の依存パッケージの解決には、既存の Ubuntu 索引が別途必要です。

両方式とも `bundle/repositories-update/update-bundle.zip` と転送照合用の `SHA256SUMS` を作成します。取得終了コードや ZIP のハッシュだけでは、署名・索引の完全性・取得漏れを保証しません。取り込み前に取得内容を検証してください。Ubuntu の索引更新は含まれません。

`copy-update` は引数不要です。同梱の `SHA256SUMS` と ZIP の一致を検査します。一覧が欠落・不正な場合や ZIP と一致しない場合は停止します。独立した経路でのハッシュ確認ではないため、ZIP と一覧が同時に改変された場合はハッシュ照合では検出できません。

`scripts/` のファイルは使用せず、確認後に `apt-offline install` を直接実行します。`install-keys` で配置した2つの公開鍵だけを一時的な APT 設定の信頼鍵として指定し、署名検証を有効にしたまま取り込みます。システム全体の信頼鍵設定は変更しません。この鍵指定は apt-offline 1.8.5 の実装を前提とし、リポジトリごとの `Signed-By` と同じ分離は行いません。両方の鍵が今回の bundle 全体に対して信頼されるため、検証済みの Docker・NVIDIA Container Toolkit 用索引だけを渡してください。

処理が失敗した場合やログにエラーが報告された場合は停止しますが、索引の部分変更が残る場合があります。成功しても全索引の完全性や利用可能性を保証しないため、画面出力と `apt-cache policy` の候補を確認してください。索引取り込みの成功は、パッケージ導入や GPU コンテナの動作を保証しません。

パッケージ指定は Docker Engine 一式（`docker-ce`、`docker-ce-cli`、`containerd.io`、`docker-buildx-plugin`、`docker-compose-plugin`）と NVIDIA Container Toolkit 一式（`nvidia-container-toolkit`、`nvidia-container-toolkit-base`、`libnvidia-container-tools`、`libnvidia-container1`）です。共通処理の `set`・`install` はこの指定を使用します。GPU ドライバは導入済みを前提とし、Toolkit の Docker ランタイム設定は別途必要です。

`set` で作成した `sig/docker_nvidia.sig` をオンラインホストの同じ相対パスに転送して取得し、`bundle/docker_nvidia-bundle.zip` を対象ホストへ戻します。

```bash
# オンラインホスト
bash ./get_sig_docker_nvidia.sh get

# 対象ホスト: 取得内容・転送の検証後にキャッシュへ取り込み
bash ./get_sig_docker_nvidia.sh copy
```

`copy` はパッケージをインストールしません。必要な依存 deb が揃っていること、Ubuntu の索引が利用可能なこと、既存の `docker.io`・`containerd`・`runc` 等との競合や削除・更新内容を確認してください。`install` はシミュレーション成功後に確認待ちなく `-y` で実導入するため、計画だけを確認する場合は使わないでください。手動で確認してダウンロードを禁止して導入する場合は次のように実行します。

```bash
packages=(
  docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  nvidia-container-toolkit nvidia-container-toolkit-base
  libnvidia-container-tools libnvidia-container1
)
sudo apt-get -s -V install "${packages[@]}"
# 上記の計画を確認・承認した場合のみ
sudo apt-get --no-download -V install "${packages[@]}"
```

rootful Docker で GPU を利用する場合は、既存の `/etc/docker/daemon.json` をバックアップし、サービス再起動の影響を確認・承認してから設定します。

```bash
sudo nvidia-ctk runtime configure --runtime=docker
sudo systemctl restart docker
sudo docker info
nvidia-smi
```

コンテナイメージのオフライン搬入は別作業です。上記だけでは GPU コンテナの実動作を確認したことにはなりません。

---

## NVIDIA Driver 570 へのロールバック（必要な場合のみ）

570 は古いバージョンであり、この文書の通常の更新先ではありません。595 への更新手順は前述の詳細手順を参照してください。障害対応などで570へ戻す必要がある場合に限り、Ubuntu 24.04（noble）amd64 向けの以下の専用スクリプトを使用します（WSL2 は対象外）。両ホストに `get_sig_nvidia-driver-570-server.sh`、`get_sig_common.sh`、`manage_repo_keys.sh` を配置し、通常の Ubuntu の署名検証済み索引と公開鍵も対象ホストに用意してください。

```bash
# オンラインホスト: 570用スナップショット索引を取得し、対象ホストへ転送
bash ./get_sig_nvidia-driver-570-server.sh get-update
# 対象ホスト: 索引を取り込み、取得要求を作成
bash ./get_sig_nvidia-driver-570-server.sh copy-update
bash ./get_sig_nvidia-driver-570-server.sh set
# sig をオンラインホストへ転送してバンドルを取得し、対象ホストへ戻す
bash ./get_sig_nvidia-driver-570-server.sh get
# 対象ホスト: キャッシュへ取り込み、計画を確認
bash ./get_sig_nvidia-driver-570-server.sh copy
bash ./get_sig_nvidia-driver-570-server.sh install --dry-run
# 計画を確認・承認した場合のみ
bash ./get_sig_nvidia-driver-570-server.sh install
```

open 版をロールバック先にする場合は、各コマンドでサブコマンドの前に `--open` を指定します。570用スナップショットは `20250402T145959Z` のもので、その後のセキュリティ修正を含みません。導入でダウングレードや既存パッケージの削除が起こる場合があるため、候補と `install --dry-run` の計画を必ず確認し、リスクを承認できる場合にのみ実行してください。

---

## 🔧 スクリプトの詳細

### **get_sig_* スクリプトの共通インターフェース**

共通処理を読み込む各パッケージ用 `get_sig_*` スクリプトは以下のコマンドをサポートします。`get_sig_common.sh` 自体は直接実行せず、呼び出し側と同じディレクトリに配置してください。570 用スクリプトはロールバック用の専用処理を使います。

共通処理の開始時に、`packages` 配列から `linux-headers-*-microsoft-standard-WSL2`
に一致する要素を除外し、除外したパッケージ名を表示します。通常のカーネルヘッダーや
その他のパッケージは変更しません。

```bash
./get_sig_nvidia-driver-595-server-open.sh {set|get|copy|install [--dry-run|-n]}
```

| 引数 | 実行場所 | 処理内容 |
|------|--------|---------|
| `set` | 対象ホスト | sig ファイルを作成 |
| `get` | オンラインホスト | sig からバンドルを作成（`bundle/` ディレクトリに出力） |
| `copy` | 対象ホスト | バンドルを APT キャッシュに追加 |
| `install` | 対象ホスト | `-s` のシミュレーションとAPTキャッシュ確認後、両方成功した場合に `-y` で実インストール。`--dry-run` / `-n` 指定時は確認まで |

実インストールには `--no-download` を指定します。`-s` のシミュレーション直後に、
同じパッケージ一覧で次のAPTキャッシュ確認を実行します。
`--download-only` は導入を行わず、`--no-download` はネットワーク取得を禁止します。
`install -n` / `install --dry-run` もこの確認まで実行します。
どちらかが失敗した場合はエラー終了し、実インストールへ進みません。

```bash
sudo -A apt-get --download-only --no-download -V install "${packages[@]}"
```

**使用例:**

```bash
# Step 2 相当：対象ホストで sig 作成
./get_sig_nvidia-driver-595-server-open.sh set

# Step 4 相当：オンラインホストでバンドル作成
./get_sig_nvidia-driver-595-server-open.sh get

# Step 6 相当：対象ホストでキャッシュ追加
./get_sig_nvidia-driver-595-server-open.sh copy

# Step 7 相当：対象ホストでシミュレーションのみ
./get_sig_nvidia-driver-595-server-open.sh install --dry-run

# Step 8 相当：計画確認後、対象ホストで実インストール
./get_sig_nvidia-driver-595-server-open.sh install
```

---

## ⚠️ トラブルシューティング

### `apt-offline set` が失敗する場合

```
確認項目:
- apt-offline がインストール済みか
- sig/ ディレクトリが存在するか
- 対象ホストに必要な署名検証済み APT 索引が取り込まれているか
- パッケージ名が正しいか（apt-cache search で確認）
```

### `apt-offline get` が失敗する場合

```
確認項目:
- オンラインホストが対象ホストのリポジトリに接続できるか
- 対象パッケージがリポジトリに存在するか
- sig ファイルの内容が正しいか（apt-offline set を再実行）
```

`curl` ではHTTP取得が成功し、User-Agentを `Python-urllib/3.12` にすると403、
`apt-offline/1.8.5` にすると成功する場合は、オンラインホストで
`fix_apt_offline_user_agent.sh` を使用できます。

```bash
bash ./fix_apt_offline_user_agent.sh
```

このスクリプトは `/usr/lib/python3/dist-packages/apt_offline_core/AptOfflineCoreLib.py`
の取得処理にUser-Agentを設定します。プロキシ・TLS設定は変更しません。
変更前のファイルを同じ場所の `.before-user-agent` に保存し、既存バックアップや
想定した取得処理がない場合は停止します。対象ホストへの適用は不要です。
パッケージ更新で修正が上書きされる可能性があり、HTTPSのCA証明書エラーは別途解決が必要です。
元に戻す場合は次を実行します（パッケージ更新後に古いバックアップを戻さないでください）。

```bash
sudo -A cp -p \
  /usr/lib/python3/dist-packages/apt_offline_core/AptOfflineCoreLib.py.before-user-agent \
  /usr/lib/python3/dist-packages/apt_offline_core/AptOfflineCoreLib.py
```

### WSLでHTTPS取得がCA証明書エラーになる場合

原因・調査結果・WindowsからのCA取得・WSLへの登録手順・Git登録上の注意は、
[CA証明書エラーと対処報告](./ca_certificate_report.md) を参照してください。

### `apt-get install` が依存パッケージ不足で失敗する場合

```
対応:
1. 不足したパッケージ名をメモ
2. 対象ホストの索引をオフラインで更新し、候補と依存関係を再確認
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
   - 移行用パッケージや依存関係により、指定した名前と異なる系列が選ばれる場合がある
   - 混在が安全とは限らない。候補の提供元・正確なバージョンとシミュレーションの追加・更新・削除を確認し、承認できなければ中止する
   - `autoremove` は必要なパッケージを削除する可能性があるため、削除計画を確認せず実行しない

2. **APT キャッシュの管理**
   - bundle をインストール後、ローカルキャッシュに `.deb` が保存される
   - ディスク容量を確認してから実行すること

3. **セキュリティ**
   - システムへの鍵・ソース・索引・deb の配置やパッケージ導入には `sudo` が必要。公開鍵取得や索引ダウンロード等は一般ユーザーで実行できる
   - 本番環境での実行前に開発環境でテストすること

4. **バックアップ**
   - ドライバ更新前にシステムのバックアップを取ること
   - `/etc/` の重要な設定ファイルを保存すること

---

## Docker Engine・NVIDIA Container Toolkit のオフライン導入手順

ここでは Docker Engine と NVIDIA Container Toolkit（Docker から GPU を利用するための仕組み）を導入します。GPU ドライバや CUDA Toolkit のホストへの導入、コンテナイメージの搬入は含みません。以下は通常の rootful Docker 向けです。

### 1. 前提条件を確認する

- 両ホストに `get_sig_docker_nvidia.sh`、`get_sig_common.sh`、`manage_repo_keys.sh` を同じディレクトリに置き、以降はそのディレクトリから実行します。
- 両ホストに `apt-offline` を用意します。オンライン側には `curl`・`gpg`・`apt-get`、対象側には `gpg`・`sudo` も必要です。
- 対象ホストでは GPU ドライバが導入済みで、`nvidia-smi` が正常に動くことを確認します。
- Ubuntu 提供の依存パッケージを解決するため、対象の Ubuntu リポジトリ索引も別途準備します。以下の `get-update` が取得するのは Docker・NVIDIA Container Toolkit の索引のみです。
- 既存 Docker・containerd・コンテナへの影響を確認し、設定と必要なデータをバックアップします。要求作成から導入までは、他の APT/dpkg 操作や索引・ソース・パッケージ状態の変更を避けてください。

対象ホストで OS とアーキテクチャを確認します。

```bash
. /etc/os-release
printf 'Ubuntuコード名: %s\n' "${UBUNTU_CODENAME:-$VERSION_CODENAME}"
dpkg --print-architecture
nvidia-smi
```

以降は `noble`・`amd64` の例です。異なる場合は対象の値に置き換えてください。

### 2. オンラインホストで公開鍵と索引を取得する

```bash
bash ./get_sig_docker_nvidia.sh get-keys noble amd64
bash ./get_sig_docker_nvidia.sh get-update noble amd64
```

`get-keys` と `get-update` は、両引数を省略して実行しても `noble amd64` になります。変更する場合は2つとも指定してください。新方式では対象ホストの `set-update` と sig の事前搬出は不要です。

表示された Docker・NVIDIA の公開鍵のフィンガープリントを、独立した信頼できる経路で確認します。取得ログも確認し、索引の取得漏れや不整合がないことを確認してください。取得終了コード0や同梱ハッシュだけで索引の真正性・完全性が保証されるわけではありません。

### 3. 鍵と索引を対象ホストへ搬入する

USB 等の承認済み経路で、次のディレクトリ全体を対象ホストの作業ディレクトリへ転送します。相対配置を維持してください。

```text
repo-keys/
  docker.asc
  nvidia.asc
  nvidia-container-toolkit.gpg
  docker.sources
  nvidia-container-toolkit.list
bundle/repositories-update/
  update-bundle.zip
  SHA256SUMS
```

### 4. 対象ホストに鍵・ソース・索引を設定する

既存の別名ソースとの重複や提供元・鍵の指定を確認してから実行します。

```bash
bash ./get_sig_docker_nvidia.sh install-keys
bash ./get_sig_docker_nvidia.sh add-sources
bash ./get_sig_docker_nvidia.sh copy-update
```

フィンガープリント確認・上書き・索引取り込みの質問は内容を確認して承認してください。`copy-update` は SHA-256 の引数を必要とせず、同梱の `SHA256SUMS` を使用します。ZIP と一覧が同時に改変された場合はハッシュ照合では検出できません。

両社の署名検証と索引取り込みの結果を確認します。エラーがあれば止め、無条件に再実行しないでください。この時点では Docker 本体はまだインストールされていません。

### 5. 対象ホストで候補・導入計画を確認し、パッケージ要求を作成する

```bash
packages=(
  docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  nvidia-container-toolkit nvidia-container-toolkit-base
  libnvidia-container-tools libnvidia-container1
)
apt-cache policy "${packages[@]}"
sudo apt-get -s -V install "${packages[@]}"
```

全パッケージに候補があり、Docker・NVIDIA の意図した提供元が選ばれていることを確認します。GPU ドライバ等の意図しない変更や、既存の `docker.io`・`containerd`・`runc` 等の削除・競合があれば中止して移行方針を確認してください。計画を承認した場合に要求を作成します。

```bash
bash ./get_sig_docker_nvidia.sh set
```

`sig/docker_nvidia.sig` をオンラインホストの同じ相対パスに転送します。この要求は対象の現在の導入済み状態に基づくもので、別ホスト用・復旧用の全 deb セットではありません。

### 6. オンラインホストで deb のバンドルを取得する

```bash
bash ./get_sig_docker_nvidia.sh get
```

取得内容を要求および署名検証済み索引と照合し、必要な deb の取得漏れやサイズ・SHA-256 の不一致がないことを確認します。共通処理の `get` 自体はこれらの追加検査を自動では行いません。

確認した `bundle/docker_nvidia-bundle.zip` を、対象ホストの同じ相対パスに転送します。転送前後の SHA-256 も信頼できる方法で照合してください。

### 7. 対象ホストでキャッシュに取り込み、オフライン導入する

```bash
bash ./get_sig_docker_nvidia.sh copy
```

これは deb をキャッシュへ配置するだけです。続いて Step 5 と同じ `packages` 配列を使用し、計画を再確認します。シェルを開き直した場合は同じ配列を再定義してください。

```bash
sudo apt-get -s -V install "${packages[@]}"
# 計画が変わっていないことを確認・承認した場合のみ
sudo apt-get --no-download -V install "${packages[@]}"
```

`--no-download` により不足 deb をネットワークから補充しません。不足や依存関係エラーがあれば中止し、索引・計画・取得内容を見直してください。パッケージ導入時に Docker 等のサービスが起動・再起動する場合があります。

スクリプトの `install` でも導入できますが、シミュレーションとAPTキャッシュ確認の成功直後に `--no-download -y` で実導入します。上記はその代わりに手動確認を残す手順です。

### 8. NVIDIA ランタイムを設定し、状態を確認する

既存の `/etc/docker/daemon.json` のバックアップと再起動影響を確認し、承認後に実行します。

```bash
sudo nvidia-ctk runtime configure --runtime=docker
sudo systemctl restart docker
sudo systemctl status docker
sudo docker info
sudo docker compose version
sudo docker buildx version
nvidia-smi
```

Docker の情報で NVIDIA ランタイムが登録されていることと、ホスト側の GPU 認識を確認します。これは GPU コンテナでの実動作確認とは異なります。コンテナを検証する場合は、ドライバと互換性のあるイメージを別途オフライン搬入してから実施してください。`docker run hello-world` 等は、イメージ未搬入の状態ではオンライン取得を試みるため、そのまま実行しないでください。
