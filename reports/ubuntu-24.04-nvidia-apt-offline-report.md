# Ubuntu 24.04 NVIDIA GPUサーバーのオフライン更新に関する調査報告書

調査日: 2026年11月18日  
対象: Ubuntu 24.04 LTSのNVIDIA GPU搭載サーバー  
方法: apt-offlineおよびUbuntu、NVIDIAの公開一次資料の調査

## 1. 結論

**apt-offlineは、Ubuntu 24.04内のAPT管理パッケージを、別の接続端末と可搬媒体を介して更新する候補となる。** 対象サーバーで要求ファイルを生成し、接続端末でダウンロードし、サーバーに戻してAPTに取り込む方式である [1][2]。Ubuntu 24.04のパッケージ一覧には `apt-offline` 1.8.5-1が `universe` に掲載されている [3]。

ただし、これは**文書調査に基づく条件付き評価**であり、対象サーバーでの動作検証は行っていない。導入には、(1) apt-offline自体のオフライン導入、(2) リポジトリ認証とdebの完全性検証、(3) NVIDIAドライバー・カーネル・CUDAの整合性、(4) 復旧手段を事前に確認する必要がある。特にUbuntu 24.04用manpageは、通常の `apt-offline install` ではdebの厳密なチェックサム検証が既定で行われないと明記している [1]。

本報告の「アップグレード」は、**Ubuntu 24.04のままでAPT管理パッケージを更新すること**を意味する。Ubuntu 24.04から別のUbuntuリリースへの移行は別の作業であり、本手順をそのまま適用しない。また、APT管理外のSnap、コンテナイメージ、pip/conda環境、NVIDIAのrunfileで導入したもの、ファームウェアは本手順の更新対象ではない。

## 2. apt-offlineの仕組みと役割

| 工程 | 実行場所 | 内容 |
|---|---|---|
| `set` | オフラインサーバー | APTの設定、インデックスとインストール状態に基づいて、必要な取得情報を記載した `.sig` を生成 |
| `get` | インターネット接続端末 | `.sig` に基づきインデックスやdebを取得。`--bundle` でZIPにまとめられる |
| `install` | オフラインサーバー | 取得したAPTデータを取り込む。debはAPTのキャッシュに配置され、その後APTで更新を適用 |

`.sig` はここでは取得要求ファイルの名称であり、電子署名や安全性の証明を意味しない。ファイルにはリポジトリURLやパッケージ情報が含まれ得るため、持ち出し時には情報管理にも注意する。

**インデックス更新とパッケージ更新は2回に分ける。** 先に最新のパッケージ索引を取り込み、その後に更新対象のdebを決定する。Ubuntuのmanpageもこの順序を示している [1]。インデックスを更新せずにdebの要求を作ると、古い情報に基づいて更新対象を決定するおそれがある。

## 3. 導入前に確認すること

1. **構成の把握:** GPU型番、アーキテクチャー、カーネル、NVIDIAドライバーの導入元・系列、CUDA、Secure Boot、DKMSまたは署名済みビルド済みモジュールの使用状況を確認する。下記は読み取り中心の確認例。コマンドが存在しない場合は未導入の可能性がある。

   ```bash
   cat /etc/os-release
   dpkg --print-architecture
   uname -r
   lspci -nn | grep -i nvidia
   nvidia-smi
   cat /proc/driver/nvidia/version
   dpkg-query -W 'nvidia-*' 'libnvidia-*' 'linux-modules-nvidia-*' 'cuda-*'
   dkms status
   mokutil --sb-state
   apt-mark showhold
   sudo apt-get check
   df -h / /boot /var
   ```

   GPUが正常動作していない場合やツールがない場合は、その出力も現状として記録する。カーネル更新時は `/boot` の余裕も必要。
2. **APT設定:** `/etc/apt/sources.list` と `/etc/apt/sources.list.d/`、`Signed-By` の鍵、APTのpin設定、プロキシ、Ubuntu Proやサードパーティーリポジトリの利用状況を確認する。`noble`、`noble-updates`、`noble-security`、必要な `restricted` / `universe` 等は実環境に合わせる。使わないリポジトリや認証情報の扱いは管理者が判断する。接続端末から各URLへの到達性と権限も必要である。
3. **信頼と可搬媒体:** 署名済みリポジトリと正規の鍵を使用し、組織の媒体検査・持ち込み手順に従う。時刻が大きくずれているとリポジトリの有効期限や署名検証に影響する。
4. **復旧:** バックアップの取得と復元テスト、旧カーネルを選べるコンソール等の帯域外アクセス、保守時間、GPUジョブの停止手順を確保する。古いカーネルや復旧用パッケージを自動削除しない。
5. **状態の固定:** 対象サーバーごとに要求を生成し、完了までAPT設定・パッケージ状態を変えない。他のAPT処理や自動更新と競合しないよう、保守手順に従って調整する。別サーバーの `.sig` を流用しない。

### apt-offlineの初期導入

サーバーと接続端末の双方に、それぞれ動作する `apt-offline` が必要である。接続端末ではそのOSの正式な方法で導入し、バージョンを確認する。サーバーに未導入なら、まず承認済みのUbuntu 24.04用インストール媒体や署名済みローカルAPTリポジトリ等で、`apt-offline` と不足する依存パッケージを用意する。媒体に必要なパッケージがすべて含まれるとは限らない。Ubuntuの一覧では `apt`、`less`、`python3`、`python3-magic` が依存として挙がっているが、すでに導入済みのものを含め、必要な依存関係は対象機の状態で解決する [3]。

同一リリース・アーキテクチャーの検証環境で、対象機のAPT設定とインストール状態に合わせて準備・試験する方法もある。ただし単に `apt-offline` のdebを1個コピーするだけでは依存関係は保証されない。初期導入を含めてネットワークを使わずに完了できることを先に確認する。

### 手順の選択

第3章の事前確認と初期導入はどちらの手順にも必要である。そのうえで、以下のいずれかを選べる。

| 目的 | 実施する章 |
|---|---|
| 既存パッケージの一括更新のみ | 第4章 |
| NVIDIAドライバーの指定インストールのみ | 第5章 |
| 両方 | 第4章 → 第5章、または第5章 → 第4章 |

第4章は `apt-get upgrade` 相当であり、新規依存パッケージを追加できる `apt upgrade` と同一ではない。また、第5章では指定ドライバーの依存関係や競合の解決に伴い、他のパッケージが追加・更新・削除される場合がある。

両方を実施する場合は、それぞれのシミュレーションとGPUの互換性を確認して順序を決める。**一方の適用が終わった後に、もう一方の章を索引更新から実施し、変更後の状態でシミュレーションと `set`・`get` をやり直す。** 適用前に生成した要求ファイルやbundleは流用しない。必要に応じて、それぞれの適用後に再起動と動作確認を行う。

両章は、1. インデックスの取得と取り込み、2. 計画の確認とdeb取得、3. debの検証と適用、4. 再起動後の確認、という対応した構成である。

## 4. 既存パッケージの更新手順案

以下は**検証環境での試行用**であり、実機構成とセキュリティ要件に合わせた承認後に使用する。例では双方に `apt-offline` が導入済みで、作業ディレクトリ内でコマンドを実行し、ファイルを可搬媒体でコピーする。`sudo` は対象サーバーのAPT領域への書き込みのために使用する。各工程で終了状態とエラーを確認し、失敗したら次へ進まない。

この章だけで既存パッケージの一括更新を実施できる。第5章の実施は必須ではない。

### 4.1 インデックスの取得と取り込み

オフラインサーバー:

```bash
sudo apt-offline set update.sig --update
```

`update.sig` を接続端末にコピーし、接続端末で:

```bash
apt-offline get update.sig --bundle update.zip
```

`update.zip` をオフラインサーバーに戻し:

```bash
sudo apt-offline install update.zip
```

署名・鍵・期限・取得エラーがないこと、および有効なリポジトリのインデックスが取り込まれたことを出力で確認する。警告がある場合は原因を解決してから続行する。

### 4.2 更新計画の確認とdeb取得

オフラインサーバー:

```bash
sudo apt-get -s -V upgrade
sudo apt-offline set upgrade.sig --upgrade
```

シミュレーションで対象パッケージ、バージョン、保留を確認する。特にカーネル、NVIDIA関連、CUDA関連の変更が意図どおりか確認する。シミュレーションはパッケージが実際にキャッシュに揃っていることや、再起動後の動作を保証しない。

`upgrade.sig` を接続端末にコピーし、接続端末で:

```bash
apt-offline get upgrade.sig --bundle upgrade.zip
```

欠落、404、チェックサム不一致などがないことを確認し、`upgrade.zip` をサーバーに戻す。インデックス取得後にミラー上のパッケージが更新・削除された場合は、インデックス取得からやり直す必要があり得る。

### 4.3 debの検証と更新適用

**導入前提:** 本番での検証方式を先に決め、対象機と同等の環境で成功と改ざん検出を試験する。Ubuntu 24.04のmanpageによれば、既定の `install` はdebをキャッシュへコピーし、APT側でサイズを確認する一方、debの厳密なチェックサム検証は既定では無効である。`--strict-deb-check` はAPTにdebのチェックサム検証を委ねるが、ダウンロードしなくてもネットワークの利用可能性を必要とする場合がある [1]。厳格なエアギャップ環境で動作することは保証されない。

事前試験でこの方式が適合した場合の例:

```bash
sudo apt-offline install upgrade.zip --strict-deb-check
sudo apt-get -s -V upgrade
sudo apt-get --no-download -V upgrade
```

最後のコマンドは実際にシステムを変更する。表示された変更内容を確認してから承認する。`--no-download` はAPTによるパッケージのダウンロードを禁止するもので、パッケージの設定スクリプト等を含むシステム全体の通信を防ぐものではない [4]。シミュレーションと実行の間に状態を変えず、不足や検証失敗が出たら中止する。`--ignore-missing` による欠落の見逃し、`--no-checksum`、`--allow-unauthenticated`、TLS証明書検証の無効化で先に進まない。

`--strict-deb-check` がオフラインで機能しない場合は、**通常モードに切り替えて成功扱いにしない**。署名済みReleaseとPackagesの信頼連鎖に基づき、対象の全debを強いハッシュで照合する、検証済みの別手段を設計・試験するか、署名済みローカルAPTリポジトリ方式を検討する。ZIPのSHA-256を別途確認することは転送時の破損検出に役立つが、ハッシュ自体を信頼できる経路で保護しなければ改ざん防止にはならず、リポジトリ由来の検証の代わりにもならない。APTの認証は署名済みReleaseからインデックス、debのハッシュへと信頼をつなぐ仕組みであり、各debの個別署名を検証する方式ではない [5]。

### 4.4 再起動後の確認

必要な保守手順に従って再起動し、少なくとも次を記録する。

```bash
uname -r
nvidia-smi
cat /proc/driver/nvidia/version
dkms status
sudo apt-get check
sudo apt-get -s -V upgrade
```

加えて、想定GPU数、実ジョブに近いCUDA/コンテナワークロード、監視、ネットワーク・ストレージを確認する。保留された更新が残っていないか確認し、残る場合は原因を調査する。`nvidia-smi` だけではCUDAアプリケーション全体の互換性を保証しない。

## 5. NVIDIAドライバーの更新手順案

この章だけでドライバーの指定インストールを実施できる。第4章の実施は必須ではない。オンラインで `apt install nvidia-driver-590` を実行する場合に近い操作を、別の接続端末と可搬媒体を使って行う例である。ただし、指定パッケージの依存関係や競合の解決に伴い、他のパッケージの追加・更新・削除が発生し得る。事前のシミュレーションで必ず確認する。

以下は**検証環境での試行用**であり、対象機での実証は行っていない。第3章の確認とapt-offlineの初期導入を済ませ、実機構成とセキュリティ要件に合わせた承認後に使用する。例では双方に `apt-offline` が導入済みで、作業ディレクトリ内でコマンドを実行し、ファイルを可搬媒体でコピーする。各工程で終了状態とエラーを確認し、失敗したら次へ進まない。

GPUとドライバー系列、CUDAとの互換性、現在の導入元、対象カーネルとNVIDIAモジュール、Secure Boot、バックアップと復旧方法を確認する。Ubuntuはサーバー・計算用途に `-server` 系列を推奨するが、以下は `nvidia-driver-590` の例であり、`-server` と同一ではない [6]。

### 5.1 インデックスの取得と取り込み

オフラインサーバー:

```bash
sudo apt-offline set update.sig --update
```

`update.sig` を接続端末にコピーし、接続端末で:

```bash
apt-offline get update.sig --bundle update.zip
```

`update.zip` をオフラインサーバーに戻し:

```bash
sudo apt-offline install update.zip
```

署名・鍵・期限・取得エラーがないこと、および有効なリポジトリのインデックスが取り込まれたことを出力で確認する。警告がある場合は原因を解決してから続行する。

### 5.2 インストール計画の確認とdeb取得

オフラインサーバー:

```bash
apt-cache policy nvidia-driver-590
sudo apt -s install nvidia-driver-590
sudo apt-get -s -V install nvidia-driver-590
```

候補が `(none)` なら、リポジトリ、アーキテクチャーおよび索引を確認する。Ubuntuの `nvidia-driver-590` は `restricted` にある [11]。追加・更新・削除されるパッケージとバージョンを審査する。既存ドライバーの削除や想定外の変更がある場合は、承認前に原因と影響を確認する。

以下の取得と適用は既定の `apt-get` バックエンドを用いるため、両方のシミュレーション結果が異なる場合は、その差を解決してから進む。`apt-get` のシミュレーションだけでは、取得できることやGPUが動作することは保証されない。

`nvidia-driver-590` の `590` は系列を表すパッケージ名であり、590系列の詳細な版を固定する指定ではない。実際に選択された版と依存パッケージを確認する。厳密な版の固定が必要なら、利用可能な版と互換性のある依存関係を別途確認し、APTのバージョン指定や取得可能なスナップショットを検証する。古い版が現在のリポジトリから取得できるとは限らない [4][10]。

計画を承認したら、オフラインサーバーで要求ファイルを生成する:

```bash
sudo apt-offline set nvidia.sig --install-packages nvidia-driver-590
```

`nvidia.sig` を接続端末にコピーし、接続端末で:

```bash
apt-offline get nvidia.sig --bundle nvidia.zip
```

取得漏れ、404、チェックサムエラーがないことを確認し、`nvidia.zip` をサーバーへ戻す。インデックス取得後にミラー上のパッケージが更新・削除された場合は、5.1からやり直す必要があり得る。

### 5.3 debの検証とインストール適用

**導入前提:** 本番での検証方式を先に決め、対象機と同等の環境で成功と改ざん検出を試験する。Ubuntu 24.04のmanpageによれば、既定の `install` はdebをキャッシュへコピーし、APT側でサイズを確認する一方、debの厳密なチェックサム検証は既定では無効である。`--strict-deb-check` はAPTにdebのチェックサム検証を委ねるが、ダウンロードしなくてもネットワークの利用可能性を必要とする場合がある [1]。厳格なエアギャップ環境で動作することは保証されない。

事前試験でこの方式が適合した場合、オフラインサーバーで:

```bash
sudo apt-offline install nvidia.zip --strict-deb-check
sudo apt-get -s -V install nvidia-driver-590
sudo apt-get --no-download -V install nvidia-driver-590
```

最後のコマンドが実際のインストールである。表示内容を確認してから承認する。`--no-download` はAPTによるパッケージのダウンロードを禁止するもので、パッケージの設定スクリプト等を含むシステム全体の通信を防ぐものではない [4]。シミュレーションと実行の間に状態を変えず、取得不足や検証失敗があれば中止する。`--ignore-missing`、`--no-checksum`、`--allow-unauthenticated` やTLS証明書検証の無効化で先に進まない。`apt-offline install` 自体は実際のドライバー更新を完了するコマンドではない。

`--strict-deb-check` がオフラインで機能しない場合は、**通常モードに切り替えて成功扱いにしない**。署名済みReleaseとPackagesの信頼連鎖に基づき、対象の全debを強いハッシュで照合する、検証済みの別手段を設計・試験するか、署名済みローカルAPTリポジトリ方式を検討する。ZIPのSHA-256を別途確認することは転送時の破損検出に役立つが、ハッシュ自体を信頼できる経路で保護しなければ改ざん防止にはならず、リポジトリ由来の検証の代わりにもならない。APTの認証は署名済みReleaseからインデックス、debのハッシュへと信頼をつなぐ仕組みであり、各debの個別署名を検証する方式ではない [5]。

対象カーネル向けのモジュールやヘッダー等を別途指定する必要がある場合は、そのパッケージ名を確認したうえで、シミュレーション、`--install-packages`、最終的な `apt-get install` の**すべてに同じ対象を追加**し、要求ファイルから作り直す。ビルド済みモジュールとDKMSの選択およびSecure Bootに関する注意は第6章を参照する。

### 5.4 再起動後の確認

必要な保守手順に従って再起動し、少なくとも次を記録する。

```bash
uname -r
nvidia-smi
cat /proc/driver/nvidia/version
dkms status
sudo apt-get check
apt-cache policy nvidia-driver-590
```

想定するドライバーバージョンとGPU数、実ジョブに近いCUDA/コンテナワークロード、監視、ネットワーク・ストレージも確認する。`nvidia-smi` だけではCUDAアプリケーション全体の互換性を保証しない。

## 6. 更新方式の選択とNVIDIA固有の注意

### `upgrade` と `dist-upgrade`

`apt-get upgrade` は既存パッケージを更新するが、新規パッケージの導入や既存パッケージの削除を伴う更新は保留する。カーネルやNVIDIAモジュールなど、新しい依存関係を要する更新が残ることがある。一方 `apt-get dist-upgrade` は依存関係を変更し、必要に応じてパッケージを削除することがある [4]。名前に反して、これ自体をUbuntuのリリース移行手順として扱ってはならない。

新規依存関係を含む更新が必要な場合の**別案**は、まず `sudo apt-get -s -V dist-upgrade` で追加・削除・変更内容を確認し、承認後に `sudo apt-offline set upgrade.sig --upgrade --upgrade-type dist-upgrade` で要求を作り、上記と同様に取得・検証したうえで `sudo apt-get --no-download -V dist-upgrade` を実行する方法である [1][4]。通常の `upgrade` 用に取得したbundleをそのまま流用しない。削除やドライバー系列の変更は個別に審査する。

hold、pin、段階的更新（phased updates）によっても更新対象は変わる [8]。保留がゼロにならない場合でも、理由を調査せずにholdや段階的更新の設定を解除しない。

### ドライバー、カーネル、Secure Boot

- Ubuntuはサーバー・計算用途向けに `-server` 系列のドライバーを提供し、Secure Bootでは署名済みビルド済みドライバーを選ぶ `ubuntu-drivers` を推奨している [6]。ただし、現在のドライバー系列や導入元を調べず、推奨だからと自動的に切り替えてはいけない。既存ドライバーが競合すると削除される場合がある。
- 更新後に起動する**新カーネル**に対応したNVIDIAモジュールが必要。ビルド済みモジュール方式なら対象カーネル・ABI・系列に対応するパッケージ、DKMS方式なら対象カーネルのヘッダー、ビルド環境、ビルド成功を確認する [6]。現在実行中の `uname -r` だけで新カーネル用の準備を判断しない。
- Secure Boot使用時はカーネルモジュールの署名と信頼が必要である [6][7]。DKMSでは署名・MOK登録などが必要な場合がある。再起動時の対話操作を含め、事前にコンソールで検証する。Secure Bootを無効化して回避しない。
- ドライバー系列は移行用パッケージによって変更されることがある [6]。CUDA Toolkit、GPU型番、アプリケーション、コンテナ側ライブラリ、必要ならFabric Manager/NSCQとの組み合わせを確認する。NVIDIAのCUDA互換性は条件付きであり、利用中のCUDAのバージョンごとの資料で確認する [9]。NVSwitch搭載時はFabric Manager等の対応系列も確認する [6]。
- 更新直後に `nvidia-smi` がドライバーとライブラリのバージョン不一致を示す場合、ユーザー空間が更新済みでも古いカーネルモジュールが稼働していることがある。Ubuntuは再起動による同期を案内している [6]。再起動後も失敗する場合はカーネルログ、署名、モジュール、パッケージ状態を調査する。

## 7. 運用上の限界と代替案

- **初期導入の循環:** apt-offlineを使う前にapt-offlineと依存関係を導入する必要がある。オフライン導入経路を別途確保する。
- **可用性と再現性:** インデックス取得とdeb取得の間にミラーが変化し得る。Ubuntu Snapshot Serviceは公式Ubuntuアーカイブの過去時点を利用できる [10]。ただし、サードパーティー、NVIDIA、Ubuntu Pro等の全リポジトリが同様に固定できるとは限らず、apt-offlineとの組み合わせも対象環境で検証する。古いスナップショットに固定し続けると新しいセキュリティ更新を取り込めない。
- **複数台・定期運用:** サーバーごとの状態差で取得物は変わる。多数のサーバー、厳格な検証、バージョン固定、継続的な更新が必要なら、承認済み媒体で取り込む署名済みローカルAPTリポジトリや管理対象ミラーも比較する。こちらも署名鍵、同期、媒体、保管容量の管理が必要。
- **取得権限:** 認証付きリポジトリ、プロキシ、証明書、ライセンスなどは接続端末での取得可否を別途検討する。認証情報を要求ファイルや共有媒体へ不用意に保存しない。
- **障害時:** 欠落・署名不正・依存関係不整合・DKMS失敗などが出た場合は進行を止め、ログと構成を確認する。部分適用後の安易な再試行、強制インストール、無条件の `autoremove` は避け、事前に定めた復旧手順を使う。

## 8. 本番適用の判断に必要な追加情報

1. GPU型番と台数、使用中のドライバー系列・導入元、CUDA/コンテナ/NVSwitchの有無。
2. アーキテクチャー、カーネル系列、Secure BootとDKMSの利用状況。
3. 対象台数、更新頻度、インターネット接続端末と持ち込み媒体の制約。
4. 有効なAPTリポジトリ、Ubuntu Pro/第三者リポジトリの利用、要求される更新範囲。
5. 許容停止時間、バックアップ・旧カーネル・帯域外コンソールなどの復旧能力。
6. `.deb` の完全性検証方式についての組織の要件と、`--strict-deb-check` のオフライン試験結果。

## 9. 参照資料

すべて2026年11月18日閲覧。一次資料を優先した。最新版のオンライン資料は将来変更され得る。

1. [Ubuntu 24.04 apt-offline(8) manpage](https://manpages.ubuntu.com/manpages/noble/en/man8/apt-offline.8.html) — コマンド、2段階手順、検証の制約。
2. [apt-offline公式リポジトリ](https://github.com/rickysarraf/apt-offline) — プロジェクトの目的と対応範囲。
3. [Ubuntu Packages: noble / apt-offline](https://packages.ubuntu.com/noble/apt-offline) — パッケージの提供区分、バージョンと依存関係。
4. [Ubuntu 24.04 apt-get(8) manpage](https://manpages.ubuntu.com/manpages/noble/en/man8/apt-get.8.html) — upgrade、dist-upgrade、simulation、no-download。
5. [Ubuntu 24.04 apt-secure(8) manpage](https://manpages.ubuntu.com/manpages/noble/en/man8/apt-secure.8.html) — リポジトリ署名とハッシュの信頼連鎖。
6. [Ubuntu Server: NVIDIA drivers installation](https://ubuntu.com/server/docs/how-to/graphics/install-nvidia-drivers/) — サーバードライバー、モジュール、Secure Boot、トラブルシューティング。
7. [Ubuntu Security: UEFI Secure Boot](https://documentation.ubuntu.com/security/security-features/platform-protections/secure-boot/) — 起動時とカーネルモジュールの検証。
8. [Ubuntu 24.04 apt_preferences(5) manpage](https://manpages.ubuntu.com/manpages/noble/en/man5/apt_preferences.5.html) — pinと段階的更新。
9. [NVIDIA: CUDA Compatibility](https://docs.nvidia.com/deploy/cuda-compatibility/) — ドライバーとCUDAの互換性モデル。
10. [Ubuntu Snapshot Service](https://snapshot.ubuntu.com/) — Ubuntuアーカイブの過去時点と利用上の前提。
11. [Ubuntu Packages: noble / nvidia-driver-590](https://packages.ubuntu.com/noble/nvidia-driver-590) — パッケージの提供区分と依存関係。
