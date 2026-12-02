#!/usr/bin/env python3
"""Write a controller trace for tools/virtual-gamepad.c (D97).

    tools/gamepad-trace.py KIND [COUNT] > FILE
    GAMEPAD_TRACE=FILE MODE=flatpak tools/headless-run.sh -- gamepad: gshot:/tmp/after.png

KIND (COUNT moves, default 3; each should move a list by one line):
  dpad      D-pad down presses
  straight  left stick flicks down, perfectly straight
  wobble    flicks down that stray sideways, as a thumb's do
  edge      flicks that stop just past the stick's threshold, with noise
  updown    quick flicks down and up, COUNT more down than up
  hold      the stick held down for COUNT x 100 ms (auto-repeat), wobbling

Values are sampled every 4 ms (250 Hz), from a fixed random seed, so a
trace is the same every time.
"""
import math
import random
import sys

STEP = 4            # ms between values
MAX = 32767
LEFT_X, LEFT_Y = 0, 1
DPAD_DOWN = 12


def flick(lines, rng, direction=1, peak=1.0, wobble=0.0, noise=0.0, ramp=30, hold=80, back=20):
    """The left stick out along Y (1 = down), held, and let go."""
    side = rng.choice((-1, 1))
    for t in range(0, ramp + hold + back + STEP, STEP):
        if t <= ramp:
            f = math.sin(t / ramp * math.pi / 2)
        elif t <= ramp + hold:
            f = 1.0
        else:
            f = max(0.0, 1 - (t - ramp - hold) / back)
        y = direction * f * peak * MAX
        if noise and f > 0:
            y += rng.uniform(-noise, noise) * MAX
        lines.append("%d a %d %d" % (STEP, LEFT_Y, max(-MAX, min(MAX, round(y)))))
        if wobble:
            x = side * wobble * f * MAX * (0.6 + 0.4 * math.sin(t / 15.0))
            lines.append("0 a %d %d" % (LEFT_X, round(x)))
    lines.append("0 a %d 0" % LEFT_Y)
    lines.append("0 a %d 0" % LEFT_X)


def trace(kind, count):
    rng = random.Random(7)
    lines = ["0 mark start %s %d" % (kind, count)]
    if kind == "dpad":
        for _ in range(count):
            lines += ["0 b %d 1" % DPAD_DOWN, "100 b %d 0" % DPAD_DOWN, "300 mark press"]
    elif kind == "straight":
        for _ in range(count):
            flick(lines, rng)
            lines.append("300 mark flick")
    elif kind == "wobble":
        for _ in range(count):
            flick(lines, rng, wobble=0.3, noise=0.01)
            lines.append("300 mark flick")
    elif kind == "edge":
        for _ in range(count):
            flick(lines, rng, peak=0.68, noise=0.02, hold=120)
            lines.append("300 mark flick")
    elif kind == "updown":
        for d in [1, -1, 1] * count:
            flick(lines, rng, direction=d, wobble=0.25, noise=0.01, hold=50)
            lines.append("120 mark flick %+d" % d)
    elif kind == "hold":
        flick(lines, rng, wobble=0.2, noise=0.01, hold=count * 100)
        lines.append("300 mark let go")
    else:
        sys.exit("unknown kind %r (see --help)" % kind)
    lines.append("200 mark end")
    return "\n".join(lines) + "\n"


def main():
    if len(sys.argv) < 2 or sys.argv[1] in ("-h", "--help"):
        print(__doc__.strip())
        return
    count = int(sys.argv[2]) if len(sys.argv) > 2 else 3
    sys.stdout.write(trace(sys.argv[1], count))


if __name__ == "__main__":
    main()
