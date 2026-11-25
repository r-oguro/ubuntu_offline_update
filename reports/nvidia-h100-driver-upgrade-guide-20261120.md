# NVIDIA H100 × 8台構成 ドライバアップグレード調査報告書

> 注意: 本報告の「確定版」やパッケージ名・必須性は対象構成で再検証が必要です。columbus の 590 名称が 595 への移行用である例や、提供元間の競合を[追加調査](./apt-offline-columbus-20261119/nvidia-multiple-branch-investigation.md)で確認しています。本文の更新・削除コマンドを未承認のまま実行しないでください。

**作成日**: 2026年11月20日  
**対象GPU**: NVIDIA H100 80GB HBM3 × 8台（NVSwitch搭載HGX/DGX H100）  
**対象OS**: Ubuntu 24.04 LTS  
**参照**: NVIDIA公式ドライバインストールガイド、Fabric Manager ユーザーガイド

---

## 1. 必須パッケージリスト（確定版）

### 1.1 核心パッケージ（必須）

| パッケージ | 用途 | 必須性 | 説明 |
|-----------|------|-------|------|
| `nvidia-driver` | GPUドライバ（ユーザ空間） | ✅ 必須 | ドライバのメインパッケージ。ブランチ590以降は `nvidia-driver-XXX` ではなく単に `nvidia-driver` |
| `nvidia-dkms-open` | DKMS（カーネルモジュール） | ✅ 必須 | カーネル更新時にドライバを再ビルド。proprietary版は廃止済み |
| `nvidia-fabricmanager` | NVLink Fabric管理 | ✅ **必須** | H100 × 8台のNVSwitch構成では**必須**。ファブリック登録・初期化に必須 |
| `linux-headers-$(uname -r)` | カーネルヘッダ | ✅ 必須 | DKMSがカーネルモジュールをビルドするのに必須（導入前に手動で確認） |

### 1.2 推奨パッケージ

| パッケージ | 用途 | 必須性 | 説明 |
|-----------|------|-------|------|
| `nvidia-persistenced` | Persistence Daemon | ⚠️ 推奨 | GPU状態を複数CUDA間で保持。データセンター環境では標準導入。systemd presetで自動有効化 |
| `libnvidia-nscq` | NVSwitch照会・テレメトリ | ⚠️ 推奨 | Fabric Manager関連ライブラリ。DCGM監視で必要な場合がある。ドライバ620以降で導入推奨 |
| `libnvsdm` | NVIDIA System Device Management | ⚠️ 推奨 | Fabric Manager付属。620以降で単独導入推奨 |
| `nvidia-imex` | IMEX（Multi-link Extension） | ✅ 必須 | Fabric Manager関連。620以降で必須配置。systemd serviceで有効化必要 |

### 1.3 条件付き必須パッケージ

| パッケージ | 用途 | 条件 | 説明 |
|-----------|------|------|------|
| `cuda-runtime` | CUDA実行時ライブラリ | ⚠️ CUDA利用時 | 多くのGPUアプリが依存 |
| `cuda-libraries` | CUDA計算ライブラリ群 | ⚠️ CUDA利用時 | cuBLAS, cuFFT, cuSOLVER等 |
| `cuda-toolkit` | CUDA開発環境 | ⚠️ 開発時 | nvccコンパイラ等。運用環境では不要 |
| `libnccl2` | NCCL実行時 | ⚠️ 分散学習・HPC | Multi-GPU通信。H100対応版を確認必須 |
| `libnccl-dev` | NCCL開発ヘッダ | ⚠️ 開発時 | 分散学習アプリの開発 |
| `libopenmpi-dev` / `libopenmpi3` | OpenMPI | ⚠️ HPC計算 | NVIDIA版推奨。複数ノード間MPI通信 |
| `libucx0` / `ucx-cuda` | 高性能通信フレームワーク | ⚠️ HPC環境 | NVLink最適化版。GPU Direct RDMA対応 |
| `nvidia-peermem` | GPU Direct RDMA | ⚠️ InfiniBandHCA利用時 | MLNX_OFED導入後に再ビルド必要 |

---

## 2. パッケージ詳細説明

### 2.1 nvidia-driver と nvidia-dkms-open の関係

**パッケージ形式の変化**（ドライバ590以降）:

- **ドライバ 590 では両形式がサポート**: 
  - ブランチ付き形式: `nvidia-driver-590`, `nvidia-driver-590-open`, `nvidia-dkms-590-open` など
  - ブランチなし形式: `nvidia-driver`, `nvidia-dkms-open`
  - 最新版を追従する場合はブランチなし形式、バージョン固定が必要な場合はブランチ付き形式を使用
  
- **ドライバ 620 以降で廃止予定**:
  - ドライバ 620+ では、ブランチなし形式（`nvidia-driver`）が標準になる可能性がある
  
- **メタパッケージ構成**:
  - `nvidia-driver`（ブランチなし）はメタパッケージ
  - 実体は `nvidia-driver`（ユーザ空間）+ `nvidia-dkms-open`（カーネルモジュール）
  
- **バージョン固定方法**:
  ```bash
  nvidia-driver-pinning-<branch>
  # または
  nvidia-driver-pinning-<version>
  ```
  ドライバ導入前に設定することが推奨される

- **ヘッドレス構成**（計算専用サーバー）:
  ```bash
  apt -V install libnvidia-compute nvidia-dkms-open
  ```

- **DKMSビルド要件**:
  - カーネルヘッダが必須：`linux-headers-$(uname -r)`
  - 導入前に手動確認・インストール推奨

### 2.2 nvidia-fabricmanager（必須 - H100構成）

**H100でなぜ必須か**:

H100はNVSwitch第3世代搭載で、自律リンク初期化（ALI）によるリンクトレーニングはFabric Managerなしで行われますが、**GPU がNVLink ファブリックに登録されないと、NVLink P2P通信が使えません**。

Fabric ManagerはこのGPU登録と初期化を行うため、**複数GPU環境では必須**です。

**役割**（Fabric Manager User Guide）:

1. NVSwitchメモリファブリック構成 → 全GPU を1つのファブリックに統合
2. NVLink/NVSwitchのエラー監視
3. ドライバと連携したGPU初期化

**インストール方法の変更**（ドライババージョンによる）:

| ドライババージョン | インストールコマンド |
|-----------------|------------------|
| 615以前 | `apt-get install cuda-drivers-fabricmanager-<branch>` |
| 620以降 | `apt install -V nvidia-fabricmanager libnvidia-nscq libnvsdm nvidia-imex` |

**ドライバ620以降での特記事項**:

- Fabric Managerが独立してバージョン管理
- `nvidia-fabricmanager` は `nvidia-fabricmanager-direct` への移行用パッケージ
- `libnvidia-fmdrv1` はドライバ側で提供
- **systemd有効化が必須**:
  ```bash
  systemctl enable --now nvidia-fabricmanager.service nvidia-imex.service
  ```

**動作確認方法**:

```bash
nvidia-smi -q -i 0 | grep -i -A2 Fabric
# 期待される出力: "State: Completed", "Status: Success"
```

**注意点**:

- DGXプリセット版はプリインストール済み・自動有効化
- HGXユーザーは手動で導入・有効化が必須
- FM起動前のCUDA初期化は `cudaErrorSystemNotReady` になる
- FM停止中の再起動では全GPUのリセット処理が必要

### 2.3 nvidia-persistenced（推奨）

- **必須**: いいえ（ただしデータセンター環境では標準導入）
- **用途**: GPU状態をCUDAジョブ間で保持、起動時間短縮
- **特徴**: NVIDIA推奨（従来のpersistence modeより推奨）
- **自動有効化**: ドライバパッケージの systemd preset により自動的に有効化
- **電力**: わずかに増加（運用環境では無視できる）
- **H100推奨度**: ✅ 推奨（複数ジョブの高速切り替え）

### 2.4 nvidia-nscq（`libnvidia-nscq`）

- **必須**: いいえ（ただしFabric Manager付属で推奨）
- **用途**: DCGM のNVSwitch監視でテレメトリ利用
- **導入**: ドライバ620以降では Fabric Manager とともに導入推奨
- **公式ドキュメント**: 機能詳細は公開文書に限定的
- **推奨度**: ⚠️ Fabric Manager導入時に同時導入を推奨

### 2.5 NCCL（`libnccl2`, `libnccl-dev`）

**必須条件**:
- 分散学習（複数GPU・複数ノード）
- MPI+NCCL並列計算
- GPU間通信が必要なアプリケーション

**Ubuntu での導入**:

```bash
libnccl2                  # ランタイム
libnccl-dev               # ビルド用ヘッダ
```

**注意**:

- **ドライバとの同一バージョン確保が必須**
- ネットワークリポジトリからの導入時はCUDAも更新される可能性
- バージョン固定例: `libnccl2=2.x.x-1+cudaX.Y`
- **H100対応版を確認必須**（CUDA 12.x以上推奨）
- NVLink、InfiniBand Verbs、PCIe、IPソケットを自動トポロジ認識

**公式ドキュメント**: NCCL Installation Guide
- 古い記述ではドライバ要件「CUDA 10.0以上」が記載されているが、最新版を確認すること

### 2.6 HPA/InfiniBand関連（該当時のみ）

**nvidia-peermem** - GPU Direct RDMA対応

- **用途**: NVIDIA InfiniBand HCAがGPUメモリに直接P2Pアクセス
- **対応HCA**: ConnectX-3 VPI以降（IB・RoCE両対応）
- **前提条件**: MLNX_OFED（NVIDIA OFED）が導入されていること
- **H100でのニーズ**: 高性能クラスタ環境で検討
- **注意**: OFED更新後は再ビルド必須

**DKMS自動再ビルド設定**:

```bash
# /etc/dkms/nvidia.conf に追記
BUILD_DEPENDS[4]="mlnx-ofed-kernel"
BUILD_DEPENDS_REBUILD="yes"
```

**GPU Direct Storage** - `nvidia-fs`

- **用途**: GPU⇔NVMe直結データ転送
- **導入**: CUDA ネットワークリポジトリから `apt install nvidia-fs`

---

## 3. 推奨アップグレード手順

### 3.1 事前準備

```bash
# 1. 現在の構成を記録
uname -r                                      # カーネルバージョン
cat /proc/driver/nvidia/version              # 現在のドライバ
nvidia-smi                                   # GPU状態
lspci -nn | grep -i nvidia                   # GPU情報
dpkg -l | grep nvidia                        # 導入済みパッケージ
systemctl status nvidia-fabricmanager        # Fabric Manager状態（存在すれば）
systemctl is-enabled nvidia-fabricmanager    # 有効化状態

# 2. リポジトリ設定確認
cat /etc/apt/sources.list
cat /etc/apt/sources.list.d/nvidia-cuda-*.list
apt-mark showhold                            # hold設定確認
apt-get check                                # 依存関係チェック

# 3. ディスク容量確認（特に /boot）
df -h / /boot /var
```

### 3.2 ドライバ620以降への推奨手順

```bash
# 1. リポジトリ更新
sudo apt-get update

# 2. ドライバ固定（必要な場合）
# ブランチ固定例（ドライバ580に固定）
# sudo apt-get install nvidia-driver-pinning-580

# 3. カーネルヘッダを事前確認・インストール
sudo apt-get install linux-headers-$(uname -r)

# 4. 一括アップグレード
sudo apt-get dist-upgrade

# 5. Fabric Manager関連の明示的導入（620以降）
sudo apt install -V nvidia-fabricmanager libnvidia-nscq libnvsdm nvidia-imex

# 6. サービス有効化
sudo systemctl enable --now nvidia-fabricmanager.service nvidia-imex.service

# 7. 再起動（必須）
sudo reboot
```

### 3.3 段階的更新（慎重な場合）

```bash
# 1. ドライバのみ更新
sudo apt-get update
sudo apt-get install --only-upgrade nvidia-driver

# 2. 関連ツール更新
sudo apt-get install --only-upgrade nvidia-fabricmanager nvidia-persistenced

# 3. 再起動確認
sudo reboot

# 4. 動作確認後、CUDA/NCCL等更新
nvidia-smi
nvidia-smi -q -i 0 | grep -i -A2 Fabric

# 5. CUDA/NCCL更新（再起動後）
sudo apt-get install --only-upgrade cuda-runtime cuda-libraries libnccl2
```

### 3.4 ドライバ620→615へのダウングレード（若干複雑）

```bash
# 1. ワークロード・サービス停止
sudo systemctl stop nvidia-fabricmanager nvidia-imex
# [GPU利用アプリも停止]

# 2. FM/IMEX をリムーブ
sudo apt remove --purge nvidia-fabricmanager libnvidia-nscq libnvsdm nvidia-imex

# 3. 古いドライバのFM再導入
sudo apt-get install cuda-drivers-fabricmanager-<branch>

# 4. 移行ライブラリをPurge
sudo apt remove --purge libnvidia-fmdrv1 libnvidia-imex1

# 5. 再起動
sudo reboot
```

---

## 4. アップグレード後の検証

```bash
# 1. ドライババージョン確認
cat /proc/driver/nvidia/version

# 2. GPU状態確認
nvidia-smi

# 3. Fabric状態確認（重要）
nvidia-smi -q -i 0 | grep -i -A2 Fabric
# 期待: State: Completed, Status: Success

# 4. サービス状態
systemctl status nvidia-fabricmanager
systemctl status nvidia-persistenced
systemctl status nvidia-imex

# 5. GPU Topology確認
nvidia-smi topo -m

# 6. パフォーマンステスト（オプション）
nvidia-smi dmon -c 10
```

---

## 5. サービス停止と再起動について

### 5.1 通常の再起動を推奨する理由

- **必須理由**: カーネルモジュールとユーザ空間ライブラリは同一バージョンであること
- 通常の再起動が最も安全・確実

### 5.2 再起動しない場合（緊急時のみ）

```bash
# 1. CUDA・GPU利用アプリを停止
# 2. GPU利用サービスを停止（DCGM等）
sudo systemctl stop dcgm nvidia-fabricmanager

# 3. GPU リセット
sudo nvidia-smi -r

# 4. FM再起動
sudo systemctl start nvidia-fabricmanager
sudo systemctl start nvidia-imex

# 5. 状態確認
nvidia-smi -q -i 0 | grep -i -A2 Fabric
# 注意: 完全な初期化までに数秒かかる
# cudaErrorSystemNotReady が出る可能性あり

# 6. アプリ・サービス再開
```

### 5.3 systemd 依存関係推奨設定

```bash
# /etc/systemd/system/sshd.service.d/gpu-fabric.conf
# または
# /etc/systemd/system/docker.service.d/gpu-fabric.conf

[Unit]
After=nvidia-fabricmanager.service
```

---

## 6. ドライバ選択ガイド（Ubuntu 24.04）

| ドライバブランチ | リリース | 推奨度 | 特徴 |
|--------------|--------|-------|------|
| 575 | 2024年初 | ⚠️ 旧 | H100対応。セキュリティパッチ限定 |
| 580 | 2024年中 | ⚠️ 旧 | H100対応。セキュリティアップデート提供が限定的 |
| 590～595 | 2024年後期 | ✅ **推奨** | **安定版**。セキュリティアップデートがアクティブ。本番環境推奨 |
| 620+ | 2025年以降 | ✅ 最新 | 最新機能・IMEX対応。セキュリティサポート最強。最新環境推奨 |

**推奨ドライバの選択理由**:

- **本番環境（安定性・セキュリティ重視）**: ドライバ 590-open または 595-open
  - セキュリティアップデートがアクティブ
  - バグフィックスが継続的に提供される
  - H100 との完全な互換性
  - 十分にテストされた安定版

- **最新機能を利用したい場合**: ドライバ 620+
  - 最新のセキュリティパッチ
  - IMEX サポート（NVSwitch最適化）
  - 最新のバグフィックス

- **旧環境との互換性が必須の場合のみ**: ドライバ 580
  - ただしセキュリティアップデートに注意が必要
  - できるだけ 590-open への移行を検討

---

## 7. パッケージリスト最終確認

### 必ず導入（非交渉的）

```bash
nvidia-driver
nvidia-dkms-open
linux-headers-$(uname -r)
nvidia-fabricmanager
```

### 強く推奨

```bash
nvidia-persistenced
libnvidia-nscq
libnvsdm
nvidia-imex
```

### 利用に応じて導入

```bash
# CUDA利用環境
cuda-runtime
cuda-libraries
cuda-toolkit

# 分散学習・HPC
libnccl2
libnccl-dev
libopenmpi-dev
libucx0

# GPU Direct RDMA（InfiniBand環境）
nvidia-peermem
```

---

## 8. オフライン環境への対応

`apt-offline` 等のオフラインツール使用時:

1. **必須パッケージを確認**（上記4項目）
2. **全依存パッケージを取得**（特にカーネルヘッダ）
3. **Fabric Manager関連全パッケージを同時取得**
4. **CUDA/NCCL等も同時取得**（バージョン統一）
5. **ドライババージョンと Fabric Manager バージョンの対応確認**

---

## 9. 参照ドキュメント

### NVIDIA公式（リンク確認日: 2026-11-20）

1. Driver Installation Guide (Ubuntu)
   - https://docs.nvidia.com/datacenter/tesla/driver-installation-guide/latest/ubuntu.html
   - ドライバ590以降のブランチ番号廃止説明

2. Driver Installation Guide - Recent Updates
   - https://docs.nvidia.com/datacenter/tesla/driver-installation-guide/latest/recent-updates.html

3. Driver Installation Guide - Optional Components
   - https://docs.nvidia.com/datacenter/tesla/driver-installation-guide/latest/optional-components.html
   - Fabric Manager, NSCQ, IMEX, NVSwitch説明

4. Driver Installation Guide - Post-installation Actions
   - https://docs.nvidia.com/datacenter/tesla/driver-installation-guide/latest/post-installation-actions.html

5. Driver Installation Guide - Pre-installation Actions
   - https://docs.nvidia.com/datacenter/tesla/driver-installation-guide/latest/pre-installation-actions.html
   - カーネルヘッダ事前確認

6. Fabric Manager User Guide
   - https://docs.nvidia.com/datacenter/tesla/fabric-manager-user-guide/index.html
   - Fabric構成・初期化・再起動手順

7. Driver Persistence
   - https://docs.nvidia.com/deploy/driver-persistence/latest/persistence-daemon.html

8. NCCL Installation Guide
   - https://docs.nvidia.com/deeplearning/nccl/install-guide/index.html

### Ubuntu 24.04公式

- Ubuntu 24.04 LTS Release Notes
- APT ドキュメント

---

## 10. 注意事項・今後の確認項目

### 環境依存確認必須

- **現在のドライバブランチ**確認（535/550/570/580等）
- **CUDA Toolkit バージョン**と互換性
- **既存のオフラインリポジトリ設定**有無
- **Secure Boot有無**（DKMSビルド要件変化）

### 未確認事項

- `libnvidia-nscq` の詳細機能（公式ページ404）
- HPC SDK 統合パッケージの依存関係
- DOCA/MLNX_OFED の個別パッケージ要件
- 最新NCCL互換性表

### 推奨手順

1. **検証環境で試行**（同一H100構成があれば）
2. **段階的更新**（全一括より安全）
3. **各ステップ後の動作確認**
4. **ロールバック手順の事前準備**

---

**作成**: NVIDIA H100 ドライバアップグレード調査チーム  
**根拠**: NVIDIA公式ドライバインストールガイド、Fabric Manager User Guide  
**有効期限**: ドライバ590以降のドキュメント変更まで（予想: 2025年以降）
