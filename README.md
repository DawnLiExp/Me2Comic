# Me2Comic

[![build](https://github.com/DawnLiExp/Me2Comic/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/DawnLiExp/Me2Comic/actions/workflows/ci.yml)
[![Swift-6](https://img.shields.io/badge/Swift-6-orange?logo=swift&logoColor=orange)](#)
[![License](https://img.shields.io/badge/License-MIT-blue)](https://opensource.org/licenses/MIT)

[English](README.md) | [中文](docs/README_zh.md) | [日本語](docs/README_ja.md)

Me2Comic is a macOS GUI tool with an embedded GraphicsMagick engine to batch convert and crop images, prioritizing quality while reducing file size. It started as a weekend side project for processing comic images and experimenting with Swift. Now it's open-sourced under the MIT license—feel free to explore, tweak it, or just take a look. 🍻

<div style="display: flex; justify-content: space-between; gap: 20px;">
  <img src="docs/screenshot1.png" style="border: none; width: 32%;" />
  <img src="docs/screenshot2.png" style="border: none; width: 32%;" />
  <img src="docs/screenshot3.png" style="border: none; width: 32%;" />
</div>

## Features

• Batch convert JPG/JPEG/PNG/WebP/BMP → JPG<br>
• Auto-split oversize images (right priority)   
• Parameter controls  
• Multi-threading  
• Task logs  

## Localization

• 简体中文 | 繁體中文 | English | 日本語 

## Requirements

macOS 14.0 or later on Intel or Apple silicon. Copy the entire `Me2Comic.app` to your Mac. The app includes GraphicsMagick and the image codecs it uses.

Me2Comic counts each source image once, including two-page spreads. A new conversion replaces the previous JPEG only after encoding succeeds. If you stop processing, completed pages stay in the output folder. Me2Comic refuses to overwrite source images.

Choose an output parent where each book will have its own folder, separate from every input folder. Me2Comic checks for conflicts before writing any pages.

For scripts, use the [embedded command-line tool](docs/CLI.md) to read saved settings and process one or more books without opening a window.

### Building from source

Use Xcode 26, CMake and pkg-config. From the repository root, run [`./scripts/prepare-engine.sh`](scripts/prepare-engine.sh) before opening the project in Xcode. The script downloads verified source archives, builds static libraries for both architectures and reuses them on subsequent builds. It builds NASM locally if needed.

[`./scripts/build-portable.sh`](scripts/build-portable.sh) runs the preparation step, archives the app and writes a Universal app and ZIP to `output/worker/`. This build is ad-hoc signed and unnotarized. Third-party licenses are included in `Contents/Resources/ThirdPartyNotices.txt`.

## Directory Structure Diagram

Two input modes are supported:

### Mode A — Directory containing image subfolders (original behavior)

Each first-level subdirectory is processed as an independent batch.

**Input**
<pre>
/Volumes/Comics/ToProcess/
├── CITY HUNTER Vol.xx/
│   ├── page001.jpg
│   └── page002.jpg ...
├── One Piece Vol.xx/
│   └── ...
└── Comic 3/
    └── ...
</pre>

### Mode B — Directory containing images directly (single-batch mode)

If the selected directory itself contains image files, all images are processed as one batch. Any subdirectories are ignored.

**Input**
<pre>
/Volumes/Comics/CITY HUNTER Vol.xx/
├── page001.jpg
├── page002.jpg
└── page003.jpg ...
</pre>

### **Output**
<pre>
/Volumes/Comics/Done/
├── CITY HUNTER Vol.xx/
│   ├── CITY.HUNTER.CE.1-1.jpg  (Split if oversized, right half named first)
│   ├── CITY.HUNTER.CE.1-2.jpg  (Left half)
│   └── CITY.HUNTER.CE.2.jpg    (Converted directly if not oversized)
├── One Piece Vol.xx/
│   └── ...
└── Comic 3/
    └── ...
</pre>

Processed images are packed into MOBI comic files using [Me2Press](https://github.com/DawnLiExp/Me2Press).


## Manual packaging

Gather the seven Dragon Balls ➔ [🐉 SHENRON! Package Me2Comic ✨](https://github.com/DawnLiExp/Me2Comic/actions/workflows/7-dragon-balls-release.yml) ➔ `Run workflow`. Select a branch and start the run. Download the Universal ZIP from **Artifacts** on the run summary page. Pushing a tag does not trigger packaging. This workflow creates no tags or GitHub Releases.

<sub>*(Note: Wait time depends on Shenron's cosmic mood 🌌✨)*</sub>

### <sub>※ *Note* </sub> 
<sub>※ *App icon adapted from Mucha's Zodiac, build names honor his legacy. No official affiliation.* </sub>

