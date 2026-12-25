#ifndef ME2COMIC_IMAGE_ENGINE_H
#define ME2COMIC_IMAGE_ENGINE_H

#include <stdbool.h>
#include <stddef.h>

typedef struct _MagickWand MCImage;

typedef struct {
    unsigned long height;
    unsigned long quality;
    unsigned int jpegComponents;
    bool grayscale;
    double radius;
    double sigma;
    double amount;
    double threshold;
} MCOptions;

typedef struct {
    unsigned long width;
    unsigned long height;
    long x;
} MCCrop;

typedef enum {
    MCSuccess,
    MCCropFailed,
    MCResizeFailed,
    MCGrayscaleFailed,
    MCSharpenFailed,
    MCWriteFailed
} MCRenderStatus;

const char *MCInitialize(void);
void MCShutdown(void);
MCImage *MCReadImage(const char *path, unsigned int *jpegComponents, char *error, size_t capacity);
void MCReleaseImage(MCImage *image);

// Renders in place unless the source is still needed for another page.
MCRenderStatus MCRenderJPEG(MCImage *source, bool keepSource, MCCrop crop, MCOptions options,
                            const char *path, char *error, size_t capacity);

#endif
