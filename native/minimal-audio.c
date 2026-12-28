#define _GNU_SOURCE
/*
 * Keep the same sink/card/end protocol as "audioctl.sh state". A single
 * Pulse connection subscribes only to relevant events. The shell can
 * also request a snapshot when WirePlumber publishes a delayed node.
 */
#include <stdio.h>

/* Arch's libpulse package supplies these headers. A minimal build host
 * without the development package can still use the pactl backend. */
#if !defined(MINIMAL_NO_PULSE) && __has_include(<pulse/pulseaudio.h>)
#include <pulse/pulseaudio.h>
#endif

#if defined(PA_MAJOR) && PA_MAJOR >= 14
#include <dlfcn.h>
#include <errno.h>
#include <time.h>
#include <unistd.h>
#include "audio-routes.h"

/* Keep Pulse and its dependencies off the critical path for other commands. */
#define PULSE_API(X) \
    X(pa_mainloop_new) X(pa_mainloop_get_api) X(pa_mainloop_free) \
    X(pa_mainloop_prepare) X(pa_mainloop_poll) X(pa_mainloop_dispatch) \
    X(pa_context_new) X(pa_context_connect) X(pa_context_get_state) \
    X(pa_context_set_subscribe_callback) X(pa_context_subscribe) \
    X(pa_context_get_sink_info_list) X(pa_context_get_card_info_list) \
    X(pa_context_disconnect) X(pa_context_unref) X(pa_operation_unref)
#define DECLARE(name) static __typeof__(name) *p_##name;
PULSE_API(DECLARE)
#undef DECLARE

static bool load_pulse(void) {
    void *lib = dlopen("libpulse.so.0", RTLD_NOW | RTLD_LOCAL);
    if (!lib) return false;
#define LOAD(name) if (!(p_##name = dlsym(lib, #name))) return false;
    PULSE_API(LOAD)
#undef LOAD
    return true;
}

enum { DEBOUNCE_US = 250000, TIMEOUT_US = 8000000 };

static int64_t clock_us(void) {
    struct timespec tm;
    clock_gettime(CLOCK_MONOTONIC, &tm);
    return (int64_t)tm.tv_sec * 1000000 + tm.tv_nsec / 1000;
}

static void changed(pa_context *ctx, pa_subscription_event_type_t type, uint32_t index, void *data) {
    (void)ctx; (void)type; (void)index;
    struct monitor *watch = data;
    watch->refresh_at = clock_us() + DEBOUNCE_US;
}

static void subscribed(pa_context *ctx, int success, void *data) {
    (void)ctx;
    struct monitor *watch = data;
    if (success) watch->requested = true;
    else watch->failed = true;
}

static void request(pa_mainloop_api *api, pa_io_event *ev, int fd,
                    pa_io_event_flags_t flags, void *data) {
    (void)api; (void)ev; (void)flags;
    struct monitor *watch = data;
    char line[256];
    ssize_t n = read(fd, line, sizeof(line));
    if (n > 0) watch->requested = true;
    else if (!n || (errno != EINTR && errno != EAGAIN)) watch->closed = true;
}

static bool started(pa_operation *op) {
    if (!op) return false;
    p_pa_operation_unref(op);
    return true;
}

static bool monitor_audio(pa_mainloop *loop, pa_context *ctx, struct monitor *watch) {
    watch->deadline = clock_us() + TIMEOUT_US;
    if (p_pa_context_connect(ctx, NULL, PA_CONTEXT_NOAUTOSPAWN, NULL) < 0) return false;
    while (!watch->closed && !watch->failed) {
        pa_context_state_t state = p_pa_context_get_state(ctx);
        if (!PA_CONTEXT_IS_GOOD(state)) return false;
        if (state == PA_CONTEXT_READY && !watch->subscribed) {
            p_pa_context_set_subscribe_callback(ctx, changed, watch);
            pa_subscription_mask_t mask = PA_SUBSCRIPTION_MASK_SINK
                | PA_SUBSCRIPTION_MASK_CARD | PA_SUBSCRIPTION_MASK_SERVER;
            if (!started(p_pa_context_subscribe(ctx, mask, subscribed, watch))) return false;
            watch->subscribed = true;
        }
        if (watch->snapshot && !watch->pending && !publish(watch, stdout)) return false;
        int64_t now = clock_us();
        if (watch->deadline && now >= watch->deadline) return false;
        if (state == PA_CONTEXT_READY && !watch->pending
                && (watch->requested || (watch->refresh_at && now >= watch->refresh_at))) {
            watch->force = watch->requested;
            watch->requested = false;
            watch->refresh_at = 0;
            watch->deadline = now + TIMEOUT_US;
            watch->pending = 2;
            watch->snapshot = open_memstream(&watch->rows, &watch->length);
            if (!watch->snapshot
                    || !started(p_pa_context_get_sink_info_list(ctx, sinks, watch))
                    || !started(p_pa_context_get_card_info_list(ctx, cards, watch))) return false;
        }
        // Bound server requests. With no pending work, sleep until the
        // next subscription event or an explicit refresh on stdin.
        int64_t wake = watch->deadline ? watch->deadline : watch->refresh_at;
        int timeout = wake ? (int)(wake - now) : -1;
        if (p_pa_mainloop_prepare(loop, timeout) < 0 || p_pa_mainloop_poll(loop) < 0
                || p_pa_mainloop_dispatch(loop) < 0) return false;
    }
    return watch->closed && !watch->failed;
}

static int watch_routes(void) {
    pa_mainloop *loop = p_pa_mainloop_new();
    if (!loop) return 1;
    pa_mainloop_api *api = p_pa_mainloop_get_api(loop);
    pa_context *ctx = p_pa_context_new(api, "Minimal audio routing");
    struct monitor watch = {0};
    bool success = ctx && api->io_new(api, STDIN_FILENO, PA_IO_EVENT_INPUT, request, &watch)
        && monitor_audio(loop, ctx, &watch);
    if (ctx) {
        p_pa_context_disconnect(ctx);
        p_pa_context_unref(ctx);
    }
    p_pa_mainloop_free(loop);
    if (watch.snapshot) fclose(watch.snapshot);
    free(watch.rows);
    free(watch.previous);
    return success ? 0 : 1;
}

#endif

int audio_main(int argc, char **argv) {
    (void)argv;
    if (argc != 1) return 1;
#if defined(PA_MAJOR) && PA_MAJOR >= 14
    if (load_pulse()) return watch_routes();
#endif
    puts("unavailable");
    return 0;
}
