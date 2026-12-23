/* =============================================================================
 *  MINIMAL-CTL: Sub-Millisecond Toggle Dispatcher (C)
 * =============================================================================
 *  Replaces bash/pgrep/pkill cascades on the keybind hot path.
 *  Uses atomic PID inspection and direct execve() to achieve true 0ms dispatch.
 * =============================================================================
 */

#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <signal.h>
#include <sys/types.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <limits.h>
#include <errno.h>
#include <sys/socket.h>
#include <poll.h>
#include <sys/file.h>
#include <sys/un.h>

/* While Hyprland is not blurring (battery saver, weak GPU), the shell keeps
 * this marker in $XDG_RUNTIME_DIR. Rofi's window is then drawn nearly opaque
 * so the text of the windows behind it cannot be read through it. */
#define UNBLURRED_THEME "window { background-color: @main-bg-unblurred; }"

static int blur_is_off(void) {
    const char *runtime = getenv("XDG_RUNTIME_DIR");
    char marker[PATH_MAX];
    if (!runtime || !*runtime) return 0;
    if (snprintf(marker, sizeof(marker), "%s/minimal-blur-off", runtime)
        >= (int)sizeof(marker))
        return 0;
    return access(marker, F_OK) == 0;
}

/* The directory walk used to decide whether Rofi needed a desktop-cache
 * rebuild ran on every Super+A press. Large XDG trees made the cache check
 * itself part of launcher startup. The shell's inotify watcher maintains a
 * dirty stamp off the hot path; only a missing/stale cache is rescanned. */
static int timespec_compare(const struct timespec *left, const struct timespec *right) {
    if (left->tv_sec != right->tv_sec)
        return left->tv_sec > right->tv_sec ? 1 : -1;
    if (left->tv_nsec != right->tv_nsec)
        return left->tv_nsec > right->tv_nsec ? 1 : -1;
    return 0;
}

static int desktop_cache_stale(void) {
    const char *home = getenv("HOME");
    const char *cache_home = getenv("XDG_CACHE_HOME");
    char cache_path[PATH_MAX], dirty_path[PATH_MAX];
    int n = cache_home && *cache_home
        ? snprintf(cache_path, sizeof(cache_path), "%s/rofi-drun-desktop.cache", cache_home)
        : snprintf(cache_path, sizeof(cache_path), "%s/.cache/rofi-drun-desktop.cache", home ? home : "");
    struct stat cache, dirty;
    if (n < 0 || n >= (int)sizeof(cache_path) || stat(cache_path, &cache) != 0) return 1;

    n = snprintf(dirty_path, sizeof(dirty_path), "%s.dirty", cache_path);
    if (n < 0 || n >= (int)sizeof(dirty_path) || stat(dirty_path, &dirty) != 0) return 0;
    /* Rofi rewrites the cache after a reload. A newer cache acknowledges the
     * watcher event; if the reload failed, keep forcing it on the next open. */
    return timespec_compare(&dirty.st_mtim, &cache.st_mtim) >= 0;
}

/* Start fetching the banner while Rofi links and sets up Wayland. This is
 * a bounded page-cache hint only. The theme opens the current file itself,
 * including when a wallpaper transaction replaces it during startup. */
static void prefetch_launcher_banner(void) {
    const char *home = getenv("HOME");
    if (!home || !*home) return;
    char path[PATH_MAX];
    int n = snprintf(path, sizeof(path), "%s/.cache/minimal/wall.launcher.png", home);
    if (n < 0 || n >= (int)sizeof(path)) return;
    int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW);
    if (fd < 0) return;
    struct stat st;
    if (fstat(fd, &st) == 0 && S_ISREG(st.st_mode))
        (void)posix_fadvise(fd, 0, 1024 * 1024, POSIX_FADV_WILLNEED);
    close(fd);
}

/* The wallpaper renderer can already be showing the new wallpaper while
 * crops and the palette are still being built. Use the live backdrop during
 * that interval without waiting for the writer or reading an old crop. */
static int wallpaper_update_pending(void) {
    const char *state_home = getenv("XDG_STATE_HOME");
    const char *home = getenv("HOME");
    char path[PATH_MAX];
    int len = state_home && *state_home
        ? snprintf(path, sizeof(path), "%s/minimal/mutation.lock", state_home)
        : home && *home
            ? snprintf(path, sizeof(path), "%s/.local/state/minimal/mutation.lock", home)
            : -1;
    if (len < 0 || (size_t)len >= sizeof(path)) return 0;

    int fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW);
    if (fd < 0) return 0;
    int busy = flock(fd, LOCK_SH | LOCK_NB) < 0 && errno == EWOULDBLOCK;
    close(fd);
    return busy;
}

#define LIVE_LAUNCHER_THEME \
    "window { background-color: transparent; } " \
    "dummywall { background-color: transparent; background-image: none; } " \
    "mode-switcher { background-color: @main-bg; border-radius: 7px 0px 0px 7px; } " \
    "listbox { background-color: @main-bg; border-radius: 0px 7px 7px 0px; }"
#define UNBLURRED_LIVE_LAUNCHER_THEME \
    "listbox { background-color: @main-bg-unblurred; }"

static void exec_rofi(char **args, int live_launcher) {
    char *argv[32];
    int n = 0;
    while (n < 24 && args[n]) {
        argv[n] = args[n];
        n++;
    }
    if (live_launcher) {
        argv[n++] = "-theme-str";
        argv[n++] = LIVE_LAUNCHER_THEME;
    }
    if (blur_is_off()) {
        argv[n++] = "-theme-str";
        argv[n++] = live_launcher ? UNBLURRED_LIVE_LAUNCHER_THEME : UNBLURRED_THEME;
    }
    argv[n] = NULL;
    execvp("rofi", argv);
}

/* The icon theme for the launcher: the one launcher.rasi names when it is
 * installed, else the Papirus fallback the installer ships. With a theme
 * that is missing, rofi looked every icon up in its fallback themes first,
 * which slowed the first frame and showed mismatched icons. A few access()
 * calls; NULL keeps the theme file's choice. */
/* Whether BASE + SUB/theme has a readable index.theme. */
static int theme_in(const char *base, const char *sub, const char *theme) {
    char path[PATH_MAX];
    int len = snprintf(path, sizeof(path), "%s%s/%s/index.theme", base, sub, theme);
    return len > 0 && (size_t)len < sizeof(path) && access(path, R_OK) == 0;
}

/* Search every XDG_DATA_DIRS entry (default /usr/local/share:/usr/share), so
 * a theme installed outside /usr/share — or a test/container that points the
 * lookup elsewhere — is still found. */
static int theme_in_data_dirs(const char *theme) {
    const char *dirs = getenv("XDG_DATA_DIRS");
    char buffer[PATH_MAX];
    if (!dirs || !*dirs) dirs = "/usr/local/share:/usr/share";
    if (strlen(dirs) >= sizeof(buffer)) return 0;
    strcpy(buffer, dirs);
    char *save = NULL;
    for (char *base = strtok_r(buffer, ":", &save); base;
         base = strtok_r(NULL, ":", &save))
        if (base[0] == '/' && theme_in(base, "/icons", theme))
            return 1;
    return 0;
}

static const char *launcher_icon_theme(void) {
    static const char *const themes[] = {"Tela-circle-dracula", "Papirus-Dark", NULL};
    const char *home = getenv("HOME");
    const char *data = getenv("XDG_DATA_HOME");
    for (int t = 0; themes[t]; t++) {
        if (data && data[0] == '/' && theme_in(data, "/icons", themes[t]))
            return themes[t];
        if (home && home[0] == '/'
            && (theme_in(home, "/.local/share/icons", themes[t])
                || theme_in(home, "/.icons", themes[t])))
            return themes[t];
        if (theme_in_data_dirs(themes[t]))
            return themes[t];
    }
    return NULL;
}

/* Create (if needed) and verify a private runtime directory. A directory in
 * a shared location such as /tmp could be pre-created or replaced with a
 * symlink by another user, so require a real directory owned by us. */
static int ensure_private_dir(const char *dir) {
    if (mkdir(dir, 0700) != 0 && errno != EEXIST) return -1;
    /* Check and fix the directory through one descriptor, so it cannot be
     * swapped for a symlink between the check and the chmod. */
    int fd = open(dir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return -1;
    struct stat st;
    int ok = fstat(fd, &st) == 0 && S_ISDIR(st.st_mode) && st.st_uid == getuid();
    if (ok && (st.st_mode & 0777) != 0700) ok = fchmod(fd, 0700) == 0;
    int saved = errno;
    close(fd);
    if (!ok) {
        errno = saved ? saved : EPERM;
        return -1;
    }
    return 0;
}

static int get_runtime_path(char *dest, size_t size, const char *filename) {
    const char *xdg = getenv("XDG_RUNTIME_DIR");
    int n;
    if (xdg && *xdg) {
        n = snprintf(dest, size, "%s/minimal", xdg);
    } else {
        n = snprintf(dest, size, "/tmp/minimal-%d", (int)getuid());
    }
    if (n < 0 || (size_t)n >= size) return -1;
    if (ensure_private_dir(dest) != 0) return -1;
    if (filename) {
        size_t len = strlen(dest);
        n = snprintf(dest + len, size - len, "/%s", filename);
        if (n < 0 || (size_t)n >= size - len) return -1;
    }
    return 0;
}

/* The repository root: $MINIMAL_ROOT, else two levels above this executable
 * (<root>/build/minimal-ctl), else ~/minimal. */
static const char *get_minimal_root(void) {
    static char root[PATH_MAX] = {0};
    if (root[0]) return root;

    const char *env = getenv("MINIMAL_ROOT");
    if (env && *env && strlen(env) < sizeof(root)) {
        memcpy(root, env, strlen(env) + 1);
        return root;
    }

    ssize_t len = readlink("/proc/self/exe", root, sizeof(root) - 1);
    if (len > 0) {
        root[len] = '\0';
        char *slash = strrchr(root, '/');
        if (slash) *slash = '\0'; /* in bin or build */
        slash = strrchr(root, '/');
        if (slash) *slash = '\0'; /* root */
        if (root[0]) return root;
    }

    const char *home = getenv("HOME");
    snprintf(root, sizeof(root), "%s/minimal", home && *home ? home : "");
    return root;
}

/* PID files record `pid starttime`. The kernel's starttime (field 22 of
 * /proc/<pid>/stat) never repeats, so a recycled PID cannot be mistaken for
 * the process we launched. Files written by older builds contain only the PID;
 * those fall back to the command-name check. */
typedef struct {
    pid_t pid;
    unsigned long long start;
} pid_record;

static unsigned long long proc_start_time(pid_t pid) {
    char path[64];
    snprintf(path, sizeof(path), "/proc/%d/stat", (int)pid);
    FILE *f = fopen(path, "r");
    if (!f) return 0;
    char buf[4096];
    size_t n = fread(buf, 1, sizeof(buf) - 1, f);
    fclose(f);
    buf[n] = '\0';
    /* The comm field is parenthesised and may contain spaces or ')', so parse
     * from the last ')' and count forward: state is field 3, starttime 22. */
    char *close_paren = strrchr(buf, ')');
    if (!close_paren) return 0;
    char *p = close_paren + 1;
    for (int field = 3; field < 22; field++) {
        while (*p == ' ') p++;
        while (*p && *p != ' ') p++;
    }
    while (*p == ' ') p++;
    return strtoull(p, NULL, 10);
}

static pid_record read_pid(const char *pid_file) {
    pid_record rec = { -1, 0 };
    int fd = open(pid_file, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return rec;
    FILE *f = fdopen(fd, "r");
    if (!f) {
        close(fd);
        return rec;
    }
    if (fscanf(f, "%d %llu", &rec.pid, &rec.start) < 1) rec.pid = -1;
    fclose(f);
    return rec;
}

static void write_pid(const char *pid_file, pid_t pid) {
    /* O_NOFOLLOW: never write through a planted symlink. */
    int fd = open(pid_file, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) return;
    FILE *f = fdopen(fd, "w");
    if (!f) {
        close(fd);
        return;
    }
    fprintf(f, "%d %llu\n", (int)pid, proc_start_time(pid));
    fclose(f);
}

static int cmdline_contains(pid_t pid, const char *needle) {
    char path[64];
    snprintf(path, sizeof(path), "/proc/%d/cmdline", (int)pid);
    FILE *f = fopen(path, "r");
    if (!f) return 0;
    char buf[4096];
    size_t n = fread(buf, 1, sizeof(buf) - 1, f);
    fclose(f);
    buf[n] = '\0';
    for (size_t i = 0; i < n; i++)
        if (buf[i] == '\0') buf[i] = ' ';
    return strstr(buf, needle) != NULL;
}

/* A stale PID can be reused by an unrelated process. Only signal a PID that
 * still looks like the window we launched: same start time (when recorded),
 * same command name, and — for the picker — the picker directory in argv. */
static int pid_matches(pid_t pid, unsigned long long start, const char *target) {
    if (start != 0 && proc_start_time(pid) != start) return 0;

    char path[64];
    snprintf(path, sizeof(path), "/proc/%d/comm", (int)pid);
    FILE *f = fopen(path, "r");
    if (!f) return 0;                    /* cannot verify -> do not signal */
    char comm[64] = {0};
    if (!fgets(comm, sizeof(comm), f)) {
        fclose(f);
        return 0;
    }
    fclose(f);
    size_t len = strlen(comm);
    while (len > 0 && (comm[len - 1] == '\n' || comm[len - 1] == '\r')) {
        comm[--len] = '\0';
    }

    /* The child records its PID before exec(), so a quick second press can
     * see it still named minimal-ctl. With a matching start time that can
     * only be the child we forked; treat it as ours so the toggle closes it
     * instead of opening a second window. */
    if (start != 0 && strcmp(comm, "minimal-ctl") == 0) return 1;

    if (strcmp(target, "picker") == 0) {
        /* The desktop shell is also `quickshell`; only the picker's argv names
         * the picker directory, so require it before sending any signal. */
        return strcmp(comm, "quickshell") == 0
            && cmdline_contains(pid, "/picker");
    }
    return strcmp(comm, "rofi") == 0 && cmdline_contains(pid, "rofi");
}

/* The desktop shell hosts the picker and listens on a control socket in the
 * user's private runtime directory (core/ShellActions.qml). One connect and
 * one write replace a whole `quickshell ipc` process start. Returns 0 when
 * the shell took the command, -1 when it is not there (no socket, stale
 * socket, or no runtime directory) and the caller should fall back. */
static int send_control_command(const char *socket_name, const char *command) {
    const char *xdg = getenv("XDG_RUNTIME_DIR");
    if (!xdg || !*xdg) return -1;

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    int n = snprintf(addr.sun_path, sizeof(addr.sun_path), "%s/%s", xdg, socket_name);
    if (n < 0 || (size_t)n >= sizeof(addr.sun_path)) return -1;

    /* Only talk to a socket we own: never hand a keypress to another user. */
    struct stat st;
    if (lstat(addr.sun_path, &st) != 0 || !S_ISSOCK(st.st_mode) || st.st_uid != getuid())
        return -1;

    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0) return -1;
    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        close(fd);
        return -1;
    }
    size_t len = strlen(command);
    ssize_t written = send(fd, command, len, MSG_NOSIGNAL);
    /* The shell closes its end after parsing a single command. Give it
     * one frame to do so, without waiting indefinitely or retrying a
     * toggle which may already have taken effect. */
    if (written == (ssize_t)len) {
        struct pollfd peer = {.fd = fd, .events = POLLIN};
        (void)poll(&peer, 1, 20);
    }
    close(fd);
    return written == (ssize_t)len ? 0 : -1;
}

static int send_shell_command(const char *command) {
    return send_control_command("minimal-shell.sock", command);
}

/* `minimal-ctl capture <action> [output]`: hand a capture key to the shell,
 * whose own area selector is already loaded and opens on the next frame.
 * When the shell is not answering, screenshots, mark-up and copy-text run
 * scripts/capturectl.sh directly (slurp asks for the area); a recording
 * needs the shell and exits 3. Only known words are sent. */
static int capture_command(int argc, char **argv) {
    static const char *const actions[] = {"region", "record", "annotate", "ocr", "screen", "all", NULL};
    static const char *const outputs[] = {"save", "copy", "both", NULL};
    if (argc < 3 || argc > 4) {
        fprintf(stderr, "Usage: %s capture <region|record|annotate|ocr|screen|all> [save|copy|both]\n", argv[0]);
        return 1;
    }
    int known = 0;
    for (int i = 0; actions[i]; i++) known |= strcmp(argv[2], actions[i]) == 0;
    if (known && argc == 4) {
        known = 0;
        for (int i = 0; outputs[i]; i++) known |= strcmp(argv[3], outputs[i]) == 0;
    }
    if (!known) {
        fprintf(stderr, "%s: unknown capture request\n", argv[0]);
        return 1;
    }
    const char *action = argv[2];
    char line[64];
    snprintf(line, sizeof(line), "capture %s%s%s\n", action, argc == 4 ? " " : "", argc == 4 ? argv[3] : "");
    if (send_shell_command(line) == 0)
        return 0;
    if (strcmp(action, "record") == 0) {
        fprintf(stderr, "%s: recording needs the shell running\n", argv[0]);
        return 3;
    }
    char helper[PATH_MAX];
    if (snprintf(helper, sizeof(helper), "%s/scripts/capturectl.sh", get_minimal_root()) >= (int)sizeof(helper))
        return 1;
    if (strcmp(action, "annotate") == 0 || strcmp(action, "ocr") == 0) {
        char *const args[] = {"bash", helper, (char *)action, NULL};
        execvp("bash", args);
    } else {
        const char *mode = strcmp(action, "region") == 0 ? "region"
            : strcmp(action, "screen") == 0 ? "monitor" : "full";
        const char *output = argc == 4 ? argv[3] : strcmp(action, "region") == 0 ? "copy" : "both";
        char *const args[] = {"bash", helper, "screenshot", (char *)mode, "", (char *)output, NULL};
        execvp("bash", args);
    }
    perror("execvp");
    return 1;
}

int ctl_main(int argc, char **argv) {
    if (argc >= 2 && strcmp(argv[1], "capture") == 0)
        return capture_command(argc, argv);
    if (argc < 3 || strcmp(argv[1], "toggle") != 0) {
        fprintf(stderr, "Usage: %s toggle <launcher|clipboard|window|picker> | capture <action> [output]\n", argv[0]);
        return 1;
    }

    const char *target = argv[2];
    if (strcmp(target, "launcher") != 0 && strcmp(target, "clipboard") != 0
            && strcmp(target, "window") != 0 && strcmp(target, "picker") != 0) {
        fprintf(stderr, "%s: unknown target '%s'\n", argv[0], target);
        return 1;
    }
    char pid_file[PATH_MAX];
    char pid_name[64];
    snprintf(pid_name, sizeof(pid_name), "%s.pid", target);
    if (get_runtime_path(pid_file, sizeof(pid_file), pid_name) != 0) {
        fprintf(stderr, "%s: unsafe or unavailable runtime directory: %s\n",
            argv[0], strerror(errno));
        return 1;
    }

    /* 1. Fast path: If process exists and responds to kill(pid, 0), toggle off */
    pid_record existing = read_pid(pid_file);
    if (existing.pid > 0 && kill(existing.pid, 0) == 0
            && pid_matches(existing.pid, existing.start, target)) {
        kill(existing.pid, SIGTERM);
        unlink(pid_file);
        return 0;
    }

    /* Only a successfully loaded application launcher owns this socket.
     * Older shells and standalone sessions retain the Rofi path below. */
    if (strcmp(target, "launcher") == 0 && !getenv("MINIMAL_LAUNCHER_ROFI")
            && send_control_command("minimal-launcher.sock", "toggle\n") == 0)
        return 0;

    if (strcmp(target, "clipboard") == 0 && !getenv("MINIMAL_CLIPBOARD_ROFI")
            && send_control_command("minimal-clipboard.sock", "toggle\n") == 0)
        return 0;

    /* 2. The picker lives in the desktop shell; only start the standalone
     *    fallback when the shell is not answering on its socket. */
    if (strcmp(target, "picker") == 0
            && getenv("MINIMAL_PICKER_STANDALONE") == NULL
            && send_shell_command("picker toggle\n") == 0) {
        return 0;
    }

    /* 3. Process is not active: spawn immediately */
    const char *root = get_minimal_root();
    pid_t child = fork();
    if (child < 0) {
        perror("fork");
        return 1;
    }

    if (child == 0) {
        /* In child process */
        write_pid(pid_file, getpid());

        if (strcmp(target, "launcher") == 0) {
            int updating = wallpaper_update_pending();
            if (!updating) prefetch_launcher_banner();
            char theme_path[PATH_MAX];
            snprintf(theme_path, sizeof(theme_path), "%s/rofi/launcher.rasi", root);
            /* Only drun: rofi starts every listed mode before the first
             * frame, and `run` read every directory on PATH each time.
             * Windows stay on Super+Tab. */
            char *args[12] = {"rofi", "-no-config", "-show", "drun", "-modes", "drun",
                "-theme", theme_path};
            int n = 8;
            const char *icons = launcher_icon_theme();
            if (icons) {
                args[n++] = "-icon-theme";
                args[n++] = (char *)icons;
            }
            if (desktop_cache_stale()) args[n++] = "-drun-reload-desktop-cache";
            args[n] = NULL;
            exec_rofi(args, updating);
        } else if (strcmp(target, "clipboard") == 0) {
            char theme_path[PATH_MAX], mode_arg[PATH_MAX + 64];
            snprintf(theme_path, sizeof(theme_path), "%s/rofi/clipboard.rasi", root);

            /* Prefer direct execution of compiled minimal-native if available, fallback to clipboard-mode.sh */
            char native_bin[PATH_MAX];
            snprintf(native_bin, sizeof(native_bin), "%s/build/minimal-native", root);
            if (access(native_bin, X_OK) == 0) {
                snprintf(mode_arg, sizeof(mode_arg), "clipboard:%s clipboard-mode", native_bin);
            } else {
                snprintf(mode_arg, sizeof(mode_arg), "clipboard:%s/scripts/clipboard-mode.sh", root);
            }

            char *args[] = {
                "rofi", "-no-config", "-show", "clipboard",
                "-modes", mode_arg, "-hover-select",
                "-theme", theme_path,
                "-kb-delete-entry", "",
                "-kb-custom-1", "Shift+Delete",
                "-kb-custom-2", "Control+Shift+Delete",
                NULL
            };
            exec_rofi(args, 0);
        } else if (strcmp(target, "window") == 0) {
            char theme_path[PATH_MAX];
            snprintf(theme_path, sizeof(theme_path), "%s/rofi/launcher.rasi", root);
            /* The window list alone: no app scan behind it. */
            char *args[] = {"rofi", "-no-config", "-show", "window", "-modes", "window",
                "-theme", theme_path, NULL};
            exec_rofi(args, wallpaper_update_pending());
        } else if (strcmp(target, "picker") == 0) {
            /* Standalone wallpaper picker: the fallback when the desktop
             * shell is not running. Same layouts and native backend. */
            char shell_dir[PATH_MAX], shell_qml[PATH_MAX];
            snprintf(shell_dir, sizeof(shell_dir), "%s/picker", root);
            snprintf(shell_qml, sizeof(shell_qml), "%s/picker/shell.qml", root);
            if (access(shell_qml, R_OK) != 0) {
                fprintf(stderr, "Minimal picker missing at %s\n", shell_qml);
                _exit(127);
            }
            setenv("MINIMAL_ROOT", root, 1);
            char *args[] = {"quickshell", "-p", shell_dir, NULL};
            execvp("quickshell", args);
        }

        perror("execvp");
        /* Never leave a pidfile pointing at a process that never existed. */
        unlink(pid_file);
        _exit(127);
    }

    /* Parent exits instantly (< 0.2ms) */
    return 0;
}