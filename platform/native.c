/* GooseNES SDL3 bridge. Game logic and UI live in .goose files.
   SDL3 is linked by Goose's built-in gfx package; the ABI declarations
   below exactly match the SDL3 C API to avoid requiring SDL headers.
   Run all functions on the main thread, after gfx::open(). */
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <stdio.h>

/* Optional GooseNES SDL3 window icon; the same source PNG is used in README.
 * BMP is used here to avoid introducing a third-party PNG decoder.
 * The icon is applied only after gfx::open() has created its window. */
typedef struct SDL_Window SDL_Window;
typedef struct SDL_IOStream SDL_IOStream;
typedef struct SDL_Surface SDL_Surface;
extern void SDL_free(void *mem);
extern SDL_IOStream *SDL_IOFromFile(const char *file, const char *mode);
extern SDL_Surface *SDL_LoadBMP_IO(SDL_IOStream *src, bool closeio);
extern SDL_Window **SDL_GetWindows(int *count);
extern bool SDL_SetWindowIcon(SDL_Window *window, SDL_Surface *icon);
extern void SDL_DestroySurface(SDL_Surface *surface);
extern bool SDL_SetWindowFullscreen(SDL_Window *window, bool fullscreen);
extern bool SDL_SetWindowFullscreenMode(SDL_Window *window, const void *mode);
extern uint64_t SDL_GetWindowFlags(SDL_Window *window);
extern uint64_t SDL_GetTicks(void);

/* SDL3's desktop-borderless request is asynchronous on some platforms.
 * Never wait on SDL_SyncWindow() on the emulation/render thread: it can
 * block through the window manager's fullscreen animation.
 * A short transition guard prevents menu and Escape from issuing overlapping
 * requests while the GPU swapchain and window size settle. */
#define GOOSES_SDL_WINDOW_FULLSCREEN UINT64_C(0x0000000000000001)
static SDL_Window *goosenes_cached_window = NULL;
static bool goosenes_fullscreen_requested = false;
static bool goosenes_fullscreen_pending = false;
static uint64_t goosenes_fullscreen_request_ms = 0;

static SDL_Window *goosenes_window(void) {
    if (goosenes_cached_window) return goosenes_cached_window;
    int count = 0;
    SDL_Window **windows = SDL_GetWindows(&count);
    if (!windows) return NULL;
    if (count > 0) goosenes_cached_window = windows[0];
    SDL_free(windows);
    return goosenes_cached_window;
}

int32_t goosenes_fullscreen_state(void) {
    SDL_Window *window = goosenes_window();
    return window && (SDL_GetWindowFlags(window) & GOOSES_SDL_WINDOW_FULLSCREEN) ? 1 : 0;
}

int32_t goosenes_fullscreen_transitioning(void) {
    if (!goosenes_fullscreen_pending) return 0;
    uint64_t elapsed = SDL_GetTicks() - goosenes_fullscreen_request_ms;
    const bool reached = (goosenes_fullscreen_state() != 0) == goosenes_fullscreen_requested;
    /* Minimum settling window avoids accidental double toggles; timeout
     * recovers when a window manager refuses the asynchronous request. */
    if (elapsed >= 1100 || (elapsed >= 180 && reached)) {
        goosenes_fullscreen_pending = false;
        return 0;
    }
    return 1;
}

int32_t goosenes_set_fullscreen(int32_t enable) {
    SDL_Window *window = goosenes_window();
    if (!window || goosenes_fullscreen_transitioning()) return 0;
    const bool next = enable != 0;
    if ((goosenes_fullscreen_state() != 0) == next) return 1;
    /* Explicitly use the desktop's native mode, never exclusive fullscreen.
     * The swapchain is retained by Goose; pixels remain aspect-correct. */
    if (next) (void)SDL_SetWindowFullscreenMode(window, NULL);
    if (!SDL_SetWindowFullscreen(window, next)) return 0;
    goosenes_fullscreen_requested = next;
    goosenes_fullscreen_pending = true;
    goosenes_fullscreen_request_ms = SDL_GetTicks();
    return 1;
}

void goosenes_set_window_icon(void) {
    SDL_IOStream *source = SDL_IOFromFile("assets/goosenes-icon.bmp", "rb");
    if (!source) return; /* e.g. launching an unpackaged executable */
    SDL_Surface *surface = SDL_LoadBMP_IO(source, true);
    if (!surface) return;
    SDL_Window *window = goosenes_window();
    if (window) SDL_SetWindowIcon(window, surface);
    SDL_DestroySurface(surface);
}

typedef struct SDL_Gamepad SDL_Gamepad;
typedef struct SDL_Window SDL_Window;
typedef uint32_t SDL_JoystickID;
typedef struct SDL_DialogFileFilter {
    const char *name;
    const char *pattern;
} SDL_DialogFileFilter;
typedef void (*SDL_DialogFileCallback)(void*, const char* const*, int);
extern void SDL_ShowOpenFileDialog(SDL_DialogFileCallback, void*, SDL_Window*,
                                    const SDL_DialogFileFilter*, int, const char*, bool);
extern SDL_JoystickID *SDL_GetGamepads(int *count);
extern SDL_Gamepad *SDL_OpenGamepad(SDL_JoystickID instance_id);
extern void SDL_CloseGamepad(SDL_Gamepad *gamepad);
extern bool SDL_GamepadConnected(SDL_Gamepad *gamepad);
extern bool SDL_GetGamepadButton(SDL_Gamepad *gamepad, int button);
extern int16_t SDL_GetGamepadAxis(SDL_Gamepad *gamepad, int axis);
extern void SDL_free(void *mem);

typedef struct gs_bytes { uint8_t *data; int64_t len; } gs_bytes;
static char picked_path[4096];
/* 0 idle, 1 waiting, 2 selected, 3 canceled/error. */
static int dialog_status = 0;
/* Static lifetime because the file dialog completes asynchronously. */
static const SDL_DialogFileFilter nes_filters[] = {
    { "NES / FDS / NSF media", "nes;fds;nsf" },
    { "NES cartridge", "nes" }, { "Famicom disk", "fds" }, { "NES sound", "nsf" }
};
static const SDL_DialogFileFilter bios_filters[] = { { "FDS BIOS (8 KiB ROM)", "rom;bin" } };
/* 0 = ordinary media picker; 1 = BIOS picker. */
static int dialog_kind = 0;
static SDL_Gamepad *active_pad = NULL;
static SDL_JoystickID active_id = 0;
static uint64_t next_gamepad_scan_ms = 0;

static void goose_dialog_callback(void *userdata, const char *const *files, int filter) {
    (void)userdata;
    (void)filter;
    picked_path[0] = '\0';
    dialog_status = 3;
    if (files && files[0]) {
        size_t n = strlen(files[0]);
        if (n > 0 && n < sizeof(picked_path)) {
            memcpy(picked_path, files[0], n + 1);
            dialog_status = 2;
        }
    }
}

void goosenes_dialog_open(void) {
    if (dialog_status == 1) return;
    dialog_status = 1;
    picked_path[0] = '\0';
    dialog_kind = 0;
    SDL_ShowOpenFileDialog(goose_dialog_callback, NULL, NULL, nes_filters, 4, NULL, false);
}
void goosenes_dialog_open_bios(void) {
    if (dialog_status == 1) return;
    dialog_kind = 1;
    dialog_status = 1;
    picked_path[0] = '\0';
    SDL_ShowOpenFileDialog(goose_dialog_callback, NULL, NULL, bios_filters, 1, NULL, false);
}
int32_t goosenes_dialog_kind(void) { return dialog_kind; }
int32_t goosenes_dialog_status(void) { return dialog_status; }
int64_t goosenes_dialog_take(gs_bytes out) {
    if (dialog_status != 2) return 0;
    size_t len = strlen(picked_path);
    if ((int64_t)len > out.len) len = (size_t)out.len;
    if (len) memcpy(out.data, picked_path, len);
    dialog_status = 0;
    picked_path[0] = '\0';
    return (int64_t)len;
}
void goosenes_dialog_dismiss(void) { if (dialog_status != 1) dialog_status = 0; }

void goosenes_gamepad_poll(void) {
    if (active_pad && SDL_GamepadConnected(active_pad)) return;
    if (active_pad) {
        SDL_CloseGamepad(active_pad);
        active_pad = NULL;
        active_id = 0;
        next_gamepad_scan_ms = 0; /* Reconnect promptly on unplug. */
    }
    const uint64_t now = SDL_GetTicks();
    if (now < next_gamepad_scan_ms) return;
    next_gamepad_scan_ms = now + 150; /* Max ~150 ms hotplug latency. */
    int n = 0;
    SDL_JoystickID *ids = SDL_GetGamepads(&n);
    if (ids) {
        bool still_present = false;
        for (int i = 0; i < n; ++i) if (ids[i] == active_id) still_present = true;
        if (active_pad && !still_present) {
            SDL_CloseGamepad(active_pad);
            active_pad = NULL;
            active_id = 0;
        }
        if (!active_pad) {
            for (int i = 0; i < n; ++i) {
                SDL_Gamepad *candidate = SDL_OpenGamepad(ids[i]);
                if (candidate) {
                    active_pad = candidate;
                    active_id = ids[i];
                    break;
                }
            }
        }
        SDL_free(ids);
    }
}
int32_t goosenes_gamepad_connected(void) { return active_pad != NULL; }
int32_t goosenes_gamepad_button(int32_t button) {
    return active_pad && button >= 0 && button < 27 && SDL_GetGamepadButton(active_pad, button);
}
int32_t goosenes_gamepad_axis(int32_t axis) {
    return active_pad && axis >= 0 && axis < 6 ? (int32_t)SDL_GetGamepadAxis(active_pad, axis) : 0;
}
void goosenes_gamepad_close(void) {
    if (active_pad) SDL_CloseGamepad(active_pad);
    active_pad = NULL;
    active_id = 0;
}


/* Native SDL3 playback bridge. The emulated APU, sample clock and filtering
 * are implemented in Goose. SDL's audio stream converts the supplied mono
 * F32 PCM to the physical device format and performs asynchronous playback.
 * No SDL audio callback touches the emulated machine or its CPU state. */
typedef struct SDL_AudioStream SDL_AudioStream;
typedef uint32_t SDL_AudioDeviceID;
typedef struct SDL_AudioSpec {
    uint32_t format;
    int channels;
    int freq;
} SDL_AudioSpec;
typedef struct gs_f32_span { const float *data; int64_t len; } gs_f32_span;
extern bool SDL_InitSubSystem(uint32_t flags);
extern void SDL_QuitSubSystem(uint32_t flags);
extern const char *SDL_GetError(void);
extern SDL_AudioStream *SDL_OpenAudioDeviceStream(SDL_AudioDeviceID, const SDL_AudioSpec *, void *, void *);
extern bool SDL_ResumeAudioStreamDevice(SDL_AudioStream *);
extern bool SDL_PutAudioStreamData(SDL_AudioStream *, const void *, int);
extern int SDL_GetAudioStreamQueued(SDL_AudioStream *);
extern bool SDL_ClearAudioStream(SDL_AudioStream *);
extern void SDL_DestroyAudioStream(SDL_AudioStream *);

/* SDL3 defines default playback 0xFFFFFFFF and signed IEEE float32 LE 0x8120. */
#define GS_SDL_INIT_AUDIO 0x00000010u
#define GS_SDL_DEFAULT_PLAYBACK 0xFFFFFFFFu
#define GS_SDL_AUDIO_F32LE 0x8120u
static SDL_AudioStream *goose_audio = NULL;
static bool goose_audio_subsystem = false;

int32_t goosenes_audio_open(void) {
    if (goose_audio) return 1;
    if (!SDL_InitSubSystem(GS_SDL_INIT_AUDIO)) {
        fprintf(stderr, "GooseNES: unable to initialize SDL audio: %s\n", SDL_GetError());
        return 0;
    }
    goose_audio_subsystem = true;
    SDL_AudioSpec spec = { GS_SDL_AUDIO_F32LE, 1, 48000 };
    goose_audio = SDL_OpenAudioDeviceStream(GS_SDL_DEFAULT_PLAYBACK, &spec, NULL, NULL);
    if (!goose_audio) {
        fprintf(stderr, "GooseNES: unable to open audio output: %s\n", SDL_GetError());
        SDL_QuitSubSystem(GS_SDL_INIT_AUDIO);
        goose_audio_subsystem = false;
        return 0;
    }
    if (!SDL_ResumeAudioStreamDevice(goose_audio)) {
        fprintf(stderr, "GooseNES: unable to start audio playback: %s\n", SDL_GetError());
        SDL_DestroyAudioStream(goose_audio);
        goose_audio = NULL;
        SDL_QuitSubSystem(GS_SDL_INIT_AUDIO);
        goose_audio_subsystem = false;
        return 0;
    }
    return 1;
}
int32_t goosenes_audio_push(gs_f32_span samples) {
    if (!goose_audio || !samples.data || samples.len < 0 || samples.len > 8192) return 0;
    if (!samples.len) return 1;
    /* Prevent runaway latency if the window isn't paced by the display.
       Drop stale queued audio rather than play seconds behind the video. */
    int queued = SDL_GetAudioStreamQueued(goose_audio);
    if (queued > 48000) SDL_ClearAudioStream(goose_audio); /* >250 ms */
    if (!SDL_PutAudioStreamData(goose_audio, samples.data, (int)(samples.len * sizeof(float)))) {
        fprintf(stderr, "GooseNES: could not queue audio: %s\n", SDL_GetError());
        return 0;
    }
    return 1;
}
int32_t goosenes_audio_queued(void) {
    return goose_audio ? SDL_GetAudioStreamQueued(goose_audio) : 0;
}
void goosenes_audio_clear(void) {
    if (goose_audio) SDL_ClearAudioStream(goose_audio);
}
void goosenes_audio_close(void) {
    if (goose_audio) { SDL_DestroyAudioStream(goose_audio); goose_audio = NULL; }
    if (goose_audio_subsystem) {
        SDL_QuitSubSystem(GS_SDL_INIT_AUDIO);
        goose_audio_subsystem = false;
    }
}
