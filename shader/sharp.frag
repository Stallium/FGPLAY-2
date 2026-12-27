// Draws pixel art at sizes that are not a whole multiple of it. Every game
// pixel keeps its flat colour; only the screen pixels that straddle two of
// them blend both, so all look the same size without blurring the image.
// The texture must be sampled with linear filtering. At whole scales the
// result is the same as nearest neighbour.

#ifdef GLSLES
	precision highp float;
#endif

uniform sampler2D texture;
uniform vec2 sourceSize;
uniform vec2 texSizeInv;
// Screen pixels per game pixel, never below one.
uniform vec2 scale;
varying vec2 v_texCoord;

void main()
{
	vec2 pixel = v_texCoord * sourceSize;
	vec2 seam = floor(pixel + 0.5);
	pixel = seam + clamp((pixel - seam) * scale, -0.5, 0.5);
	gl_FragColor = texture2D(texture, pixel * texSizeInv);
}
