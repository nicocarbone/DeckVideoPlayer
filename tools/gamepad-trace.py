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
  diagonal  flicks 44 degrees off straight down (both axes past 67%): still
            one line each, no page jump (D98)
  hold      the stick held down for COUNT x 100 ms (auto-repeat), wobbling
  straighten  held 44 degrees off down for 0.2 s, then straight down for
            COUNT x 100 ms: the repeat goes on (D98); compare with hold
  speed     right stick flicks up that stray sideways, during a video: one
            step of speed each (D107)
  r3        right stick clicks, 0.4 s apart (normal / last speed, D107)
  trigger   slow R2 pulls through the threshold, with noise, 0.6 s apart:
            one action each (one chapter while a video plays)

Values are sampled every 4 ms (250 Hz), from a fixed random seed, so a
trace is the same every time.
"""
import math
import random
import sys

STEP = 4            # ms between values
MAX = 32767
LEFT_X, LEFT_Y, RIGHT_X, RIGHT_Y, RIGHT_TRIGGER = 0, 1, 2, 3, 5
R3, DPAD_DOWN = 8, 12


def clamp(v):
    return max(-MAX, min(MAX, round(v)))


def flick(lines, rng, direction=1, peak=1.0, wobble=0.0, noise=0.0, ramp=30, hold=80, back=20,
          angle=0.0, straighten=None, stick=(LEFT_X, LEFT_Y)):
    """A stick (the left one) out along Y (1 = down), held, and let go.
    `angle` (degrees) tilts it toward a random side; `straighten` ms into
    the hold it goes back to straight."""
    axis_x, axis_y = stick
    side = rng.choice((-1, 1))
    for t in range(0, ramp + hold + back + STEP, STEP):
        if t <= ramp:
            f = math.sin(t / ramp * math.pi / 2)
        elif t <= ramp + hold:
            f = 1.0
        else:
            f = max(0.0, 1 - (t - ramp - hold) / back)
        a = math.radians(angle if straighten is None or t < ramp + straighten else 0)
        y = direction * f * peak * MAX * math.cos(a)
        if noise and f > 0:
            y += rng.uniform(-noise, noise) * MAX
        x = side * f * peak * MAX * math.sin(a)
        if wobble:
            x += side * wobble * f * MAX * (0.6 + 0.4 * math.sin(t / 15.0))
        lines.append("%d a %d %d" % (STEP, axis_y, clamp(y)))
        if wobble or angle:
            lines.append("0 a %d %d" % (axis_x, clamp(x)))
    lines.append("0 a %d 0" % axis_y)
    lines.append("0 a %d 0" % axis_x)


def trigger_raw(v):
    """SDL maps a virtual controller's raw trigger axis (-32768..32767)
    onto the trigger's 0..32767: a released trigger is -32768, not 0."""
    return max(-MAX - 1, min(MAX, round(2 * v - MAX - 1)))


def pull(lines, rng, noise=0.02, ramp=300, hold=100):
    """A slow R2 pull to the end and back, with noise."""
    for t in range(0, 2 * ramp + hold + STEP, STEP):
        f = min(1.0, t / ramp, max(0.0, (2 * ramp + hold - t) / ramp))
        v = f * MAX + (rng.uniform(-noise, noise) * MAX if f > 0 else 0)
        lines.append("%d a %d %d" % (STEP, RIGHT_TRIGGER, trigger_raw(max(0, v))))
    lines.append("0 a %d %d" % (RIGHT_TRIGGER, trigger_raw(0)))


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
    elif kind == "diagonal":
        for _ in range(count):
            flick(lines, rng, angle=44, noise=0.01)
            lines.append("300 mark flick")
    elif kind == "hold":
        flick(lines, rng, wobble=0.2, noise=0.01, hold=count * 100)
        lines.append("300 mark let go")
    elif kind == "straighten":
        flick(lines, rng, angle=44, noise=0.01, hold=200 + count * 100, straighten=200)
        lines.append("300 mark let go")
    elif kind == "speed":
        for _ in range(count):
            flick(lines, rng, direction=-1, wobble=0.3, noise=0.01, hold=500, stick=(RIGHT_X, RIGHT_Y))
            lines.append("300 mark flick")
    elif kind == "r3":
        for _ in range(count):
            lines += ["0 b %d 1" % R3, "100 b %d 0" % R3, "300 mark click"]
    elif kind == "trigger":
        lines.append("0 a %d %d" % (RIGHT_TRIGGER, trigger_raw(0)))
        for _ in range(count):
            pull(lines, rng)
            lines.append("600 mark pull")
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
