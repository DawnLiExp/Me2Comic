# Me2Comic

[![build](https://github.com/DawnLiExplorer/Me2Comic/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/DawnLiExplorer/Me2Comic/actions/workflows/ci.yml)
[![Swift-6](https://img.shields.io/badge/Swift-6-orange?logo=swift&logoColor=orange)](#)
[![License](https://img.shields.io/badge/License-MIT-blue)](https://opensource.org/licenses/MIT)

[English](../README.md) | [中文](README_zh.md) | [日本語](README_ja.md)

Me2Comic は macOS 向けの GUI ツールで、GraphicsMagick を外部コマンドとして呼び出し、画像の一括変換とトリミングを行います。画質を保ちつつファイルサイズを抑えることを重視しています。もともとは Swift の学習と漫画画像の整理を目的とした週末のサイドプロジェクトでしたが、MIT ライセンスのもとでオープンソースとして公開しました。気軽に試したり、カスタマイズして使っていただければ嬉しいです。🍻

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

- macOS 14.0 以降
- 通常のビルドでは Mac にインストールした GraphicsMagick を使用します。`brew install graphicsmagick` で導入できます。

### GraphicsMagick 同梱版のローカルビルド

Xcode 26（Swift 6）、CMake、NASM、pkg-config を用意し、リポジトリのルートで [`./scripts/build-portable.sh`](../scripts/build-portable.sh) を実行します。スクリプトが依存ライブラリをダウンロードしてビルドし、Intel と Apple シリコンの両方に対応した `output/portable/Me2Comic.app` を作成します。アプリ全体をコピーすれば、コピー先の Mac に `gm` や画像コーデックを追加する必要はありません。

この試験版はアドホック署名済みで、未公証です。サードパーティのライセンスはアプリ内の `Contents/Resources/ThirdPartyNotices.txt` にあります。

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
│   ├── CITY.HUNTER.CE.1-1.jpg  （しきい値を超えた場合は分割、右側が先に命名）
│   ├── CITY.HUNTER.CE.1-2.jpg  （左側）
│   └── CITY.HUNTER.CE.2.jpg    （しきい値を超えない場合は直接変換）
├── One Piece Vol.xx/
│   └── ...
└── Comic 3/
    └── ...
</pre>

処理済みの画像は、[Me2Press](https://github.com/DawnLiExp/Me2Press) を使用して mobi 漫画ファイルにパックされています。


## ビルド＆リリース:

七つのドラゴンボールを揃えよ ➔ [Actions](../../../actions) ➔ `🐉 SHENRON! 我が願いを叶えよ! ✨` ➔ 神龍召喚 `Run workflow`  
<sub>*(注: 待機時間は神龍の気分次第 🌪️✨)*</sub>

### <sub>※ *備考* </sub> 
<sub>※ *アプリアイコンはミュシャ作《黄道十二宮》を基にしたAI改作、ビルド名は氏へのオマージュ。非公式利用に限ります。* </sub>