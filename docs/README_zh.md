# Me2Comic

[![build](https://github.com/DawnLiExplorer/Me2Comic/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/DawnLiExplorer/Me2Comic/actions/workflows/ci.yml)
[![Swift-6](https://img.shields.io/badge/Swift-6-orange?logo=swift&logoColor=orange)](#)
[![License](https://img.shields.io/badge/License-MIT-blue)](https://opensource.org/licenses/MIT)

[English](../README.md) | [中文](README_zh.md) | [日本語](README_ja.md)

Me2Comic 是一款 macOS 图形界面工具，调用 GraphicsMagick 批量转换与裁剪图片，力求在减小文件体积的同时保留较高画质。最初是我用来处理漫画图片、学习 Swift 时的周末小项目，现在以 MIT 协议开源发布，欢迎试用、修改，或者随便看看～🍻

<div style="display: flex; justify-content: space-between; gap: 20px;">
  <img src="screenshot1.png" style="border: none; width: 32%;" />
  <img src="screenshot2.png" style="border: none; width: 32%;" />
  <img src="screenshot3.png" style="border: none; width: 32%;" />
</div>

## 主要功能

• 将 JPG、JPEG、PNG、WebP、BMP 批量转换为 JPG<br>
• 各项参数调节  
• 多线程  
• 自动裁切超设定阀值图片，均分为两个单页  
• 日志信息  

## 本地化

• 简体中文 | 繁體中文 | English | 日本語  

## 系统要求

- macOS 14.0 及以上版本
- 常规构建使用本机的 GraphicsMagick，可通过 `brew install graphicsmagick` 安装。

### 本地构建内置 GraphicsMagick 的版本

在装有 Xcode 26（Swift 6）、CMake、NASM 和 pkg-config 的 Mac 上，从仓库根目录执行 [`./scripts/build-portable.sh`](../scripts/build-portable.sh)。脚本会下载并编译依赖，生成适用于 Intel 和 Apple 芯片的 `output/portable/Me2Comic.app`。将整个 App 复制到目标 Mac 即可，无需另装 `gm` 或图片编解码库。

此实验版本采用临时签名，未公证。第三方许可见包内的 `Contents/Resources/ThirdPartyNotices.txt`。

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
│   ├── CITY.HUNTER.CE.1-1.jpg  （超出阈值则分切，右侧命名靠前）
│   ├── CITY.HUNTER.CE.1-2.jpg  （左侧）
│   └── CITY.HUNTER.CE.2.jpg    （未超出阈值则直接转换）
├── One Piece Vol.xx/
│   └── ...
└── 漫画3/
    └── ...
</pre>

处理好的图片，我使用 [Me2Press](https://github.com/DawnLiExp/Me2Press) 打包为 mobi 漫画文件。


## 构建与发布:

集齐七颗龙珠 ➔ [Actions](../../../actions) ➔ `🐉 SHENRON! Grant my release wish! ✨` ➔ 喊出咒语 `Run workflow`  
<sub>*（注：等待时间取决于神龙当天心情 🐉✨）*</sub>

### <sub>※ *附注* </sub> 
<sub>※ *应用图标改编自穆夏《黄道十二宫》，版本代号致敬其艺术遗产，与官方项目无任何关联。* </sub>