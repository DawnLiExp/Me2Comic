# Me2Comic

[![build](https://github.com/DawnLiExp/Me2Comic/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/DawnLiExp/Me2Comic/actions/workflows/ci.yml)
[![Swift-6](https://img.shields.io/badge/Swift-6-orange?logo=swift&logoColor=orange)](#)
[![License](https://img.shields.io/badge/License-MIT-blue)](https://opensource.org/licenses/MIT)

[English](../README.md) | [中文](README_zh.md) | [日本語](README_ja.md)

Me2Comic 是一款 macOS 图形界面工具，使用内置的 GraphicsMagick 批量转换与裁剪图片，力求在减小文件体积的同时保留较高画质。最初是我用来处理漫画图片、学习 Swift 时的周末小项目，现在以 MIT 协议开源发布，欢迎试用、修改，或者随便看看～🍻

<div style="display: flex; justify-content: space-between; gap: 20px;">
  <img src="screenshot1.png" style="border: none; width: 32%;" />
  <img src="screenshot2.png" style="border: none; width: 32%;" />
  <img src="screenshot3.png" style="border: none; width: 32%;" />
</div>

## 主要功能

• 将 JPG、JPEG、PNG、WebP、BMP 批量转换为 JPG<br>
• 各项参数调节  
• 多线程  
• 自动将达到宽度阈值的图片切分为两个单页，右页优先<br>
• 日志信息  

## 本地化

• 简体中文 | 繁體中文 | English | 日本語  

## 系统要求

支持搭载 Intel 处理器或 Apple 芯片的 Mac，系统要求为 macOS 14.0 及以上版本。将整个 `Me2Comic.app` 复制到目标 Mac 即可，无需另装 GraphicsMagick 或编解码库。

每张原图统计一次，双页切成两张也只计一次。重新处理时，所有分图编码成功后才替换同名成品。中途停止会保留已完成的成品。输出路径与输入原图冲突时，程序会保留原图并报告失败。

请选择输出根目录，让每卷的成品目录彼此独立，并与所有输入目录分开。程序会在写入前检查目录冲突。

脚本可通过[内置命令行工具](CLI.md)读取已保存的参数，处理单卷或多卷图片，无需打开窗口。

### 从源码构建

开发机需要 Xcode 26、CMake 和 pkg-config。首次使用 Xcode 打开项目前，在仓库根目录运行 [`./scripts/prepare-engine.sh`](../scripts/prepare-engine.sh)。脚本会下载并校验源码、编译双架构静态库，必要时在本地构建 NASM。后续构建会复用已准备的依赖。

直接运行 [`./scripts/build-portable.sh`](../scripts/build-portable.sh) 也可完成依赖准备、归档和打包。通用版 App 与 ZIP 位于 `output/worker/`。该构建采用临时签名，未公证。第三方许可见包内的 `Contents/Resources/ThirdPartyNotices.txt`。

## 目录结构示意图

支持两种输入模式：

### 模式 A — 包含图片子文件夹的目录（原有行为）

每个第一层级子文件夹作为独立批次处理。

**输入**
<pre>
/Volumes/漫画目录/待处理漫画目录/
├── CITY HUNTER Vol.xx/
│   ├── page001.jpg
│   └── page002.jpg ...
├── One Piece Vol.xx/
│   └── ...
└── 漫画3/
    └── ...
</pre>

### 模式 B — 直接包含图片的目录（单批次模式）

若所选目录本身包含图片文件，所有图片将作为单一批次直接处理，子目录会被忽略。

**输入**
<pre>
/Volumes/漫画目录/CITY HUNTER Vol.xx/
├── page001.jpg
├── page002.jpg
└── page003.jpg ...
</pre>

### **输出**
<pre>
/Volumes/漫画目录/搞完目录/
├── CITY HUNTER Vol.xx/
│   ├── CITY.HUNTER.CE.1-1.jpg  （达到阈值则分切，右侧命名靠前）
│   ├── CITY.HUNTER.CE.1-2.jpg  （左侧）
│   └── CITY.HUNTER.CE.2.jpg    （未超出阈值则直接转换）
├── One Piece Vol.xx/
│   └── ...
└── 漫画3/
    └── ...
</pre>

处理好的图片，我使用 [Me2Press](https://github.com/DawnLiExp/Me2Press) 打包为 mobi 漫画文件。


## 手动打包

集齐七颗龙珠 ➔ [🐉 SHENRON! Package Me2Comic ✨](https://github.com/DawnLiExp/Me2Comic/actions/workflows/7-dragon-balls-release.yml) ➔ `Run workflow`。选择分支并运行，完成后在本次运行页面的 **Artifacts** 下载通用版 ZIP。推送标签不会触发打包。此工作流不会创建标签或 GitHub Release。

<sub>*（注：等待时间取决于神龙当天心情 🐉✨）*</sub>

### <sub>※ *附注* </sub> 
<sub>※ *应用图标改编自穆夏《黄道十二宫》，版本代号致敬其艺术遗产，与官方项目无任何关联。* </sub>