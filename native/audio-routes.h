#pragma once
/* The stream produces the same rows as scripts/audioctl.sh state. Tests
 * supply synthetic Pulse records and exercise these callbacks offline. */
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* Match jq @tsv escaping, including tabs or newlines in device labels. */
static void field(FILE *file, const char *text, bool address) {
    for (const char *p = text; p && *p; ++p) {
        switch (*p) {
        case '\t': fputs("\\t", file); break;
        case '\n': fputs("\\n", file); break;
        case '\r': fputs("\\r", file); break;
        case '\\': fputs("\\\\", file); break;
        default: fputc(address && *p == '_' ? ':' : *p, file);
        }
    }
}

static void sink_row(FILE *file, const pa_sink_info *sink) {
    const pa_sink_port_info *port = sink->active_port;
    const char *name = port && port->name ? port->name : "";
    bool headphones = port && port->available != PA_PORT_AVAILABLE_NO
        && (port->type == PA_DEVICE_PORT_TYPE_HEADPHONES
            || port->type == PA_DEVICE_PORT_TYPE_HEADSET
            || strcasestr(name, "headphone") || strcasestr(name, "headset"));
    fputs("sink\t", file);
    field(file, sink->name, false);
    fputc('\t', file);
    if (port) field(file, port->description, false);
    fprintf(file, "\t%d\n", headphones);
}

static bool headset(const char *name) {
    return name && strncmp(name, "headset-head-unit", strlen("headset-head-unit")) == 0;
}

static void card_row(FILE *file, const pa_card_info *card) {
    const char prefix[] = "bluez_card.";
    if (!card->name || strncmp(card->name, prefix, sizeof(prefix) - 1)) return;
    bool available = false;
    for (unsigned i = 0; card->profiles2 && i < card->n_profiles; i++) {
        const pa_card_profile_info2 *profile = card->profiles2[i];
        if (profile && profile->available && headset(profile->name)) available = true;
    }
    fputs("card\t", file);
    field(file, card->name + sizeof(prefix) - 1, true);
    fprintf(file, "\t%d\t%d\n", available,
            card->active_profile2 && headset(card->active_profile2->name));
}

struct monitor {
    bool subscribed, failed, closed, requested, force;
    int pending;
    int64_t refresh_at, deadline;
    char *previous, *rows;
    FILE *snapshot;
    size_t length;
};

static void sinks(pa_context *ctx, const pa_sink_info *info, int eol, void *data) {
    (void)ctx;
    struct monitor *watch = data;
    if (eol < 0) watch->failed = true;
    else if (eol) watch->pending--;
    else sink_row(watch->snapshot, info);
}

static void cards(pa_context *ctx, const pa_card_info *info, int eol, void *data) {
    (void)ctx;
    struct monitor *watch = data;
    if (eol < 0) watch->failed = true;
    else if (eol) watch->pending--;
    else card_row(watch->snapshot, info);
}

/* Only complete pairs of replies are published. Volume-only changes
 * usually leave the route unchanged and need no QML work. */
static bool publish(struct monitor *watch, FILE *out) {
    if (watch->pending || watch->failed) return false;
    int failed = ferror(watch->snapshot);
    int result = fclose(watch->snapshot);
    watch->snapshot = NULL;
    if (failed || result || !watch->rows) return false;
    if (watch->force || !watch->previous || strcmp(watch->previous, watch->rows)) {
        if (fputs(watch->rows, out) < 0 || fputs("end\n", out) < 0 || fflush(out))
            return false;
        free(watch->previous);
        watch->previous = watch->rows;
    } else {
        free(watch->rows);
    }
    watch->rows = NULL;
    watch->deadline = 0;
    return true;
}
