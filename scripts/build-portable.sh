#!/bin/bash
# Local Universal build. Requires Xcode, CMake, NASM and pkg-config on the build Mac.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$PWD/output/gm-prototype"
src="$work/sources"
mkdir -p "$src"
export MACOSX_DEPLOYMENT_TARGET=14.0
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
jobs="$(sysctl -n hw.ncpu)"

fetch() {
    local url="$1" sha="$2" archive="$src/${1##*/}"
    if [[ ! -f "$archive" ]]; then
        curl -fsSL --retry 2 "$url" -o "$archive.part"
        mv "$archive.part" "$archive"
    fi
    echo "$sha  $archive" | shasum -a 256 --check
    tar -xf "$archive" -C "$src"
}

gm=GraphicsMagick-1.3.50
jpeg=libjpeg-turbo-3.2.1
png=libpng-1.6.59
webp=libwebp-1.6.0
fetch "https://downloads.sourceforge.net/project/graphicsmagick/graphicsmagick/${gm#GraphicsMagick-}/$gm.tar.xz" \
    86d0e17c428ca8fbd7a313879831a2d3cd8f62ff436ab906fdec0b9b83a13d8f
fetch "https://github.com/libjpeg-turbo/libjpeg-turbo/releases/download/${jpeg#libjpeg-turbo-}/$jpeg.tar.gz" \
    c27ad72a68da151177929aa969ae773a2da5ac2af9ce946079314fdac8cece7f
fetch "https://downloads.sourceforge.net/project/libpng/libpng16/${png#libpng-}/$png.tar.xz" \
    d80dd2a38a37f803cb9b6ac7b14bd6e74ddc3b654780a8380bdf93523fdb4389
fetch "https://storage.googleapis.com/downloads.webmproject.org/releases/webp/$webp.tar.gz" \
    e4ab7009bf0629fd11982d4c2aa83964cf244cffba7347ecd39019a9e38c4564

build_codec() {
    local name="$1"
    shift
    cmake -S "$src/$name" -B "$build/$name" -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_OSX_ARCHITECTURES="$arch" -DCMAKE_INSTALL_PREFIX="$build/codecs" \
        -DBUILD_SHARED_LIBS=OFF "$@"
    cmake --build "$build/$name" --parallel "$jobs" --target install
}

for arch in x86_64 arm64; do
    build="$work/build/$arch"
    build_codec "$jpeg" -DENABLE_SHARED=OFF -DWITH_TOOLS=OFF -DWITH_TURBOJPEG=OFF -DWITH_JPEG8=ON -DREQUIRE_SIMD=ON
    build_codec "$png" -DPNG_SHARED=OFF -DPNG_FRAMEWORK=OFF -DPNG_TOOLS=OFF -DPNG_TESTS=OFF
    build_codec "$webp" -DWEBP_BUILD_{ANIM_UTILS,CWEBP,DWEBP,GIF2WEBP,IMG2WEBP,VWEBP,WEBPINFO,WEBPMUX,EXTRAS}=OFF

    mkdir -p "$build/gm"
    (
        cd "$build/gm"
        # Keep the host's Homebrew libraries and local paths out of the bundled executable.
        export PKG_CONFIG_LIBDIR=../codecs/lib/pkgconfig PKG_CONFIG_PATH=""
        export PKG_CONFIG="pkg-config --define-variable=libdir=../codecs/lib --define-variable=includedir=../codecs/include"
        export CC="clang -arch $arch" CFLAGS="-O2" CPPFLAGS="-I../codecs/include" LDFLAGS="-L../codecs/lib"
        "../../../sources/$gm/configure" \
            --build="$(uname -m)-apple-darwin" --host="$arch-apple-darwin" \
            --disable-shared --disable-installed --disable-openmp --disable-dependency-tracking \
            --without-modules --without-magick-plus-plus --without-x --without-ttf \
            --without-{bzlib,gs,heif,jbig,jp2,jxl,lcms2,libzip,lzma,tiff,wmf,xml,zstd}
        for codec in JPEG PNG WEBP; do
            grep -q "^#define Has$codec 1$" magick/magick_config.h || { echo "Missing $codec" >&2; exit 1; }
        done
        make -j"$jobs" utilities/gm
        strip -x utilities/gm
    )
done

xcodebuild -project Me2Comic.xcodeproj -scheme Me2Comic -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$work/DerivedData" \
    ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO build

app="$PWD/output/portable/Me2Comic.app"
ditto "$work/DerivedData/Build/Products/Release/Me2Comic.app" "$app"
helper="$app/Contents/MacOS/gm"
lipo -create "$work"/build/{arm64,x86_64}/gm/utilities/gm -output "$helper"
for binary in "$helper" "$app/Contents/MacOS/Me2Comic"; do
    lipo "$binary" -verify_arch arm64 x86_64
done
otool -arch all -L "$helper" | awk '/^\t/ && $1 !~ /^\/usr\/lib\// {print "Unexpected dependency", $1; exit 1}'

{
    echo "This software is based in part on the work of the Independent JPEG Group."
    for file in "$gm/Copyright.txt" "$jpeg/LICENSE.md" "$jpeg/README.ijg" "$png/LICENSE" "$webp/COPYING" "$webp/PATENTS"; do
        printf '\n\n%s\n\n' "$file"
        cat "$src/$file"
    done
} > "$app/Contents/Resources/ThirdPartyNotices.txt"

codesign --force --sign - --options runtime "$helper"
codesign --force --sign - --options runtime "$app"
codesign --verify --deep --strict "$app"
echo "$app"
