#ifndef WEBP_PICTURE_H
#define WEBP_PICTURE_H

struct SDL_RWops;
struct SDL_Surface;

/* SDL_image is built without WebP here, while the player most games ship with
 * reads it. Games do carry WebP pictures, usually under a ".png" name. */

/* Looks at the first bytes only and leaves the reading position where it was. */
bool isWebPPicture(SDL_RWops &ops);

/* Decodes the first frame with the system's own reader: R, G, B, A bytes, not
 * premultiplied and without colour conversion, as SDL_image hands them over.
 * Closes `ops` like SDL_image does. Null on failure, with the SDL error set. */
SDL_Surface *loadWebPPicture(SDL_RWops &ops);

#endif // WEBP_PICTURE_H
