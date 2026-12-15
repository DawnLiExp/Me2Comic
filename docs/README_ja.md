# Me2Comic

[![build](https://github.com/DawnLiExp/Me2Comic/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/DawnLiExp/Me2Comic/actions/workflows/ci.yml)
[![Swift-6](https://img.shields.io/badge/Swift-6-orange?logo=swift&logoColor=orange)](#)
[![License](https://img.shields.io/badge/License-MIT-blue)](https://opensource.org/licenses/MIT)

[English](../README.md) | [中文](README_zh.md) | [日本語](README_ja.md)

Me2Comic は macOS 向けの GUI ツールで、内蔵の GraphicsMagick を使い、画像の一括変換とトリミングを行います。画質を保ちつつファイルサイズを抑えることを重視しています。もともとは Swift の学習と漫画画像の整理を目的とした週末のサイドプロジェクトでしたが、MIT ライセンスのもとでオープンソースとして公開しました。気軽に試したり、カスタマイズして使っていただければ嬉しいです。🍻

<div style="display: flex; justify-content: space-between; gap: 20px;">
  <img src="screenshot1.png" style="border: none; width: 32%;" />
  <img src="screenshot2.png" style="border: none; width: 32%;" />
  <img src="screenshot3.png" style="border: none; width: 32%;" />
</div>

## 特徴

• JPG/JPEG/PNG/WebP/BMP → JPG のバッチ変換<br>
• 超大画像の自動分割（右側優先）  
• パラメータ制御  
• マルチスレッド処理  
• タスクログ  

## 対応言語

• 簡体字中国語 | 繁体字中国語 | English | 日本語 

## 動作環境

Intel または Apple シリコン搭載の Mac で、macOS 14.0 以降が必要です。`Me2Comic.app` を丸ごとコピーしてください。GraphicsMagick と画像コーデックはアプリに含まれています。

処理件数は入力画像単位で集計します。見開きを左右に分割しても 1 枚として数えます。同じ画像を再処理すると、両ページの変換に成功してから既存の出力を置き換えます。中止しても処理済みのファイルは残ります。元の画像と出力先が重なる場合は元の画像を保護し、エラーを表示します。

各巻の出力先が互いに重ならず、どの入力フォルダとも重ならないように出力先の親フォルダを選択してください。書き込み前にフォルダの重複を確認します。

スクリプトからは[同梱のコマンドラインツール](CLI.md)で保存済みの設定を読み込み、ウィンドウを開かずに 1 冊または複数冊の画像を処理できます。

### ソースからビルドする

Xcode 26、CMake、pkg-config を用意し、初めてプロジェクトを開く前にリポジトリのルートで [`./scripts/prepare-engine.sh`](../scripts/prepare-engine.sh) を実行します。ソースをダウンロードして検証し、両アーキテクチャ用の静的ライブラリをビルドします。必要に応じて NASM もローカルでビルドします。以降はビルド済みのライブラリを再利用します。

[`./scripts/build-portable.sh`](../scripts/build-portable.sh) を実行すると、依存関係の準備からアーカイブ作成まで行い、ユニバーサル版のアプリと ZIP を `output/worker/` に出力します。このビルドはアドホック署名済みで、未公証です。ライセンスはアプリ内の `Contents/Resources/ThirdPartyNotices.txt` にあります。

## ディレクトリ構造例

2つの入力モードに対応しています：

### モード A — 画像サブフォルダを含むディレクトリ（従来の動作）

第一階層の各サブフォルダが独立したバッチとして処理されます。

**入力**
<pre>
/Volumes/漫画フォルダ/未整理/
├── CITY HUNTER Vol.xx/
│   ├── page001.jpg
│   └── page002.jpg ...
├── One Piece Vol.xx/
│   └── ...
└── Comic 3/
    └── ...
</pre>

### モード B — 画像ファイルを直接含むディレクトリ（単一バッチモード）

選択したディレクトリ直下に画像ファイルが存在する場合、すべての画像を単一バッチとして直接処理します。サブディレクトリは無視されます。

**入力**
<pre>
/Volumes/漫画フォルダ/CITY HUNTER Vol.xx/
├── page001.jpg
├── page002.jpg
└── page003.jpg ...
</pre>

### **出力**
<pre>
/Volumes/漫画フォルダ/完了/
├── CITY HUNTER Vol.xx/
│   ├── CITY.HUNTER.CE.1-1.jpg  （しきい値以上の場合は分割、右側が先に命名）
│   ├── CITY.HUNTER.CE.1-2.jpg  （左側）
│   └── CITY.HUNTER.CE.2.jpg    （しきい値を超えない場合は直接変換）
├── One Piece Vol.xx/
│   └── ...
└── Comic 3/
    └── ...
</pre>

処理済みの画像は、[Me2Press](https://github.com/DawnLiExp/Me2Press) を使用して mobi 漫画ファイルにパックされています。


## 手動パッケージ作成

七つのドラゴンボールを揃えよ ➔ [🐉 SHENRON! Package Me2Comic ✨](https://github.com/DawnLiExp/Me2Comic/actions/workflows/7-dragon-balls-release.yml) ➔ `Run workflow`。ブランチを選んで実行し、完了後に実行結果の **Artifacts** からユニバーサル版の ZIP をダウンロードします。タグのプッシュでは起動せず、タグや GitHub Release も作成しません。

<sub>*(注: 待機時間は神龍の気分次第 🌪️✨)*</sub>

### <sub>※ *備考* </sub> 
<sub>※ *アプリアイコンはミュシャ作《黄道十二宮》を基にしたAI改作、ビルド名は氏へのオマージュ。非公式利用に限ります。* </sub>