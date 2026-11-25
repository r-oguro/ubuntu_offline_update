# NVIDIA H100 × 8台 ドライバアップグレード パッケージチェックリスト

> 注意: パッケージ名・必須性・互換性は対象構成で再検証が必要です。columbus の 590 名称が 595 への移行用である例や、提供元間の競合を[追加調査](./apt-offline-columbus-20261119/nvidia-multiple-branch-investigation.md)で確認しています。本文の更新・削除コマンドを未承認のまま実行しないでください。

**対象**: Ubuntu 24.04 LTS + NVIDIA H100 HGX/DGX 8-GPU  
**作成**: 2026-11-20

---

## 📦 リポジトリ情報（重要）

### パッケージの提供元

NVIDIA ドライバと関連パッケージの提供元は、**ドライババージョンによって異なります**：

| ドライババージョン | リポジトリ | 説明 |
|-----------------|---------|------|
| **580** | NVIDIA CUDA リポジトリ | `https://developer.download.nvidia.com/compute/cuda/repos/ubuntu2204/x86_64/` |
| **590～595** | **Ubuntu 標準（restricted）** | `http://jp.archive.ubuntu.com/ubuntu noble-updates/restricted` |
| **620+** | NVIDIA CUDA リポジトリ | `https://developer.download.nvidia.com/compute/cuda/repos/ubuntu2204/x86_64/` |

### 各バージョンでのパッケージ提供元

#### ドライバ 590～595（Ubuntu 標準リポジトリから提供）

```
ubuntu-drivers devices での表示: distro non-free ✅
リポジトリ: http://jp.archive.ubuntu.com/ubuntu noble-updates/restricted
署名: Ubuntu のキーで署名済み（追加設定不要）

提供パッケージ:
  - nvidia-driver-595
  - nvidia-driver-595-open
  - nvidia-dkms-595
  - nvidia-fabricmanager
  - libnvidia-nscq
  - nvidia-persistenced
```

#### ドライバ 580, 620+（NVIDIA CUDA リポジトリから提供）

```
ubuntu-drivers devices での表示: third-party non-free（580）/ 表示なし（620+）
リポジトリ: https://developer.download.nvidia.com/compute/cuda/repos/ubuntu2204/x86_64/
署名: NVIDIA CUDA のキーで署名済み（cuda-keyring 設定必要）

提供パッケージ:
  - nvidia-driver-580（580）
  - nvidia-driver（620+）
  - nvidia-dkms-open
  - nvidia-fabricmanager
  - libnvidia-nscq
  - nvidia-imex（620+ のみ）
```

### リポジトリ設定が必要な場合

**ドライバ 620+ の場合のみ、NVIDIA CUDA リポジトリの追加設定が必須です。**

```bash
# NVIDIA CUDA リポジトリの確認
cat /etc/apt/sources.list.d/cuda-*.list

# リポジトリが見つからない場合は、以下のコマンドで追加
wget https://developer.download.nvidia.com/compute/cuda/repos/ubuntu2404/x86_64/cuda-keyring_1.0-1_all.deb
sudo dpkg -i cuda-keyring_1.0-1_all.deb
sudo apt-get update
```

**重要**: ドライバ 590～595 は Ubuntu 標準リポジトリから提供されるため、**追加の設定は不要**です。

---

## 🎯 ドライバ選択ガイド（Ubuntu 24.04 LTS + H100 × 8台構成）

**H100 × 8台構成の場合、以下の推奨順序でドライバを選択してください：**

| ランク | ドライバ | 推奨度 | ubuntu-drivers 表示 | 説明 | インストール難易度 |
|-------|---------|-------|------------------|------|------------------|
| **1️⃣ 推奨** | **595-server-open** | ✅ **最高** | `distro non-free` ⭐ | データセンター向け。Ubuntu 標準。設定不要。H100 × 8台に最適。セキュリティサポート継続中。 | ⭐ 最も簡単 |
| 2️⃣ 代替 | 595-open | ⚠️ 高 | `distro non-free` | デスクトップ向けだがサーバーでも動作。Ubuntu 標準。設定不要。 | ⭐ 簡単 |
| 3️⃣ 参考 | 615-server-open | ⚠️ 中 | `distro non-free` | 最新版（2024年）。H100 完全対応。ubuntu-drivers で推奨。今後の参考用。 | ⭐ 簡単 |
| 4️⃣ 新版 | 615-open | ⚠️ 中 | `distro non-free` | デスクトップ向け最新版。検証が必要。 | ⭐ 簡単 |
| 5️⃣ 最新 | 620+ | ⚠️ 中 | 表示なし | 最新世代。NVIDIA CUDA リポジトリからのみ提供。設定が複雑。 | ⭐⭐ やや複雑 |
| ❌ 旧版 | 580 | ❌ 避ける | `third-party non-free` | NVIDIA CUDA リポジトリ。サポート終了間近。 | ⭐⭐ 複雑 |
| ❌ 旧版 | 560, 550等 | ❌ 避ける | `third-party non-free` | 旧世代。NVIDIA CUDA リポジトリ。 | ⭐⭐ 複雑 |

### 推奨理由：ドライバ 595-server-open を選ぶべき理由

✅ **ubuntu-drivers で「distro non-free recommended」の唯一の候補（server-open版）**  
✅ **Ubuntu 標準リポジトリから提供** - NVIDIA CUDA リポジトリ設定が不要  
✅ **データセンター向けに最適化** - H100 × 8台, HGX/DGX ノード群向け  
✅ **継続的なセキュリティサポート** - 安定性が重要な環境向け  
✅ **H100 完全対応** - Compute Capability 9.0 完全対応  
✅ **Fabric Manager 完全統合** - NVSwitch ファブリック管理に最適  
✅ **NSCQ (NVSwitch テレメトリ)** - DCGM 監視統合  

---

## ✅ 必ず導入（非交渉的）

```bash
# コマンド例
sudo apt-get update
sudo apt-get install \
  linux-headers-$(uname -r) \
  nvidia-driver \
  nvidia-dkms-open \
  nvidia-fabricmanager
```

| パッケージ | 説明 | 備考 |
|---------|------|------|
| `linux-headers-$(uname -r)` | カーネルヘッダ | DKMS ビルド前に必須。導入前に確認・インストール |
| `nvidia-driver` | GPU ドライバ（ユーザ空間） | ブランチ 580 まではバージョン番号付き（例: `nvidia-driver-580`）。590 以降では両形式対応（`nvidia-driver` または `nvidia-driver-590-open` など） |
| `nvidia-dkms-open` | DKMS (カーネルモジュール) | proprietary 版は廃止。open 版のみ |
| `nvidia-fabricmanager` | NVLink Fabric Manager | **H100 × 8 GPU では必須** |

---

## 🔧 強く推奨（データセンター環境向け）

```bash
sudo apt-get install \
  nvidia-persistenced \
  libnvidia-nscq \
  libnvsdm \
  nvidia-imex
```

| パッケージ | 説明 | ドライバ 620+ 専用 | 備考 |
|---------|------|----------------|------|
| `nvidia-persistenced` | Persistence Daemon | 該当なし | GPU状態保持。複数ジョブ環境で有効 |
| `libnvidia-nscq` | NVSwitch テレメトリ | ✅ 推奨 | Fabric Manager 付属。DCGM 監視用 |
| `libnvsdm` | System Device Management | ✅ 推奨 | Fabric Manager 付属 |
| `nvidia-imex` | IMEX (Multi-link Extension) | ✅ 必須 | ドライバ 620+ では systemd service で有効化要 |

**ドライバ 620+ での設定**:

```bash
# systemd 有効化が必須（620以降）
sudo systemctl enable --now nvidia-fabricmanager.service nvidia-imex.service
```

---

## 🎓 利用に応じて導入

### A. CUDA 環境（大多数）

```bash
sudo apt-get install \
  cuda-runtime \
  cuda-libraries \
  cuda-toolkit  # 開発環境のみ
```

| パッケージ | 説明 | 開発環境 | 本番環境 | 注記 |
|---------|------|--------|--------|------|
| `cuda-runtime` | CUDA 実行時 ライブラリ | ✅ 必要 | ✅ 必要 | ドライバ 12.0 以上と互換 |
| `cuda-libraries` | cuBLAS, cuFFT 等ライブラリ | ✅ 推奨 | ✅ 推奨 | GPU計算アプリが依存 |
| `cuda-toolkit` | nvcc コンパイラ・ツール | ✅ 必要 | ❌ 不要 | 開発環境のみ |

### B. 分散学習・HPC（複数 GPU・複数ノード）

```bash
sudo apt-get install \
  libnccl2 \
  libnccl-dev \
  libopenmpi-dev \
  libucx0
```

| パッケージ | 説明 | 条件 | 注記 |
|---------|------|------|------|
| `libnccl2` | NCCL ランタイム | Multi-GPU 通信時 | H100 対応版必須（CUDA 12.x）|
| `libnccl-dev` | NCCL 開発ヘッダ | 開発時 | libnccl2 と同一バージョン |
| `libopenmpi-dev` | OpenMPI 開発ライブラリ | HPC 計算 | NVIDIA 版推奨 |
| `libopenmpi3` | OpenMPI ランタイム | HPC 計算 | - |
| `libucx0` | UCX 通信フレームワーク | HPC 環境 | NVLink 最適化版 |
| `ucx-cuda` | UCX GPU Direct対応版 | GPU Direct RDMA | InfiniBand 環境 |

### C. GPU Direct RDMA（InfiniBand HCA 搭載時）

```bash
sudo apt-get install nvidia-peermem
# 前提: MLNX_OFED がすでにインストール済み
```

| パッケージ | 説明 | 前提条件 | 注記 |
|---------|------|--------|------|
| `nvidia-peermem` | GPU Direct RDMA | MLNX_OFED 導入済み | OFED 更新後は再ビルド必須 |

### D. GPU Direct Storage（NVMe 直結転送）

```bash
sudo apt-get install nvidia-fs
# CUDA ネットワークリポジトリからのみ
```

---

## 📋 ドライバ 595-server-open インストール手順（**推奨：H100 × 8台構成向け**）

**ドライバ 595-server-open は H100 × 8台のような大規模 GPU 構成に最適なドライバです。**

ドライバ 595-server-open は、**データセンター・HPC 環境向けのエンタープライズ グレード**のドライバで、以下の特徴があります：

- ✅ **Ubuntu 標準リポジトリから提供**（追加設定不要）
- ✅ **複数 GPU 環境に最適化**（Fabric Manager, NVSwitch 対応）
- ✅ **長期セキュリティサポート**（継続的にアップデート）
- ✅ **H100 × 8 GPU 構成の最適選択**
- ✅ **Open GPU Kernel モジュール**（-open サフィックス）

### ドライバ 595-server-open の特徴

| 項目 | 詳細 |
|-----|------|
| パッケージ名 | `nvidia-driver-595-server-open` |
| DKMS パッケージ | `nvidia-dkms-595-open` |
| Fabric Manager | `nvidia-fabricmanager`（バージョン独立） |
| リポジトリ | Ubuntu 標準（noble-updates/restricted） |
| ubuntu-drivers 表示 | `distro non-free` ✅ |
| 環境向け | **データセンター・サーバー・HPC** |
| Fabric Manager 有効化 | systemd 自動管理 |
| NSCQ（NVSwitch テレメトリ） | ✅ 推奨（`libnvidia-nscq`） |
| IMEX | 不要（590 では未実装）|
| H100対応 | ✅ 完全対応（Compute Capability 9.0） |
| 推奨環境 | H100 × 8台, HGX/DGX ノード群 |

### 事前準備（すべてのドライババージョン共通）

```bash
# 1. 現在の構成を確認・記録
uname -r                                           # カーネルバージョン確認
cat /proc/driver/nvidia/version                   # 現在のドライババージョン確認
nvidia-smi                                        # GPU 確認

# 2. インストール済みパッケージを確認
dpkg -l | grep -E 'nvidia|cuda' | sort            # 導入済みパッケージリスト

# 3. 更新可能なパッケージを確認
apt list --upgradable | grep -E 'nvidia|cuda'    # アップグレード対象確認

# 4. ubuntu-drivers での推奨確認
ubuntu-drivers devices | grep -E "595|recommended"

# 5. カーネルヘッダの確認・インストール（DKMSビルド前に必須）
sudo apt-get install linux-headers-$(uname -r)   # カーネルヘッダ導入
uname -r                                          # 導入されたヘッダを確認
dpkg -l | grep linux-headers                     # インストール確認
```

### インストール手順（ドライバ 595-server-open 推奨）

#### **方法 A: 推奨（一括更新）**

Ubuntu 標準リポジトリから直接インストールする最も安全で簡潔な方法です。**追加のリポジトリ設定は不要**です。

```bash
# 1. リポジトリ更新・インデックス更新
sudo apt-get update

# 2. ドライバ 595-server-open とツールを一括インストール
#    Ubuntu 標準リポジトリから提供されるため、追加設定は不要
sudo apt-get install -V \
  nvidia-driver-595-server-open \
  nvidia-dkms-595-open \
  nvidia-fabricmanager \
  libnvsdm \
  libnvidia-nscq \
  nvidia-persistenced \
  nvidia-utils

# 3. Fabric Manager 有効化
sudo systemctl enable --now nvidia-fabricmanager.service

# 4. カーネルヘッダをまだインストールしていない場合
sudo apt-get install linux-headers-$(uname -r)

# 5. DKMS モジュール再構築（必要に応じて）
sudo dkms build -m nvidia-595-open -v $(modinfo nvidia | grep version | awk '{print $NF}')
sudo dkms install -m nvidia-595-open -v $(modinfo nvidia | grep version | awk '{print $NF}')

# 6. システム再起動
sudo reboot

# 7. インストール確認
nvidia-smi
```

#### **方法 B: ステージングインストール（段階的）**

各パッケージを個別にインストールして、各ステップで確認したい場合：

```bash
# 1. リポジトリ更新
sudo apt-get update

# 2. Linux カーネルヘッダインストール
sudo apt-get install -V linux-headers-$(uname -r)
# 確認
dpkg -l | grep linux-headers

# 3. NVIDIA ドライバ本体インストール
sudo apt-get install -V nvidia-driver-595-server-open
# 確認
dpkg -l | grep nvidia-driver-595-server-open

# 4. NVIDIA DKMS インストール
sudo apt-get install -V nvidia-dkms-595-open
# 確認
dpkg -l | grep nvidia-dkms-595-open

# 5. Fabric Manager インストール（H100 × 8台では必須）
sudo apt-get install -V nvidia-fabricmanager
# 確認
dpkg -l | grep nvidia-fabricmanager

# 6. System Device Management インストール（推奨）
sudo apt-get install -V libnvsdm
# 確認
dpkg -l | grep libnvsdm

# 7. NVSwitch テレメトリインストール
sudo apt-get install -V libnvidia-nscq
# 確認
dpkg -l | grep libnvidia-nscq

# 8. NVIDIA ユーティリティー インストール（nvidia-smi 等）
sudo apt-get install -V nvidia-utils
# 確認
dpkg -l | grep nvidia-utils

# 9. Persistence Daemon インストール（推奨）
sudo apt-get install -V nvidia-persistenced
# 確認
dpkg -l | grep nvidia-persistenced

# 10. Fabric Manager 有効化
sudo systemctl enable --now nvidia-fabricmanager.service
systemctl status nvidia-fabricmanager.service

# 11. システム再起動
sudo reboot

# 12. インストール確認
nvidia-smi
```

#### **方法 C: オフラインインストール**

インターネット接続がない環境や、パッケージをあらかじめダウンロードしておきたい場合：

**前提条件:**
- 両マシンに `apt-offline` を事前に導入（または[スクリプト](../offline_update_manual/download_deb_apt-offline.sh)で準備）
- 両マシンの Ubuntu リリース・アーキテクチャを統一
- 対象マシンのリポジトリインデックスを最新化

**重要:** apt-offline でのエラー防止のため、以下の**5つのパッケージのみ**を指定して .ulist を生成してください。nvidia-persistenced と nvidia-utils はインストール後に別途追加してください。

```bash
# [対象マシン] 1. パッケージ取得要求を生成

# シェル変数としてパッケージリストを定義（重複避止）
packages=(
  "linux-headers-$(uname -r)"
  nvidia-driver-595-server-open
  nvidia-fabricmanager
  libnvsdm
  libnvidia-nscq
)

# .ulist ファイル生成（重複排除して実行）
sudo apt-offline set ./ulist/nvidia-595-server-open.ulist \
  --install-packages "${packages[@]}"

# 2. .ulist ファイルを USB/ネットワーク経由でダウンロードマシンへ転送
# 例) scp ./ulist/nvidia-595-server-open.ulist user@download-host:/tmp/
```

```bash
# [ダウンロードマシン] インターネット接続マシンで実施

# 3. パッケージとシグネチャをダウンロード
sudo apt-offline get --bundle /tmp/nvidia-595-server-open-bundle.zip \
  /tmp/nvidia-595-server-open.ulist

# 4. バンドル（.zip）を USB/ネットワーク経由で対象マシンへ転送
# 例) scp /tmp/nvidia-595-server-open-bundle.zip user@target-host:/tmp/
```

```bash
# [対象マシン] バンドルを受け取ったら

# 5. バンドルのデータを APT に取り込む
sudo apt-offline install /tmp/nvidia-595-server-open-bundle.zip

# 6. パッケージをインストール（シミュレーション確認）
packages=(
  "linux-headers-$(uname -r)"
  nvidia-driver-595-server-open
  nvidia-fabricmanager
  libnvsdm
  libnvidia-nscq
)

sudo apt-get install -s -V "${packages[@]}"

# 7. 実際にインストール
sudo apt-get install -V "${packages[@]}"

# 8. 追加の推奨パッケージをインストール（オプション）
#    apt-offline で問題が生じた場合、このステップをスキップ可能
sudo apt-get install -V nvidia-persistenced nvidia-utils

# 9. Fabric Manager 有効化
sudo systemctl enable --now nvidia-fabricmanager.service
systemctl status nvidia-fabricmanager.service

# 10. システム再起動
sudo reboot

# 11. インストール確認
nvidia-smi
```

```bash
# 8. Fabric Manager 有効化
sudo systemctl enable --now nvidia-fabricmanager.service

# 9. システム再起動
sudo reboot

# 10. インストール確認
nvidia-smi
```

シミュレーションは `.deb` がすべてキャッシュに存在することを保証しません。実際の導入時に不足が報告された場合は、対象マシンの状態と索引を確認して取得要求からやり直してください。

### インストール後の Fabric Manager 設定（ドライバ 595-server-open）

Fabric Manager は H100 × 8台構成で複数 GPU を統合し、NVSwitch ファブリックを管理するために**必須**です。

```bash
# 1. Fabric Manager が起動しているか確認
sudo systemctl status nvidia-fabricmanager.service

# 出力例（Active）:
# ● nvidia-fabricmanager.service - NVIDIA Fabric Manager Service
#      Loaded: loaded
#      Active: active (running)

# 2. GPU トポロジーの確認（Fabric Manager が認識しているかを検証）
nvidia-smi topo -m
# 出力例で複数 H100 GPU が表示されることを確認

# 3. NVSwitch ファブリックの確認
nvidia-smi nvlink --status

# 4. ログの確認
sudo journalctl -u nvidia-fabricmanager.service -n 50

# トラブルシューティング
# もし Fabric Manager が起動しない場合
sudo systemctl restart nvidia-fabricmanager.service
sudo systemctl status nvidia-fabricmanager.service

# もしエラーが表示される場合、ドライバの再構築が必要な場合があります
sudo dkms build -m nvidia-595-open -v $(modinfo nvidia | grep version | awk '{print $NF}')
sudo systemctl restart nvidia-fabricmanager.service
```

### DCGM (Data Center GPU Manager) との統合

NSCQ パッケージはDCGM による NVSwitch テレメトリ監視を有効にします：

```bash
# DCGM のインストール（別途必要な場合）
sudo apt-get install -V nvidia-datacenter-gpu-manager

# DCGM デーモン確認
sudo systemctl status nvidia-dcgm.service

# NVSwitch テレメトリ確認（DCGM が NSCQ データを収集）
dcgmi topo -v

# H100 × 8台構成でテレメトリが正常に収集されることを確認
dcgmi dmon -c 1  # 1 回スナップショット出力
```

### 再起動と検証（ドライバ 595-server-open）

```bash
# 1. 再起動前の確認
nvidia-smi  # 新しいドライバで認識されることを確認

# 2. 再起動
sudo reboot

# 再起動後

# 3. ドライバのバージョン確認
nvidia-smi  # Version: 595.xx.xx が表示されることを確認

# 4. GPU 全台の確認
nvidia-smi  # 8 個の GPU すべてが認識されることを確認

# 5. Fabric Manager の確認
sudo systemctl status nvidia-fabricmanager.service

# 6. NVSwitch トポロジーの確認
nvidia-smi topo -m

# 7. DKMS モジュール確認
dkms status | grep nvidia

# 出力例
# nvidia/595.52.06-open, 6.8.0-1017-generic, x86_64: installed

# トラブルシューティング
# もしドライバが認識されない場合
# → インストール時のエラーログを確認
dmesg | grep -E "nvidia|NVIDIA" | tail -20

# DKMS が失敗している場合
# → ビルドログを確認
dkms status
# 状態が "unbuilt" の場合
sudo dkms build -m nvidia-595-open -v <バージョン>
sudo dkms install -m nvidia-595-open -v <バージョン>
```

---

## 📋 ドライバ 580 インストール手順（従来形式）

ドライバ 580 は**ブランチ番号を含む最後のドライバ世代**です。ドライバ 590 以降では両形式（ブランチ付き・ブランチなし）がサポートされます。  
Fabric Manager も `cuda-drivers-fabricmanager-580` など従来形式が使われます。

### ドライバ 580 の特徴

| 項目 | 詳細 |
|-----|------|
| パッケージ名 | `nvidia-driver-580`（ブランチ番号付き） |
| DKMS パッケージ | `nvidia-dkms-580-open`（ブランチ番号付き） |
| Fabric Manager | `cuda-drivers-fabricmanager-580`（ブランチ番号付き） |
| proprietary DKMS | `nvidia-dkms-580`（open推奨、proprietary廃止予定） |
| Fabric Manager 有効化 | 自動または管理者設定 |
| NSCQ（NVSwitch テレメトリ） | ✅ サポート（`libnvidia-nscq`）- H100 環境では推奨 |
| IMEX | 不要（590で初出、620で必須） |
| H100対応 | ✅ 完全対応（Compute Capability 9.0） |

### 事前準備（すべてのドライババージョン共通）

```bash
# 1. 現在の構成を確認・記録
uname -r                                           # カーネルバージョン確認
cat /proc/driver/nvidia/version                   # 現在のドライババージョン確認
nvidia-smi                                        # GPU 確認

# 2. インストール済みパッケージを確認
dpkg -l | grep -E 'nvidia|cuda' | sort            # 導入済みパッケージリスト

# 3. 更新可能なパッケージを確認
apt list --upgradable | grep -E 'nvidia|cuda'    # アップグレード対象確認

# 4. ドライバ 580 がすでにインストール済みかを確認
dpkg -l | grep nvidia-driver-580                 # ドライバ 580 確認

# 5. カーネルヘッダの確認・インストール（DKMSビルド前に必須）
sudo apt-get install linux-headers-$(uname -r)   # カーネルヘッダ導入
uname -r                                          # 導入されたヘッダを確認
dpkg -l | grep linux-headers                     # インストール確認
```

### インストール手順（ドライバ 580 推奨）

#### **方法 A: 推奨（一括更新）**

NVIDIA リポジトリが設定済みの場合、最も安全で簡潔な方法です。

```bash
# 1. リポジトリ更新・インデックス更新
sudo apt-get update

# 2. ドライバ 580 とツールを一括インストール
#    apt-get が自動的に依存関係を解決します
#    ブランチ固定が必要な場合は事前に設定
sudo apt-get install -V \
  nvidia-driver-580 \
  nvidia-dkms-580-open \
  cuda-drivers-fabricmanager-580 \
  nvidia-persistenced \
  libnvidia-nscq
```

**特徴**:
- ブランチ番号を明示的に指定（580）
- 依存パッケージが自動解決される
- `cuda-drivers-fabricmanager-580` で Fabric Manager も一括導入
- `nvidia-compute-utils-580`, `nvidia-utils-580` は自動的に引き込まれる

#### **方法 B: 段階的インストール（詳細確認向け）**

各ステップの動作を確認しながら進める場合に使用します。

```bash
# ステップ 1: リポジトリ更新
sudo apt-get update

# ステップ 2: ドライバのユーザ空間部分
sudo apt-get install -V nvidia-driver-580

# ステップ 3: DKMS（カーネルモジュール）open版推奨
sudo apt-get install -V nvidia-dkms-580-open

# ステップ 4: Fabric Manager（H100 × 8 GPU 必須）
sudo apt-get install -V cuda-drivers-fabricmanager-580

# ステップ 5: Persistence Daemon（推奨）
sudo apt-get install -V nvidia-persistenced

# ステップ 6: NVSwitch テレメトリ（推奨：DCGM 監視用）
sudo apt-get install -V libnvidia-nscq

# ステップ 7: 再起動前にパッケージ確認
dpkg -l | grep nvidia-driver-580
dpkg -l | grep cuda-drivers-fabricmanager-580
dpkg -l | grep libnvidia-nscq

# ステップ 8: 再起動
sudo reboot
```

**各ステップの検証（再起動前）**:

```bash
# ステップ 2 後（ドライババージョン確認）
nvidia-smi --query-gpu=driver_version --format=csv,noheader

# ステップ 3 後（DKMS ビルドの確認）
dkms status | grep nvidia-dkms-580

# ステップ 4 後（Fabric Manager パッケージ確認）
dpkg -l | grep cuda-drivers-fabricmanager

# ステップ 6 後（NSCQ パッケージ確認）
dpkg -l | grep libnvidia-nscq
```

#### **方法 C: オフライン環境向け（`apt-offline` 使用時）**

上記の「方法 C: オフラインインストール」と同様に、対象マシンで `apt-offline set --install-packages` に承認済みのパッケージを指定し、接続端末でバンドルを取得します。対象マシンで `apt-offline install` によりバンドルを取り込んだ後、同じパッケージを `apt-get --no-download install` で導入します。変更内容を事前にシミュレーションしてください。

```bash
# 取得要求・インストール時の対象パッケージ候補
# （必須）
#   - linux-headers-X.X.X-X-generic
#   - nvidia-driver-580
#   - nvidia-dkms-580-open
#   - cuda-drivers-fabricmanager-580
#
# （推奨）
#   - nvidia-persistenced
#   - libnvidia-nscq
#   - nvidia-compute-utils-580（自動依存）
#   - nvidia-utils-580（自動依存）
```

### インストール後の Fabric Manager 設定（ドライバ 580）

Fabric Manager の有効化状態を確認します。

```bash
# 1. Fabric Manager サービスの確認
systemctl list-unit-files | grep fabric
# 出力例:
# nvidia-fabricmanager.service              enabled         enabled

# 2. 有効化されていない場合は、手動で有効化（オプション）
sudo systemctl enable nvidia-fabricmanager

# 3. サービス起動
sudo systemctl start nvidia-fabricmanager

# 4. 状態確認
systemctl status nvidia-fabricmanager

# 5. GPU Fabric 状態確認
nvidia-smi -q -i 0 | grep -i -A2 Fabric
# 期待される出力:
#     Fabric State : Completed
#     Fabric Status : Success
```

### 再起動と検証（ドライバ 580）

```bash
# 再起動（必須：カーネルモジュール新版を読み込むため）
sudo reboot

# 再起動後の確認
# 1. ドライババージョン確認
cat /proc/driver/nvidia/version
# 出力例:
# NVRM version: NVIDIA UNIX x86_64 Kernel Driver Version 580.xx
# GCC version:  ...

# 2. GPU 状態確認
nvidia-smi

# 3. Fabric Manager 状態確認（重要）
nvidia-smi -q -i 0 | grep -i -A2 Fabric
# 期待: State: Completed, Status: Success

# 4. サービス状態確認
systemctl is-active nvidia-fabricmanager
systemctl is-active nvidia-persistenced

# 5. DKMS モジュール確認
dkms status
# 出力例:
# nvidia-dkms-580/580.x, 6.x.x-xx-generic, x86_64: installed

# 6. GPU トポロジ確認
nvidia-smi topo -m
```

### CUDA / NCCL の追加インストール（オプション）

ドライバのみの更新後、CUDA 環境を使用する場合は以下を実行します。

```bash
# CUDA ランタイム・ライブラリの追加
sudo apt-get install -V \
  cuda-runtime-11.8 \
  cuda-libraries-11.8

# または最新の CUDA 12.x（推奨）
sudo apt-get install -V \
  cuda-runtime-12.1 \
  cuda-libraries-12.1

# 分散学習環境の場合
sudo apt-get install -V \
  libnccl2 \
  libnccl-dev \
  libopenmpi-dev

# インストール確認
dpkg -l | grep -E 'cuda-|nccl'
```

---

## 📋 ドライバ 590 インストール手順（新形式）

ドライバ 590 以降では、**ブランチ付き形式（`nvidia-driver-590-open` など）とブランチなし形式（`nvidia-driver`）の両方がサポート**されます。  
Fabric Manager の導入方法はドライバ 620+ とは異なります。

### ドライバ 590～619 の特徴

| 項目 | 詳細 |
|-----|------|
| パッケージ名 | `nvidia-driver`（ブランチなし形式）または `nvidia-driver-590-open` など（ブランチ付き形式） |
| DKMS パッケージ | `nvidia-dkms-open`（proprietary 廃止） |
| Fabric Manager | `nvidia-fabricmanager` / `cuda-drivers-fabricmanager` 両方対応 |
| Fabric Manager 有効化 | 自動または管理者設定 |
| NSCQ（NVSwitch テレメトリ） | ✅ サポート（`libnvidia-nscq`）- H100 環境では推奨 |
| IMEX | 不要（620+ で初出） |
| systemd 手動設定 | 不要（自動検出） |

### 事前準備（すべてのドライババージョン共通）

#### ⚠️ 前提条件：NVIDIA リポジトリの設定

**ドライバ 590～595 の場合、NVIDIA CUDA リポジトリの設定は不要です。**

ドライバ 590～595 は Ubuntu 標準リポジトリ（`noble-updates/restricted`）から提供されるため、特別な設定は必要ありません。

```bash
# 確認：Ubuntu 標準リポジトリでドライバが見つかることを確認
apt-cache policy nvidia-driver-595

# 出力例（NVIDIA CUDA リポジトリではなく Ubuntu から提供）：
#    595.99.02-0ubuntu0.24.04.1 500
#       500 http://jp.archive.ubuntu.com/ubuntu noble-updates/restricted amd64 Packages
```

#### システム準備コマンド

```bash
# 1. 現在の構成を確認・記録
uname -r                                           # カーネルバージョン確認
cat /proc/driver/nvidia/version                   # 現在のドライババージョン確認
nvidia-smi                                        # GPU 確認

# 2. インストール済みパッケージを確認
dpkg -l | grep -E 'nvidia|cuda' | sort            # 導入済みパッケージリスト

# 3. 更新可能なパッケージを確認
apt list --upgradable | grep -E 'nvidia|cuda'    # アップグレード対象確認

# 4. カーネルヘッダの確認・インストール（DKMSビルド前に必須）
sudo apt-get install linux-headers-$(uname -r)   # カーネルヘッダ導入
uname -r                                          # 導入されたヘッダを確認
dpkg -l | grep linux-headers                     # インストール確認
```

### インストール手順（ドライバ 590～619 推奨）

#### **方法 A: 推奨（一括更新）**

NVIDIA リポジトリが設定済みの場合、最も安全で簡潔な方法です。

```bash
# 1. リポジトリ更新・インデックス更新
sudo apt-get update

# 2. ドライバと関連ツールを一括インストール
#    この方法では apt-get が自動的に依存関係を解決します
sudo apt-get dist-upgrade

# または、より明示的に：
sudo apt-get install -V \
  nvidia-driver \
  nvidia-dkms-open \
  nvidia-fabricmanager \
  nvidia-persistenced \
  libnvidia-nscq
```

**特徴**:
- 依存パッケージが自動解決される
- `linux-headers` が必要な場合は自動でインストールされる
- `nvidia-compute-utils`, `nvidia-utils` は自動的に引き込まれる

#### **方法 B: 段階的インストール（慎重な環境向け）**

各ステップの動作を確認しながら進める場合に使用します。

```bash
# ステップ 1: リポジトリ更新
sudo apt-get update

# ステップ 2: ドライバのユーザ空間部分
sudo apt-get install -V nvidia-driver

# ステップ 3: DKMS（カーネルモジュール）
sudo apt-get install -V nvidia-dkms-open

# ステップ 4: Fabric Manager（H100 × 8 GPU 必須）
#    ドライバ 590～619 では次の 2 つのどちらか：
#    推奨（新しい形式）:
sudo apt-get install -V nvidia-fabricmanager
#    または従来形式:
# sudo apt-get install -V cuda-drivers-fabricmanager-<branch>

# ステップ 5: Persistence Daemon（推奨）
sudo apt-get install -V nvidia-persistenced

# ステップ 6: NVSwitch テレメトリ（推奨：DCGM 監視用）
sudo apt-get install -V libnvidia-nscq

# ステップ 7: 再起動
sudo reboot
```

**各ステップの検証（再起動前）**:

```bash
# ステップ 2 後
nvidia-smi --query-gpu=driver_version --format=csv,noheader

# ステップ 3 後（DKMS ビルドの確認）
dkms status | grep nvidia

# ステップ 4 後（Fabric Manager パッケージ確認）
dpkg -l | grep nvidia-fabricmanager

# ステップ 6 後（NSCQ パッケージ確認）
dpkg -l | grep libnvidia-nscq
```

#### **方法 C: オフライン環境向け（`apt-offline` 使用時）**

上記の「方法 C: オフラインインストール」と同様に、対象マシンで `apt-offline set --install-packages` に承認済みのパッケージを指定し、接続端末でバンドルを取得します。対象マシンで `apt-offline install` によりバンドルを取り込んだ後、同じパッケージを `apt-get --no-download install` で導入します。変更内容を事前にシミュレーションしてください。

```bash
# 取得要求・インストール時の対象パッケージ候補
# （必須）
#   - linux-headers-X.X.X-X-generic
#   - nvidia-driver
#   - nvidia-dkms-open
#   - nvidia-fabricmanager
#
# （推奨）
#   - nvidia-persistenced
#   - libnvidia-nscq
#   - nvidia-compute-utils（自動依存）
#   - nvidia-utils（自動依存）
```

### インストール後の Fabric Manager 設定（ドライバ 590～619）

Fabric Manager の有効化状態を確認します。

```bash
# 1. Fabric Manager サービスの確認
systemctl list-unit-files | grep fabric
# 出力例:
# nvidia-fabricmanager.service              enabled         enabled

# 2. 有効化されていない場合は、手動で有効化（オプション）
sudo systemctl enable nvidia-fabricmanager

# 3. サービス起動
sudo systemctl start nvidia-fabricmanager

# 4. 状態確認
systemctl status nvidia-fabricmanager

# 5. GPU Fabric 状態確認
nvidia-smi -q -i 0 | grep -i -A2 Fabric
# 期待される出力:
#     Fabric State : Completed
#     Fabric Status : Success
```

**ドライバ 620+ との違い**:
- ドライバ 590～619 では `nvidia-imex` サービスが**不要**
- Fabric Manager の有効化は自動的または簡単な手動設定
- ドライバ 620+ では `nvidia-imex` と `libnvsdm` の明示的な有効化が必須

### 再起動と検証（ドライバ 590～619）

```bash
# 再起動（必須：カーネルモジュール新版を読み込むため）
sudo reboot

# 再起動後の確認
# 1. ドライババージョン確認
cat /proc/driver/nvidia/version
# 出力例:
# NVRM version: NVIDIA UNIX x86_64 Kernel Driver Version 590.xx
# GCC version:  ...

# 2. GPU 状態確認
nvidia-smi

# 3. Fabric Manager 状態確認（重要）
nvidia-smi -q -i 0 | grep -i -A2 Fabric
# 期待: State: Completed, Status: Success

# 4. サービス状態確認
systemctl is-active nvidia-fabricmanager
systemctl is-active nvidia-persistenced

# 5. DKMS モジュール確認
dkms status
# 出力例:
# nvidia-open/590.x, 6.x.x-xx-generic, x86_64: installed

# 6. GPU トポロジ確認
nvidia-smi topo -m
```

### CUDA / NCCL の追加インストール（オプション）

ドライバのみの更新後、CUDA 環境を使用する場合は以下を実行します。

```bash
# CUDA ランタイム・ライブラリの追加
sudo apt-get install -V \
  cuda-runtime \
  cuda-libraries

# 分散学習環境の場合
sudo apt-get install -V \
  libnccl2 \
  libnccl-dev \
  libopenmpi-dev

# インストール確認
dpkg -l | grep -E 'cuda-|nccl'
```

---

## 📋 ドライバ 615-server-open インストール手順（参考：最新版）

**ドライバ 615-server-open について:**
- **位置づけ**: 595-server-open より新しい最新版（2024年リリース）
- **推奨度**: 参考用（現在は 595-server-open を推奨継続）
- **特徴**: 595-server-open と同じ構造（ubuntu-drivers で推奨）
- **用途**: 新しいドライバを試験導入したい場合、将来への参考

### ドライバ 615-server-open の特徴

| 項目 | 詳細 |
|-----|------|
| パッケージ名 | `nvidia-driver-615-server-open` |
| DKMS パッケージ | `nvidia-dkms-615-open` |
| Fabric Manager | `nvidia-fabricmanager` - 完全対応 |
| NSCQ（NVSwitch テレメトリ） | ✅ サポート（`libnvidia-nscq`）|
| リポジトリ | Ubuntu 標準（`noble-updates/restricted`） |
| H100対応 | ✅ 完全対応 |
| サポート終了 | 2026年（595-server-open と同等） |

### インストール参考コマンド

**すべての方法（A、B、C）は 595-server-open と同一です。以下のコマンドで `595` を `615` に置き換えて実行してください：**

```bash
# 方法 A（一括インストール）
sudo apt-get update
sudo apt-get install -V \
  nvidia-driver-615-server-open \
  nvidia-dkms-615-open \
  nvidia-fabricmanager \
  libnvsdm \
  libnvidia-nscq \
  nvidia-persistenced \
  nvidia-utils

# Fabric Manager 有効化
sudo systemctl enable --now nvidia-fabricmanager.service

# 再起動
sudo reboot

# インストール確認
nvidia-smi
```

**方法 B、C についても同様に `595` → `615` に置き換えてください。**

### オフラインインストール用スクリプト

オフラインでの .ulist 生成には以下のスクリプトを使用してください：

```bash
# [対象マシン] スクリプト実行
bash ./offline_update_manual/get_ulist_nvidia-driver-615-server-open.sh

# 以降の流れは 595-server-open の方法 C と同一
```

---

## 📋 ドライバ 620+ インストール手順（新独立形式）

ドライバ 620 以降では、**Fabric Manager が独立してバージョン管理**され、追加の IMEX サービスが導入されます。

### ドライバ 620+ の特徴

| 項目 | 詳細 |
|-----|------|
| パッケージ名 | `nvidia-driver`（ブランチなし形式） |
| DKMS パッケージ | `nvidia-dkms-open` |
| Fabric Manager | `nvidia-fabricmanager`（独立・新形式） |
| 新パッケージ | `libnvidia-nscq`, `libnvsdm`, `nvidia-imex` |
| systemd 有効化 | **手動設定が必須** |
| 旧パッケージ | `cuda-drivers-fabricmanager-*` は廃止 |

### インストール手順（ドライバ 620+ 推奨）

#### **事前準備（620+ 共通）**

#### ⚠️ 前提条件：NVIDIA リポジトリの設定

ドライバ 620+ をインストールする前に、**NVIDIA CUDA リポジトリが設定されていること** を確認してください：

```bash
# NVIDIA リポジトリの確認
cat /etc/apt/sources.list.d/cuda-*.list

# リポジトリが見つからない場合は、以下のコマンドで追加（CUDA Toolkit インストール時に実施される通常）
# Ubuntu 24.04 (Noble) の場合：
# wget https://developer.download.nvidia.com/compute/cuda/repos/ubuntu2404/x86_64/cuda-keyring_1.0-1_all.deb
# sudo dpkg -i cuda-keyring_1.0-1_all.deb
# sudo apt-get update
```

#### システム準備コマンド

```bash
# 1. 現在の構成確認
uname -r
cat /proc/driver/nvidia/version
nvidia-smi
dpkg -l | grep nvidia | sort

# 2. カーネルヘッダ確認・インストール
sudo apt-get install linux-headers-$(uname -r)
```

#### **一括インストール（推奨）**

```bash
# 1. リポジトリ更新
sudo apt-get update

# 2. ドライバと関連パッケージを一括インストール
sudo apt-get dist-upgrade

# または明示的に：
sudo apt-get install -V \
  nvidia-driver \
  nvidia-dkms-open \
  nvidia-fabricmanager \
  libnvidia-nscq \
  libnvsdm \
  nvidia-imex \
  nvidia-persistenced
```

#### **段階的インストール（詳細確認向け）**

```bash
# ステップ 1: ドライバのユーザ空間
sudo apt-get install -V nvidia-driver

# ステップ 2: DKMS
sudo apt-get install -V nvidia-dkms-open

# ステップ 3: Fabric Manager 関連（620+ では必須パッケージ）
sudo apt-get install -V \
  nvidia-fabricmanager \
  libnvidia-nscq \
  libnvsdm \
  nvidia-imex

# ステップ 4: Persistence Daemon
sudo apt-get install -V nvidia-persistenced

# ステップ 5: 再起動前にサービス確認
systemctl list-unit-files | grep -E 'nvidia|imex'

# ステップ 6: 再起動
sudo reboot
```

### 再起動後の systemd 有効化（ドライバ 620+ 必須）

ドライバ 620 以降では、**FM/IMEX サービスの手動有効化が必須**です。

```bash
# 再起動後、直ちに以下を実行
sudo systemctl enable --now nvidia-fabricmanager.service nvidia-imex.service

# 有効化確認
systemctl is-enabled nvidia-fabricmanager.service
systemctl is-enabled nvidia-imex.service

# サービス状態確認
systemctl status nvidia-fabricmanager.service
systemctl status nvidia-imex.service
```

### ドライバ 620+ インストール後の検証

```bash
# 1. ドライババージョン確認
cat /proc/driver/nvidia/version
# 出力例: NVRM version: NVIDIA UNIX x86_64 Kernel Driver Version 620.xx

# 2. GPU 確認
nvidia-smi

# 3. Fabric Manager 状態確認（重要：5～10秒待つ）
sleep 5
nvidia-smi -q -i 0 | grep -i -A2 Fabric
# 期待: State: Completed, Status: Success

# 4. サービス状態確認
systemctl status nvidia-fabricmanager.service
systemctl status nvidia-imex.service
systemctl status nvidia-persistenced.service

# 5. DKMS 確認
dkms status | grep nvidia

# 6. パッケージバージョン確認
dpkg -l | grep -E 'nvidia-fabricmanager|libnvidia-nscq|nvidia-imex'
```

---

## 📋 アップグレード手順（要約）

### ステップ 1: 環境確認

```bash
uname -r
cat /proc/driver/nvidia/version
nvidia-smi
dpkg -l | grep nvidia | sort
apt list --upgradable | grep nvidia
```

### ステップ 2a: 導入（ドライバ 580）

```bash
# ドライバ 580 インストール
sudo apt-get update
sudo apt-get install -V \
  nvidia-driver-580 \
  nvidia-dkms-580-open \
  cuda-drivers-fabricmanager-580 \
  nvidia-persistenced
```

### ステップ 2b: 導入（ドライバ 590～619）

```bash
# ドライバ 590～619 インストール
sudo apt-get update
sudo apt-get dist-upgrade

# または明示的に
sudo apt-get install -V \
  nvidia-driver \
  nvidia-dkms-open \
  nvidia-fabricmanager \
  nvidia-persistenced
```

### ステップ 2c: 導入（ドライバ 620+）

```bash
# ドライバ 620+ インストール
sudo apt-get update
sudo apt-get dist-upgrade

# または明示的に
sudo apt-get install -V \
  nvidia-driver \
  nvidia-dkms-open \
  nvidia-fabricmanager \
  nvidia-imex \
  libnvsdm \
  libnvidia-nscq \
  nvidia-persistenced
```

### ステップ 3: systemd 有効化

```bash
# ドライバ 580 / 590～619
sudo systemctl enable nvidia-fabricmanager
sudo systemctl start nvidia-fabricmanager

# ドライバ 620+ の場合（必須）
sudo systemctl enable --now nvidia-fabricmanager.service nvidia-imex.service
```

### ステップ 4: 再起動

```bash
sudo reboot
```

### ステップ 5: 検証

```bash
# 基本確認
nvidia-smi

# Fabric 状態確認（必須）
nvidia-smi -q -i 0 | grep -i -A2 Fabric
# 期待: State: Completed, Status: Success

# サービス確認
systemctl status nvidia-fabricmanager

# ドライバ 620+ の場合
systemctl status nvidia-imex

systemctl status nvidia-persistenced
```

---

## 🔍 ドライバ 580 vs 590～619 vs 620+ 比較表

| 項目 | ドライバ 580 | ドライバ 590～619 | ドライバ 620+ |
|-----|-----------|-----------------|-------------|
| **パッケージ名** | `nvidia-driver-580`（ブランチ付き） | `nvidia-driver` または `nvidia-driver-590-open` など（両形式対応） | `nvidia-driver`（ブランチなし） |
| **DKMS** | `nvidia-dkms-580-open` | `nvidia-dkms-open` | `nvidia-dkms-open` |
| **Fabric Manager** | `cuda-drivers-fabricmanager-580` | `nvidia-fabricmanager` / `cuda-drivers-fabricmanager-*` | `nvidia-fabricmanager`（独立版） |
| **NSCQ** | `libnvidia-nscq` 推奨（H100環境） | `libnvidia-nscq` 推奨（H100環境） | `libnvidia-nscq` 推奨 |
| **NVSDM** | 不要 | 不要 | `libnvsdm` 推奨 |
| **IMEX** | ❌ 不要 | ❌ 不要 | ✅ **必須** |
| **systemd 有効化** | 自動または簡単 | 自動または簡単 | **手動で enable --now 必須** |
| **推奨インストール** | `apt-get install -V nvidia-driver-580 ...` | `apt-get dist-upgrade` | `apt-get dist-upgrade` |
| **H100 対応** | ✅ 完全対応（CC 9.0） | ✅ 完全対応 | ✅ 完全対応 |

---

## 🚫 NOT必須（混同しやすい）

| パッケージ | 説明 | H100 では | 理由 |
|---------|------|---------|------|
| `nvidia-nscq` | （いまは存在しない） | - | libnvidia-nscq へ変更 |
| `linux-modules-nvidia-generic` | 署名済みモジュール | ⚠️ DKMS の代替 | DKMS推奨。署名済みは選択肢 |
| `nvidia-headless` | GUI不要版 | ⚠️ オプション | 計算専用では不要 |

---

## ⚠️ ドライバ 580 から 590・620+ への移行時の注意

### パッケージ名の変更

ドライバ 580 から新世代（590以降）へのアップグレード時、**パッケージ名が大きく変わります**：

| 項目 | ドライバ 580 | ドライバ 590+ | 対応 |
|-----|-----------|-----------|------|
| ドライバ | `nvidia-driver-580` | `nvidia-driver` | ✅ 自動削除・置換 |
| DKMS | `nvidia-dkms-580-open` | `nvidia-dkms-open` | ✅ 自動削除・置換 |
| Fabric Manager | `cuda-drivers-fabricmanager-580` | `nvidia-fabricmanager` | ⚠️ 手動削除推奨 |

**推奨手順**:
```bash
# 旧パッケージを明示的に削除
sudo apt-get remove --purge \
  nvidia-driver-580 \
  nvidia-dkms-580-open \
  cuda-drivers-fabricmanager-580 \
  nvidia-compute-utils-580 \
  nvidia-utils-580

# その後、新パッケージをインストール
sudo apt-get update
sudo apt-get install -V nvidia-driver nvidia-dkms-open \
  nvidia-fabricmanager
```

### ドライバ 580 のサポート期間

- **H100 対応**: ✅ 完全対応（Compute Capability 9.0）
- **Ubuntu 24.04 対応**: ✅ 対応
- **サポート終了時期**: NVIDIA公式スケジュール参照（通常はドライバ N-2 世代までサポート）
- **推奨**: 新規導入時はドライバ 590+ 推奨。既存環境の 580 → 590・620+ アップグレード推奨

---

## ⚙️ ドライババージョン間の移行手順

### ドライバ 580 → 590 アップグレード

ドライバ 590 では、**ブランチ付き形式（`nvidia-driver-590-open` など）とブランチなし形式（`nvidia-driver`）の両方がサポート**されます。  
Fabric Manager も新形式に移行します。

```bash
# 1. 更新前にワークロードを停止
sudo systemctl stop nvidia-fabricmanager
# [GPU 利用アプリケーションも停止]

# 2. アップグレード
sudo apt-get update
sudo apt-get install -V \
  nvidia-driver \
  nvidia-dkms-open \
  nvidia-fabricmanager \
  nvidia-persistenced

# 3. 旧ドライバとFabric Manager を削除（オプション）
#    自動的に置き換えられない場合は明示的に削除
sudo apt-get remove --purge \
  nvidia-driver-580 \
  nvidia-dkms-580-open \
  cuda-drivers-fabricmanager-580

# 4. 再起動
sudo reboot

# 5. 再起動後の確認
nvidia-smi
nvidia-smi -q -i 0 | grep -i -A2 Fabric
systemctl status nvidia-fabricmanager
```

### ドライバ 590 → 620+ アップグレード

ドライバ 620 以降では、**IMEX サービスが新規追加**され、systemd での明示的な有効化が必須になります。

```bash
# 1. 更新前にワークロードを停止
sudo systemctl stop nvidia-fabricmanager
# [GPU 利用アプリケーションも停止]

# 2. アップグレード
sudo apt-get update
sudo apt-get dist-upgrade

# 3. 新パッケージの導入確認（通常は dist-upgrade で自動）
sudo apt-get install -V nvidia-imex libnvsdm

# 4. systemd 有効化（620+ で必須）
sudo systemctl enable --now nvidia-fabricmanager.service nvidia-imex.service

# 5. 状態確認
systemctl status nvidia-fabricmanager.service
systemctl status nvidia-imex.service

# 6. 再起動
sudo reboot

# 7. 再起動後の確認
nvidia-smi -q -i 0 | grep -i -A2 Fabric
```

### ドライバ 580 → 620+ ダイレクトアップグレード

ドライバ 580 から 620+ に直接アップグレードする場合の手順（推奨: 段階的がより安全）：

```bash
# 1. ワークロード停止
sudo systemctl stop nvidia-fabricmanager
# [GPU 利用アプリケーションも停止]

# 2. ドライバ 580 関連を削除
sudo apt-get remove --purge \
  nvidia-driver-580 \
  nvidia-dkms-580-open \
  cuda-drivers-fabricmanager-580 \
  nvidia-compute-utils-580 \
  nvidia-utils-580

# 3. ドライバ 620+ 導入
sudo apt-get update
sudo apt-get install -V \
  nvidia-driver \
  nvidia-dkms-open \
  nvidia-fabricmanager \
  nvidia-imex \
  libnvsdm \
  libnvidia-nscq \
  nvidia-persistenced

# 4. systemd 有効化（620+ で必須）
sudo systemctl enable --now nvidia-fabricmanager.service nvidia-imex.service

# 5. 再起動
sudo reboot

# 6. 再起動後の確認
nvidia-smi
nvidia-smi -q -i 0 | grep -i -A2 Fabric
systemctl status nvidia-fabricmanager.service
systemctl status nvidia-imex.service
```

### ドライバ 620+ → 619 ダウングレード（緊急時）

ドライバをダウングレードする場合、IMEX サービスの削除と旧 Fabric Manager の復元が必要です。

```bash
# 1. ワークロード停止
sudo systemctl stop nvidia-fabricmanager nvidia-imex
# [GPU 利用アプリケーションも停止]

# 2. IMEX と関連ライブラリをリムーブ
sudo apt-get remove --purge \
  nvidia-imex \
  libnvsdm \
  libnvidia-nscq

# 3. FM 移行ライブラリをPurge
sudo apt-get remove --purge \
  libnvidia-fmdrv1 \
  libnvidia-imex1

# 4. ドライバをダウングレード
sudo apt-get install -V nvidia-driver=<version-number>-1

# 5. 再起動
sudo reboot

# 6. 確認
nvidia-smi
nvidia-smi -q -i 0 | grep -i -A2 Fabric
```

### ドライバ 620 → 580 ダウングレード（大幅ダウングレード）

620 より前の 580 へのダウングレード（通常は推奨されない）：

```bash
# 1. ワークロード停止
sudo systemctl stop nvidia-fabricmanager nvidia-imex
# [GPU 利用アプリケーションも停止]

# 2. ドライバ 620+ 関連をリムーブ
sudo apt-get remove --purge \
  nvidia-driver \
  nvidia-dkms-open \
  nvidia-fabricmanager \
  nvidia-imex \
  libnvsdm \
  libnvidia-nscq \
  libnvidia-fmdrv1 \
  libnvidia-imex1

# 3. ドライバ 580 を再導入
sudo apt-get update
sudo apt-get install -V \
  nvidia-driver-580 \
  nvidia-dkms-580-open \
  cuda-drivers-fabricmanager-580 \
  nvidia-persistenced

# 4. 再起動
sudo reboot

# 5. 確認
nvidia-smi
nvidia-smi -q -i 0 | grep -i -A2 Fabric
```

---

## ⚙️ ドライバ 620 → 615 ダウングレード（緊急時）

620 より前のドライバへのダウングレード（例：615）の場合：

```bash
sudo systemctl stop nvidia-fabricmanager nvidia-imex
sudo apt remove --purge \
  nvidia-fabricmanager libnvidia-nscq libnvsdm nvidia-imex

sudo apt-get install cuda-drivers-fabricmanager-<branch>
sudo apt remove --purge libnvidia-fmdrv1 libnvidia-imex1

sudo reboot
```

---

## 📋 オフライン環境チェックリスト（`apt-offline` 使用時）

### ドライバ 580 インストール用

- [ ] 必須パッケージ 4 項目をリスト化
  - `linux-headers-$(uname -r)` 確認（カーネルバージョン依存）
  - `nvidia-driver-580`
  - `nvidia-dkms-580-open`
  - `cuda-drivers-fabricmanager-580`

- [ ] 推奨パッケージを含める
  - `nvidia-persistenced`
  - `nvidia-compute-utils-580`（自動依存）
  - `nvidia-utils-580`（自動依存）

### ドライバ 590～619 インストール用

- [ ] 必須パッケージ 4 項目をリスト化
  - `linux-headers-$(uname -r)` 確認
  - `nvidia-driver`
  - `nvidia-dkms-open`
  - `nvidia-fabricmanager`

- [ ] ドライバ 590～619 推奨パッケージも含める
  - `nvidia-persistenced`
  - `libnvidia-nscq`（オプション）
  - `nvidia-compute-utils`（自動依存）
  - `nvidia-utils`（自動依存）

### ドライバ 620+ インストール用

- [ ] 必須パッケージを確保
  - `linux-headers-$(uname -r)`
  - `nvidia-driver`
  - `nvidia-dkms-open`
  - `nvidia-fabricmanager`

- [ ] ドライバ 620+ 推奨パッケージを含める
  - `nvidia-persistenced`
  - `libnvidia-nscq`
  - `libnvsdm`
  - `nvidia-imex`
  - `nvidia-compute-utils`（自動依存）
  - `nvidia-utils`（自動依存）

### 共通（すべてのドライバ）

- [ ] 利用パッケージの依存全取得
  - CUDA → `cuda-runtime`、`cuda-libraries`
  - NCCL → `libnccl2`、`libnccl-dev`（ドライバと同バージョン確認）
  - OpenMPI/UCX → 整合性確認

- [ ] 署名・チェックサム検証（`--strict-deb-check`）

- [ ] オフラインサーバ側で `apt-offline install` によりバンドルを取り込み、計画を確認した後に `apt-get --no-download install` でパッケージを導入

---

## 📞 トラブルシューティング

### 症状: Fabric State が "Completed" にならない

```bash
# 確認
nvidia-smi -q -i 0 | grep -i -A5 Fabric

# 解決（再起動推奨）
sudo systemctl restart nvidia-fabricmanager
sleep 10
nvidia-smi -q -i 0 | grep -i -A5 Fabric
```

### 症状: `cudaErrorSystemNotReady` が出る

**原因**: Fabric Manager 起動途中での CUDA 初期化

```bash
# Fabric Manager の完全起動を待つ
sleep 5
nvidia-smi -q -i 0 | grep -i Fabric
# State: Completed まで待機
```

### 症状: ドライバ更新後 GPU が認識されない

```bash
# ドライバ再読み込み（再起動推奨）
sudo nvidia-smi -r
sudo systemctl restart nvidia-fabricmanager
sleep 10
nvidia-smi
```

### 症状: ドライバ 580 → 590 アップグレード後にパッケージ不整合

```bash
# 旧ドライバパッケージが残っている可能性
dpkg -l | grep nvidia-driver-580

# 旧パッケージを明示的に削除
sudo apt-get remove --purge nvidia-driver-580 nvidia-dkms-580-open \
  cuda-drivers-fabricmanager-580

# 依存パッケージを修復
sudo apt-get install -f

# Fabric Manager 再設定
sudo systemctl enable nvidia-fabricmanager
sudo systemctl restart nvidia-fabricmanager
```

### 症状: ドライバ 590 インストール時に IMEX サービスが起動しない

```bash
# ドライバ 590 では IMEX は不要（620+ で必須）
# Fabric Manager の状態のみ確認
systemctl status nvidia-fabricmanager

# 状態が inactive の場合は有効化
sudo systemctl enable nvidia-fabricmanager
sudo systemctl start nvidia-fabricmanager
```

### 症状: ドライバ 620+ インストール後 IMEX が自動起動していない

```bash
# 620+ では IMEX は必須で、手動有効化が必須
sudo systemctl enable --now nvidia-fabricmanager.service nvidia-imex.service

# 状態確認
systemctl status nvidia-imex.service
# 状態は "active (running)" であるべき
```

---

## 📌 要点

✅ **必ず同時導入**:
- `nvidia-driver` + `nvidia-dkms-open`
- `linux-headers-$(uname -r)` （事前）
- `nvidia-fabricmanager` （H100必須）

✅ **推奨（データセンター環境）**:
- `nvidia-persistenced` 
- `libnvidia-nscq`, `libnvsdm`, `nvidia-imex` （620以降）

✅ **再起動は必須** （カーネルモジュール新版を読み込むため）

✅ **Fabric Manager は systemd で有効化**（620以降は手動設定）

---

**参照**: NVIDIA Driver Installation Guide (Ubuntu)  
**有効日**: 2026-11-20 ～ ドライバ 590 ドキュメント変更まで

---

## 📖 情報源と信頼性

本資料に記載されたコマンドおよび手順は、NVIDIA 公式ドキュメントに基づいています。

### 参照した NVIDIA 公式ドキュメント（2026-11-20 確認）

1. **Driver Installation Guide (Ubuntu)**
   - URL: https://docs.nvidia.com/datacenter/tesla/driver-installation-guide/latest/ubuntu.html
   - 内容: ドライバ導入の基本手順、パッケージ名・バージョン管理

2. **Driver Installation Guide - Recent Updates**
   - URL: https://docs.nvidia.com/datacenter/tesla/driver-installation-guide/latest/recent-updates.html
   - 内容: ドライバ 590 以降のブランチ番号廃止説明、パッケージ名変更

3. **Driver Installation Guide - Optional Components**
   - URL: https://docs.nvidia.com/datacenter/tesla/driver-installation-guide/latest/optional-components.html
   - 内容: Fabric Manager、NSCQ、IMEX、NVSwitch 説明

4. **Driver Installation Guide - Pre-installation Actions**
   - URL: https://docs.nvidia.com/datacenter/tesla/driver-installation-guide/latest/pre-installation-actions.html
   - 内容: カーネルヘッダ事前確認・インストール手順

5. **Driver Installation Guide - Post-installation Actions**
   - URL: https://docs.nvidia.com/datacenter/tesla/driver-installation-guide/latest/post-installation-actions.html
   - 内容: インストール後の検証・設定手順

6. **Fabric Manager User Guide**
   - URL: https://docs.nvidia.com/datacenter/tesla/fabric-manager-user-guide/index.html
   - 内容: Fabric Manager の役割・設定・トラブルシューティング

### 注意事項

- **ドライババージョン確認**: インストール前に、ホストの現在のドライババージョンを確認してください（`cat /proc/driver/nvidia/version`）
- **環境依存性**: CUDA Toolkit、NCCL、MPI などの他のコンポーネントとの互換性を事前に確認してください
- **テスト環境での検証**: 本番環境への適用前に、テスト環境で動作検証を実施してください
- **オフラインインストール**: `apt-offline` 使用時は、すべての依存パッケージを事前に取得してください
- **セキュアブート**: Secure Boot が有効な環境では、DKMS モジュールの署名設定が必要な場合があります

### Ubuntu 24.04 LTS への適用

本資料は **Ubuntu 24.04 LTS** での実行を前提としています。  
他のUbuntu リリースでは、パッケージ可用性やバージョン整合性が異なる場合があります。
