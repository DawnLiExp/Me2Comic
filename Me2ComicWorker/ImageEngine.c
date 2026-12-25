#include "ImageEngine.h"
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

static void describeError(MCImage *image, char *error, size_t capacity) {
    ExceptionType severity;
    char *message = MagickGetException(image, &severity);
    strlcpy(error, message, capacity);
    MagickRelinquishMemory(message);
}

MCImage *MCReadImage(const char *path, char *error, size_t capacity) {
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
    rewind(input);
    MCImage *image = NewMagickWand();
    unsigned int ok = MagickReadImageFile(image, input);
    fclose(input);
    if (!ok) {
        describeError(image, error, capacity);
        DestroyMagickWand(image);
        return NULL;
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
        if (!MagickResizeImage(image, targetWidth, options.height, UndefinedFilter, 1.0))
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
        describeError(source, error, capacity);
        return MCCropFailed;
    }
    MCRenderStatus status = transform(page, crop, options);
    if (status == MCSuccess)
        status = writeJPEG(page, path, options.quality, error, capacity);
    if (status != MCSuccess && !error[0])
        describeError(page, error, capacity);
    if (keepSource) MCReleaseImage(page);
    return status;
}
