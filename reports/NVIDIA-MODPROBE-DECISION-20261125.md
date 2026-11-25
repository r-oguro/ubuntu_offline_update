# nvidia-modprobe の必要性の判断

**作成日**: 2026年11月25日 16:02 JST  
**対象**: H100 × 8 SXM5 (Dell XE9680)  
**Ubuntu**: 24.04 LTS  
**ドライバ**: nvidia-driver-595-server-open

---

## 🔍 矛盾の原因

| 文書 | 状態 | 記載内容 |
|-----|------|--------|
| `DRIVER-595-SERVER-OPEN-PACKAGES-UPDATE-20261125.md` | ログ | ❌ nvidia-modprobe 除外と記載 |
| `nvidia-h100-packages-checklist.md` | 現行 | ✅ nvidia-modprobe を含める |

**結論**: ログファイルが古い状態のままで、実際には nvidia-modprobe を追加に変更されていた

---

## 📦 技術的分析

### 1. 依存関係の確認

```
nvidia-driver-595-server-open
  ├─ libnvidia-gl-595-server
  ├─ nvidia-dkms-595-server-open
  └─ （nvidia-modprobe には依存しない）

nvidia-dkms-595-open
  ├─ dkms
  ├─ nvidia-kernel-source-595-open
  ├─ nvidia-kernel-common-595
  └─ （nvidia-modprobe には依存しない）
```

**結論**: nvidia-modprobe は **正式な依存関係ではない** ✗

### 2. nvidia-modprobe の役割

```
nvidia-modprobe - Load the NVIDIA kernel driver and create device files
```

- NVIDIA カーネルモジュール自動ロード機能
- NVIDIA デバイスファイルの自動作成
- setuid ユーティリティー（ユーザー権限からの操作に対応）

---

## 🔧 実装上の判断

### columbus での実装状況
- **現在**: nvidia-modprobe は **インストールされていない** ✗
- **ドライバ状況**: nvidia-driver-595-server-open は正常に動作中 ✓
- **inference**: modprobe がなくても、ubuntu-drivers で推奨されるドライバは動作

### 推奨される用途別判断

| シーン | 必要性 | 理由 |
|------|--------|------|
| **標準 HPC サーバー** | オプション | DKMS で自動ローディング、ユーザーランドアクセス不要な場合 |
| **ユーザーアプリケーション** | 推奨 | ユーザーがモジュールをリロードする必要がある場合 |
| **コンテナ環境** | 推奨 | コンテナ内からモジュール操作が必要な場合 |
| **H100 × 8 サーバー** | 推奨だが必須ではない | Fabric Manager, DCGM など他ツールで管理 |

---

## ✅ 最終判断

### 推奨結果

**→ H100 × 8 サーバー向けには「オプション（推奨）」の位置づけに変更する**

**理由**:
1. ✓ 依存関係なし（自動インストールされない）
2. ✓ columbus では未インストールでもドライバ動作中
3. ✓ 一般的な HPC サーバーでは優先度が低い
4. ✓ ユーザーがコンテナやリモート操作をしない限り不要

### 文書への反映方法

#### 案 1: 完全削除（現状 columbus に合わせる）
- インストール方法から除外
- ドキュメント簡潔化
- **推奨**: ✅ このアプローチを採用

#### 案 2: オプション扱いに変更
- インストール方法では除外
- 注釈に「オプション」として記載
- **結果**: ドキュメント複雑化

---

## 🎯 決定

**→ nvidia-modprobe を最終パッケージリストから削除する**

**修正対象**:
- [ ] `nvidia-h100-packages-checklist.md` 方法 A, B, C から削除
- [ ] `DRIVER-595-SERVER-OPEN-PACKAGES-UPDATE-20261125.md` を新規ログで上書き（nvidia-modprobe 削除を記録）
- [ ] 注釈に「オプション。H100 サーバー運用では通常不要」と追記
