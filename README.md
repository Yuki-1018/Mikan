# Mikan

JITを一切使わない、App Store配布を前提としたiOS向けマルチシステム
エミュレータ。3DSを中心に、GB/GBC/GBA、NES、SNES、DS、N64、PS1、PSPに
対応し、GC/Wiiは実験的対応（JITなしでは実速度に届かない場合がある）。
Wii UはMeloCafe（Cemuフォーク）のインタプリタのみを実験的に配線済みだが、
既定ビルドには同梱しない（オプトインビルド・未検証。docs/WIIU.md参照）。
PS2はARMSX2（libretroコア）のインタプリタを実験的対象として配線済みだが、
インタプリタのみのビルドとiOSでの画面提示が未完成のため同梱しない
（オプトインビルドで検証のみ。docs/PS2.md参照）。

- 3DS: AzaharのFastInterp（JITなし環境向けインタプリタ）。Dynarmic JITと
  シェーダJITはビルドから完全に除外
- 他機種: libretroコアを埋め込みframeworkとして同梱（実行時ダウンロードなし）
  - GB/GBC/GBA: mGBA / NES: Mesen / SNES: bsnes / DS: melonDS DS
  - N64: Mupen64Plus-Next（cached interpreter）/ PS1: SwanStation（interpreter）
  - PSP: PPSSPP（IR interpreter）/ GC・Wii: Dolphin（Cached Interpreter、実験的）
- 機能: ライブラリ、チート、ステートセーブ、巻き戻し、速度変更、ディスク交換、
  機種別タッチレイアウト、外部コントローラー、キーボード、ネットプレイ、
  iCloud同期、外部ディスプレイ、動画録画、スキン/カバーアート
  （他エミュレータで有料の機能も含め、すべて無料）
- UI: シンプルで美しいライブラリ中心の設計。Liquid Glass対応、11言語
- ライセンス: GPLv3-or-later。ROM・鍵・BIOS等は同梱しない
- 上記コア名は同梱コアを特定するための事実の記載であり、各プロジェクトの
  提携・推奨・サポートを意味しない。任天堂、ソニー・インタラクティブ
  エンタテインメント等のゲーム機メーカーとも関係ない。帰属とライセンス
  全文は THIRD_PARTY_NOTICES.md とアプリ内ライセンス画面に表示する

設計の詳細は [docs/DESIGN.md](docs/DESIGN.md)、
多機種化の詳細は [docs/MULTISYSTEM.md](docs/MULTISYSTEM.md) を参照。
公式サイト: https://mikan.yuki1018.com/

## ビルド（GitHub Actions）

```sh
sh ./scripts/fetch-azahar.sh
sh ./scripts/fetch-cores.sh
sh ./scripts/build-cores.sh
cmake -S . -B build -G Ninja -DCMAKE_SYSTEM_NAME=iOS -DIOS=ON \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0
cmake --build build --config Release
```

GitHub Actions（macos-26）で未署名IPAを生成する。
デプロイメントターゲットはiOS 17.0。
