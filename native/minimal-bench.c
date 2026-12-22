/* =============================================================================
 *  MINIMAL-BENCH: honest toggle latency (C)
 * =============================================================================
 *  Measures dispatch to the compositor reporting a layer surface, using its
 *  event socket. All targets use minimal-native ctl; this does not measure a physical
 *  keypress or the first displayed frame.
 *  Polling `hyprctl layers`
 *  instead costs ~18 ms per call on low-end hardware and steals CPU from the
 *  very process being measured, which inflates latency figures badly.
 *
 *  This is a developer tool: `scripts/bench.sh` builds it on demand into
 *  build/ and install.sh does not ship it.
 *
 *  Usage: minimal-bench <launcher|clipboard|picker> [runs]
 * ========================================================================== */

#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <limits.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static double now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1e6;
}

static int find_socket(char *out, size_t size) {
    const char *runtime = getenv("XDG_RUNTIME_DIR");
    if (!runtime || !*runtime) return -1;
    const char *signature = getenv("HYPRLAND_INSTANCE_SIGNATURE");
    if (signature && *signature && !strchr(signature, '/')) {
        int n = snprintf(out, size, "%s/hypr/%s/.socket2.sock", runtime, signature);
        return n > 0 && (size_t)n < size && access(out, R_OK) == 0 ? 0 : -1;
    }
    char base[PATH_MAX / 2];
    snprintf(base, sizeof(base), "%s/hypr", runtime);
    DIR *dir = opendir(base);
    if (!dir) return -1;
    struct dirent *entry;
    int found = -1;
    while ((entry = readdir(dir))) {
        if (entry->d_name[0] == '.') continue;
        snprintf(out, size, "%s/%s/.socket2.sock", base, entry->d_name);
        if (access(out, R_OK) == 0) { found = 0; break; }
    }
    closedir(dir);
    return found;
}

static int connect_socket(const char *path) {
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    size_t path_len = strlen(path);
    if (path_len >= sizeof(addr.sun_path)) {
        close(fd);
        return -1;
    }
    memcpy(addr.sun_path, path, path_len + 1);
    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        close(fd);
        return -1;
    }
    return fd;
}

/* Wait for a line starting with `prefix` that also contains `needle`. */
static int wait_event(int fd, const char *prefix, const char *needle,
                      double timeout_ms) {
    double deadline = now_ms() + timeout_ms;
    char buf[65536];
    size_t len = 0;
    for (;;) {
        double left = deadline - now_ms();
        if (left <= 0) return -1;
        struct pollfd pfd = { fd, POLLIN, 0 };
        int ready = poll(&pfd, 1, (int)left);
        if (ready < 0) { if (errno == EINTR) continue; return -1; }
        if (ready == 0) return -1;
        ssize_t got = read(fd, buf + len, sizeof(buf) - 1 - len);
        if (got <= 0) return -1;
        len += (size_t)got;
        buf[len] = '\0';
        char *line = buf;
        for (;;) {
            char *nl = memchr(line, '\n', len - (size_t)(line - buf));
            if (!nl) break;
            *nl = '\0';
            if (strncmp(line, prefix, strlen(prefix)) == 0
                    && (strstr(line, needle) || (strcmp(needle, "rofi") == 0
                        && (strstr(line, "minimal:launcher") || strstr(line, "minimal:clipboard"))))) {
                return 0;
            }
            line = nl + 1;
        }
        /* Keep the unfinished tail, drop everything already scanned. */
        size_t used = (size_t)(line - buf);
        if (used > 0) {
            memmove(buf, line, len - used);
            len -= used;
        }
        if (len >= sizeof(buf) - 1) len = 0;
    }
}

static void spawn_toggle(const char *ctl, const char *target) {
    pid_t pid = fork();
    if (pid == 0) {
        execlp(ctl, ctl, "ctl", "toggle", target, (char *)NULL);
        _exit(127);
    }
    if (pid > 0) {
        int status;
        waitpid(pid, &status, 0);
    }
}

static int cmp_double(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}

int bench_main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: %s <launcher|clipboard|picker> [runs]\n", argv[0]);
        return 2;
    }
    const char *target = argv[1];
    int runs = argc > 2 ? atoi(argv[2]) : 5;
    if (runs < 1 || runs > 50) runs = 5;

    const char *needle;
    if (strcmp(target, "picker") == 0) needle = "quickshell";
    else if (strcmp(target, "launcher") == 0 || strcmp(target, "clipboard") == 0) needle = "rofi";
    else { fprintf(stderr, "%s: unknown target\n", argv[0]); return 2; }

    const char *ctl_env = getenv("MINIMAL_CTL");
    const char *ctl = (ctl_env && *ctl_env) ? ctl_env : "minimal-native";

    char sock_path[PATH_MAX];
    if (find_socket(sock_path, sizeof(sock_path)) != 0) {
        fprintf(stderr, "%s: no Hyprland event socket found\n", argv[0]);
        return 1;
    }

    double *samples = calloc((size_t)runs, sizeof(double));
    if (!samples) return 1;

    for (int i = 0; i < runs; i++) {
        int fd = connect_socket(sock_path);
        if (fd < 0) { fprintf(stderr, "%s: cannot connect: %s\n", argv[0],
            strerror(errno)); free(samples); return 1; }
        double start = now_ms();
        spawn_toggle(ctl, target);
        if (wait_event(fd, "openlayer>>", needle, 10000) != 0) {
            fprintf(stderr, "  run %d: no openlayer event\n", i + 1);
            close(fd);
            samples[i] = -1;
            spawn_toggle(ctl, target);   /* do not leave it open */
            continue;
        }
        double elapsed = now_ms() - start;
        samples[i] = elapsed;
        printf("  run %d: %.1f ms\n", i + 1, elapsed);
        spawn_toggle(ctl, target);       /* toggle off */
        wait_event(fd, "closelayer>>", needle, 5000);
        close(fd);
        usleep(200 * 1000);
    }

    int valid = 0;
    for (int i = 0; i < runs; i++)
        if (samples[i] >= 0) samples[valid++] = samples[i];
    if (valid == 0) { free(samples); return 1; }
    qsort(samples, (size_t)valid, sizeof(double), cmp_double);
    double median = (valid % 2) ? samples[valid / 2]
        : (samples[valid / 2 - 1] + samples[valid / 2]) / 2.0;
    printf("%-10s median %.1f ms  min %.1f  max %.1f  (n=%d)\n",
        target, median, samples[0], samples[valid - 1], valid);
    free(samples);
    return 0;
}
