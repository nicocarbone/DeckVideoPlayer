// Deck Video Player: sharpening (docs/DECISIONS.md D112).
//
// Brings out the detail that scaling and compression soften, on the scaled
// image (SCALED), before grain and the CRT look. An unsharp mask with two
// limits, so that it doesn't look "sharpened":
//   - a pixel never goes far past the brightest or darkest one around it:
//     edges get steeper, without the bright and dark outlines (halos) of
//     plain sharpening (the idea of AMD's CAS; no code of it is used);
//   - differences as small as noise, film grain or compression are left
//     alone.
// Only the brightness is changed, so edges don't get coloured fringes.
//
// Copyright 2026 nicocarbone. GPL-2.0-or-later, like the rest of the app.

//!PARAM dvp_sharpen
//!DESC Sharpening amount (set by the app)
//!TYPE float
//!MINIMUM 0.0
//!MAXIMUM 4.0
1.0

//!PARAM dvp_linear
//!DESC When SDR arrives as linear light: 0 never, 1 scaled down, 2 scaled (set by the app)
//!TYPE float
//!MINIMUM 0.0
//!MAXIMUM 2.0
2.0

//!PARAM dvp_hdr
//!DESC Whether the video is HDR (set by the app)
//!TYPE float
//!MINIMUM 0.0
//!MAXIMUM 1.0
0.0

//!HOOK SCALED
//!BIND HOOKED
//!DESC Deck Video Player: sharpen

const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);
// Differences well below this (of 1, as coded) are taken for noise.
#define NOISE 0.006
// How far past its neighbours a pixel may go, as a share of their range.
// Less for HDR: there white isn't the limit, and the same step in the
// file's values is a larger one in light.
#define OVERSHOOT (dvp_hdr > 0.5 ? 0.03 : 0.08)

// Whether the values arrive as linear light: where mpv scales SDR video,
// by its options. Not shown 1:1, nor HDR: those are as coded in the file.
bool is_linear() {
    vec2 scale = HOOKED_size / input_size;
    if (any(lessThan(scale, vec2(0.9995)))) return dvp_linear > 0.5;
    return dvp_linear > 1.5 && any(greaterThan(scale, vec2(1.0005)));
}

bool linear;

// Sharpened as the eye sees it: on values as coded.
vec3 coded(vec3 c) { return linear ? pow(max(c, vec3(0.0)), vec3(1.0 / 2.4)) : c; }
float bright(vec3 c) {
    float l = dot(c, LUMA);
    return linear ? pow(max(l, 0.0), 1.0 / 2.4) : l;
}
float luma(vec2 offset) { return bright(HOOKED_texOff(offset).rgb); }

vec4 hook() {
    linear = is_linear();
    vec2 scale = HOOKED_size / input_size;
    // The neighbours: about a pixel of the video away where it is enlarged
    // (nearer ones hold the same detail), else the screen's next pixel.
    float r = clamp(max(scale.x, scale.y) * 0.7, 1.0, 4.0);

    vec3 c = HOOKED_tex(HOOKED_pos).rgb;
    float m = bright(c);
    c = coded(c);
    float n = luma(vec2(0.0, -r)), s = luma(vec2(0.0, r));
    float w = luma(vec2(-r, 0.0)), e = luma(vec2(r, 0.0));
    float nw = luma(vec2(-r, -r)), ne = luma(vec2(r, -r));
    float sw = luma(vec2(-r, r)), se = luma(vec2(r, r));

    float around = ((n + s + w + e) * 2.0 + nw + ne + sw + se) / 12.0;
    float lo = min(m, min(min(min(n, s), min(w, e)), min(min(nw, ne), min(sw, se))));
    float hi = max(m, max(max(max(n, s), max(w, e)), max(max(nw, ne), max(sw, se))));

    float d = m - around;
    d *= d * d / (d * d + NOISE * NOISE);
    float past = OVERSHOOT * (hi - lo);
    float to = clamp(m + dvp_sharpen * d, lo - past, hi + past);

    // (Never pushed past the largest value there is, 10,000 nits in HDR.)
    c = clamp(c + (to - m), vec3(0.0), max(c, vec3(1.0)));
    return vec4(linear ? pow(c, vec3(2.4)) : c, 1.0);
}
