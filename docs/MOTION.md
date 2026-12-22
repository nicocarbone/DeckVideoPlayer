# Motion: how the pictures in between are made

*Motion* (Video menu, `[display] motion`) shows pictures in between the
frames of a 24-30 fps video, so movement stutters less. This page explains
its shader, `app/share/deckvideoplayer/mpv/shaders/dvp-motion.glsl`, and the
filter that feeds it (`dvp/motion.lua`). The reasons, the scores and what
was tried and dropped are in [DECISIONS](DECISIONS.md) D108 and D109; the
user's side is in [INSTALL](INSTALL.md).

**Inspiration:** [Why Modern TVs NEED the Soap Opera Effect](https://www.youtube.com/watch?v=SKn0oi7CG_Y)
by RTINGS Home Theater (2026, 10 minutes): why the same 24 fps film stutters
more on a modern, fast screen, and the trade-off between stutter and the
"soap opera" look. Motion is meant for the stutter it describes: each frame
held still until the next, worst on an OLED, whose pixels change at once.
The strengths work as it says they do on TVs: the number of new pictures
stays the same, and a lower strength places them closer to the video's own
frames. Differences: TVs usually go up to 120 pictures a second, this goes
to two or three times the video's rate; and the result was scored on how
right its pictures are (D108), not with RTINGS' stutter test. RTINGS has no
part in this app.

- [When it is off](#when-it-is-off)
- [Overview](#overview)
- [The filter: repeated frames](#the-filter-repeated-frames)
- [Parameters](#parameters)
- [What is kept between pictures](#what-is-kept-between-pictures)
- [Phases](#phases)
- [The passes](#the-passes)
- [The values compared](#the-values-compared)
- [Black bars](#black-bars)
- [The search](#the-search)
- [Drawing the picture in between](#drawing-the-picture-in-between)
- [When the real frame is shown instead](#when-the-real-frame-is-shown-instead)
- [Constants](#constants)
- [Cost](#cost)
- [Changing the shader](#changing-the-shader)
- [Known limits](#known-limits)

## When it is off

Off is the default, and then none of this runs: no filter is added, the
shader isn't loaded, and mpv shows the video's own frames as it did before
Motion existed. Checked for v0.11.0: with Motion off, screenshots of three
places in an SDR and an HDR10 clip are identical, bit for bit, to v0.10.8's,
and `vf`, `glsl-shaders` and `glsl-shader-opts` are empty in both.

The same holds while Motion is chosen but can't be used: videos above
31 fps (interlaced ones shown at a frame per field too) or below 8, a
playback speed or a screen that leaves no room for more pictures, and
pictures larger than 3840x2160. The menu's row says why.

## Overview

```
 decoder ──► filter: every frame n times ──► mpv scales it to the screen
                                                      │
       ┌──────────────────── dvp-motion.glsl ─────────┴──────────┐
       │ a new frame?  yes: find what moved since the last one   │
       │ repeats 1 … n-1: draw everything part of the way        │
       │ repeat n:        show the frame itself, and keep it     │
       └─────────────────────────────┬───────────────────────────┘
                                     ▼
              sharpen, grain, CRT look ──► black bars, subtitles, interface
```

The shader hooks `SCALED`, the picture after mpv has scaled it:

- A 4K file costs a Steam Deck no more than a 720p one.
- Subtitles, the interface and the black bars mpv adds are never touched:
  they are drawn later. (Bars that are part of the video are: see
  [Black bars](#black-bars).)
- Grain and CRT lines, which come after it, are drawn anew on each picture.

## The filter: repeated frames

mpv runs shaders for the frames it shows; a shader can't add any. So
`Motion.graph(fps, n)` builds an FFmpeg graph (`split`, `setpts`,
`interleave`) that hands mpv every frame `n` times:

- `n` is 3 where the screen's rate is a multiple of three times the video's
  (24 fps at 72 Hz), else 2 (`Motion.repeats`).
- The copies come *early* and the last one at the frame's own time. With
  `n` = 2 at 24 fps, frame X is handed over 21 ms before its time, when the
  picture half-way between the last frame and X is due, and again at its
  time. The sound stays in sync, with no delay to make up for.
- Only timestamps change. Nothing is copied: hardware frames stay on the GPU.
- Where frames come at uneven times, a copy is early by a part of the gap
  there really is, so that it never comes before the frame before.

## Parameters

Set by `dvp/looks.lua` through `glsl-shader-opts`:

| Parameter | Values | Meaning |
|---|---|---|
| `dvp_motion` | 0; 0.4, 0.7, 1 | *Blend*; *Light*, *Medium*, *Full*: how much of its way each thing goes in the pictures in between. |
| `dvp_motion_n` | 2, 3 | How often each frame is handed over (`n` below). |
| `dvp_motion_hdr` | 0, 1 | Whether the video is HDR (see [The values compared](#the-values-compared)). |

With *Full*, everything is exactly where it should be at that moment: the
"soap opera" look. *Light* moves things only 40 % of that way, so the
frames' own rhythm still shows, only softer.

## What is kept between pictures

mpv's user shaders can declare storage that lives from one picture to the
next. This is all there is:

| Name | Kind | Holds |
|---|---|---|
| `DVPM_STATE` | buffer | The phase, the sums over the picture, its area, the light gain. |
| `DVPM_LAST` | 3840x2160 `rgba16f` (66 MB) | The last video frame, as it was on the screen. A smaller picture uses its top left part. |
| `DVPM_SMALL` | 320x1024 `rg16f` | Small brightness copies: `r` of the picture seen last, `g` of the video frame before. |
| `DVPM_FIELD` | 320x1024 `rgba16f` | The motion found: `rg` the vector, `b` how badly it matches, `a` how few blocks around move alike. |

`DVPM_STATE`, field by field:

| Field | Meaning |
|---|---|
| `dvpm_phase` | Which repeat this is, 1 to `n`. 0: start over. |
| `dvpm_changed` | Pixels of the small copy that differ from the picture before (a sum, cleared by *phase*). |
| `dvpm_stale` | 1: the frame before was never kept, so there is nothing to go from. |
| `dvpm_difference`, `dvpm_far` | How much this frame differs from the one before: the sum, and the mean (0-255). |
| `dvpm_light`, `dvpm_light_last`, `dvpm_gain` | Both frames' brightness, and how many times brighter the new one is (0.25 to 4). |
| `dvpm_error`, `dvpm_disorder`, `dvpm_blocks` | Sums over the motion field, for telling a cut, and how many blocks they are of. |
| `dvpm_seen_left`, `_right`, `_top`, `_bottom` | Where *bars* saw picture (cleared by *picture area*). |
| `dvpm_area`, `dvpm_smaller` | The picture without its black bars (0-1: left, top, right, bottom), and for how many frames it has looked smaller. |
| `dvpm_plain`, `dvpm_linear` | Whether mpv shows the video unscaled, and whether its values are linear light. |
| `dvpm_size` | The picture's size, to notice a new one. |

## Phases

The shader isn't told whether a picture is a new frame or a repeat; it
finds out. A repeat is identical to the picture before, so its small copy
is too. One pixel of difference (over 0.002) makes it a new frame.

| Phase | Picture shown (`n` = 2 / 3) | Work |
|---|---|---|
| 1: a new frame arrived | half / a third of the way | The search, then drawing. |
| 2 with `n` = 3 | two thirds of the way | Drawing only: the motion is kept. |
| `n`: the last repeat | the frame itself, untouched | The frame and its small copy are kept for the next one. |

A frame whose last repeat was dropped was never kept. The next frame then
finds the phase short of `n`, marks itself *stale* and is shown as it is:
dropped frames cost smoothness, never a wrong picture. A new picture size
(another Picture mode, another window) sets the phase to 0 and starts over.

## The passes

In the order they run. "Small" is the picture at 320 pixels wide and the
height that goes with it. Every pass that keeps the last frame, or reads
it, is limited to 3840x2160 (`WHEN`).

| # | Pass | Size | Works in | Does |
|---|---|---|---|---|
| 1 | not scaled | 1x1 | every picture, only if shown 1:1 | Tells pass 2 so. |
| 2 | size | 1x1 | every picture | What the values mean; starts over at a new size. |
| 3 | bars | 64 points per row and column | new frames, not *Blend* | Finds rows and columns with picture in them. |
| 4 | picture area | 1x1 | new frames, not *Blend* | Decides where the picture is between its bars. |
| 5 | small copy | small | every picture | Brightness of this picture, beside the frame before. |
| 6 | new frame? | small | every picture | Compares, and adds up light and difference. |
| 7 | phase | 1x1 | every picture | Decides the phase, *stale*, the light gain. |
| 8-10 | half, quarter, eighth | 160, 80, 40 wide | phase 1, not *Blend* | Smaller copies. |
| 11-14 | search 1/8, 1/4, 1/2, 1 | 40 to 320 wide | phase 1, not *Blend* | Coarse to fine search. |
| 15 | spread | small | phase 1, not *Blend* | Also tries the motions farther away. |
| 16 | tidy | small | phase 1, not *Blend* | Drops odd vectors, keeps the field, measures disorder. |
| 17 | last frame | full | phases 1 to n-1 | The kept frame, as a texture that can be sampled between pixels. |
| 18 | keep this frame | full | phase n | Keeps the frame. |
| 19 | keep the small copy | small | phase n | Keeps its small copy. |
| 20 | edges | small | phases 1 to n-1, not *Blend* | Marks where motions differ, and where they are in doubt. |
| 21 | blend | full | phases 1 to n-1, *Blend* only | Mixes both frames. |
| 22 | frame in between | full | phases 1 to n-1, not *Blend* | Draws the picture. |

Passes 3 and 4 run before the phase is known, so they go by the phase of
the picture before: after phase `n` comes a new frame. If a repeat was
dropped, the bars are looked for one frame later.

Passes that only write to storage save their (empty) output to `DVPM_NONE`,
so that the picture itself goes on unchanged.

## The values compared

What a shader gets at `SCALED` depends on the video (measured in mpv 0.41
with a grey of code 0.42):

| Video | Scaled | Shown 1:1 |
|---|---|---|
| SDR | linear light (0.148) | as coded (0.42) |
| HDR | as coded, PQ (0.42) | as coded, PQ (0.42) |

In linear light a difference between two dark greys is tiny, and one limit
can't fit both kinds. So everything is compared as coded: `coded()` undoes
BT.1886 for a screen of 1000:1 contrast, which is what mpv uses to make SDR
linear. For the many comparisons of the last pass a square root is near
enough. The picture itself is mixed in the values as they arrive.

The small copies hold one brightness, 0.4 R + 0.45 G + 0.15 B. That is more
red and blue than the eye sees: with the usual weights, a blue thing on a
grey wall of the same brightness was invisible to the search.

## Black bars

Many films have their black bars encoded in the picture. That edge is
sharp, still and strong: blocks beside it would find that nothing moves.

*Bars* reads 64 points of each row and column; any above 0.02 makes it
picture. *Picture area* turns this into a rectangle:

- It grows at once, but shrinks only after 48 frames in a row (about 2 s)
  of looking smaller. A dark scene isn't a bar.
- Less than a third of the width or height left: it is taken for the whole
  picture (a title on black).
- Two pixels inside the edge, past the blur of its scaling.

The small copy continues the picture's border over the bars, the last pass
never samples beyond the border, and the bars are shown as they are.

## The search

**The vector.** For each block of the small copy, the search looks for `h`
such that what is half-way *here* was at `here - h` in the last frame and
is at `here + h` in the new one. Looking from the picture in between leaves
no holes and no overlaps in it. `h` is half of the motion.

**The match.** Two blocks of 5x5 small pixels (all 25 points at the two
coarse sizes, 9 of them at the finer ones) are compared by `mismatch()`:

```
  root mean square of (a·gain − b)  −  0.7 · sqrt(4 · covariance(a·gain, b))
```

- *a*, *b*: the block in the last and in the new frame. The gain is one
  number for the whole frame, for fades and flashes.
- The second term is credit for texture both share. A plain wall matches
  itself with any motion, so without it, things in front of plain walls
  vanished. Texture in one of the two only gives no credit.

Each candidate also pays 0.004 for every pixel it is away from the mean of
the motions around it. Where nothing tells one motion from another (a flat
sky), it goes along with its surroundings.

**Coarse to fine.**

| Step | Candidates | Then steps of |
|---|---|---|
| 1/8 | all of ±4 x ±3 pixels | 0.5 |
| 1/4 | 9 around from 1/8, last frame's motion here, none | 0.75 |
| 1/2 | 9 around from 1/4, none | 0.6 |
| 1 | 5 around from 1/2, last frame's motion here, none | 0.6, 0.3 |

±4.5 pixels of 40, twice because `h` is half: things that cross up to about
a fifth of the picture's width from one frame to the next are found.

**Spread.** Each block then tries the motions found 12 and 32 small pixels
away, in six directions each. Thin things (window bars, railings) match
several motions; this gives them the one of what they belong to.

**Spoken for.** A dark place with something bright on both sides can match
the two and show one bright thing passing through it. `spoken()` looks at
both ends of a motion: if each is already explained by another motion that
matches well, taking them costs 0.1 for each end.

**Tidy.** Each block takes the vector of its 3x3 neighbours that is closest
to all of them (a vector median), which drops single wrong ones.

## Drawing the picture in between

`t` is the phase divided by `n`, times the strength. A pixel moved by `2h`
takes from the last frame at `here - 2h·t` and from the new one at
`here + 2h·(1 - t)`, mixed by `t`. If one of the two lies outside the
picture, only the other is used.

**Away from edges** (most of a picture): *edges* found that all motions
around a pixel are within half a small pixel of its own, and match. If the
two samples agree too (difference under 0.05), that is the picture.

**At edges** of what moves, neither the block's motion nor its neighbour's
is sure to be the pixel's. Up to 14 candidates are tried: its own, six at 3
and six at 7 small pixels away, and none. Each one's cost adds up:

1. The difference between both ends, on a small cross of 5 points at the
   screen's size. One point alone gave ragged outlines.
2. 0.3 times the search's block test at this very place. It tells a thin
   thing from the plain wall behind it.
3. A little for coming from farther away (0.01), or for standing still
   (0.02).
4. `spoken()`, as in the search.

They aren't chosen but weighed: `(0.02 / (0.02 + cost - lowest))²`. The best
decides where it is clearly best; near a tie they mix, which looks softer
than a hard, flickering border.

**In doubt**, where few blocks around agree with each other or they match
badly, the result fades to a plain blend of both frames: a soft ghost for a
moment instead of torn pieces.

## When the real frame is shown instead

- At a **cut**: the motion found lies in all directions (mean disorder over
  0.28; cuts give 0.37 or more, motion about 0.1, heavy grain 0.17), or it
  matches badly (mean over 0.06), or the frames differ by more than 50 of
  255 on average. *Blend*, which has no search, goes by the difference
  alone, with a limit of 20.
- When the frame before wasn't kept (*stale*): the first frame, after a
  seek or a dropped repeat, or a new size.
- In a picture more than three times as tall as wide: it has no small copy,
  so its repeats can't be told from new frames.

## Constants

All were tuned by measuring; the scores are in D108 and D109.

| Name | Value | Pass | Meaning |
|---|---|---|---|
| `BLACK` | 0.02 | bars | Coded value up to which a point counts as black. |
| `TEX1`-`TEX4`, `SHARED` | 0.7 | search, spread, in between | Credit for shared texture. |
| `REG1`-`REG4` | 0.004 | search, spread | Cost per pixel away from the motions around. |
| `RING1`, `RING2` | 12, 32 | spread | How far away motions are taken from (small pixels). |
| `SPOKEN` | 0.1 | spread, in between | Cost of an end another motion explains. |
| `AROUND` | 7 | edges | How far around motions are compared (small pixels). |
| `NEAR` | 0.5 | edges | Motions closer than this count as one. |
| `LONE` | 0.2 | edges | Blocks without company: the fade to a blend starts here, and is whole at 0.4. |
| `POOR` | 0.1 | edges | Mismatch: the same, whole at 0.2. |
| `FARTHER` | 0.01 | in between | Cost of a motion from 7 small pixels away (half at 3). |
| `NONE` | 0.02 | in between | Cost of no motion. |
| `TAP` | 1.5 | in between | Reach of the cross compared, in pixels at 1280 wide. |
| `TRUST` | 0.05 | in between | Difference up to which one motion is believed. |
| `BLOCK` | 0.3 | in between | Weight of the block test. |

## Cost

GPU time per picture. *Playback info* (View) shows it on any device, with
Motion's part.

| | *Full* | *Blend* |
|---|---|---|
| Development PC (RTX 4090), 1280x800 | 0.27 ms | 0.11 ms |
| The same, 4K | 1.1 ms | |
| Steam Deck, 4K HDR film (second test build) | about 2.6 ms of 20.9 | |

The final version wasn't timed on a Deck. The search costs the same on any
screen and runs once per video frame; the last pass grows with the screen
and with how much of the picture is edges. mpv also draws twice (or three
times) as many pictures as without Motion, which costs battery by itself.

## Changing the shader

- **`WHEN` can't read `DVPM_STATE`**, only sizes and parameters. Passes
  that aren't due run and return at their start.
- **A pass that binds a texture whose own pass `WHEN` left out is left out
  too, without a word.** That is how *Blend* once did nothing: it must not
  bind `DVPM_WAY` or anything else the search makes.
- **`//!TEXTURE` and `//!PARAM` blocks:** what follows their directives is
  data (pixels, the default value). Put no comments between them.
- **Frame rates prove nothing.** A pass that is left out still plays
  smoothly. Look at where things are: play a box that moves 32 pixels per
  frame, and it has to be 16 further in the picture in between (*Blend*:
  in both places, half visible).
- **Check SDR and HDR, scaled and 1:1**: the values differ.
- `MOTION=full tools/headless-run.sh -- …` starts with it on
  ([DEVELOPMENT](DEVELOPMENT.md)); item 20 of its checklist is for a Deck.
- Scores need real frames to compare with: take 60 fps video, drop every
  other frame, and compare what is drawn with what was dropped.

## Known limits

- Repeated patterns (fences, letters in fast text) can break up in fast
  motion: several motions match equally well.
- What appears from behind something moving is in one frame only. Its edge
  can be torn or soft.
- Very fast or blurred movement shows as a soft ghost.
- The picture starts to change half a frame before the video's own time
  (two thirds with `n` = 3).
- On a fixed 120 Hz screen without VRR, 48 pictures a second come 2 and 3
  refreshes apart.
