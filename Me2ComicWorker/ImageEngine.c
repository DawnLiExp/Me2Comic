#include "ImageEngine.h"
#include "PageResize.h"
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <wand/wand_api.h>

// All supported codecs are linked into this process. Never invoke a delegate program.
static MagickPassFail confirmAccess(ConfirmAccessMode mode, const char *path, ExceptionInfo *exception) {
    return mode == FileExecuteConfirmAccessMode ? MagickFail : MagickPass;
}

const char *MCInitialize(void) {
    ExceptionInfo exception;
    GetExceptionInfo(&exception);
    MagickPassFail status = InitializeMagickEx(NULL, MAGICK_OPT_NO_SIGNAL_HANDER, &exception);
    DestroyExceptionInfo(&exception);
    if (status != MagickPass) return NULL;
    MagickSetConfirmAccessHandler(confirmAccess);
    return MagickPackageName " " MagickLibVersionText " " MagickQuantumDepth;
}

void MCShutdown(void) {
    DestroyMagick();
}

static ExceptionType copyException(MCImage *image, char *error, size_t capacity) {
    ExceptionType severity;
    char *message = MagickGetException(image, &severity);
    strlcpy(error, message, capacity);
    MagickRelinquishMemory(message);
    return severity;
}

// GM's Q8 depth describes decoded pixels, not the original JPEG precision.
// Read only the frame header. Unknown layouts still go through GM unchanged.
static unsigned int jpeg8Components(FILE *input) {
    if (fseek(input, 2, SEEK_SET) != 0) return 0;  // Skip SOI.
    unsigned char marker[4];
    while (fread(marker, 1, sizeof(marker), input) == sizeof(marker) && marker[0] == 0xff) {
        const int tag = marker[1], length = marker[2] * 256 + marker[3];
        if (tag == 0xc0 || tag == 0xc1 || tag == 0xc2) {
            unsigned char frame[6];
            if (fread(frame, 1, sizeof(frame), input) != sizeof(frame) ||
                frame[0] != 8 || length != 8 + 3 * frame[5]) return 0;
            return frame[5];
        }
        // APPn, comment, quantization/Huffman tables and restart interval.
        if (!(tag >= 0xe0 && tag <= 0xef) && tag != 0xfe && tag != 0xdb &&
            tag != 0xc4 && tag != 0xdd) return 0;
        if (length < 2 || fseek(input, length - 2, SEEK_CUR) != 0) return 0;
    }
    return 0;
}

MCImage *MCReadImage(const char *path, unsigned int *jpegComponents, char *error, size_t capacity) {
    FILE *input = fopen(path, "rb");
    if (!input) {
        strlcpy(error, strerror(errno), capacity);
        return NULL;
    }

    // Reject unknown data here. Otherwise ReadImage searches delegates.mgk for
    // another decoder and reports a missing configuration file for a corrupt page.
    unsigned char header[16];
    size_t length = fread(header, 1, sizeof(header), input);
    char format[16];
    if (!GetMagickFileFormat(header, length, format, sizeof(format), NULL) ||
        (strcmp(format, "JPEG") && strcmp(format, "PNG") &&
         strcmp(format, "BMP") && strcmp(format, "WEBP"))) {
        fclose(input);
        return NULL;
    }
    const bool jpeg = strcmp(format, "JPEG") == 0;
    *jpegComponents = jpeg ? jpeg8Components(input) : 0;
    rewind(input);
    MCImage *image = NewMagickWand();
    unsigned int ok = MagickReadImageFile(image, input);
    fclose(input);
    // GM can return a partially decoded JPEG as a successful read. Reject it
    // before rendering either page so it cannot replace a previous output.
    if (!ok || jpeg) {
        ExceptionType severity = copyException(image, error, capacity);
        if (!ok || severity == CorruptImageWarning) {
            DestroyMagickWand(image);
            return NULL;
        }
        if (capacity) error[0] = '\0';
    }
    return image;
}

void MCReleaseImage(MCImage *image) {
    DestroyMagickWand(image);
}

static MCRenderStatus transform(MCImage *image, MCCrop crop, MCOptions options) {
    if (crop.width && !MagickCropImage(image, crop.width, crop.height, crop.x, 0))
        return MCCropFailed;

    // Round only the width of the cropped page. Fitting the rounded width again
    // can reduce the requested height. Widen the product before rounding.
    const unsigned long width = MagickGetImageWidth(image), height = MagickGetImageHeight(image);
    if (!height || !options.height) return MCResizeFailed;
    if (height != options.height) {
        const unsigned __int128 scaled = ((unsigned __int128)width * options.height + height / 2) / height;
        if (scaled > ULONG_MAX) return MCResizeFailed;
        const unsigned long targetWidth = scaled ? (unsigned long)scaled : 1;
        const bool eligible = !crop.width && !options.grayscale && options.amount == 0;
        if (!MCResizePage(image, targetWidth, options.height, eligible ? options.jpegComponents : 0))
            return MCResizeFailed;
    }
    if (options.grayscale && !MagickSetImageColorspace(image, GRAYColorspace))
        return MCGrayscaleFailed;
    if (options.amount > 0 && !MagickUnsharpMaskImage(image, options.radius, options.sigma,
                                                      options.amount, options.threshold))
        return MCSharpenFailed;
    return MCSuccess;
}

static MCRenderStatus writeJPEG(MCImage *image, const char *path, unsigned long quality,
                                char *error, size_t capacity) {
    // The file stream owns the real path, independent of GM's filename syntax.
    if (!MagickSetImageFilename(image, "page.jpg") ||
        !MagickSetImageFormat(image, "JPEG") || !MagickSetCompressionQuality(image, quality))
        return MCWriteFailed;

    FILE *output = fopen(path, "wbx");
    if (!output) {
        strlcpy(error, strerror(errno), capacity);
        return MCWriteFailed;
    }
    unsigned int ok = MagickWriteImageFile(image, output);
    int failed = ferror(output);
    if (fclose(output) != 0 || failed) {
        strlcpy(error, strerror(errno), capacity);
        return MCWriteFailed;
    }
    return ok ? MCSuccess : MCWriteFailed;
}

MCRenderStatus MCRenderJPEG(MCImage *source, bool keepSource, MCCrop crop, MCOptions options,
                            const char *path, char *error, size_t capacity) {
    MCImage *page = keepSource ? MagickGetImage(source) : source;
    if (!page) {
        copyException(source, error, capacity);
        return MCCropFailed;
    }
    MCRenderStatus status = transform(page, crop, options);
    if (status == MCSuccess)
        status = writeJPEG(page, path, options.quality, error, capacity);
    if (status != MCSuccess && !error[0])
        copyException(page, error, capacity);
    if (keepSource) MCReleaseImage(page);
    return status;
}
