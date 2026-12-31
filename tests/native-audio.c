/* Exercise Pulse callbacks with fabricated device records. No audio server. */
#define _GNU_SOURCE
#include <assert.h>

// Only the fields the callbacks read. These fixtures never cross an ABI
// boundary or open a connection to a user's audio session.
typedef struct pa_context pa_context;
enum { PA_PORT_AVAILABLE_NO, PA_PORT_AVAILABLE_YES };
enum { PA_DEVICE_PORT_TYPE_UNKNOWN, PA_DEVICE_PORT_TYPE_HEADSET, PA_DEVICE_PORT_TYPE_HEADPHONES };
typedef struct { const char *name, *description; int type, available; } pa_sink_port_info;
typedef struct { const char *name; pa_sink_port_info *active_port; } pa_sink_info;
typedef struct { const char *name; int available; } pa_card_profile_info2;
typedef struct {
    const char *name;
    unsigned n_profiles;
    pa_card_profile_info2 **profiles2, *active_profile2;
} pa_card_info;

#include "../native/audio-routes.h"

static void begin(struct monitor *watch) {
    watch->pending = 2;
    watch->snapshot = open_memstream(&watch->rows, &watch->length);
    assert(watch->snapshot);
}

static void snapshot(struct monitor *watch) {
    begin(watch);
    pa_sink_port_info port = {
        .name = "analog-output", .description = "Headset\tL\\R\n",
        .type = PA_DEVICE_PORT_TYPE_HEADSET, .available = PA_PORT_AVAILABLE_YES
    };
    pa_sink_info sink = {.name = "alsa_output.main", .active_port = &port};
    sinks(NULL, &sink, 0, watch);
    port.name = "HeadPhones";
    port.type = PA_DEVICE_PORT_TYPE_UNKNOWN;
    port.description = "Wired";
    sink.name = "second";
    sinks(NULL, &sink, 0, watch);
    port.available = PA_PORT_AVAILABLE_NO;
    sink.name = "disconnected";
    sinks(NULL, &sink, 0, watch);
    sink.active_port = NULL;
    sink.name = "virtual";
    sinks(NULL, &sink, 0, watch);
    sinks(NULL, NULL, 1, watch);
    assert(watch->pending == 1);

    pa_card_profile_info2 music = {.name = "a2dp-sink", .available = 1};
    pa_card_profile_info2 call = {.name = "headset-head-unit-msbc", .available = 1};
    pa_card_profile_info2 *profiles[] = { &music, &call, NULL };
    pa_card_info card = {
        .name = "alsa_card.internal", .n_profiles = 2,
        .profiles2 = profiles, .active_profile2 = &music
    };
    cards(NULL, &card, 0, watch);
    card.name = "bluez_card.AA_BB_CC_DD_EE_FF";
    cards(NULL, &card, 0, watch);
    card.name = "bluez_card.11_22_33_44_55_66";
    card.active_profile2 = &call;
    cards(NULL, &card, 0, watch);
    card.name = "bluez_card.11_22_33_44_55_77";
    card.active_profile2 = NULL;
    call.available = 0;
    cards(NULL, &card, 0, watch);
    cards(NULL, NULL, 1, watch);
    assert(watch->pending == 0 && !watch->failed);
}

int main(void) {
    struct monitor watch = {0};
    char *data = NULL;
    size_t length = 0;
    FILE *out = open_memstream(&data, &length);
    assert(out);
    const char expected[] =
        "sink\talsa_output.main\tHeadset\\tL\\\\R\\n\t1\n"
        "sink\tsecond\tWired\t1\n"
        "sink\tdisconnected\tWired\t0\n"
        "sink\tvirtual\t\t0\n"
        "card\tAA:BB:CC:DD:EE:FF\t1\t0\n"
        "card\t11:22:33:44:55:66\t1\t1\n"
        "card\t11:22:33:44:55:77\t0\t0\nend\n";
    snapshot(&watch);
    assert(publish(&watch, out));
    assert(strcmp(data, expected) == 0);
    snapshot(&watch);
    assert(publish(&watch, out));
    assert(length == strlen(expected)); /* No repeated routing output. */
    snapshot(&watch);
    watch.force = true;
    assert(publish(&watch, out));
    assert(length == 2 * strlen(expected));
    assert(strcmp(data + strlen(expected), expected) == 0);

    begin(&watch);
    watch.force = false;
    cards(NULL, NULL, 1, &watch);
    sinks(NULL, NULL, 1, &watch);
    assert(publish(&watch, out));
    assert(strcmp(data + 2 * strlen(expected), "end\n") == 0);

    begin(&watch);
    cards(NULL, NULL, -1, &watch);
    assert(watch.failed && watch.pending != 0);
    assert(!publish(&watch, out));
    assert(length == 2 * strlen(expected) + 4);
    assert(fclose(watch.snapshot) == 0);
    assert(fclose(out) == 0);
    free(data);
    free(watch.previous);
    free(watch.rows);
    return 0;
}
