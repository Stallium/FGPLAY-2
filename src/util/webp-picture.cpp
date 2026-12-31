/* Kept apart from bitmap.cpp: the system headers declare a Rect of their own. */

#include "webp-picture.h"

#include <Accelerate/Accelerate.h>
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <SDL_error.h>
#include <SDL_rwops.h>
#include <SDL_surface.h>
#include <stdlib.h>
#include <string.h>

/* Far above any picture a game can show, far below what would exhaust memory. */
static const Sint64 maxFileSize = 256 * 1024 * 1024;

bool isWebPPicture(SDL_RWops &ops)
{
    const Sint64 start = SDL_RWtell(&ops);
    char head[12];
    const bool read = SDL_RWread(&ops, head, 1, sizeof(head)) == sizeof(head);
    SDL_RWseek(&ops, start, RW_SEEK_SET);
    return read && memcmp(head, "RIFF", 4) == 0 && memcmp(head + 8, "WEBP", 4) == 0;
}

static CFDataRef readAll(SDL_RWops &ops)
{
    const Sint64 size = SDL_RWsize(&ops) - SDL_RWtell(&ops);
    if (size <= 0 || size > maxFileSize)
        return nullptr;
    CFMutableDataRef data = CFDataCreateMutable(nullptr, (CFIndex)size);
    if (!data)
        return nullptr;
    CFDataSetLength(data, (CFIndex)size);
    if (SDL_RWread(&ops, CFDataGetMutableBytePtr(data), 1, (size_t)size) != (size_t)size) {
        CFRelease(data);
        return nullptr;
    }
    return data;
}

static CGImageRef firstFrame(CFDataRef data)
{
    CGImageSourceRef source = CGImageSourceCreateWithData(data, nullptr);
    if (!source)
        return nullptr;
    CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, nullptr);
    CFRelease(source);
    return image;
}

static SDL_Surface *surfaceFrom(CGImageRef image)
{
    // Asking for the picture's own colour space keeps its values as they are.
    CGColorSpaceRef space = CGImageGetColorSpace(image);
    CGColorSpaceRef made = nullptr;
    if (!space || CGColorSpaceGetModel(space) != kCGColorSpaceModelRGB)
        space = made = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);

    vImage_CGImageFormat format;
    memset(&format, 0, sizeof(format));
    format.bitsPerComponent = 8;
    format.bitsPerPixel = 32;
    format.colorSpace = space;
    format.bitmapInfo = (CGBitmapInfo)kCGImageAlphaLast | kCGBitmapByteOrder32Big;

    vImage_Buffer pixels;
    const vImage_Error status =
        vImageBuffer_InitWithCGImage(&pixels, &format, nullptr, image, kvImageNoFlags);
    if (made)
        CGColorSpaceRelease(made);
    if (status != kvImageNoError)
        return nullptr;

    SDL_Surface *surface = SDL_CreateRGBSurfaceWithFormat(
        0, (int)pixels.width, (int)pixels.height, 32, SDL_PIXELFORMAT_RGBA32);
    if (surface) {
        for (vImagePixelCount y = 0; y < pixels.height; ++y)
            memcpy((char *)surface->pixels + y * surface->pitch,
                   (const char *)pixels.data + y * pixels.rowBytes, pixels.width * 4);
    }
    free(pixels.data);
    return surface;
}

SDL_Surface *loadWebPPicture(SDL_RWops &ops)
{
    SDL_Surface *surface = nullptr;
    if (CFDataRef data = readAll(ops)) {
        if (CGImageRef image = firstFrame(data)) {
            surface = surfaceFrom(image);
            CGImageRelease(image);
        }
        CFRelease(data);
    }
    SDL_RWclose(&ops);
    if (!surface)
        SDL_SetError("The WebP picture could not be read");
    return surface;
}
