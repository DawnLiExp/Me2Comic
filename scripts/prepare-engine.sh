#!/bin/bash
# Build the static dependencies for Me2ComicWorker once, before opening Xcode.
# All generated files and downloaded archives stay in the ignored output directory.
set -euo pipefail
fingerprint="$(shasum -a 256 "$0" | cut -d' ' -f1)"
cd "$(dirname "$0")/.."
work="$PWD/output/engine"
src="$work/sources"
libraries=(core/magick/.libs/libGraphicsMagick.a core/wand/.libs/libGraphicsMagickWand.a
           codecs/lib/lib{jpeg,png16,webpmux,webp,sharpyuv}.a)
prepared() {
    [[ -f "$work/complete" && "$(cat "$work/complete")" == "$fingerprint" ]] || return 1
    [[ -f "$work/ThirdPartyNotices.txt" ]] || return 1
    for arch in x86_64 arm64; do
        [[ -f "$work/include/$arch/wand/wand_api.h" ]] || return 1
    done
    for library in "${libraries[@]}"; do
        [[ -f "$work/lib/${library##*/}" ]] || return 1
    done
}
if prepared; then
    echo "Using prepared GraphicsMagick libraries."
    exit 0
fi

for tool in cmake pkg-config; do
    command -v "$tool" >/dev/null || { echo "Missing build tool: $tool" >&2; exit 1; }
done

mkdir -p "$src" "$work/lib"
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

# Mach-O build_version requires NASM 3 or newer.
if ! nasm -v 2>/dev/null | grep -Eq '^NASM version ([3-9]|[1-9][0-9]+)\.'; then
    fetch https://www.nasm.us/pub/nasm/releasebuilds/3.02/nasm-3.02.tar.xz \
        87336eba53b4acfe917424ab5d500d2b0054d9f5148d35c2273ccf2cfb712f0d
    (cd "$src/nasm-3.02" && ./configure && make -j"$jobs" nasm)
    export PATH="$src/nasm-3.02:$PATH"
fi

engine=GraphicsMagick-1.3.50
jpeg=libjpeg-turbo-3.2.1
png=libpng-1.6.59
webp=libwebp-1.6.0
fetch "https://downloads.sourceforge.net/project/graphicsmagick/graphicsmagick/${engine#GraphicsMagick-}/$engine.tar.xz" \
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
    build="$work/build/$fingerprint/$arch"
    jpeg_options=(-DENABLE_SHARED=OFF -DWITH_TOOLS=OFF -DWITH_TURBOJPEG=OFF -DWITH_JPEG8=ON -DREQUIRE_SIMD=ON)
    if [[ "$arch" == x86_64 ]]; then
        # NASM does not inherit the deployment target from Clang.
        jpeg_options+=("-DCMAKE_ASM_NASM_FLAGS=--pragma \"macho build_version macos,${MACOSX_DEPLOYMENT_TARGET//./,}\"")
    fi
    build_codec "$jpeg" "${jpeg_options[@]}"
    build_codec "$png" -DPNG_SHARED=OFF -DPNG_FRAMEWORK=OFF -DPNG_TOOLS=OFF -DPNG_TESTS=OFF
    build_codec "$webp" -DWEBP_BUILD_{ANIM_UTILS,CWEBP,DWEBP,GIF2WEBP,IMG2WEBP,VWEBP,WEBPINFO,WEBPMUX,EXTRAS}=OFF

    mkdir -p "$build/core"
    (
        cd "$build/core"
        # Keep the host's Homebrew libraries and local paths out of the bundled executable.
        export PKG_CONFIG_LIBDIR=../codecs/lib/pkgconfig PKG_CONFIG_PATH=""
        export PKG_CONFIG="pkg-config --define-variable=libdir=../codecs/lib --define-variable=includedir=../codecs/include"
        export CC="clang -arch $arch" CFLAGS="-O2" CPPFLAGS="-I../codecs/include" LDFLAGS="-L../codecs/lib"
        "../../../../sources/$engine/configure" \
            --build="$(uname -m)-apple-darwin" --host="$arch-apple-darwin" \
            --disable-shared --disable-installed --disable-openmp --disable-dependency-tracking \
            --without-modules --without-magick-plus-plus --without-x --without-ttf \
            --without-{bzlib,gs,heif,jbig,jp2,jxl,lcms2,libzip,lzma,tiff,wmf,xml,zstd}
        for codec in JPEG PNG WEBP; do
            grep -q "^#define Has$codec 1$" magick/magick_config.h || { echo "Missing $codec" >&2; exit 1; }
        done
        make -j"$jobs" magick/libGraphicsMagick.la wand/libGraphicsMagickWand.la
        for module in magick wand; do
            dest="$work/include/$arch/$module"
            mkdir -p "$dest"
            cp "$src/$engine/$module/"*.h "$dest"
            find "$module" -name '*.h' -exec cp {} "$dest" \;
        done
    )
done

for library in "${libraries[@]}"; do
    universal="$work/lib/${library##*/}"
    lipo -create "$work/build/$fingerprint"/{arm64,x86_64}/"$library" -output "$universal"
    lipo "$universal" -verify_arch arm64 x86_64
done

{
    echo "This software is based in part on the work of the Independent JPEG Group."
    for file in "$engine/Copyright.txt" "$jpeg/LICENSE.md" "$jpeg/README.ijg" "$png/LICENSE" "$webp/COPYING" "$webp/PATENTS"; do
        printf '\n\n%s\n\n' "$file"
        cat "$src/$file"
    done
} > "$work/ThirdPartyNotices.txt"

echo "$fingerprint" > "$work/complete"
