#version 440
// Liquid Glass shader from MacShell (https://github.com/0-ss/MacShell), MIT License, Copyright (c) 2026 Rickky.
//
// MIT License
//
// Copyright (c) 2026 Rickky
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.
//
// quickdock: changed from MacShell's file: theme tint colour (tintColor), adaptive tint (adaptive), sheen and blurPx 0; every changed line is marked "quickdock:".
// Liquid Glass for the macdock Dock.
//
// quickdock: build with scripts/build-shaders.sh, which writes liquidglass.frag.qsb next to this file (committed).
//
// The shader treats the Dock as a slab of curved glass sitting on top of a live backdrop texture:
//   * a rounded-rect signed distance field gives the distance to the edge and the edge direction
//   * a convex "squircle" bezel profile turns that into a surface normal
//   * Snell's law (refract) turns the normal into a lateral shift of the sampled backdrop
//   * the backdrop is sampled per colour channel (dispersion) through a small disk blur
//   * saturation / tint / milky lift, then specular rim, inner depth shading and a soft drop shadow

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 itemSize;      // whole shader item in px (glass + pad on every side)
    vec2 glassSize;     // the Dock rectangle in px
    vec2 srcSize;       // backdrop texture size in px
    vec2 srcOffset;     // where the item's top-left sits inside the backdrop texture, px
    float pad;          // item padding around the glass (room for the drop shadow)
    float radius;       // corner radius, px
    float bezel;        // width of the refracting rim, px
    float thickness;    // how far the rim shifts the backdrop, px
    float dispersion;   // chromatic split (0 = none)
    float blurPx;       // backdrop blur radius, px
    float tintMix;      // 0..1 amount of flat tint (the "translucency" slider)
    float saturation;   // backdrop saturation boost
    float dark;         // 0 = light mode, 1 = dark mode
    float debug;        // 1 = show the raw backdrop texture (magenta = texture is empty)
    float rim;          // specular edge highlight strength (1 = original strength)
    float grain;        // fine noise amplitude over the whole glass
    float magnify;      // vertical lens magnification of the whole slab
    float shadowAmt;    // drop-shadow strength (1 = original, 0 = none) - appended last so older layouts stay compatible
    float rimTint;      // 0 = white rim (Dock / Menu Bar), 1 = rim + border take a brighter shade of the glass's own colour (widgets)
    float ringW;        // width in px of a thin border line along the very edge (0 = none)
    float flatInner;    // 1 = no inner edge shading (the darker inner rim); 0 = original. Appended last, unset = 0
    vec4 tintColor;     // quickdock: theme tint colour (rgb used), replaces the fixed white / near-black tintC
    float adaptive;     // quickdock: 0..1 extra tint where the blurred backdrop is bright (dark glass) or dark (light glass)
    float sheen;        // quickdock: 0..1 scales the milky lift and the top sheen (1 = MacShell's look, 0 = none, for neutral glass)
};

layout(binding = 1) uniform sampler2D src;

const int   TAPS   = 24;
const float GOLDEN = 2.39996323;

// Natural blur, no "duplicated background" ghosts:
//  * every tap reads a pre-blurred mip level sized to the gap between taps, so the taps overlap into one
//    smooth surface instead of showing as separate copies of the content
//  * Gaussian weights give a soft falloff instead of a hard disk edge
//  * the tap pattern is rotated per pixel (interleaved gradient noise), so any leftover gaps turn into
//    fine grain instead of repeating ghost lines
//  * one shared pattern for all three colour channels (dispersion only shifts the centre)
// Needs `mipmap: true` on the ShaderEffectSource (set in MacBar.qml / MacDock.qml).
// The backdrop's alpha is carried through: a semi-transparent backdrop (a flat colour with alpha,
// like the Settings back / forward pill) makes the glass itself semi-transparent; opaque backdrops
// are unchanged.
vec4 backdropLod(vec2 pItem, float lod)
{
    vec2 uv = (pItem + srcOffset) / srcSize;
    return textureLod(src, clamp(uv, vec2(0.001), vec2(0.999)), lod);
}

float ign(vec2 p)
{
    return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

vec4 blurredDisp(vec2 pItem, vec2 disp, float disperse, float rad)
{
    float R   = blurPx > 0.0 ? max(rad, 0.5) * 1.5 : 0.0;   // quickdock: blurPx 0 means no disk blur, so neutral glass matches the backdrop pixel for pixel
    float gap = R * sqrt(3.14159265 / float(TAPS));        // spacing between neighbouring taps, px
    float lod = R > 0.0 ? clamp(log2(max(gap, 1.0)) + 0.35, 0.0, 6.0) : 0.0;   // quickdock: no blur, no mip blur either
    float rot = ign(gl_FragCoord.xy) * 6.2831853;
    vec4  acc = vec4(0.0);
    float wsum = 0.0;
    for (int i = 0; i < TAPS; ++i) {
        float fi = float(i) + 0.5;
        float r  = sqrt(fi / float(TAPS));
        float a  = fi * GOLDEN + rot;
        float w  = exp(-2.2 * r * r);
        vec2  o  = vec2(cos(a), sin(a)) * r * R;
        vec4  c;
        c.r = backdropLod(pItem + o + disp * (1.0 + disperse), lod).r;
        c.g = backdropLod(pItem + o + disp,                    lod).g;
        c.b = backdropLod(pItem + o + disp * (1.0 - disperse), lod).b;
        acc  += c * w;
        wsum += w;
    }
    // alpha from one extra tap at the centre (backdrops are smooth, so sampling it per tap would not change anything)
    float alpha = backdropLod(pItem, lod).a;
    return vec4(acc.rgb / wsum, alpha);
}

float hash12(vec2 p)
{
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

float roundBox(vec2 q, vec2 hs, float r)
{
    vec2 d = abs(q) - (hs - r);
    return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - r;
}

void main()
{
    vec2 p  = qt_TexCoord0 * itemSize;
    vec2 hs = glassSize * 0.5;
    vec2 q  = p - vec2(pad) - hs;
    float r = min(radius, min(hs.x, hs.y));

    float sd  = roundBox(q, hs, r);               // < 0 inside the glass
    float cov = clamp(0.5 - sd, 0.0, 1.0);        // anti-aliased coverage

    if (debug > 0.5) {
        vec4 s = texture(src, clamp((p + srcOffset) / srcSize, vec2(0.001), vec2(0.999)));
        fragColor = (s.a < 0.01 ? vec4(1.0, 0.0, 1.0, 1.0) : vec4(s.rgb / max(s.a, 1e-3), 1.0)) * cov * qt_Opacity;
        return;
    }

    // ── soft drop shadow (only visible outside the glass) ──
    float sds    = roundBox(q - vec2(0.0, 3.0), hs, r);
    float shadow = 0.30 * shadowAmt * (1.0 - smoothstep(-2.0, 9.0, sds));
    if (sd > 1.0) {
        fragColor = vec4(0.0, 0.0, 0.0, shadow) * qt_Opacity;
        return;
    }

    // ── distance to edge + outward edge direction ──
    float t = max(-sd, 0.0);
    vec2 d2 = abs(q) - (hs - r);
    vec2 sg = vec2(q.x >= 0.0 ? 1.0 : -1.0, q.y >= 0.0 ? 1.0 : -1.0);
    vec2 m  = max(d2, 0.0);
    vec2 g  = (length(m) > 1e-4) ? normalize(m) * sg
                                 : ((d2.x > d2.y) ? vec2(sg.x, 0.0) : vec2(0.0, sg.y));

    // ── convex squircle bezel → surface normal ──
    float bz   = max(bezel, 1.0) * 1.45;           // wider bezel: the glass reads thicker
    float u    = clamp(t / bz, 0.0, 1.0);
    float om   = 1.0 - u;
    float om4  = om * om * om * om;
    float slope = (om * om * om) / pow(max(1.0 - om4, 1e-3), 0.75);
    slope = min(slope, 7.0);
    vec3 n = normalize(vec3(g * slope, 1.0));

    // ── refraction: glass n≈1.5, ray enters straight down ──
    vec3 rd   = refract(vec3(0.0, 0.0, -1.0), n, 1.0 / 1.5);
    vec2 disp = rd.xy / max(-rd.z, 0.2) * thickness * 1.35;

    // the whole slab acts as a gentle vertical lens; blur is crisper right at the curved rim
    vec2 ps = vec2(p.x, (p.y - pad - hs.y) * (1.0 - magnify * 1.5) + pad + hs.y);
    float rad = blurPx * mix(0.45, 1.0, smoothstep(0.0, bz, t));

    // alpha of the backdrop decides how see-through the glass is; rgb comes back straight
    // (divided through by alpha), so opaque backdrops (alpha 1) behave exactly as before
    vec4 b4    = blurredDisp(ps, disp, dispersion * 0.6, rad);
    float aBase = clamp(b4.a, 0.0, 1.0);
    vec3 col = b4.rgb / max(aBase, 1e-3);

    // ── colour grading: vibrancy, tint, milky lift ──
    float l = dot(col, vec3(0.2126, 0.7152, 0.0722));
    float lum = min(l, 1.0);                                       // quickdock: Rec.709 luma of the blurred sample, clamped to 1 (col / alpha can exceed 1)
    col = mix(vec3(l), col, saturation);
    float tintAmt = tintMix + adaptive * mix(1.0 - lum, lum, dark); // quickdock: adaptive tint; dark glass adds more over bright backdrop, light glass over dark
    col = mix(col, tintColor.rgb, clamp(tintAmt, 0.0, 1.0));        // quickdock: theme tint colour instead of MacShell's tintC; amount kept in 0..1
    col += mix(0.055, 0.020, dark) * sheen;                        // quickdock: lift scaled by sheen

    // ── depth: soft top sheen, darker lower inner edge ──
    float ty = clamp((q.y + hs.y) / glassSize.y, 0.0, 1.0);
    col += (1.0 - ty) * mix(0.040, 0.030, dark) * sheen;           // quickdock: top sheen scaled by sheen
    float innerK = 1.0 - clamp(flatInner, 0.0, 1.0);
    col *= 1.0 - 0.12 * exp(-t / 6.0) * clamp(g.y, 0.0, 1.0) * innerK;
    col *= 1.0 - 0.10 * exp(-t / (bz * 0.45)) * innerK;          // thick glass absorbs light toward the edge (heavier feel)

    // colour of the rim / border: white, or (rimTint) a brighter shade of what the glass looks like at this spot
    vec3 rimCol = mix(vec3(0.96, 0.98, 1.0), clamp(col * 1.5 + 0.12, 0.0, 1.0), rimTint);

    // ── specular rim, light from the top-left ──
    vec2  L      = normalize(vec2(-0.55, -0.83));
    float facing = dot(g, L);
    float spec   = pow(max(facing, 0.0), 1.6) + 0.55 * pow(max(-facing, 0.0), 2.2);
    float hair   = exp(-t / 1.1);
    float wide   = exp(-t / 5.0);
    float edgeHi = hair * (0.18 + 0.78 * spec) + wide * 0.10 * (0.30 + spec);
    edgeHi *= rim * mix(0.85, 1.0, dark);
    col += edgeHi * rimCol;

    // meniscus: a soft second highlight inside the rim, like surface tension pulling the liquid together
    float mx  = (t - bz * 0.5) / (bz * 0.2 + 1.0);
    float men = exp(-mx * mx);
    col += men * 0.07 * (0.35 + spec) * rim * rimCol;

    // thin border line right at the edge (anti-aliased), brighter on the lit side
    if (ringW > 0.0) {
        float ring = 1.0 - smoothstep(ringW * 0.5, ringW * 0.5 + 1.0, t);
        col = mix(col, rimCol, ring * (0.55 + 0.35 * clamp(facing * 0.5 + 0.5, 0.0, 1.0)) * clamp(rim / 0.45, 0.0, 1.0));   // quickdock: line strength follows rim
    }

    // ringW < 0: "corner light" border. A line (|ringW| px) that runs all the way round the glass and fades out only at the
    // top-right and bottom-left corners, and takes a bright shade of the backdrop colour at that spot (dynamic: it follows what
    // is behind the glass). Used by the Control Center; everything else keeps ringW >= 0 and is unchanged.
    if (ringW < 0.0) {
        float rw   = -ringW;
        float ring = 1.0 - smoothstep(rw * 0.5, rw * 0.5 + 1.0, t);
        float glow = exp(-t / (rw * 2.2)) * 0.30;
        float fall = max(r * 3.0, 26.0);
        float wTR  = pow(clamp(1.0 - length(q - vec2( hs.x, -hs.y)) / fall, 0.0, 1.0), 1.2);
        float wBL  = pow(clamp(1.0 - length(q - vec2(-hs.x,  hs.y)) / fall, 0.0, 1.0), 1.2);
        float cw   = 1.0 - max(wTR, wBL);
        vec3  ringCol = clamp(col * 2.0 + 0.18, 0.0, 1.0);
        col = mix(col, ringCol, clamp((ring + glow) * cw, 0.0, 1.0) * 0.95);
    }

    // fine triangular-distribution grain, same on every channel so it reads as texture, not colour noise
    float gn = hash12(gl_FragCoord.xy) + hash12(gl_FragCoord.xy * 1.7 + 17.0) - 1.0;
    col += gn * grain;

    col = clamp(col, 0.0, 1.0);

    float aGlass = cov * aBase;                    // the backdrop's transparency becomes the glass's
    float a = aGlass + shadow * (1.0 - aGlass);
    fragColor = vec4(col * aGlass, a) * qt_Opacity;   // premultiplied alpha
}
