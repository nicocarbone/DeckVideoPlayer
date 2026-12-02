// Unit tests for analog_key() (D97, D98): how a stick or trigger's axis
// values become one held key. The function is in input/sdl_gamepad_analog.h,
// a file that packaging/flatpak/patches/mpv-gamepad-axes.patch adds to mpv;
// tests/run.sh takes it out of the patch and builds this file around it,
// with made-up key codes.
#include <stdio.h>

#include "sdl_gamepad_analog.h"

enum { AXIS_LX, AXIS_LY, AXIS_TRIGGER };
enum { NONE, LEFT, RIGHT, UP, DOWN, TRIGGER };

static const struct analog_control stick = {
    { AXIS_LX, AXIS_LY }, { { LEFT, RIGHT }, { UP, DOWN } } };
static const struct analog_control trigger = {
    { AXIS_TRIGGER, -1 }, { { -1, TRIGGER }, { -1, -1 } } };

static int checks, failures;

// The key held after values (x, y) when `held` was held; checks it.
static int step(const struct analog_control *c, int x, int y, int held, int want, const char *what)
{
    static const char *names[] = { "none", "left", "right", "up", "down", "trigger" };
    int v[2] = { x, y };
    int got = analog_key(c, v, held);
    checks++;
    if (got != want) {
        failures++;
        printf("FAIL %s: %s, expected %s\n", what,
               got >= 0 && got <= TRIGGER ? names[got] : "?", names[want]);
    }
    return got;
}

int main(void)
{
    int h;

    // A flick down that strays sideways: one key, kept until under 50%.
    h = step(&stick, 0, 24000, NONE, DOWN, "down past 67%");
    h = step(&stick, 9000, 26000, h, DOWN, "sideways wobble");
    h = step(&stick, 0, 17000, h, DOWN, "still over 50%");
    h = step(&stick, 0, 16000, h, NONE, "under 50% lets go");
    h = step(&stick, 0, 21952, h, NONE, "just under 67%");
    h = step(&stick, 0, 21953, h, DOWN, "67%");

    // Diagonals (ISSUES.md XVI 1.1): one direction, kept when straightened.
    h = step(&stick, 23000, 24000, NONE, DOWN, "diagonal: the larger axis");
    h = step(&stick, 24000, 23000, NONE, RIGHT, "diagonal the other way");
    h = step(&stick, 0, 24000, NONE, DOWN, "down");
    h = step(&stick, 24000, 24000, h, DOWN, "then diagonal keeps down");
    h = step(&stick, 14000, 31000, h, DOWN, "then straight keeps down");

    // Turning along the rim switches at about 54 degrees, back at 36.
    h = step(&stick, 0, 32767, NONE, DOWN, "full down");
    h = step(&stick, 25101, 21062, h, DOWN, "rim 50 degrees: still down");
    h = step(&stick, 26841, 18794, h, RIGHT, "rim 55 degrees: right");
    h = step(&stick, 21062, 25101, h, RIGHT, "back to 40 degrees: still right");
    h = step(&stick, 18794, 26841, h, DOWN, "back to 35 degrees: down");

    // Slams across the centre between two values.
    h = step(&stick, 0, -32768, h, UP, "down to full up");
    h = step(&stick, -32768, 0, h, LEFT, "up to full left");
    h = step(&stick, 32767, 0, h, RIGHT, "left to full right");
    h = step(&stick, 0, 0, h, NONE, "centre");

    // Triggers: one axis, positive only.
    h = step(&trigger, 21000, 0, NONE, NONE, "trigger under 67%");
    h = step(&trigger, 22000, 0, h, TRIGGER, "trigger past 67%");
    h = step(&trigger, 17000, 0, h, TRIGGER, "trigger over 50%");
    h = step(&trigger, 16000, 0, h, NONE, "trigger under 50%");
    h = step(&trigger, -32768, 0, h, NONE, "trigger negative");

    printf("[gamepad] %d checks, %d failures\n", checks, failures);
    return failures != 0;
}
