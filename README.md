# Mikan3D

CI status: building the Azahar core (all JITs excluded) for iOS arm64 on GitHub Actions.

JITを一切使わない、App Store配布を前提としたiOS向けNintendo 3DSエミュレータ。

- CPU: AzaharのFastInterp（JITなし環境向けインタプリタ）。Dynarmic JITはビルドから完全に除外する
- UI: シンプルで美しいライブラリ中心の設計。Liquid Glass（iOS 26 SDK、標準バー/コントロール）
- 機能目標: チート、aes_keys読み込み、タッチコントローラー、外部コントローラー、キーボード、
  タッチパネル、カメラ、マイク、ステートセーブ、Manic Emu互換のセーブデータ入出力
- ライセンス: GPLv3-or-later（Azaharコアを利用するため）。ROM・鍵・BIOS等は同梱しない

設計の詳細は [docs/DESIGN.md](docs/DESIGN.md) を参照。

## 状態

開発初期。現在はfrontendの土台（ライブラリ、インポート、aes_keys検証）と
コア統合の検証段階で、まだゲームは起動できない。

## ビルド（Xcode / GitHub Actions）

```sh
sh ./scripts/fetch-azahar.sh
cmake -S . -B build -G Xcode -DCMAKE_SYSTEM_NAME=iOS -DIOS=ON \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0
cmake --build build --config Release
```

GitHub Actions（macos-26）でも同じ手順で未署名IPAを生成する。
デプロイメントターゲットはiOS 15.0、最新SDKでビルドしてLiquid Glassに対応。


