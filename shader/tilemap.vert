uniform mat4 projMat;

uniform vec2 texSizeInv;
uniform vec2 translation;

uniform highp int aniIndex;

attribute vec2 position;
attribute vec2 texCoord;

varying vec2 v_texCoord;

const int nAutotiles = 7;
const float tileW = 32.0;
const float tileH = 32.0;
const float autotileW = 3.0*tileW;
const float autotileH = 4.0*tileW;
const float atAreaW = autotileW;
const float atAreaH = autotileH*float(nAutotiles);
const float atAniOffsetX = 3.0*tileW;
const float atAniOffsetY = tileH;

uniform lowp int atFrames[nAutotiles];

void main()
{
    vec2 tex = texCoord;
    // Atlas edges belong to the tileset, not an eighth autotile. Guard
    // before indexing: multiplying an invalid read/division by zero does
    // not make it safe on a GPU.
    if (tex.x >= 0.0 && tex.y >= 0.0 && tex.x < atAreaW && tex.y < atAreaH)
    {
        lowp int atIndex = int(tex.y / autotileH);
        lowp int frameCount = atFrames[atIndex];
        if (frameCount < 1)
            frameCount = 1;

        lowp int frame = int(aniIndex - frameCount * (aniIndex / frameCount));
        lowp int row = frame / 8;
        lowp int col = frame - 8 * row;
        tex.x += atAniOffsetX * float(col);
        tex.y += atAniOffsetY * float(row);
    }

    gl_Position = projMat * vec4(position + translation, 0, 1);

    v_texCoord = tex * texSizeInv;
}
