#define _GNU_SOURCE
/*
 * minimal-usbd — removable drives for the Minimal session.
 *
 * Watches UDisks2 on the system bus. A USB stick or SD card that is plugged
 * in is mounted (UDisks2 asks polkit, which normally allows it for the
 * active session without a password) and announced with one notification:
 *
 *     STORAGE
 *     SanDisk Ultra                         [Open] [Eject]
 *     28.6 GB free of 32 GB
 *
 * Clicking the card or Open shows the drive in the file manager; Eject
 * unmounts it and powers it down, then the card says it is safe to remove.
 * The card goes away by itself when the drive is unplugged or unmounted
 * elsewhere (Thunar's eject button).
 *
 * Drives present at login are mounted quietly. Encrypted volumes are left
 * to the file manager, which asks for the passphrase.
 *
 * Replaces udiskie (a Python process, ~58 MB resident) with well under 1 MB.
 *
 *   minimal-usbd [--file-manager CMD] [--no-automount]
 */
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/statvfs.h>
#include <sys/types.h>
#include <unistd.h>

#include <systemd/sd-bus.h>
#include <systemd/sd-event.h>

#define UDISKS "org.freedesktop.UDisks2"
#define UDISKS_PATH "/org/freedesktop/UDisks2"
#define BLOCK_IFACE "org.freedesktop.UDisks2.Block"
#define FS_IFACE "org.freedesktop.UDisks2.Filesystem"
#define DRIVE_IFACE "org.freedesktop.UDisks2.Drive"
#define NOTIFY "org.freedesktop.Notifications"
#define NOTIFY_PATH "/org/freedesktop/Notifications"
#define BUS_NAME "org.minimal.Usbd"
#define MOUNT_TIMEOUT_USEC (180 * 1000000ULL) /* a polkit prompt can take a while */

typedef struct Drive {
    struct Drive *next;
    char *path, *vendor, *model;
    bool ejectable, can_power_off;
} Drive;

typedef struct Dev {
    struct Dev *next;
    char *path, *drive, *label, *usage;
    uint64_t size;
    bool block, filesystem;
    bool hint_auto, hint_ignore, hint_system;
    bool mounted;
    bool cleartext;   /* an unlocked encrypted volume: the unlocker mounts it */
    char *mount_point;
    bool busy;        /* a mount/unmount call is in flight */
    bool announce;    /* notify when the pending mount finishes */
    uint32_t notification;
} Dev;

static sd_event *event;
static sd_bus *sys_bus, *user_bus;
static Dev *devs;
static Drive *drives;
static const char *file_manager = "thunar";
static bool automount = true;
static bool scanned;

static void logf_(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    fputs("minimal-usbd: ", stderr);
    vfprintf(stderr, fmt, ap);
    fputc('\n', stderr);
    va_end(ap);
}

static void set_str(char **slot, const char *value) {
    char *copy = strdup(value ? value : "");
    if (!copy) {
        logf_("out of memory");
        exit(1);
    }
    free(*slot);
    *slot = copy;
}

static Dev *dev_find(const char *path, bool create) {
    for (Dev *d = devs; d; d = d->next)
        if (strcmp(d->path, path) == 0) return d;
    if (!create) return NULL;
    Dev *d = calloc(1, sizeof(*d));
    if (!d) exit(1);
    set_str(&d->path, path);
    d->next = devs;
    devs = d;
    return d;
}

static Drive *drive_find(const char *path, bool create) {
    if (!path) return NULL;
    for (Drive *d = drives; d; d = d->next)
        if (strcmp(d->path, path) == 0) return d;
    if (!create) return NULL;
    Drive *d = calloc(1, sizeof(*d));
    if (!d) exit(1);
    set_str(&d->path, path);
    d->next = drives;
    drives = d;
    return d;
}

static void dev_free(Dev *d) {
    free(d->path);
    free(d->drive);
    free(d->label);
    free(d->usage);
    free(d->mount_point);
    free(d);
}

static void drive_free(Drive *d) {
    free(d->path);
    free(d->vendor);
    free(d->model);
    free(d);
}

/* --- Reading UDisks2 properties --------------------------------------------- */

static int read_string_variant(sd_bus_message *m, const char *contents, char **slot) {
    const char *value = NULL;
    int r;
    if (strcmp(contents, "s") == 0 || strcmp(contents, "o") == 0)
        r = sd_bus_message_read(m, "v", contents, &value);
    else
        return sd_bus_message_skip(m, "v");
    if (r >= 0) set_str(slot, value);
    return r;
}

static int read_bool_variant(sd_bus_message *m, const char *contents, bool *slot) {
    if (strcmp(contents, "b") != 0) return sd_bus_message_skip(m, "v");
    int value = 0;
    int r = sd_bus_message_read(m, "v", "b", &value);
    if (r >= 0) *slot = value;
    return r;
}

/* MountPoints: aay of NUL-terminated paths; the first one is enough. */
static int read_mount_points(sd_bus_message *m, Dev *d) {
    int r = sd_bus_message_enter_container(m, 'v', "aay");
    if (r < 0) return r;
    if ((r = sd_bus_message_enter_container(m, 'a', "ay")) < 0) return r;
    bool any = false;
    const void *bytes;
    size_t size;
    while ((r = sd_bus_message_read_array(m, 'y', &bytes, &size)) > 0) {
        if (!any && size > 0) {
            char *path = strndup(bytes, size);
            if (!path) exit(1);
            free(d->mount_point);
            d->mount_point = path;
            any = true;
        }
    }
    if (r < 0) return r;
    d->mounted = any;
    if (!any) {
        free(d->mount_point);
        d->mount_point = NULL;
    }
    if ((r = sd_bus_message_exit_container(m)) < 0) return r;
    return sd_bus_message_exit_container(m);
}

/* One a{sv} for an interface we know; anything else is skipped. */
static int read_props(sd_bus_message *m, const char *iface, const char *path) {
    bool block = strcmp(iface, BLOCK_IFACE) == 0, fs = strcmp(iface, FS_IFACE) == 0,
         drive = strcmp(iface, DRIVE_IFACE) == 0;
    if (!block && !fs && !drive) return sd_bus_message_skip(m, "a{sv}");
    Dev *d = block || fs ? dev_find(path, true) : NULL;
    Drive *dr = drive ? drive_find(path, true) : NULL;
    if (d && block) d->block = true;
    if (d && fs) d->filesystem = true;
    int r = sd_bus_message_enter_container(m, 'a', "{sv}");
    if (r < 0) return r;
    while ((r = sd_bus_message_enter_container(m, 'e', "sv")) > 0) {
        const char *key, *contents = NULL;
        char type;
        if ((r = sd_bus_message_read(m, "s", &key)) < 0) return r;
        if ((r = sd_bus_message_peek_type(m, &type, &contents)) < 0) return r;
        if (!contents) contents = "";
        if (block && strcmp(key, "Drive") == 0) r = read_string_variant(m, contents, &d->drive);
        else if (block && strcmp(key, "IdLabel") == 0) r = read_string_variant(m, contents, &d->label);
        else if (block && strcmp(key, "IdUsage") == 0) r = read_string_variant(m, contents, &d->usage);
        else if (block && strcmp(key, "CryptoBackingDevice") == 0) {
            char *backing = NULL;
            r = read_string_variant(m, contents, &backing);
            d->cleartext = backing && *backing && strcmp(backing, "/") != 0;
            free(backing);
        } else if (block && strcmp(key, "HintAuto") == 0) r = read_bool_variant(m, contents, &d->hint_auto);
        else if (block && strcmp(key, "HintIgnore") == 0) r = read_bool_variant(m, contents, &d->hint_ignore);
        else if (block && strcmp(key, "HintSystem") == 0) r = read_bool_variant(m, contents, &d->hint_system);
        else if (block && strcmp(key, "Size") == 0 && strcmp(contents, "t") == 0)
            r = sd_bus_message_read(m, "v", "t", &d->size);
        else if (fs && strcmp(key, "MountPoints") == 0 && strcmp(contents, "aay") == 0)
            r = read_mount_points(m, d);
        else if (drive && strcmp(key, "Vendor") == 0) r = read_string_variant(m, contents, &dr->vendor);
        else if (drive && strcmp(key, "Model") == 0) r = read_string_variant(m, contents, &dr->model);
        else if (drive && strcmp(key, "Ejectable") == 0) r = read_bool_variant(m, contents, &dr->ejectable);
        else if (drive && strcmp(key, "CanPowerOff") == 0) r = read_bool_variant(m, contents, &dr->can_power_off);
        else r = sd_bus_message_skip(m, "v");
        if (r < 0) return r;
        if ((r = sd_bus_message_exit_container(m)) < 0) return r;
    }
    if (r < 0) return r;
    return sd_bus_message_exit_container(m);
}

/* a{sa{sv}} — the interfaces of one object. */
static int read_interfaces(sd_bus_message *m, const char *path) {
    int r = sd_bus_message_enter_container(m, 'a', "{sa{sv}}");
    if (r < 0) return r;
    while ((r = sd_bus_message_enter_container(m, 'e', "sa{sv}")) > 0) {
        const char *iface;
        if ((r = sd_bus_message_read(m, "s", &iface)) < 0) return r;
        if ((r = read_props(m, iface, path)) < 0) return r;
        if ((r = sd_bus_message_exit_container(m)) < 0) return r;
    }
    if (r < 0) return r;
    return sd_bus_message_exit_container(m);
}

/* --- Presentation ------------------------------------------------------------ */

/* Drive sizes the way they are sold: decimal units. */
static void format_size(uint64_t bytes, char *out, size_t size) {
    static const char *units[] = {"B", "kB", "MB", "GB", "TB", "PB"};
    double value = (double)bytes;
    int unit = 0;
    while (value >= 1000.0 && unit < 5) {
        value /= 1000.0;
        unit++;
    }
    if (unit == 0 || value >= 10.0 || value == (double)(uint64_t)value)
        snprintf(out, size, "%.0f %s", value, units[unit]);
    else
        snprintf(out, size, "%.1f %s", value, units[unit]);
}

static void trim(char *s) {
    size_t len = strlen(s);
    while (len > 0 && (s[len - 1] == ' ' || s[len - 1] == '_')) s[--len] = '\0';
    size_t start = strspn(s, " _");
    memmove(s, s + start, len - start + 1);
}

/* The name you would call it: its label, else the maker and model. */
static void device_name(const Dev *d, char *out, size_t size) {
    if (d->label && *d->label) {
        snprintf(out, size, "%s", d->label);
        trim(out);
        if (*out) return;
    }
    const Drive *dr = drive_find(d->drive, false);
    if (dr) {
        snprintf(out, size, "%s %s", dr->vendor ? dr->vendor : "", dr->model ? dr->model : "");
        trim(out);
        if (*out) return;
    }
    if (d->size > 0) {
        char human[32];
        format_size(d->size, human, sizeof(human));
        snprintf(out, size, "%s drive", human);
        return;
    }
    snprintf(out, size, "USB drive");
}

static int append_hints(sd_bus_message *m, bool sound_free) {
    /* The device-in tone already played (SoundService); no second chime. */
    if (sound_free)
        return sd_bus_message_append(m, "a{sv}", 2, "suppress-sound", "b", 1, "category", "s", "device.added");
    return sd_bus_message_append(m, "a{sv}", 1, "category", "s", "device");
}

static int on_notified(sd_bus_message *reply, void *data, sd_bus_error *unused) {
    (void)unused;
    char *path = data;
    uint32_t id = 0;
    Dev *d = dev_find(path, false);
    free(path);
    if (sd_bus_message_is_method_error(reply, NULL)) return 0;
    if (sd_bus_message_read(reply, "u", &id) >= 0 && d) d->notification = id;
    return 0;
}

/* actions: flat key/label pairs; an empty label is the card click only. */
static void notify(Dev *d, const char *summary, const char *body, const char *const *actions, int32_t timeout_ms,
                   bool sound_free) {
    if (!user_bus) return;
    sd_bus_message *m = NULL;
    int r = sd_bus_message_new_method_call(user_bus, &m, NOTIFY, NOTIFY_PATH, NOTIFY, "Notify");
    if (r >= 0)
        r = sd_bus_message_append(m, "susss", "Storage", d->notification, "drive-removable-media", summary, body);
    if (r >= 0) r = sd_bus_message_open_container(m, 'a', "s");
    for (const char *const *a = actions; r >= 0 && a && *a; a++) r = sd_bus_message_append(m, "s", *a);
    if (r >= 0) r = sd_bus_message_close_container(m);
    if (r >= 0) r = append_hints(m, sound_free);
    if (r >= 0) r = sd_bus_message_append(m, "i", timeout_ms);
    char *path = r >= 0 ? strdup(d->path) : NULL;
    if (path) r = sd_bus_call_async(user_bus, NULL, m, on_notified, path, 0);
    if (r < 0 || !path) free(path);
    sd_bus_message_unref(m);
}

static void close_notification(Dev *d) {
    if (!user_bus || !d->notification) return;
    sd_bus_call_method_async(user_bus, NULL, NOTIFY, NOTIFY_PATH, NOTIFY, "CloseNotification", NULL, NULL, "u",
                             d->notification);
    d->notification = 0;
}

static void announce_mounted(Dev *d) {
    char name[256], body[128], total[32], free_text[32];
    device_name(d, name, sizeof(name));
    struct statvfs st;
    if (d->mount_point && statvfs(d->mount_point, &st) == 0 && st.f_blocks > 0) {
        format_size((uint64_t)st.f_bavail * st.f_frsize, free_text, sizeof(free_text));
        format_size(d->size ? d->size : (uint64_t)st.f_blocks * st.f_frsize, total, sizeof(total));
        snprintf(body, sizeof(body), "%s free of %s", free_text, total);
    } else if (d->size) {
        format_size(d->size, total, sizeof(total));
        snprintf(body, sizeof(body), "%s · ready to open", total);
    } else {
        snprintf(body, sizeof(body), "Ready to open");
    }
    static const char *const actions[] = {"default", "", "open", "Open", "eject", "Eject", NULL};
    notify(d, name, body, actions, -1, true);
}

static void announce_text(Dev *d, const char *body, bool can_retry) {
    char name[256];
    device_name(d, name, sizeof(name));
    static const char *const retry[] = {"default", "", "open", "Open", "eject", "Eject", NULL};
    static const char *const none[] = {NULL};
    notify(d, name, body, can_retry ? retry : none, can_retry ? -1 : 5000, false);
}

/* --- Actions -------------------------------------------------------------- */

static void open_in_file_manager(const char *path) {
    pid_t pid = fork();
    if (pid != 0) return;
    setsid();
    int null = open("/dev/null", O_RDWR);
    if (null >= 0) {
        dup2(null, STDIN_FILENO);
        dup2(null, STDOUT_FILENO);
    }
    execlp(file_manager, file_manager, path, (char *)NULL);
    execlp("xdg-open", "xdg-open", path, (char *)NULL);
    _exit(127);
}

/* Short, human reasons for the card; UDisks2 messages are long. */
static const char *short_reason(const sd_bus_error *error) {
    const char *name = error && error->name ? error->name : "";
    const char *message = error && error->message ? error->message : "";
    if (strstr(name, "DeviceBusy") || strstr(message, "busy") || strstr(message, "Busy"))
        return "Still in use. Close its files and try again.";
    if (strstr(name, "NotAuthorized")) return "Not allowed. Ask an administrator.";
    if (strstr(name, "Cancelled")) return NULL;
    return "Couldn't open it. Try another port.";
}

static int on_mounted(sd_bus_message *reply, void *data, sd_bus_error *unused) {
    (void)unused;
    char *path = data;
    Dev *d = dev_find(path, false);
    free(path);
    if (!d) return 0;
    d->busy = false;
    const sd_bus_error *error = sd_bus_message_get_error(reply);
    if (error) {
        if (strstr(error->name ? error->name : "", "AlreadyMounted")) return 0;
        logf_("mount %s: %s", d->path, error->message ? error->message : error->name);
        const char *reason = short_reason(error);
        if (reason && d->announce) announce_text(d, reason, false);
        return 0;
    }
    const char *where = NULL;
    if (sd_bus_message_read(reply, "s", &where) >= 0 && where) {
        set_str(&d->mount_point, where);
        d->mounted = true;
    }
    if (d->announce) announce_mounted(d);
    return 0;
}

static bool wants_mount(const Dev *d) {
    return automount && d->block && d->filesystem && !d->mounted && !d->busy && d->hint_auto && !d->hint_ignore &&
           !d->hint_system && !d->cleartext && (!d->usage || !*d->usage || strcmp(d->usage, "filesystem") == 0);
}

static void mount_dev(Dev *d, bool announce) {
    d->busy = true;
    d->announce = announce;
    char *path = strdup(d->path);
    if (!path) exit(1);
    sd_bus_message *m = NULL;
    int r = sd_bus_message_new_method_call(sys_bus, &m, UDISKS, d->path, FS_IFACE, "Mount");
    if (r >= 0) r = sd_bus_message_append(m, "a{sv}", 0);
    if (r >= 0) r = sd_bus_call_async(sys_bus, NULL, m, on_mounted, path, MOUNT_TIMEOUT_USEC);
    sd_bus_message_unref(m);
    if (r < 0) {
        free(path);
        d->busy = false;
    }
}

static int on_powered_off(sd_bus_message *reply, void *data, sd_bus_error *unused) {
    (void)reply;
    (void)data;
    (void)unused;
    return 0; /* best effort: the drive is already safe once unmounted */
}

static int on_unmounted(sd_bus_message *reply, void *data, sd_bus_error *unused) {
    (void)unused;
    char *path = data;
    Dev *d = dev_find(path, false);
    free(path);
    if (!d) return 0;
    d->busy = false;
    const sd_bus_error *error = sd_bus_message_get_error(reply);
    if (error && !strstr(error->name ? error->name : "", "NotMounted")) {
        const char *reason = short_reason(error);
        if (reason) announce_text(d, reason, true);
        return 0;
    }
    d->mounted = false;
    Drive *dr = drive_find(d->drive, false);
    if (dr && (dr->can_power_off || dr->ejectable))
        sd_bus_call_method_async(sys_bus, NULL, UDISKS, dr->path, DRIVE_IFACE,
                                 dr->can_power_off ? "PowerOff" : "Eject", on_powered_off, NULL, "a{sv}", 0);
    announce_text(d, "Safe to remove", false);
    return 0;
}

static void eject_dev(Dev *d) {
    if (d->busy) return;
    d->busy = true;
    char *path = strdup(d->path);
    if (!path) exit(1);
    if (sd_bus_call_method_async(sys_bus, NULL, UDISKS, d->path, FS_IFACE, "Unmount", on_unmounted, path,
                                 "a{sv}", 0) < 0) {
        free(path);
        d->busy = false;
    }
}

static Dev *dev_by_notification(uint32_t id) {
    for (Dev *d = devs; d && id; d = d->next)
        if (d->notification == id) return d;
    return NULL;
}

static int on_action(sd_bus_message *m, void *data, sd_bus_error *unused) {
    (void)data;
    (void)unused;
    uint32_t id;
    const char *key;
    if (sd_bus_message_read(m, "us", &id, &key) < 0) return 0;
    Dev *d = dev_by_notification(id);
    if (!d) return 0;
    if (strcmp(key, "default") == 0 || strcmp(key, "open") == 0) {
        if (d->mounted && d->mount_point) open_in_file_manager(d->mount_point);
        else if (wants_mount(d) || (d->filesystem && !d->mounted && !d->busy)) mount_dev(d, true);
    } else if (strcmp(key, "eject") == 0) {
        eject_dev(d);
    }
    return 0;
}

static int on_closed(sd_bus_message *m, void *data, sd_bus_error *unused) {
    (void)data;
    (void)unused;
    uint32_t id, reason;
    if (sd_bus_message_read(m, "uu", &id, &reason) < 0) return 0;
    Dev *d = dev_by_notification(id);
    if (d) d->notification = 0;
    return 0;
}

/* --- UDisks2 events ---------------------------------------------------------- */

static void consider(Dev *d, bool announce) {
    if (wants_mount(d)) mount_dev(d, announce);
}

static int on_added(sd_bus_message *m, void *data, sd_bus_error *unused) {
    (void)data;
    (void)unused;
    const char *path;
    if (sd_bus_message_read(m, "o", &path) < 0) return 0;
    if (read_interfaces(m, path) < 0) return 0;
    Dev *d = dev_find(path, false);
    if (d && scanned) consider(d, true);
    return 0;
}

static void dev_remove(const char *path) {
    for (Dev **p = &devs; *p; p = &(*p)->next)
        if (strcmp((*p)->path, path) == 0) {
            Dev *d = *p;
            *p = d->next;
            close_notification(d);
            dev_free(d);
            return;
        }
}

static void drive_remove(const char *path) {
    for (Drive **p = &drives; *p; p = &(*p)->next)
        if (strcmp((*p)->path, path) == 0) {
            Drive *d = *p;
            *p = d->next;
            drive_free(d);
            return;
        }
}

static int on_removed(sd_bus_message *m, void *data, sd_bus_error *unused) {
    (void)data;
    (void)unused;
    const char *path, *iface;
    if (sd_bus_message_read(m, "o", &path) < 0) return 0;
    if (sd_bus_message_enter_container(m, 'a', "s") < 0) return 0;
    while (sd_bus_message_read(m, "s", &iface) > 0) {
        if (strcmp(iface, BLOCK_IFACE) == 0) {
            dev_remove(path);
        } else if (strcmp(iface, FS_IFACE) == 0) {
            Dev *d = dev_find(path, false);
            if (d) {
                d->filesystem = false;
                d->mounted = false;
            }
        } else if (strcmp(iface, DRIVE_IFACE) == 0) {
            drive_remove(path);
        }
    }
    return 0;
}

/* A mount or unmount from elsewhere (Thunar, udisksctl). */
static int on_properties(sd_bus_message *m, void *data, sd_bus_error *unused) {
    (void)data;
    (void)unused;
    const char *path = sd_bus_message_get_path(m), *iface;
    if (!path || sd_bus_message_read(m, "s", &iface) < 0) return 0;
    Dev *d = dev_find(path, false);
    Drive *dr = drive_find(path, false);
    if (!d && !dr) return 0;
    bool was_mounted = d && d->mounted;
    if (read_props(m, iface, path) < 0) return 0;
    if (d && was_mounted && !d->mounted && !d->busy) close_notification(d);
    return 0;
}

static int on_scanned(sd_bus_message *reply, void *data, sd_bus_error *unused) {
    (void)data;
    (void)unused;
    if (sd_bus_message_is_method_error(reply, NULL)) {
        logf_("UDisks2 is not available yet; waiting for it");
        return 0;
    }
    if (sd_bus_message_enter_container(reply, 'a', "{oa{sa{sv}}}") < 0) return 0;
    while (sd_bus_message_enter_container(reply, 'e', "oa{sa{sv}}") > 0) {
        const char *path;
        if (sd_bus_message_read(reply, "o", &path) < 0 || read_interfaces(reply, path) < 0) return 0;
        sd_bus_message_exit_container(reply);
    }
    scanned = true;
    /* Already plugged in at login: mount quietly, the file manager lists it. */
    for (Dev *d = devs; d; d = d->next) consider(d, false);
    return 0;
}

static void scan(void) {
    sd_bus_call_method_async(sys_bus, NULL, UDISKS, UDISKS_PATH, "org.freedesktop.DBus.ObjectManager",
                             "GetManagedObjects", on_scanned, NULL, "");
}

static int on_owner_changed(sd_bus_message *m, void *data, sd_bus_error *unused) {
    (void)data;
    (void)unused;
    const char *name, *old_owner, *new_owner;
    if (sd_bus_message_read(m, "sss", &name, &old_owner, &new_owner) < 0 || strcmp(name, UDISKS) != 0) return 0;
    if (!*new_owner) return 0;
    while (devs) {
        Dev *d = devs;
        devs = d->next;
        dev_free(d);
    }
    while (drives) {
        Drive *d = drives;
        drives = d->next;
        drive_free(d);
    }
    scanned = false;
    scan();
    return 0;
}

static int on_signal(sd_event_source *src, const struct signalfd_siginfo *info, void *data) {
    (void)info;
    (void)data;
    sd_event_exit(sd_event_source_get_event(src), 0);
    return 0;
}

int usbd_main(int argc, char **argv) {
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--file-manager") == 0 && i + 1 < argc) {
            file_manager = argv[++i];
        } else if (strcmp(argv[i], "--no-automount") == 0) {
            automount = false;
        } else if (strcmp(argv[i], "-h") == 0 || strcmp(argv[i], "--help") == 0) {
            printf("Usage: minimal-usbd [--file-manager CMD] [--no-automount]\n"
                   "Mounts USB drives and SD cards when they are plugged in and shows\n"
                   "one notification with Open and Eject.\n");
            return 0;
        } else {
            fprintf(stderr, "minimal-usbd: unknown option %s\n", argv[i]);
            return 2;
        }
    }
    signal(SIGCHLD, SIG_IGN);
    signal(SIGPIPE, SIG_IGN);
    sigset_t mask;
    sigemptyset(&mask);
    sigaddset(&mask, SIGTERM);
    sigaddset(&mask, SIGINT);
    sigprocmask(SIG_BLOCK, &mask, NULL);

    int r = sd_event_default(&event);
    if (r < 0 || (r = sd_bus_open_system(&sys_bus)) < 0) {
        logf_("system bus: %s", strerror(-r));
        return 1;
    }
    if ((r = sd_bus_open_user(&user_bus)) < 0) {
        logf_("session bus: %s; drives mount without notifications", strerror(-r));
        user_bus = NULL;
    }
    if (user_bus) {
        /* One watcher per session. */
        r = sd_bus_request_name(user_bus, BUS_NAME, 0);
        if (r == -EEXIST || r == -EALREADY) {
            logf_("already running");
            return 0;
        }
        sd_bus_attach_event(user_bus, event, 0);
        sd_bus_match_signal(user_bus, NULL, NOTIFY, NOTIFY_PATH, NOTIFY, "ActionInvoked", on_action, NULL);
        sd_bus_match_signal(user_bus, NULL, NOTIFY, NOTIFY_PATH, NOTIFY, "NotificationClosed", on_closed, NULL);
    }
    sd_bus_attach_event(sys_bus, event, 0);
    sd_bus_match_signal(sys_bus, NULL, UDISKS, UDISKS_PATH, "org.freedesktop.DBus.ObjectManager",
                        "InterfacesAdded", on_added, NULL);
    sd_bus_match_signal(sys_bus, NULL, UDISKS, UDISKS_PATH, "org.freedesktop.DBus.ObjectManager",
                        "InterfacesRemoved", on_removed, NULL);
    sd_bus_add_match(sys_bus, NULL,
                     "type='signal',sender='" UDISKS "',interface='org.freedesktop.DBus.Properties',"
                     "member='PropertiesChanged',path_namespace='" UDISKS_PATH "'",
                     on_properties, NULL);
    sd_bus_match_signal(sys_bus, NULL, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                        "NameOwnerChanged", on_owner_changed, NULL);
    sd_event_add_signal(event, NULL, SIGTERM, on_signal, NULL);
    sd_event_add_signal(event, NULL, SIGINT, on_signal, NULL);
    scan();

    r = sd_event_loop(event);
    sd_bus_flush_close_unref(sys_bus);
    sd_bus_flush_close_unref(user_bus);
    sd_event_unref(event);
    return r < 0 ? 1 : 0;
}
