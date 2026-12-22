// Deck Video Player: motion interpolation (docs/DECISIONS.md D108).
//
// Only loaded while Motion is on (Video menu, off by default). How it works,
// pass by pass, with every constant: docs/MOTION.md.
//
// Draws pictures in between the video's own, so 24-30 fps video moves more
// evenly. The app's filter (dvp/motion.lua) hands mpv every frame
// dvp_motion_n times; this shader tells a new frame from a repeat, finds
// what moved between the last frame and the new one, and draws the first
// n-1 of the repeats part of the way. The last one is the frame itself.
//
// Everything runs on the scaled image (SCALED): at the screen's size, so
// a 4K video costs a Steam Deck no more than a 720p one, and black bars,
// subtitles and the app's interface are never touched. Motion is searched
// on small copies, 320 pixels wide on any screen, once per video frame.
//
// Kept from one frame to the next:
//   DVPM_STATE  which repeat this is, how well the search matched, and
//               where the picture is between black bars in the video
//   DVPM_LAST   the last video frame, at the screen's size (up to 4K)
//   DVPM_SMALL  small brightness copies: of the frame seen last (r), and
//               of the video frame before it (g)
//   DVPM_FIELD  the motion found: half the way, in small pixels (rg), and
//               how badly it matches (b), how few around move alike (a)
//
// The passes, in order (n: dvp_motion_n; the phase counts 1 to n):
//   every picture     not scaled, size, small copy, new frame?, phase
//   phase 1 (search)  bars, picture area, half, quarter, eighth,
//                     search 1/8, 1/4, 1/2, 1, spread, tidy
//   phases 1 to n-1   last frame, edges, then "frame in between" or "blend"
//   phase n           keep this frame, keep the small copy; the video's own
//                     frame is shown untouched
// Passes that aren't due return at their start: mpv's WHEN can't read
// DVPM_STATE. A pass that reads a texture whose own pass WHEN left out is
// left out too, silently: "blend" must not read what the search makes.
//
// Units: h and v are HALF the way between the two frames, in pixels of the
// copy at hand ("small pixels": of the 320 wide one). Values are compared
// as coded in the file, 0 to 1. Compute passes that only write to storage
// save to DVPM_NONE, which nothing reads.
//
// Copyright 2026 nicocarbone. GPL-2.0-or-later, like the rest of the app.

//!PARAM dvp_motion
//!DESC How far a frame in between moves: 1 all the way; 0 blends instead
//!TYPE float
//!MINIMUM 0.0
//!MAXIMUM 1.0
1.0

//!PARAM dvp_motion_n
//!DESC How many times each video frame is shown
//!TYPE float
//!MINIMUM 2.0
//!MAXIMUM 3.0
2.0

//!PARAM dvp_motion_hdr
//!DESC Whether the video is HDR (PQ or HLG)
//!TYPE float
//!MINIMUM 0.0
//!MAXIMUM 1.0
0.0

//!BUFFER DVPM_STATE
//!VAR uint dvpm_phase
//!VAR uint dvpm_changed
//!VAR uint dvpm_stale
//!VAR uint dvpm_difference
//!VAR uint dvpm_far
//!VAR uint dvpm_disorder
//!VAR uint dvpm_error
//!VAR uint dvpm_blocks
//!VAR uint dvpm_light
//!VAR uint dvpm_light_last
//!VAR float dvpm_gain
//!VAR uint dvpm_seen_left
//!VAR uint dvpm_seen_right
//!VAR uint dvpm_seen_top
//!VAR uint dvpm_seen_bottom
//!VAR uint dvpm_smaller
//!VAR uint dvpm_plain
//!VAR uint dvpm_linear
//!VAR vec2 dvpm_size
//!VAR vec4 dvpm_area
//!STORAGE

//!TEXTURE DVPM_LAST
//!SIZE 3840 2160
//!FORMAT rgba16f
//!STORAGE

//!TEXTURE DVPM_SMALL
//!SIZE 320 1024
//!FORMAT rg16f
//!STORAGE

//!TEXTURE DVPM_FIELD
//!SIZE 320 1024
//!FORMAT rgba16f
//!STORAGE

//!HOOK SCALED
//!BIND HOOKED
//!BIND DVPM_STATE
//!SAVE DVPM_NONE
//!WIDTH 1
//!HEIGHT 1
//!COMPUTE 1 1
//!WHEN HOOKED.w NATIVE_CROPPED.w = HOOKED.h NATIVE_CROPPED.h = *
//!DESC dvp motion: not scaled
// Runs only where mpv shows the video 1:1, and tells the next pass so.
void hook() { dvpm_plain = 1u; }

//!HOOK SCALED
//!BIND HOOKED
//!BIND DVPM_STATE
//!SAVE DVPM_NONE
//!WIDTH 1
//!HEIGHT 1
//!COMPUTE 1 1
//!WHEN HOOKED.w 3841 < HOOKED.h 2161 < *
//!DESC dvp motion: size
// Every picture: what kind of values arrive, and whether the size changed.
// SDR video arrives as linear light where it was scaled, and as coded in
// the file where not; HDR always as coded (measured in mpv 0.41). All
// comparisons are of coded values: coded() makes them.
void hook() {
    dvpm_linear = dvp_motion_hdr > 0.5 || dvpm_plain > 0u ? 0u : 1u;
    dvpm_plain = 0u;
    // Another size (Picture mode, window): what was kept doesn't fit.
    if (dvpm_size != HOOKED_size) { dvpm_size = HOOKED_size; dvpm_phase = 0u; dvpm_area = vec4(0.0); }
}

//!HOOK SCALED
//!BIND HOOKED
//!BIND DVPM_STATE
//!SAVE DVPM_NONE
//!WIDTH HOOKED.w HOOKED.h +
//!HEIGHT 64
//!COMPUTE 16 16
//!WHEN dvp_motion 0 > HOOKED.w 3841 < HOOKED.h 2161 < * *
//!DESC dvp motion: bars
// One row of 64 threads for each column, then for each row, of the picture:
// a point brighter than black marks its column or row as picture. The
// distances from the far side are kept, so that atomicMax finds both ends.
// Black bars that are part of the video: where the picture starts and ends,
// from 64 points of every column and every row. Not on repeats.
// As coded in the file, 0 (black) to 1: undoes BT.1886 for a 1000:1 screen,
// which is how mpv makes SDR linear, where the values arrive linear.
float coded(float v) { return dvpm_linear > 0u ? (pow(max(v, 0.0), 1.0 / 2.4) - 0.0562) / 0.9438 : v; }
#define BLACK 0.02   // coded: above the noise of compression at a bar's edge
void hook() {
    if (dvpm_phase > 0u && dvpm_phase < uint(dvp_motion_n + 0.5)) return;
    ivec2 p = ivec2(gl_GlobalInvocationID.xy), size = ivec2(HOOKED_size);
    if (p.y > 63 || p.x >= size.x + size.y) return;
    bool column = p.x < size.x;
    int i = column ? p.x : p.x - size.x, j = (2 * p.y + 1) * (column ? size.y : size.x) / 128;
    vec3 c = texelFetch(HOOKED_raw, column ? ivec2(i, j) : ivec2(j, i), 0).rgb;
    if (coded(max(c.r, max(c.g, c.b))) < BLACK) return;
    if (column) { atomicMax(dvpm_seen_left, uint(size.x - i)); atomicMax(dvpm_seen_right, uint(i + 1)); }
    else { atomicMax(dvpm_seen_top, uint(size.y - i)); atomicMax(dvpm_seen_bottom, uint(i + 1)); }
}

//!HOOK SCALED
//!BIND HOOKED
//!BIND DVPM_STATE
//!SAVE DVPM_NONE
//!WIDTH 1
//!HEIGHT 1
//!COMPUTE 1 1
//!WHEN dvp_motion 0 > HOOKED.w 3841 < HOOKED.h 2161 < * *
//!DESC dvp motion: picture area
// Makes dvpm_area out of what "bars" saw, and clears it for the next frame.
// dvpm_area: left, top, right, bottom (0-1). It grows at once and shrinks
// only when smaller for about 2 s: a dark scene isn't a bar.
void hook() {
    if (dvpm_phase > 0u && dvpm_phase < uint(dvp_motion_n + 0.5)) return;
    vec2 size = HOOKED_size;
    vec4 a = vec4(size.x - float(dvpm_seen_left), size.y - float(dvpm_seen_top), float(dvpm_seen_right), float(dvpm_seen_bottom));
    dvpm_seen_left = dvpm_seen_right = dvpm_seen_top = dvpm_seen_bottom = 0u;
    // All black, or next to it: no bars leave less than a third.
    if (any(lessThan(a.zw - a.xy, size / 3.0))) a = vec4(0.0, 0.0, size);
    // Past the edge's own scaling; whole borders stay whole.
    a.xy += 2.0 * vec2(greaterThan(a.xy, vec2(1.0))); a.zw -= 2.0 * vec2(lessThan(a.zw, size - 1.0));
    a /= size.xyxy;
    vec4 was = dvpm_area;
    bool first = was.z <= was.x;
    vec4 both = vec4(min(a.xy, was.xy), max(a.zw, was.zw));
    dvpm_smaller = !first && all(lessThan(abs(a - was), vec4(0.004))) ? 0u : dvpm_smaller + 1u;
    if (first || dvpm_smaller > 48u) { both = a; dvpm_smaller = 0u; }
    dvpm_area = both;
}

//!HOOK SCALED
//!BIND HOOKED
//!BIND DVPM_SMALL
//!BIND DVPM_STATE
//!SAVE DVPM_L1
//!WIDTH 320
//!HEIGHT 320 HOOKED.h * HOOKED.w /
//!COMPONENTS 2
//!WHEN HOOKED.w 3841 < HOOKED.h 2161 < * HOOKED.h HOOKED.w 3 * < *
//!DESC dvp motion: small copy
// r: brightness of this picture, 320 wide, the mean of 16 samples per pixel.
// g: the video frame before, from DVPM_SMALL, side by side for the search.
// Without the bars: next to them, their sharp still edge would decide what
// moves. The picture's border goes on instead.
float coded(float v) { return dvpm_linear > 0u ? (pow(max(v, 0.0), 1.0 / 2.4) - 0.0562) / 0.9438 : v; }
vec4 hook() {
    vec2 st = HOOKED_size / (vec2(320.0, 320.0 * HOOKED_size.y / HOOKED_size.x) * 4.0);
    vec4 area = dvpm_area.z > dvpm_area.x ? dvpm_area : vec4(0.0, 0.0, 1.0, 1.0);   // (not looked for by Blend)
    vec3 c = vec3(0.0);
    for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++)
        c += HOOKED_tex(clamp(HOOKED_pos + (vec2(x, y) - 1.5) * st * HOOKED_pt, area.xy + HOOKED_pt, area.zw - HOOKED_pt)).rgb;
    // Brightness, with more red and blue in it than the eye sees: a blue
    // thing on a grey wall has to show.
    float l = max(coded(dot(c, vec3(0.4, 0.45, 0.15) / 16.0)), 0.0);
    return vec4(l, imageLoad(DVPM_SMALL, ivec2(gl_FragCoord.xy)).g, 0.0, 1.0);
}

//!HOOK SCALED
//!BIND DVPM_L1
//!BIND DVPM_SMALL
//!BIND DVPM_STATE
//!SAVE DVPM_NONE
//!WIDTH DVPM_L1.w
//!HEIGHT DVPM_L1.h
//!COMPUTE 8 8
//!DESC dvp motion: new frame?
// Counts the pixels that differ from the picture seen last (any: it is a new
// frame, repeats are identical), and adds up what "phase" needs: how much
// differs from the video frame before, and both frames' light.
void hook() {
    ivec2 p = ivec2(gl_GlobalInvocationID.xy);
    if (any(greaterThanEqual(p, ivec2(DVPM_L1_size)))) return;
    float now = texelFetch(DVPM_L1_raw, p, 0).r;
    vec4 kept = imageLoad(DVPM_SMALL, p);
    if (abs(now - kept.r) > 0.002) atomicAdd(dvpm_changed, 1u);
    atomicAdd(dvpm_difference, uint(min(abs(now - kept.g), 1.0) * 255.0));
    atomicAdd(dvpm_light, uint(min(now, 4.0) * 1000.0));
    atomicAdd(dvpm_light_last, uint(min(kept.g, 4.0) * 1000.0));
    imageStore(DVPM_SMALL, p, vec4(now, kept.g, 0.0, 0.0));
}

//!HOOK SCALED
//!BIND DVPM_L1
//!BIND DVPM_STATE
//!SAVE DVPM_NONE
//!WIDTH 1
//!HEIGHT 1
//!COMPUTE 1 1
//!DESC dvp motion: phase
// Turns those sums into the state all later passes read: dvpm_phase, 1 for a
// new frame and one more for each repeat; dvpm_stale, there is no last frame
// to go from; dvpm_far, mean difference between the frames (0-255);
// dvpm_gain, how much brighter the new one is.
void hook() {
    if (dvpm_changed > 0u) {
        // (The frame before was never kept: its last repeat was dropped, or
        // this is the first one, or there are no repeats at all.)
        dvpm_stale = dvpm_phase < uint(dvp_motion_n + 0.5) ? 1u : 0u;
        dvpm_phase = 1u;
        dvpm_far = dvpm_difference / uint(DVPM_L1_size.x * DVPM_L1_size.y);
        dvpm_disorder = dvpm_error = dvpm_blocks = 0u;
        // Fades and flashes: the search compares with the last frame made
        // as bright as this one.
        dvpm_gain = clamp((float(dvpm_light) + 100.0) / (float(dvpm_light_last) + 100.0), 0.25, 4.0);
    } else if (dvpm_phase == 0u) {   // the same frame in another size
        dvpm_stale = dvpm_phase = 1u;
    } else {
        dvpm_phase = min(dvpm_phase + 1u, uint(dvp_motion_n + 0.5));
    }
    dvpm_changed = dvpm_difference = dvpm_light = dvpm_light_last = 0u;
}

//!HOOK SCALED
//!BIND DVPM_L1
//!BIND DVPM_STATE
//!SAVE DVPM_L2
//!WIDTH DVPM_L1.w 2 /
//!HEIGHT DVPM_L1.h 2 /
//!COMPONENTS 2
//!WHEN dvp_motion 0 >
//!DESC dvp motion: half
// The small copies at 160, 80 and 40 pixels wide, for the coarse search.
vec4 hook() { return dvpm_phase != 1u ? vec4(0.0) : DVPM_L1_tex(DVPM_L1_pos); }

//!HOOK SCALED
//!BIND DVPM_L2
//!BIND DVPM_STATE
//!SAVE DVPM_L3
//!WIDTH DVPM_L2.w 2 /
//!HEIGHT DVPM_L2.h 2 /
//!COMPONENTS 2
//!WHEN dvp_motion 0 >
//!DESC dvp motion: quarter
vec4 hook() { return dvpm_phase != 1u ? vec4(0.0) : DVPM_L2_tex(DVPM_L2_pos); }

//!HOOK SCALED
//!BIND DVPM_L3
//!BIND DVPM_STATE
//!SAVE DVPM_L4
//!WIDTH DVPM_L3.w 2 /
//!HEIGHT DVPM_L3.h 2 /
//!COMPONENTS 2
//!WHEN dvp_motion 0 >
//!DESC dvp motion: eighth
vec4 hook() { return dvpm_phase != 1u ? vec4(0.0) : DVPM_L3_tex(DVPM_L3_pos); }

// The search. A vector h says that what is here half-way was at -h in the
// last frame and is at +h in the new one. Coarse to fine: every size
// starts from the vectors around it in the smaller one, and a vector far
// from their average has to match clearly better (it keeps flat areas,
// where any vector matches, moving with what is around them).

//!HOOK SCALED
//!BIND DVPM_L4
//!BIND DVPM_STATE
//!SAVE DVPM_V4
//!WIDTH DVPM_L4.w
//!HEIGHT DVPM_L4.h
//!COMPONENTS 4
//!WHEN dvp_motion 0 >
//!DESC dvp motion: search 1/8
// Tries every motion of up to 4 x 3 pixels (each way, half the way), then
// half-pixel steps around the best: things that cross up to about a fifth of
// the picture's width per frame are found.
// mismatch(): the difference between the block at -h in the last frame and
// the one at +h in the new one (root mean square), less TEX4 times the
// texture they share (their covariance). REG4: what each pixel of motion
// costs, so that still wins where nothing tells.
#define TEX4 0.70
#define REG4 0.004
float mismatch(vec2 h) {
    float s = 0.0, e = 0.0, m = 0.0, q = 0.0;
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
        vec2 o = DVPM_L4_pos + vec2(x, y) * DVPM_L4_pt;
        float a = DVPM_L4_tex(o - h * DVPM_L4_pt).g * dvpm_gain, b = DVPM_L4_tex(o + h * DVPM_L4_pt).r;
        s += (a - b) * (a - b); e += a - b; a += b; m += a; q += a * a;
    }
    m /= 25.0;
    e /= 25.0;
    return sqrt(s / 25.0) - TEX4 * sqrt(max(q / 25.0 - m * m - s / 25.0 + e * e, 0.0));
}
vec4 hook() {
    if (dvpm_phase != 1u) return vec4(0.0);
    vec2 best = vec2(0.0);
    float cost = mismatch(best) - 0.002;
    for (int y = -3; y <= 3; y++) for (int x = -4; x <= 4; x++) {
        vec2 h = vec2(x, y);
        float c = mismatch(h) + REG4 * length(h);
        if (c < cost) { cost = c; best = h; }
    }
    vec2 from = best;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        vec2 h = from + 0.5 * vec2(x, y);
        float c = mismatch(h) + REG4 * length(h);
        if (c < cost) { cost = c; best = h; }
    }
    return vec4(best, cost, 1.0);
}

//!HOOK SCALED
//!BIND DVPM_L3
//!BIND DVPM_V4
//!BIND DVPM_STATE
//!BIND DVPM_FIELD
//!SAVE DVPM_V3
//!WIDTH DVPM_L3.w
//!HEIGHT DVPM_L3.h
//!COMPONENTS 4
//!WHEN dvp_motion 0 >
//!DESC dvp motion: search 1/4
// Starts from the 9 motions around in the coarser search, what was here in
// the last frame (DVPM_FIELD) and none; then one round of 0.75 pixel steps.
// REG3: the cost of each pixel away from the mean of those 9.
#define TEX3 0.70
#define REG3 0.004
float mismatch(vec2 h) {
    float s = 0.0, e = 0.0, m = 0.0, q = 0.0;
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
        vec2 o = DVPM_L3_pos + vec2(x, y) * DVPM_L3_pt;
        float a = DVPM_L3_tex(o - h * DVPM_L3_pt).g * dvpm_gain, b = DVPM_L3_tex(o + h * DVPM_L3_pt).r;
        s += (a - b) * (a - b); e += a - b; a += b; m += a; q += a * a;
    }
    m /= 25.0;
    e /= 25.0;
    return sqrt(s / 25.0) - TEX3 * sqrt(max(q / 25.0 - m * m - s / 25.0 + e * e, 0.0));
}
vec4 hook() {
    if (dvpm_phase != 1u) return vec4(0.0);
    vec2 mean = vec2(0.0), v[9];
    for (int i = 0; i < 9; i++) {
        v[i] = 2.0 * DVPM_V4_tex(DVPM_V4_pos + vec2(i % 3 - 1, i / 3 - 1) * DVPM_V4_pt).xy;
        mean += v[i] / 9.0;
    }
    vec2 best = vec2(0.0); float cost = 1e9;
    {
        vec2 was = 0.25 * imageLoad(DVPM_FIELD, ivec2(gl_FragCoord.xy * 4.0)).xy;
        cost = mismatch(was) + REG3 * length(was - mean); best = was;
        float c = mismatch(vec2(0.0)) + REG3 * length(mean);
        if (c < cost) { cost = c; best = vec2(0.0); }
    }
    for (int i = 0; i < 9; i++) {
        float c = mismatch(v[i]) + REG3 * length(v[i] - mean);
        if (c < cost) { cost = c; best = v[i]; }
    }
    vec2 from = best;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        vec2 h = from + 0.75 * vec2(x, y);
        float c = mismatch(h) + REG3 * length(h - mean);
        if (c < cost) { cost = c; best = h; }
    }
    return vec4(best, cost, 1.0);
}

//!HOOK SCALED
//!BIND DVPM_L2
//!BIND DVPM_V3
//!BIND DVPM_STATE
//!SAVE DVPM_V2
//!WIDTH DVPM_L2.w
//!HEIGHT DVPM_L2.h
//!COMPONENTS 4
//!WHEN dvp_motion 0 >
//!DESC dvp motion: search 1/2
// As 1/4, without last frame's motion, with 9 points per block and steps
// of 0.6.
#define TEX2 0.70
#define REG2 0.004
float mismatch(vec2 h) {
    float s = 0.0, e = 0.0, m = 0.0, q = 0.0;
    for (int y = -2; y <= 2; y += 2) for (int x = -2; x <= 2; x += 2) {
        vec2 o = DVPM_L2_pos + vec2(x, y) * DVPM_L2_pt;
        float a = DVPM_L2_tex(o - h * DVPM_L2_pt).g * dvpm_gain, b = DVPM_L2_tex(o + h * DVPM_L2_pt).r;
        s += (a - b) * (a - b); e += a - b; a += b; m += a; q += a * a;
    }
    m /= 9.0;
    e /= 9.0;
    return sqrt(s / 9.0) - TEX2 * sqrt(max(q / 9.0 - m * m - s / 9.0 + e * e, 0.0));
}
vec4 hook() {
    if (dvpm_phase != 1u) return vec4(0.0);
    vec2 mean = vec2(0.0), v[9];
    for (int i = 0; i < 9; i++) {
        v[i] = 2.0 * DVPM_V3_tex(DVPM_V3_pos + vec2(i % 3 - 1, i / 3 - 1) * DVPM_V3_pt).xy;
        mean += v[i] / 9.0;
    }
    vec2 best = vec2(0.0); float cost = mismatch(best) + REG2 * length(mean);
    for (int i = 0; i < 9; i++) {
        float c = mismatch(v[i]) + REG2 * length(v[i] - mean);
        if (c < cost) { cost = c; best = v[i]; }
    }
    vec2 from = best;
    for (int i = 0; i < 8; i++) {
        vec2 h = from + 0.6 * vec2(ivec2(i < 4 ? i % 3 - 1 : (i + 1) % 3 - 1, i < 3 ? -1 : i < 5 ? 0 : 1));
        float c = mismatch(h) + REG2 * length(h - mean);
        if (c < cost) { cost = c; best = h; }
    }
    return vec4(best, cost, 1.0);
}

//!HOOK SCALED
//!BIND DVPM_L1
//!BIND DVPM_V2
//!BIND DVPM_STATE
//!BIND DVPM_FIELD
//!SAVE DVPM_V1
//!WIDTH DVPM_L1.w
//!HEIGHT DVPM_L1.h
//!COMPONENTS 4
//!WHEN dvp_motion 0 >
//!DESC dvp motion: search 1
// As before, at 320 pixels: 5 motions around, last frame's and none, then
// steps of 0.6 and 0.3 pixels. Saves the plain difference (b) for "tidy" and
// "edges": how badly the motion matches.
#define TEX1 0.70
#define REG1 0.004
float raw;   // the plain difference, without the credit for texture
float mismatch(vec2 h) {
    float s = 0.0, e = 0.0, m = 0.0, q = 0.0;
    for (int y = -2; y <= 2; y += 2) for (int x = -2; x <= 2; x += 2) {
        vec2 o = DVPM_L1_pos + vec2(x, y) * DVPM_L1_pt;
        float a = DVPM_L1_tex(o - h * DVPM_L1_pt).g * dvpm_gain, b = DVPM_L1_tex(o + h * DVPM_L1_pt).r;
        s += (a - b) * (a - b); e += a - b; a += b; m += a; q += a * a;
    }
    m /= 9.0;
    e /= 9.0;
    raw = sqrt(s / 9.0);
    return raw - TEX1 * sqrt(max(q / 9.0 - m * m - s / 9.0 + e * e, 0.0));
}
vec4 hook() {
    if (dvpm_phase != 1u) return vec4(0.0);
    vec2 mean = vec2(0.0), v[5];
    for (int i = 0; i < 5; i++) {
        vec2 o = i == 0 ? vec2(0.0) : i < 3 ? vec2(i * 2 - 3, 0) : vec2(0, i * 2 - 7);
        v[i] = 2.0 * DVPM_V2_tex(DVPM_V2_pos + o * DVPM_V2_pt).xy;
        mean += v[i] / 5.0;
    }
    vec2 best = vec2(0.0); float cost, bad;
    {
        vec2 was = 1.0 * imageLoad(DVPM_FIELD, ivec2(gl_FragCoord.xy * 1.0)).xy;
        cost = mismatch(was) + REG1 * length(was - mean); best = was; bad = raw;
        float c = mismatch(vec2(0.0)) + REG1 * length(mean);
        if (c < cost) { cost = c; best = vec2(0.0); bad = raw; }
    }
    for (int i = 0; i < 5; i++) {
        float c = mismatch(v[i]) + REG1 * length(v[i] - mean);
        if (c < cost) { cost = c; best = v[i]; bad = raw; }
    }
    for (float st = 0.6; st > 0.2; st *= 0.5) {
        vec2 from = best;
        for (int i = 0; i < 4; i++) {
            vec2 h = from + st * (i < 2 ? vec2(i * 2 - 1, 0) : vec2(0, i * 2 - 5));
            float c = mismatch(h) + REG1 * length(h - mean);
            if (c < cost) { cost = c; best = h; bad = raw; }
        }
    }
    return vec4(best, bad, 1.0);
}

//!HOOK SCALED
//!BIND DVPM_L1
//!BIND DVPM_V1
//!BIND DVPM_STATE
//!SAVE DVPM_V0
//!WIDTH DVPM_L1.w
//!HEIGHT DVPM_L1.h
//!COMPONENTS 4
//!WHEN dvp_motion 0 >
//!DESC dvp motion: spread
// Each block also tries the motions found 12 and 32 small pixels away, six
// in each ring: thin things get the motion of the rest of what they are part
// of. SPOKEN: the cost of ends that another motion explains.
#define TEX1 0.70
#define REG1 0.004
#define RING1 12.0
#define RING2 32.0
float raw;   // the plain difference, without the credit for texture
float mismatch(vec2 h) {
    float s = 0.0, e = 0.0, m = 0.0, q = 0.0;
    for (int y = -2; y <= 2; y += 2) for (int x = -2; x <= 2; x += 2) {
        vec2 o = DVPM_L1_pos + vec2(x, y) * DVPM_L1_pt;
        float a = DVPM_L1_tex(o - h * DVPM_L1_pt).g * dvpm_gain, b = DVPM_L1_tex(o + h * DVPM_L1_pt).r;
        s += (a - b) * (a - b); e += a - b; a += b; m += a; q += a * a;
    }
    m /= 9.0;
    e /= 9.0;
    raw = sqrt(s / 9.0);
    return raw - TEX1 * sqrt(max(q / 9.0 - m * m - s / 9.0 + e * e, 0.0));
}
#define SPOKEN 0.1
#define RAW z
vec4 field(vec2 x) { return texelFetch(DVPM_V1_raw, clamp(ivec2(floor(x)), ivec2(0), ivec2(DVPM_L1_size) - 1), 0); }
#define FIELD field
// How much what a motion takes from both frames is spoken for: there, a
// motion of its own matches (0-2). Without this, a bright thing on either
// side of a dark place becomes one that passes through it.
float spoken(vec2 x, vec2 v, float side) {   // small pixels; side -1: last frame
    vec2 q = FIELD(x).xy, m = x - side * q; vec4 f = FIELD(m);
    if (distance(f.xy, q) > 0.7) { q = f.xy; m = x - side * q; f = FIELD(m); if (distance(f.xy, q) > 0.7) return 0.0; }
    return smoothstep(0.7, 2.0, distance(q, v)) * (1.0 - smoothstep(0.02, 0.06, f.RAW));
}
vec4 hook() {
    if (dvpm_phase != 1u) return vec4(0.0);
    ivec2 at = ivec2(gl_FragCoord.xy), top = ivec2(DVPM_L1_size) - 1;
    vec2 mean = vec2(0.0), v[13];
    for (int i = 0; i < 13; i++) {
        float r = i == 0 ? 0.0 : i < 7 ? RING1 : RING2, a = 1.047198 * float(i) + (i < 7 ? 0.0 : 0.523599);
        v[i] = texelFetch(DVPM_V1_raw, clamp(at + ivec2(round(r * vec2(cos(a), sin(a)))), ivec2(0), top), 0).xy;
        mean += v[i] / 13.0;
    }
    vec2 best = v[0]; float cost = mismatch(best) + REG1 * length(best - mean), bad = raw;
    vec2 here = gl_FragCoord.xy;
    cost += SPOKEN * (spoken(here - best, best, -1.0) + spoken(here + best, best, 1.0));
    for (int i = 1; i < 13; i++) {
        float c = mismatch(v[i]) + REG1 * length(v[i] - mean);
        if (c >= cost) continue;
        float b = raw;
        c += SPOKEN * (spoken(here - v[i], v[i], -1.0) + spoken(here + v[i], v[i], 1.0));
        raw = b;
        if (c < cost) { cost = c; best = v[i]; bad = raw; }
    }
    return vec4(best, bad, 1.0);
}

// The vector most like its neighbours (drops the odd wrong one), kept for
// the frame's other pictures in between.
//!HOOK SCALED
//!BIND DVPM_V0
//!BIND DVPM_FIELD
//!BIND DVPM_STATE
//!SAVE DVPM_NONE
//!WIDTH DVPM_V0.w
//!HEIGHT DVPM_V0.h
//!COMPUTE 8 8
//!WHEN dvp_motion 0 >
//!DESC dvp motion: tidy
// Also adds up the frame's mismatch and disorder, which tell a cut.
void hook() {
    if (dvpm_phase != 1u) return;
    ivec2 p = ivec2(gl_GlobalInvocationID.xy), top = ivec2(DVPM_V0_size) - 1;
    if (any(greaterThan(p, top))) return;
    vec4 v[9];
    for (int i = 0; i < 9; i++)
        v[i] = texelFetch(DVPM_V0_raw, clamp(p + ivec2(i % 3 - 1, i / 3 - 1), ivec2(0), top), 0);
    float least = 1e9; vec4 r = v[4];
    for (int i = 0; i < 9; i++) {
        float d = 0.0;
        for (int j = 0; j < 9; j++) d += distance(v[i].xy, v[j].xy);
        if (d < least) { least = d; r = v[i]; }
    }
    atomicAdd(dvpm_error, uint(clamp(v[4].z, 0.0, 1.0) * 255.0));
    atomicAdd(dvpm_disorder, uint(min(least / 36.0, 1.0) * 255.0));
    atomicAdd(dvpm_blocks, 1u);
    // (a: how few around move alike; at a clean edge, half of them do.)
    float alike = 0.0;
    for (int i = 0; i < 9; i++) alike += float(distance(v[i].xy, r.xy) < 0.7);
    imageStore(DVPM_FIELD, p, vec4(r.xyz, 1.0 - min(alike / 5.0, 1.0)));
}

//!HOOK SCALED
//!BIND HOOKED
//!BIND DVPM_LAST
//!BIND DVPM_STATE
//!SAVE DVPM_PREV
//!WHEN HOOKED.w 3841 < HOOKED.h 2161 < *
//!DESC dvp motion: last frame
// Storage images can't be sampled between pixels: a copy that can.
vec4 hook() {
    if (dvpm_phase >= uint(dvp_motion_n + 0.5)) return vec4(0.0);
    return imageLoad(DVPM_LAST, ivec2(gl_FragCoord.xy));
}

//!HOOK SCALED
//!BIND HOOKED
//!BIND DVPM_LAST
//!BIND DVPM_STATE
//!SAVE DVPM_NONE
//!COMPUTE 8 8
//!WHEN HOOKED.w 3841 < HOOKED.h 2161 < *
//!DESC dvp motion: keep this frame
// On the frame's last repeat, once nothing needs the older one any more.
void hook() {
    if (dvpm_phase < uint(dvp_motion_n + 0.5)) return;
    ivec2 p = ivec2(gl_GlobalInvocationID.xy);
    if (any(greaterThanEqual(p, ivec2(HOOKED_size)))) return;
    imageStore(DVPM_LAST, p, vec4(texelFetch(HOOKED_raw, p, 0).rgb, 1.0));
}

//!HOOK SCALED
//!BIND DVPM_L1
//!BIND DVPM_SMALL
//!BIND DVPM_STATE
//!SAVE DVPM_NONE
//!WIDTH DVPM_L1.w
//!HEIGHT DVPM_L1.h
//!COMPUTE 8 8
//!DESC dvp motion: keep the small copy
// The same for the small copy: this frame becomes "the frame before".
void hook() {
    if (dvpm_phase < uint(dvp_motion_n + 0.5)) return;
    ivec2 p = ivec2(gl_GlobalInvocationID.xy);
    if (any(greaterThanEqual(p, ivec2(DVPM_L1_size)))) return;
    float now = texelFetch(DVPM_L1_raw, p, 0).r;
    imageStore(DVPM_SMALL, p, vec4(now, now, 0.0, 0.0));
}

//!HOOK SCALED
//!BIND DVPM_L1
//!BIND DVPM_FIELD
//!BIND DVPM_STATE
//!SAVE DVPM_WAY
//!WIDTH DVPM_L1.w
//!HEIGHT DVPM_L1.h
//!COMPONENTS 4
//!WHEN dvp_motion 0 >
//!DESC dvp motion: edges
// The motion, how much motions around differ (b), how badly it matches (a).
#define AROUND 7.0 // small pixels: how far around is looked at
#define NEAR 0.5   // small pixels: motions closer than this are one
#define LONE 0.2   // blocks without company: the fade to a blend starts
#define POOR 0.1   // mismatch: the same
// b: 0, all alike: "frame in between" needs one motion only. 1: an edge.
// 1 to 2: how far to fade to a plain blend.
vec4 hook() {
    if (dvpm_phase >= uint(dvp_motion_n + 0.5) || dvpm_stale > 0u) return vec4(0.0);
    ivec2 p = ivec2(gl_FragCoord.xy), top = ivec2(DVPM_L1_size) - 1;
    vec4 f = imageLoad(DVPM_FIELD, p); vec2 v = f.xy;
    float wide = 0.0; vec2 bad = f.wz;
    for (int k = 0; k < 16; k++) {
        float r = k < 8 ? AROUND : 0.45 * AROUND, a = 0.785398 * float(k);
        vec2 d = vec2(cos(a), sin(a));
        vec4 o = imageLoad(DVPM_FIELD, clamp(p + ivec2(round(d * r)), ivec2(0), top));
        wide = max(wide, distance(o.xy, v)); bad += o.wz;
    }
    bad /= 17.0;
    float doubt = max(smoothstep(LONE, LONE + 0.2, bad.x), smoothstep(POOR, 2.0 * POOR, bad.y));
    return vec4(v, wide < NEAR && doubt == 0.0 ? 0.0 : 1.0 + doubt, f.z);
}

//!HOOK SCALED
//!BIND HOOKED
//!BIND DVPM_PREV
//!BIND DVPM_STATE
//!WHEN dvp_motion 0 = HOOKED.w 3841 < HOOKED.h 2161 < * *
//!DESC dvp motion: blend
// The Blend choice: both frames mixed where they are, no motion.
vec4 hook() {
    vec4 now = HOOKED_texOff(vec2(0.0));
    // (dvpm_far: another scene, nothing to blend. Phase 0: a picture more
    // than three times as tall as wide has no small copy, so its repeats
    // aren't counted.)
    if (dvpm_phase == 0u || dvpm_phase >= uint(dvp_motion_n + 0.5) || dvpm_stale > 0u || dvpm_far > 20u) return now;
    return vec4(mix(DVPM_PREV_tex(HOOKED_pos).rgb, now.rgb, float(dvpm_phase) / dvp_motion_n), now.a);
}

//!HOOK SCALED
//!BIND HOOKED
//!BIND DVPM_PREV
//!BIND DVPM_L1
//!BIND DVPM_STATE
//!BIND DVPM_WAY
//!WHEN dvp_motion 0 > HOOKED.w 3841 < HOOKED.h 2161 < * *
//!DESC dvp motion: frame in between
// Light, Medium and Full. FARTHER: cost of a motion from farther away; TAP:
// reach of the patch compared, in pixels at 1280 wide; NONE: cost of no
// motion; TRUST: largest difference at which one motion is believed without
// trying others; BLOCK, SHARED: weight of the block test, and its credit for
// shared texture (TEX in the search).
#define FARTHER 0.01
#define TAP 1.5
#define NONE 0.02
#define TRUST 0.05
#define BLOCK 0.3
#define SHARED 0.7
vec3 prev(vec2 p) { return DVPM_PREV_tex(clamp(p, dvpm_area.xy, dvpm_area.zw)).rgb; }
vec3 next(vec2 p) { return HOOKED_tex(clamp(p, dvpm_area.xy, dvpm_area.zw)).rgb; }
// Difference as seen: of coded values.
float apart(vec3 a, vec3 b) {
    if (dvpm_linear > 0u) { a = sqrt(max(a, 0.0)); b = sqrt(max(b, 0.0)); }   // (near enough)
    return dot(abs(a - b), vec3(0.333));
}
// As in the search: a block of the small copies, less for texture that both
// frames share. It tells a thin thing from the plain wall behind it.
float block(vec2 v, float t) {
    float s = 0.0, e = 0.0, m = 0.0, q = 0.0;
    for (int y = -2; y <= 2; y += 2) for (int x = -2; x <= 2; x += 2) {
        vec2 o = HOOKED_pos + vec2(x, y) * DVPM_L1_pt;
        float a = DVPM_L1_tex(o - 2.0 * t * v * DVPM_L1_pt).g * dvpm_gain, b = DVPM_L1_tex(o + 2.0 * (1.0 - t) * v * DVPM_L1_pt).r;
        s += (a - b) * (a - b); e += a - b; a += b; m += a; q += a * a;
    }
    m /= 9.0; e /= 9.0;
    return sqrt(s / 9.0) - SHARED * sqrt(max(q / 9.0 - m * m - s / 9.0 + e * e, 0.0));
}
#define SPOKEN 0.1
#define RAW w
vec4 field(vec2 x) { return texelFetch(DVPM_WAY_raw, clamp(ivec2(floor(x)), ivec2(0), ivec2(DVPM_L1_size) - 1), 0); }
#define FIELD field
// How much what a motion takes from both frames is spoken for: there, a
// motion of its own matches (0-2). Without this, a bright thing on either
// side of a dark place becomes one that passes through it.
float spoken(vec2 x, vec2 v, float side) {   // small pixels; side -1: last frame
    vec2 q = FIELD(x).xy, m = x - side * q; vec4 f = FIELD(m);
    if (distance(f.xy, q) > 0.7) { q = f.xy; m = x - side * q; f = FIELD(m); if (distance(f.xy, q) > 0.7) return 0.0; }
    return smoothstep(0.7, 2.0, distance(q, v)) * (1.0 - smoothstep(0.02, 0.06, f.RAW));
}
// Part of the way between the two ends, or the one that is in the picture.
vec3 between(vec2 pa, vec2 pb, vec3 a, vec3 b, float t) {
    bool ina = all(greaterThanEqual(pa, dvpm_area.xy)) && all(lessThanEqual(pa, dvpm_area.zw));
    bool inb = all(greaterThanEqual(pb, dvpm_area.xy)) && all(lessThanEqual(pb, dvpm_area.zw));
    return ina == inb ? mix(a, b, t) : ina ? a : b;
}
vec4 hook() {
    vec4 now = HOOKED_texOff(vec2(0.0));
    if (dvpm_phase >= uint(dvp_motion_n + 0.5) || dvpm_stale > 0u) return now;
    float t = float(dvpm_phase) / dvp_motion_n;
    // Another scene: little matches, or what does lies in all directions
    // (measured: disorder 0.37 or more at cuts, 0.1 in motion, 0.17 in
    // heavy grain).
    float all = 255.0 * float(dvpm_blocks);
    if (dvpm_blocks == 0u || float(dvpm_disorder) > 0.28 * all || float(dvpm_error) > 0.06 * all || dvpm_far > 50u) return now;
    if (any(lessThan(HOOKED_pos, dvpm_area.xy)) || any(greaterThan(HOOKED_pos, dvpm_area.zw))) return now;
    t *= dvp_motion;
    vec2 unit = 2.0 * DVPM_L1_pt;
    vec4 way = DVPM_WAY_tex(HOOKED_pos);
    if (way.z < 0.1) {
        // Most of a picture: everything around moves alike, and matches.
        vec2 h = unit * way.xy, pa = HOOKED_pos - t * h, pb = HOOKED_pos + (1.0 - t) * h;
        vec3 a = prev(pa), b = next(pb);
        if (apart(a, b) < TRUST) return vec4(between(pa, pb, a, b, t), now.a);
    }
    // At edges of what moves: the motions around, and none, by how well
    // each matches on a small patch.
    vec2 g = HOOKED_pos * DVPM_L1_size;
    ivec2 at = ivec2(floor(g)), top = ivec2(DVPM_L1_size) - 1;
    vec2 tried[14], tap = TAP * HOOKED_pt * max(HOOKED_size.x / 1280.0, 0.5), mean = vec2(0.0);
    int n = 0;
    float dist[14];
    for (int k = 0; k < 14; k++) {
        vec2 v = vec2(0.0); float far = 1.0;
        if (k == 0) far = 0.0;
        else if (k < 13) {
            float r = k < 7 ? 3.0 : 7.0, a = 1.047198 * float(k) + (k < 7 ? 0.0 : 0.523599);
            v = vec2(r * cos(a), r * sin(a)); far = k < 7 ? 0.5 : 1.0;
        }
        if (k < 13) { v = texelFetch(DVPM_WAY_raw, clamp(at + ivec2(round(v)), ivec2(0), top), 0).xy; mean += v / 13.0; }
        bool known = false;
        for (int i = 0; i < n; i++) if (distance(tried[i], v) < 0.35) known = true;
        if (known) continue;
        dist[n] = k == 13 ? NONE : FARTHER * far; tried[n++] = v;
    }
    vec3 sum = vec3(0.0); float ws = 0.0, low = 1e9, cost[14]; vec3 shown[14];
    for (int k = 0; k < n; k++) {
        vec2 h = unit * tried[k], pa = HOOKED_pos - t * h, pb = HOOKED_pos + (1.0 - t) * h;
        vec3 a = prev(pa), b = next(pb);
        float d = 0.2 * apart(a, b);
        for (int i = 0; i < 4; i++) {
            vec2 o = tap * vec2(i < 2 ? i * 2 - 1 : 0, i < 2 ? 0 : i * 2 - 5);
            d += 0.2 * apart(prev(pa + o), next(pb + o));
        }
        cost[k] = d + dist[k] + BLOCK * block(tried[k], t)
            + SPOKEN * (spoken(g - 2.0 * t * tried[k], tried[k], -1.0) + spoken(g + 2.0 * (1.0 - t) * tried[k], tried[k], 1.0));
        low = min(low, cost[k]);
        shown[k] = between(pa, pb, a, b, t);
    }
    for (int k = 0; k < n; k++) {
        float w = 0.02 / (0.02 + cost[k] - low); w *= w;
        sum += w * shown[k]; ws += w;
    }
    // Where motions are in disorder, nothing found is right: a soft blend
    // instead of torn pieces.
    vec3 moved = mix(sum / ws, mix(prev(HOOKED_pos), now.rgb, t), clamp(way.z - 1.0, 0.0, 1.0));
    return vec4(moved, now.a);
}
