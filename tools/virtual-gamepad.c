// A virtual game controller for tests in headless gamescope (D97): no
// controller or /dev/uinput needed. Preloaded into the Flatpak's mpv
// (LD_PRELOAD, set by tools/headless-run.sh GAMEPAD_TRACE=…): when mpv
// starts SDL's game controller subsystem, this attaches an SDL virtual
// controller, which mpv opens like a real one, and replays a trace into it.
//
//   DVP_GAMEPAD_TRACE=FILE  the trace (tools/gamepad-trace.py writes them):
//                           "<wait ms> a <axis> <value>"    set an axis
//                           "<wait ms> b <button> <0|1>"    set a button
//                           "<wait ms> mark <text>"         log a line
//                           SDL numbering: axis 0/1 left stick X/Y (down is
//                           positive), 4/5 triggers; button 11-14 D-pad
//                           up/down/left/right, 0 A, 1 B.
//   DVP_GAMEPAD_GO=FILE     the replay starts once FILE exists, and writes
//                           FILE.done when it's over (mpv-ipc.py "gamepad:")
//
// Built against the Flatpak's SDK by tools/build-virtual-gamepad.sh.
#include <SDL.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static int vindex = -1;

static double now_ms(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1000.0 + ts.tv_nsec / 1e6;
}

static void sleep_ms(double ms)
{
    if (ms <= 0)
        return;
    struct timespec ts;
    ts.tv_sec = (time_t)(ms / 1000);
    ts.tv_nsec = (long)((ms - ts.tv_sec * 1000.0) * 1e6);
    nanosleep(&ts, NULL);
}

static void *replay(void *arg)
{
    (void)arg;
    const char *trace = getenv("DVP_GAMEPAD_TRACE");
    const char *go = getenv("DVP_GAMEPAD_GO");
    while (go && access(go, F_OK) != 0)
        sleep_ms(20);
    SDL_Joystick *joy = SDL_JoystickOpen(vindex);
    FILE *f = fopen(trace, "r");
    if (!joy || !f) {
        fprintf(stderr, "virtual-gamepad: can't replay %s (%s)\n", trace, joy ? "no file" : SDL_GetError());
        return NULL;
    }
    char line[256];
    double t0 = now_ms(), due = t0;
    int values = 0;
    while (fgets(line, sizeof line, f)) {
        char *hash = strchr(line, '#');
        if (hash)
            *hash = 0;
        double wait;
        char kind[8];
        int index, value;
        int n = sscanf(line, "%lf %7s %d %d", &wait, kind, &index, &value);
        if (n < 2)
            continue;
        due += wait;
        sleep_ms(due - now_ms());
        if (!strcmp(kind, "a") && n == 4) {
            SDL_JoystickSetVirtualAxis(joy, index, (Sint16)value);
            values++;
        } else if (!strcmp(kind, "b") && n == 4) {
            SDL_JoystickSetVirtualButton(joy, index, (Uint8)value);
            values++;
        } else if (!strcmp(kind, "mark")) {
            fprintf(stderr, "virtual-gamepad: %.0f ms:%s", now_ms() - t0, strstr(line, "mark") + 4);
        }
    }
    fclose(f);
    fprintf(stderr, "virtual-gamepad: replayed %d values in %.0f ms\n", values, now_ms() - t0);
    if (go) {
        char done[4096];
        snprintf(done, sizeof done, "%s.done", go);
        FILE *d = fopen(done, "w");
        if (d)
            fclose(d);
    }
    return NULL;
}

int SDL_InitSubSystem(Uint32 flags)
{
    static int (*real)(Uint32);
    if (!real)
        real = (int (*)(Uint32))dlsym(RTLD_NEXT, "SDL_InitSubSystem");
    int r = real(flags);
    if (r == 0 && (flags & SDL_INIT_GAMECONTROLLER) && vindex < 0 && getenv("DVP_GAMEPAD_TRACE")) {
        SDL_VirtualJoystickDesc desc;
        SDL_zero(desc);
        desc.version = SDL_VIRTUAL_JOYSTICK_DESC_VERSION;
        desc.type = SDL_JOYSTICK_TYPE_GAMECONTROLLER;
        desc.naxes = SDL_CONTROLLER_AXIS_MAX;
        desc.nbuttons = SDL_CONTROLLER_BUTTON_MAX;
        desc.name = "virtual-gamepad";
        vindex = SDL_JoystickAttachVirtualEx(&desc);
        if (vindex < 0) {
            fprintf(stderr, "virtual-gamepad: attach failed: %s\n", SDL_GetError());
        } else {
            pthread_t t;
            pthread_create(&t, NULL, replay, NULL);
            pthread_detach(t);
        }
    }
    return r;
}
