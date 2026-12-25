#include "PageResize.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <wand/wand_api.h>

// Match the Q8 separable filter in GM 1.3.50 (magick/resize.c). At most 2x
// reduction on either axis keeps Lanczos's radius within six source pixels.
enum { MaxSide = 8192, MaxWeights = 12 };

typedef struct {
    size_t first, count;
    double weights[MaxWeights];
} Kernel;

static double sinc(double x) {
    return x == 0 ? 1.0 : sin(M_PI * x) / (M_PI * x);
}

static double filterWeight(double offset, bool lanczos) {
    const double x = fabs(offset);
    if (lanczos) return x < 3.0 ? sinc(x) * sinc(x / 3.0) : 0;

    // Mitchell: GM evaluates the inner polynomial at -1 and the outer one at +1.
    const double b = 1.0 / 3.0, c = 1.0 / 3.0;
    if (x < 1.0 || offset == -1.0)
        return (6 - 2*b)/6 + x*x*((-18 + 12*b + 6*c)/6 + x*((12 - 9*b - 6*c)/6));
    if (x >= 2.0) return 0;
    return (8*b + 24*c)/6 + x*((-12*b - 48*c)/6 + x*((6*b + 30*c)/6 + x*((-b - 6*c)/6)));
}

// Each output coordinate reuses these weights across all rows or columns.
static bool prepareKernels(Kernel *kernels, size_t source, size_t target, bool lanczos) {
    const double factor = (double)target / source;
    const double stretch = fmax(1.0 / factor, 1.0);
    const double radius = (lanczos ? 3.0 : 2.0) * stretch;
    const double scale = 1.0 / stretch;
    for (size_t i = 0; i < target; i++) {
        Kernel *kernel = &kernels[i];
        const double center = (i + 0.5) / factor;
        const size_t first = (size_t)fmax(center - radius + 0.5, 0);
        const size_t end = (size_t)fmin(center + radius + 0.5, source);
        if (end <= first || end - first > MaxWeights) return false;
        kernel->first = first;
        kernel->count = end - first;
        double total = 0;
        for (size_t j = 0; j < kernel->count; j++) {
            kernel->weights[j] = filterWeight(scale * (first + j - center + 0.5), lanczos);
            total += kernel->weights[j];
        }
        if (total != 0.0 && total != 1.0) {
            const double normalization = 1.0 / total;
            for (size_t j = 0; j < kernel->count; j++)
                kernel->weights[j] *= normalization;
        }
    }
    return true;
}

static inline unsigned char rounded(double sample) {
    return sample < 0 ? 0 : sample > 255 ? 255 : (unsigned char)(sample + 0.5);
}

static void horizontal(const unsigned char *in, unsigned char *out, const Kernel *kernels,
                       size_t width, size_t height, size_t targetWidth) {
    for (size_t y = 0; y < height; y++) {
        for (size_t x = 0; x < targetWidth; x++) {
            const Kernel *kernel = &kernels[x];
            const unsigned char *p = in + y * width + kernel->first;
            double sum = 0;
            for (size_t j = 0; j < kernel->count; j++) sum += kernel->weights[j] * p[j];
            out[y * targetWidth + x] = rounded(sum);
        }
    }
}

static void vertical(const unsigned char *in, unsigned char *out, const Kernel *kernels,
                     size_t width, size_t targetHeight, double *row) {
    for (size_t y = 0; y < targetHeight; y++) {
        const Kernel *kernel = &kernels[y];
        memset(row, 0, width * sizeof(*row));
        for (size_t j = 0; j < kernel->count; j++) {
            const unsigned char *p = in + (kernel->first + j) * width;
            const double weight = kernel->weights[j];
            for (size_t x = 0; x < width; x++) row[x] += weight * p[x];
        }
        for (size_t x = 0; x < width; x++) out[y * width + x] = rounded(row[x]);
    }
}

static unsigned char *resizedPixels(MCImage *source, size_t w, size_t h, size_t tw, size_t th,
                                    bool lanczos) {
    // Round after each pass, so changing the order can change individual tones.
    const bool horizontalFirst = tw * h > th * w;
    const size_t rowWidth = horizontalFirst ? tw : w;
    const size_t capacity = w * h > tw * th ? w * h : tw * th;
    unsigned char *pixels = malloc(capacity);
    unsigned char *temp = malloc(rowWidth * (horizontalFirst ? h : th));
    double *row = malloc(rowWidth * sizeof(*row));
    Kernel *x = malloc(tw * sizeof(*x)), *y = malloc(th * sizeof(*y));
    const bool ready = pixels && temp && row && x && y &&
        prepareKernels(x, w, tw, lanczos) && prepareKernels(y, h, th, lanczos) &&
        MagickGetImagePixels(source, 0, 0, w, h, "I", CharPixel, pixels);
    if (ready && horizontalFirst) {
        horizontal(pixels, temp, x, w, h, tw);
        vertical(temp, pixels, y, tw, th, row);
    } else if (ready) {
        vertical(pixels, temp, y, w, th, row);
        horizontal(temp, pixels, x, w, th, tw);
    }
    free(x);
    free(y);
    free(row);
    free(temp);
    if (!ready) {
        free(pixels);
        return NULL;
    }
    return pixels;
}

static unsigned char *grayJPEG(MCImage *image, size_t tw, size_t th, bool nativeGray) {
    const size_t w = MagickGetImageWidth(image), h = MagickGetImageHeight(image);
    if (QuantumDepth != 8 || w > MaxSide || h > MaxSide || tw > MaxSide || th > MaxSide ||
        tw * 2 < w || th * 2 < h || MagickGetImageMatte(image) ||
        MagickGetImageColorspace(image) != RGBColorspace) return NULL;

    unsigned int indexed = 0;
    if (!MagickHasColormap(image, &indexed) || indexed != nativeGray) return NULL;

    // IsGrayImage updates the wand's encoding state. Keep the original intact
    // until both passes have succeeded, including for the GM fallback.
    MCImage *scan = MagickGetImage(image);
    if (!scan) return NULL;
    unsigned int gray = 0;
    unsigned char *pixels = NULL;
    if (MagickIsGrayImage(scan, &gray) && gray) {
        // Direct RGB reduction uses Lanczos. Indexed JPEGs and enlargements use Mitchell.
        const bool lanczos = !nativeGray && (double)tw / w * ((double)th / h) <= 1.0;
        pixels = resizedPixels(scan, w, h, tw, th, lanczos);
    }
    DestroyMagickWand(scan);
    return pixels;
}

bool MCResizePage(MCImage *image, unsigned long width, unsigned long height, unsigned int jpegComponents) {
    const bool nativeGray = jpegComponents == 1;
    unsigned char *pixels = NULL;
    if (nativeGray || jpegComponents == 3)
        pixels = grayJPEG(image, width, height, nativeGray);
    if (!pixels) return MagickResizeImage(image, width, height, UndefinedFilter, 1.0);

    // SampleImage sizes the existing wand, keeping its profiles. All samples
    // are replaced below. Never retry a resize once write-back has started.
    bool ok = MagickSampleImage(image, width, height) &&
        MagickSetImagePixels(image, 0, 0, width, height, "I", CharPixel, pixels);
    free(pixels);
    // Restore the grayscale flag only for sources originally encoded with one component.
    if (ok && nativeGray) {
        unsigned int gray = 0;
        ok = MagickIsGrayImage(image, &gray) && gray;
    }
    return ok;
}
