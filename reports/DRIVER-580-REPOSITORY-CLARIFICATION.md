# ドライバ 580 リポジトリ情報の確認と問題点

**ユーザー指摘**: 
- 580 は NVIDIA リポジトリを使用するのか？
- 580-open/590-open という表記について明確化が必要

**修正日時**: 2026年11月25日 15:35 JST

---

## 🔍 ドキュメントの現在の記載

### 現在のリポジトリ情報セクション（行13～54）

```
| ドライババージョン | リポジトリ | 説明 |
|-----------------|---------|------|
| **580** | NVIDIA CUDA リポジトリ | `https://developer.download.nvidia.com/compute/cuda/repos/ubuntu2204/x86_64/` |
| **590～595** | **Ubuntu 標準（restricted）** | `http://jp.archive.ubuntu.com/ubuntu noble-updates/restricted` |
| **620+** | NVIDIA CUDA リポジトリ | `https://developer.download.nvidia.com/compute/cuda/repos/ubuntu2204/x86_64/` |
```

### パッケージ表記の問題

| セクション | 記載内容 | 問題点 |
|----------|--------|-------|
| 行186-187 | `nvidia-driver-580`と`nvidia-dkms-580-open` | ✅ 明確 |
| 行408 | 590の場合「`nvidia-driver-590-open`など」 | ✅ 明確に -open 表記 |
| 行872-873 比較表 | 580: `nvidia-driver-580`, `nvidia-dkms-580-open` | ✅ 一貫 |
| 行872 | 590: `nvidia-driver` または `nvidia-driver-590-open` など | ✅ 両形式を記載 |

---

## ❓ ユーザーの指摘内容を整理

### 質問1: 580 は NVIDIA リポジトリから提供されるのか？

**現在の記載**: NVIDIA CUDA リポジトリと記載

**確認すべき点**:
- Ubuntu 24.04 の標準リポジトリに 580 は含まれているのか？
- ubuntu-drivers devices での表示は何か？
- apt-cache policy での確認

---

### 質問2: 580-open/590-open という表記について

**現在の記載**:
- 580: `nvidia-dkms-580-open` と明記
- 590: `nvidia-driver-590-open` など（ブランチ付き形式）と記載

**問題点**:
- 「580」と「580-open」の関係が不明確
- 「590」と「590-open」の関係が不明確
- インストール対象パッケージが具体的かどうか

---

## 🔧 ドキュメントで確認すべき表記

### 1. DKMS パッケージの表記

**ドライバ 580 の場合**:
```bash
# 現在の記載
nvidia-dkms-580-open  ← DKMS（カーネルドライバ）

# 対比で 590 の場合
nvidia-dkms-open      ← DKMS（カーネルドライバ）
```

**違い**:
- 580: バージョン番号を含める（`-580-open`）
- 590+: バージョン番号を含めない（`-open`）

### 2. GPU ドライバの表記

**ドライバ 580 の場合**:
```bash
# 現在の記載
nvidia-driver-580    ← ドライバ（ユーザー空間）

# 対比で 590 の場合
nvidia-driver または nvidia-driver-590-open  ← 両形式対応
```

**違い**:
- 580: ブランチ付き形式のみ
- 590+: ブランチ付き形式とブランチなし形式の両方

---

## ⚠️ 明確にすべき点

### ポイント1: ドライバ 580 がどこから提供されるか

```bash
# 確認方法1: apt-cache policy で確認
apt-cache policy nvidia-driver-580

# 確認方法2: ubuntu-drivers コマンドで確認
ubuntu-drivers devices | grep "580"

# 出力例（Ubuntu 標準から提供される場合）:
# driver : nvidia-driver-580 - distro non-free

# 出力例（NVIDIA CUDA リポジトリから提供される場合）:
# driver : nvidia-driver-580 - third-party non-free
```

### ポイント2: -open vs -proprietaryの違い

```bash
# DKMS ドライバには2つの形式がある：

# Open GPU Kernel Module（推奨、オープンソース）
nvidia-dkms-580-open

# Proprietary（従来型、黒いバイナリ）
nvidia-dkms-580        # または nvidia-dkms-580-proprietary
```

### ポイント3: 表記の統一が必要か

ドキュメント内で：
- 「580」と「580-open」を区別すべき
- 「590」と「590-open」を区別すべき
- インストール対象が明確であるべき

---

## 📋 修正が必要な項目

### 修正1: リポジトリ情報セクションの明確化

**修正前**:
```
| **580** | NVIDIA CUDA リポジトリ |
```

**修正後**（確認後）:
```
| **580** | ??（要確認：Ubuntu 標準 or NVIDIA CUDA） |
```

### 修正2: パッケージ表記の統一

**現在の問題**:
- ドライバ 580 について「`nvidia-driver-580`」と記載
- 対比で 590 について「`nvidia-driver-590-open`」と記載
- どちらが「正式なパッケージ名」かが不明確

**修正が必要**:
- 「580」「590」は**バージョン**の略
- 「580-open」「590-open」は**パッケージ名の一部**として明記すべき
- インストールコマンドでは完全なパッケージ名を使用

### 修正3: インストール手順での表記

**現在の記載**:
```bash
sudo apt-get install -V \
  nvidia-driver-580 \
  nvidia-dkms-580-open \
  ...
```

**確認すべき**:
- 590 と 620+ のセクションでは表記が異なるか
- 一貫性があるか

---

## 🎯 ユーザーへの確認質問

1. **ドライバ 580 が Ubuntu のどのリポジトリから提供されるか**
   - Ubuntu 標準 restricted リポジトリ？
   - それとも NVIDIA CUDA リポジトリのみ？

2. **580-open という表記について**
   - 「580」と「580-open」は同じパッケージを指すのか？
   - それとも異なるパッケージなのか？

3. **インストール時に指定すべきパッケージ名**
   - `nvidia-driver-580`を使うべきか？
   - `nvidia-driver-580-open`を使うべきか？
   - 両方が存在するのか？

---

## 📚 関連セクション

| セクション | 行番号 | 内容 |
|----------|-------|------|
| リポジトリ情報 | 13～54 | ドライバ別リポジトリ提供元 |
| パッケージ比較表 | 160～200 | ドライバ 580/590/620+ 比較 |
| ドライバ 580 セクション | 180～300 | インストール手順 |
| ドライバ 590 セクション | 400～650 | インストール手順 |

---

**次のアクション**:

1. ドライバ 580 が実際にどのリポジトリから提供されるか確認
2. `nvidia-driver-580` と `nvidia-driver-580-open` の関係を明確化
3. ドキュメント内の表記を統一

