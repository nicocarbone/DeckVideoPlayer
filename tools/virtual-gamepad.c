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
//                           up/down/left/right, 0 A, 1 B. A trigger's raw
//                           axis -32768..32767 reads as 0..32767, so a
//                           released trigger is -32768 (0 is half pulled).
//   DVP_GAMEPAD_GO=FILE     the replay starts once FILE exists, and writes
//                           FILE.done when it's over: "ok", or "error: …"
//                           (mpv-ipc.py "gamepad:" waits for it)
//
// Built against the Flatpak's SDK by tools/build-virtual-gamepad.sh.
#include <SDL.h>
#include <dlfcn.h>
#include <errno.h>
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
    long ns = (long)((ms - ts.tv_sec * 1000.0) * 1e6);
    ts.tv_nsec = ns < 0 ? 0 : ns > 999999999 ? 999999999 : ns;
    while (nanosleep(&ts, &ts) != 0 && errno == EINTR)
        ;
}

// Tell mpv-ipc.py the replay is over: FILE.done holds "ok" or the error.
// Written next to it and renamed, so it is never read half written
// (ISSUES.md XVII 3.1).
static void finish(const char *go, const char *error)
{
    if (error)
        fprintf(stderr, "virtual-gamepad: %s\n", error);
    if (!go)
        return;
    char done[4096], tmp[4200];
    snprintf(done, sizeof done, "%s.done", go);
    snprintf(tmp, sizeof tmp, "%s.tmp", done);
    FILE *d = fopen(tmp, "w");
    if (!d)
        return;
    fprintf(d, "%s%s\n", error ? "error: " : "ok", error ? error : "");
    if (fclose(d) != 0 || rename(tmp, done) != 0)
        fprintf(stderr, "virtual-gamepad: can't write %s\n", done);
}

static void *replay(void *arg)
{
    (void)arg;
    const char *trace = getenv("DVP_GAMEPAD_TRACE");
    const char *go = getenv("DVP_GAMEPAD_GO");
    while (go && access(go, F_OK) != 0)
        sleep_ms(20);
    char error[512];
    FILE *f = fopen(trace, "r");
    if (!f) {
        snprintf(error, sizeof error, "can't read %s", trace);
        finish(go, error);
        return NULL;
    }
    SDL_Joystick *joy = SDL_JoystickOpen(vindex);
    if (!joy) {
        snprintf(error, sizeof error, "can't open the controller: %s", SDL_GetError());
        fclose(f);
        finish(go, error);
        return NULL;
    }
    char line[1024];
    double t0 = now_ms(), due = t0;
    int values = 0;
    while (fgets(line, sizeof line, f)) {
        size_t len = strlen(line);
        if (len && line[len - 1] == '\n') {
            line[--len] = 0;
        } else if (!feof(f)) {
            // Longer than the buffer: the rest of the line is dropped.
            int ch;
            while ((ch = fgetc(f)) != EOF && ch != '\n')
                ;
        }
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
            fprintf(stderr, "virtual-gamepad: %.0f ms:%s\n", now_ms() - t0, strstr(line, "mark") + 4);
        }
    }
    fclose(f);
    SDL_JoystickClose(joy);
    fprintf(stderr, "virtual-gamepad: replayed %d values in %.0f ms\n", values, now_ms() - t0);
    finish(go, NULL);
    return NULL;
}

int SDL_InitSubSystem(Uint32 flags)
{
    static int (*real)(Uint32);
    if (!real)
        real = (int (*)(Uint32))dlsym(RTLD_NEXT, "SDL_InitSubSystem");
    if (!real) {
        fprintf(stderr, "virtual-gamepad: SDL_InitSubSystem not found\n");
        return -1;
    }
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
        // (A failure ends the "gamepad:" step at once, not after its time
        // limit, ISSUES.md XVII 3.1.)
        char error[512];
        pthread_t t;
        if (vindex < 0) {
            snprintf(error, sizeof error, "attach failed: %s", SDL_GetError());
            finish(getenv("DVP_GAMEPAD_GO"), error);
        } else if (pthread_create(&t, NULL, replay, NULL) != 0) {
            finish(getenv("DVP_GAMEPAD_GO"), "can't start the replay");
        } else {
            pthread_detach(t);
        }
    }
    return r;
}
