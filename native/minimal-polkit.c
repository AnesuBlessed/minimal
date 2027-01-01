#define _GNU_SOURCE
/*
 * minimal-polkit — the session's polkit authentication agent.
 *
 * polkitd asks the registered agent of a session to confirm an action
 * ("Authentication is required to mount SanDisk"). This agent registers for
 * the graphical session on the system bus and runs the real check through
 * polkit's own helper (the /run/polkit/agent-helper.socket service, or the
 * setuid polkit-agent-helper-1 on older polkit), which talks to PAM and tells
 * polkitd the result. The agent never decides anything itself.
 *
 * The password dialog is the Quickshell shell: it connects to
 * $XDG_RUNTIME_DIR/minimal/polkit.sock and gets one tab-separated line per
 * event. When the shell is not connected (restarting, crashed) the agent asks
 * through rofi instead, so a prompt never silently hangs.
 *
 *   agent -> shell   BEGIN  id message user icon action
 *                    PROMPT id text echo(0|1)
 *                    ERROR  id text          INFO id text
 *                    DONE   id success|failed|cancelled
 *   shell -> agent   RESPOND id secret       CANCEL id
 *
 * Fields escape backslash, tab and newline as \\ \t \n.
 *
 * It is a few hundred kilobytes resident instead of a Qt agent's ~75 MB.
 */
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <locale.h>
#include <pwd.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>

#include <systemd/sd-bus.h>
#include <systemd/sd-event.h>
#include <systemd/sd-login.h>

#define AGENT_PATH "/org/minimal/PolicyKit1/AuthenticationAgent"
#define AUTHORITY_NAME "org.freedesktop.PolicyKit1"
#define AUTHORITY_PATH "/org/freedesktop/PolicyKit1/Authority"
#define AUTHORITY_IFACE "org.freedesktop.PolicyKit1.Authority"
#define AGENT_IFACE "org.freedesktop.PolicyKit1.AuthenticationAgent"
#define ERROR_CANCELLED "org.freedesktop.PolicyKit1.Error.Cancelled"
#define ERROR_FAILED "org.freedesktop.PolicyKit1.Error.Failed"
#define MAX_ATTEMPTS 3
#define MAX_LINE 8192
#define UI_WAIT_USEC (1500 * 1000ULL)

typedef enum { RESULT_SUCCESS, RESULT_FAILED, RESULT_CANCELLED } Result;

typedef struct Session {
    struct Session *next;
    unsigned id;
    sd_bus_message *call; /* pending BeginAuthentication, answered at the end */
    char *cookie, *action, *message, *icon, *user;
    int attempts;
    bool started;

    /* polkit's helper: one fd for the socket service, two pipes for setuid */
    pid_t helper_pid;
    int helper_in, helper_out;
    sd_event_source *helper_src;
    char helper_buf[MAX_LINE];
    size_t helper_len;
    bool helper_done;
    unsigned helper_gen; /* bumped per helper run; stale reads stop */

    /* the question currently waiting for an answer */
    char *prompt;
    bool echo;
    bool asking;
    char *notice; /* last error/info line, shown by the rofi fallback */

    /* rofi fallback */
    pid_t rofi_pid;
    int rofi_fd;
    sd_event_source *rofi_src;
    char rofi_buf[MAX_LINE];
    size_t rofi_len;
    sd_event_source *wait_src;
} Session;

static sd_event *event;
static sd_bus *bus;
static Session *queue;
static unsigned next_id = 1;
static bool registered;
static sd_event_source *retry_src;
static uint64_t retry_usec = 2 * 1000000ULL; /* doubles per failure, up to 2 min */

static int ui_listen_fd = -1;
static int ui_fd = -1;
static sd_event_source *ui_listen_src, *ui_src;
static char ui_buf[MAX_LINE];
static size_t ui_len;
static char ui_path[sizeof(((struct sockaddr_un *)0)->sun_path)];

static void session_start(Session *s);
static void session_finish(Session *s, Result result);
static void session_ask(Session *s);
static void schedule_register(uint64_t delay_usec);

static void logf_(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    fputs("minimal-polkit: ", stderr);
    vfprintf(stderr, fmt, ap);
    fputc('\n', stderr);
    va_end(ap);
}

static char *xstrdup(const char *s) {
    char *copy = strdup(s ? s : "");
    if (!copy) {
        logf_("out of memory");
        exit(1);
    }
    return copy;
}

static void secret_free(char *s) {
    if (!s) return;
    explicit_bzero(s, strlen(s));
    free(s);
}

static void close_fd(int *fd) {
    if (*fd >= 0) close(*fd);
    *fd = -1;
}

static int write_all(int fd, const char *data, size_t len) {
    while (len > 0) {
        ssize_t n = write(fd, data, len);
        if (n < 0) {
            if (errno == EINTR) continue;
            return -errno;
        }
        data += n;
        len -= (size_t)n;
    }
    return 0;
}

/* --- Shell connection ------------------------------------------------------ */

static void escape_into(FILE *out, const char *s) {
    for (; s && *s; s++) {
        if (*s == '\\') fputs("\\\\", out);
        else if (*s == '\t') fputs("\\t", out);
        else if (*s == '\n') fputs("\\n", out);
        else if (*s != '\r') fputc(*s, out);
    }
}

static void ui_drop(void) {
    ui_src = sd_event_source_disable_unref(ui_src);
    close_fd(&ui_fd);
    ui_len = 0;
}

/* One event line; fields after the kind are escaped. */
static bool ui_send(const char *kind, unsigned id, int nfields, ...) {
    if (ui_fd < 0) return false;
    char *line = NULL;
    size_t size = 0;
    FILE *out = open_memstream(&line, &size);
    if (!out) return false;
    fprintf(out, "%s\t%u", kind, id);
    va_list ap;
    va_start(ap, nfields);
    for (int i = 0; i < nfields; i++) {
        fputc('\t', out);
        escape_into(out, va_arg(ap, const char *));
    }
    va_end(ap);
    fputc('\n', out);
    fclose(out);
    int r = write_all(ui_fd, line, size);
    free(line);
    if (r < 0) {
        ui_drop();
        return false;
    }
    return true;
}

static void unescape_inplace(char *s) {
    char *w = s;
    for (char *r = s; *r; r++) {
        if (*r == '\\' && r[1]) {
            r++;
            *w++ = *r == 't' ? '\t' : *r == 'n' ? '\n' : *r;
        } else {
            *w++ = *r;
        }
    }
    *w = '\0';
}

static Session *session_by_id(unsigned id) {
    for (Session *s = queue; s; s = s->next)
        if (s->id == id) return s;
    return NULL;
}

static void helper_respond(Session *s, const char *secret) {
    if (s->helper_in < 0 || !s->asking) return;
    s->asking = false;
    size_t len = strlen(secret);
    /* The helper reads one line; a newline inside would answer twice. */
    if (memchr(secret, '\n', len)) len = (size_t)((const char *)memchr(secret, '\n', len) - secret);
    if (write_all(s->helper_in, secret, len) < 0 || write_all(s->helper_in, "\n", 1) < 0)
        session_finish(s, RESULT_FAILED);
}

static void ui_handle_line(char *line) {
    /* KIND \t id [\t field]; the last field keeps any further tabs. */
    char *fields[3] = {line, NULL, NULL};
    int n = 1;
    for (char *p = line; n < 3 && (p = strchr(p, '\t')); n++) {
        *p++ = '\0';
        fields[n] = p;
    }
    if (n < 2) return;
    unsigned id = (unsigned)strtoul(fields[1], NULL, 10);
    Session *s = session_by_id(id);
    if (!s || s != queue) return;
    if (strcmp(fields[0], "RESPOND") == 0 && n == 3) {
        unescape_inplace(fields[2]);
        helper_respond(s, fields[2]);
    } else if (strcmp(fields[0], "CANCEL") == 0) {
        session_finish(s, RESULT_CANCELLED);
    }
}

static int on_ui_data(sd_event_source *src, int fd, uint32_t revents, void *data) {
    (void)src;
    (void)revents;
    (void)data;
    for (;;) {
        ssize_t n = read(fd, ui_buf + ui_len, sizeof(ui_buf) - 1 - ui_len);
        if (n < 0 && errno == EINTR) continue;
        if (n < 0 && errno == EAGAIN) break;
        if (n <= 0) {
            explicit_bzero(ui_buf, sizeof(ui_buf));
            ui_drop();
            /* A question the shell took with it goes to rofi instead. */
            if (queue && queue->asking) session_ask(queue);
            return 0;
        }
        ui_len += (size_t)n;
        char *start = ui_buf, *nl;
        while ((nl = memchr(start, '\n', ui_len - (size_t)(start - ui_buf)))) {
            *nl = '\0';
            ui_handle_line(start);
            if (ui_fd < 0) return 0;
            start = nl + 1;
        }
        size_t rest = ui_len - (size_t)(start - ui_buf);
        memmove(ui_buf, start, rest);
        explicit_bzero(ui_buf + rest, ui_len - rest);
        ui_len = rest;
        if (ui_len >= sizeof(ui_buf) - 1) {
            explicit_bzero(ui_buf, sizeof(ui_buf));
            ui_drop();
            return 0;
        }
    }
    return 0;
}

static void ui_replay(Session *s) {
    if (!s || !s->started) return;
    ui_send("BEGIN", s->id, 4, s->message, s->user, s->icon, s->action);
    if (s->asking && !s->rofi_src) ui_send("PROMPT", s->id, 2, s->prompt, s->echo ? "1" : "0");
}

static int on_ui_connect(sd_event_source *src, int fd, uint32_t revents, void *data) {
    (void)src;
    (void)revents;
    (void)data;
    int client = accept4(fd, NULL, NULL, SOCK_CLOEXEC | SOCK_NONBLOCK);
    if (client < 0) return 0;
    struct ucred cred;
    socklen_t len = sizeof(cred);
    if (getsockopt(client, SOL_SOCKET, SO_PEERCRED, &cred, &len) < 0 || cred.uid != getuid()) {
        close(client);
        return 0;
    }
    /* The newest shell wins; an old connection is a shell that is gone. */
    ui_drop();
    ui_fd = client;
    if (sd_event_add_io(event, &ui_src, ui_fd, EPOLLIN, on_ui_data, NULL) < 0) {
        close_fd(&ui_fd);
        return 0;
    }
    Session *s = queue;
    if (s && s->wait_src) {
        s->wait_src = sd_event_source_disable_unref(s->wait_src);
    }
    if (s && !s->rofi_src) ui_replay(s);
    return 0;
}

/* Create (if needed) and verify the directory holding the shell socket. A
 * directory that already exists is not trusted: in a shared location another
 * user could pre-create it, or swap it for a symlink, to receive the dialog
 * (and with it the password) or redirect the socket. Require a real directory
 * owned by us and make it private, through one descriptor so the check and the
 * chmod cannot be split by a swap. Mirrors ensure_private_dir() in
 * native/minimal-ctl.c. */
static int ensure_ui_dir(const char *dir) {
    if (mkdir(dir, 0700) != 0 && errno != EEXIST) return -errno;
    int fd = open(dir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return -errno;
    struct stat st;
    int ok = fstat(fd, &st) == 0 && S_ISDIR(st.st_mode) && st.st_uid == getuid();
    if (ok && (st.st_mode & 0777) != 0700) ok = fchmod(fd, 0700) == 0;
    int saved = ok ? 0 : (errno ? errno : EPERM);
    close(fd);
    return ok ? 0 : -saved;
}

static int ui_listen(void) {
    const char *runtime = getenv("XDG_RUNTIME_DIR");
    if (!runtime || !*runtime) {
        logf_("XDG_RUNTIME_DIR is not set; prompts use rofi only");
        return 0;
    }
    char dir[sizeof(ui_path)];
    if (snprintf(dir, sizeof(dir), "%s/minimal", runtime) >= (int)sizeof(dir) ||
        snprintf(ui_path, sizeof(ui_path), "%s/polkit.sock", dir) >= (int)sizeof(ui_path)) {
        ui_path[0] = '\0';
        return 0;
    }
    int r = ensure_ui_dir(dir);
    if (r < 0) {
        ui_path[0] = '\0';
        return r;
    }
    struct sockaddr_un addr = {.sun_family = AF_UNIX};
    memcpy(addr.sun_path, ui_path, strlen(ui_path) + 1);
    ui_listen_fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
    if (ui_listen_fd < 0) return -errno;
    /* Remove a stale socket left by a crash, but never a symlink or file that
     * is not a socket: bind() would otherwise replace it or fail obscurely. */
    struct stat existing;
    if (lstat(ui_path, &existing) == 0 && S_ISSOCK(existing.st_mode)) unlink(ui_path);
    if (bind(ui_listen_fd, (struct sockaddr *)&addr, sizeof(addr)) < 0 || listen(ui_listen_fd, 4) < 0) {
        int err = -errno;
        close_fd(&ui_listen_fd);
        return err;
    }
    /* A socket created by bind() is already protected by the private directory
     * and by SO_PEERCRED (on_ui_connect checks the peer uid); keep 0600 too so
     * the socket stays private even where the directory rules differ. */
    chmod(ui_path, 0600);
    return sd_event_add_io(event, &ui_listen_src, ui_listen_fd, EPOLLIN, on_ui_connect, NULL);
}

/* --- rofi fallback --------------------------------------------------------- */

static void rofi_stop(Session *s) {
    s->rofi_src = sd_event_source_disable_unref(s->rofi_src);
    close_fd(&s->rofi_fd);
    if (s->rofi_pid > 0) kill(s->rofi_pid, SIGTERM);
    s->rofi_pid = 0;
    explicit_bzero(s->rofi_buf, sizeof(s->rofi_buf));
    s->rofi_len = 0;
}

static char *markup_escape(const char *s) {
    char *out = NULL;
    size_t size = 0;
    FILE *f = open_memstream(&out, &size);
    if (!f) return xstrdup("");
    for (; s && *s; s++) {
        if (*s == '&') fputs("&amp;", f);
        else if (*s == '<') fputs("&lt;", f);
        else if (*s == '>') fputs("&gt;", f);
        else fputc(*s, f);
    }
    fclose(f);
    return out;
}

static int on_rofi_data(sd_event_source *src, int fd, uint32_t revents, void *data) {
    (void)src;
    (void)revents;
    Session *s = data;
    for (;;) {
        ssize_t n = read(fd, s->rofi_buf + s->rofi_len, sizeof(s->rofi_buf) - 1 - s->rofi_len);
        if (n < 0 && errno == EINTR) continue;
        if (n < 0 && errno == EAGAIN) return 0;
        if (n > 0) {
            s->rofi_len += (size_t)n;
            if (s->rofi_len < sizeof(s->rofi_buf) - 1) continue;
        }
        break;
    }
    s->rofi_buf[s->rofi_len] = '\0';
    char *nl = strchr(s->rofi_buf, '\n');
    /* rofi prints the entry and a newline on Enter, nothing on Escape. */
    if (nl) {
        *nl = '\0';
        char *secret = xstrdup(s->rofi_buf);
        rofi_stop(s);
        helper_respond(s, secret);
        secret_free(secret);
    } else {
        rofi_stop(s);
        session_finish(s, RESULT_CANCELLED);
    }
    return 0;
}

/* Environment overrides are a test/development affordance only. The agent
 * itself runs unprivileged today, but if it is ever started setuid, via
 * sudo, or with a privilege transition (uid != euid or gid != egid), an
 * inherited MINIMAL_POLKIT_* variable must not redirect the password
 * cookie to an attacker-chosen helper or socket. Defined before
 * rofi_ask(), its first caller, so no implicit declaration is involved. */
static bool env_overrides_allowed(void) {
    return getuid() == geteuid() && getgid() == getegid();
}

static void rofi_ask(Session *s) {
    rofi_stop(s);
    const char *rofi = getenv("MINIMAL_POLKIT_ROFI");
    if (!rofi || !*rofi || !env_overrides_allowed()) rofi = "rofi";
    char *mesg_raw = NULL;
    if (asprintf(&mesg_raw, "%s%s%s", s->message, s->notice ? "\n" : "", s->notice ? s->notice : "") < 0) {
        session_finish(s, RESULT_FAILED);
        return;
    }
    char *mesg = markup_escape(mesg_raw);
    free(mesg_raw);
    char prompt[128];
    snprintf(prompt, sizeof(prompt), "%s", s->prompt && *s->prompt ? s->prompt : "Password");
    size_t plen = strlen(prompt);
    while (plen > 0 && (prompt[plen - 1] == ' ' || prompt[plen - 1] == ':')) prompt[--plen] = '\0';

    int out[2];
    if (pipe2(out, O_CLOEXEC) < 0) {
        free(mesg);
        session_finish(s, RESULT_FAILED);
        return;
    }
    pid_t pid = fork();
    if (pid == 0) {
        dup2(out[1], STDOUT_FILENO);
        int null = open("/dev/null", O_RDONLY);
        if (null >= 0) dup2(null, STDIN_FILENO);
        setsid();
        if (s->echo)
            execlp(rofi, rofi, "-dmenu", "-l", "0", "-p", prompt, "-mesg", mesg, "-markup", (char *)NULL);
        else
            execlp(rofi, rofi, "-dmenu", "-password", "-l", "0", "-p", prompt, "-mesg", mesg, "-markup",
                   (char *)NULL);
        _exit(127);
    }
    free(mesg);
    close(out[1]);
    if (pid < 0) {
        close(out[0]);
        session_finish(s, RESULT_FAILED);
        return;
    }
    s->rofi_pid = pid;
    s->rofi_fd = out[0];
    fcntl(s->rofi_fd, F_SETFL, O_NONBLOCK);
    if (sd_event_add_io(event, &s->rofi_src, s->rofi_fd, EPOLLIN, on_rofi_data, s) < 0) {
        rofi_stop(s);
        session_finish(s, RESULT_FAILED);
    }
}

static int on_ui_wait(sd_event_source *src, uint64_t usec, void *data) {
    (void)src;
    (void)usec;
    Session *s = data;
    s->wait_src = sd_event_source_disable_unref(s->wait_src);
    if (s->asking && ui_fd < 0) rofi_ask(s);
    return 0;
}

/* Put the helper's question in front of the user. */
static void session_ask(Session *s) {
    s->asking = true;
    if (ui_send("PROMPT", s->id, 2, s->prompt, s->echo ? "1" : "0")) return;
    if (s->rofi_src || s->wait_src) return;
    /* A shell that is restarting reconnects within a moment. */
    if (sd_event_add_time_relative(event, &s->wait_src, CLOCK_MONOTONIC, UI_WAIT_USEC, 0, on_ui_wait, s) < 0)
        rofi_ask(s);
}

/* --- polkit's helper -------------------------------------------------------- */

static void helper_stop(Session *s) {
    s->helper_src = sd_event_source_disable_unref(s->helper_src);
    if (s->helper_out != s->helper_in) close_fd(&s->helper_out);
    close_fd(&s->helper_in);
    s->helper_out = -1;
    if (s->helper_pid > 0) kill(s->helper_pid, SIGTERM);
    s->helper_pid = 0;
    s->helper_len = 0;
    s->asking = false;
}

/* polkit escapes helper lines with g_strescape. */
static void strcompress_inplace(char *s) {
    char *w = s;
    for (char *r = s; *r; r++) {
        if (*r != '\\' || !r[1]) {
            *w++ = *r;
            continue;
        }
        r++;
        switch (*r) {
        case 'n': *w++ = '\n'; break;
        case 't': *w++ = '\t'; break;
        case 'r': *w++ = '\r'; break;
        case 'b': *w++ = '\b'; break;
        case 'f': *w++ = '\f'; break;
        case 'v': *w++ = '\v'; break;
        case '0': case '1': case '2': case '3': case '4': case '5': case '6': case '7': {
            int value = 0, digits = 0;
            while (digits < 3 && *r >= '0' && *r <= '7') {
                value = value * 8 + (*r - '0');
                r++;
                digits++;
            }
            r--;
            *w++ = (char)value;
            break;
        }
        default: *w++ = *r; break;
        }
    }
    *w = '\0';
}

static void set_str(char **slot, const char *value) {
    free(*slot);
    *slot = xstrdup(value);
}

static void helper_start(Session *s);

static void helper_failed(Session *s) {
    helper_stop(s);
    s->attempts++;
    if (s->attempts >= MAX_ATTEMPTS) {
        session_finish(s, RESULT_FAILED);
        return;
    }
    set_str(&s->notice, "Wrong password. Try again.");
    ui_send("ERROR", s->id, 1, s->notice);
    helper_start(s);
}

static void helper_line(Session *s, char *line) {
    strcompress_inplace(line);
    if (strncmp(line, "PAM_PROMPT_ECHO_OFF ", 20) == 0 || strncmp(line, "PAM_PROMPT_ECHO_ON ", 19) == 0) {
        s->echo = line[17] == 'N'; /* PAM_PROMPT_ECHO_ON */
        set_str(&s->prompt, strchr(line, ' ') + 1);
        session_ask(s);
    } else if (strncmp(line, "PAM_ERROR_MSG ", 14) == 0) {
        set_str(&s->notice, line + 14);
        ui_send("ERROR", s->id, 1, s->notice);
    } else if (strncmp(line, "PAM_TEXT_INFO ", 14) == 0) {
        set_str(&s->notice, line + 14);
        ui_send("INFO", s->id, 1, s->notice);
    } else if (strncmp(line, "SUCCESS", 7) == 0) {
        s->helper_done = true;
        session_finish(s, RESULT_SUCCESS);
    } else if (strncmp(line, "FAILURE", 7) == 0) {
        s->helper_done = true;
        helper_failed(s);
    }
}

static int on_helper_data(sd_event_source *src, int fd, uint32_t revents, void *data) {
    (void)src;
    (void)revents;
    Session *s = data;
    unsigned id = s->id;
    for (;;) {
        ssize_t n = read(fd, s->helper_buf + s->helper_len, sizeof(s->helper_buf) - 1 - s->helper_len);
        if (n < 0 && errno == EINTR) continue;
        if (n < 0 && errno == EAGAIN) return 0;
        if (n <= 0) {
            /* Closed without a verdict: the helper died or PAM gave up. */
            if (!s->helper_done) helper_failed(s);
            return 0;
        }
        s->helper_len += (size_t)n;
        s->helper_buf[s->helper_len] = '\0';
        char *start = s->helper_buf, *nl;
        while ((nl = strchr(start, '\n'))) {
            *nl = '\0';
            unsigned gen = s->helper_gen;
            helper_line(s, start);
            /* The line may have finished the session or restarted the helper. */
            if (session_by_id(id) != s || s->helper_gen != gen || !s->helper_src || s->helper_done) return 0;
            start = nl + 1;
        }
        size_t rest = s->helper_len - (size_t)(start - s->helper_buf);
        memmove(s->helper_buf, start, rest);
        s->helper_len = rest;
        if (s->helper_len >= sizeof(s->helper_buf) - 1) {
            helper_failed(s);
            return 0;
        }
    }
}

static const char *helper_socket_path(void) {
    const char *path = getenv("MINIMAL_POLKIT_HELPER_SOCKET");
    if (path && *path == '/' && env_overrides_allowed())
        return path;
    return "/run/polkit/agent-helper.socket";
}

/* A usable env-named helper: absolute path, a regular executable owned by
 * this user or by root, and neither it nor its parent directory writable
 * by group or others. Anything else is ignored and the system helpers
 * below are tried. TOCTOU between stat and execl remains, as with any
 * path-based exec; the checks remove the trivial redirection cases. */
static bool env_helper_usable(const char *path) {
    struct stat st;
    char dir[PATH_MAX];
    const char *slash;
    size_t len;
    if (!path || *path != '/' || !env_overrides_allowed())
        return false;
    if (stat(path, &st) != 0 || !S_ISREG(st.st_mode))
        return false;
    if (access(path, X_OK) != 0)
        return false;
    if (st.st_uid != geteuid() && st.st_uid != 0)
        return false;
    if (st.st_mode & 0022)
        return false;
    slash = strrchr(path, '/');
    len = slash == path ? 1 : (size_t)(slash - path);
    if (len >= sizeof(dir))
        return false;
    memcpy(dir, path, len);
    dir[len] = '\0';
    if (stat(dir, &st) != 0 || !S_ISDIR(st.st_mode) || (st.st_mode & 0022))
        return false;
    return true;
}

static int helper_connect_socket(Session *s) {
    const char *path = helper_socket_path();
    if (access(path, F_OK) < 0) return -ENOENT;
    struct sockaddr_un addr = {.sun_family = AF_UNIX};
    if (strlen(path) >= sizeof(addr.sun_path)) return -ENAMETOOLONG;
    memcpy(addr.sun_path, path, strlen(path) + 1);
    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0) return -errno;
    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        int r = -errno;
        close(fd);
        return r;
    }
    s->helper_in = s->helper_out = fd;
    /* The socket service runs the helper for this user name. */
    if (write_all(fd, s->user, strlen(s->user)) < 0 || write_all(fd, "\n", 1) < 0) {
        close_fd(&s->helper_in);
        s->helper_out = -1;
        return -EIO;
    }
    return 0;
}

static int helper_spawn(Session *s) {
    const char *candidates[] = {"/usr/lib/polkit-1/polkit-agent-helper-1",
                                "/usr/libexec/polkit-agent-helper-1",
                                "/usr/lib/policykit-1/polkit-agent-helper-1", NULL};
    const char *helper = NULL;
    /* The env override wins only when it passes env_helper_usable();
     * the fixed system paths are trusted locations and need no such check. */
    if (env_helper_usable(getenv("MINIMAL_POLKIT_HELPER")))
        helper = getenv("MINIMAL_POLKIT_HELPER");
    for (size_t i = 0; !helper && i < sizeof(candidates) / sizeof(candidates[0]); i++)
        if (candidates[i] && *candidates[i] && access(candidates[i], X_OK) == 0) {
            helper = candidates[i];
            break;
        }
    if (!helper) return -ENOENT;
    int in[2], out[2];
    if (pipe2(in, O_CLOEXEC) < 0) return -errno;
    if (pipe2(out, O_CLOEXEC) < 0) {
        close(in[0]);
        close(in[1]);
        return -errno;
    }
    pid_t pid = fork();
    if (pid == 0) {
        dup2(in[0], STDIN_FILENO);
        dup2(out[1], STDOUT_FILENO);
        execl(helper, helper, s->user, (char *)NULL);
        _exit(127);
    }
    close(in[0]);
    close(out[1]);
    if (pid < 0) {
        close(in[1]);
        close(out[0]);
        return -errno;
    }
    s->helper_pid = pid;
    s->helper_in = in[1];
    s->helper_out = out[0];
    return 0;
}

static void helper_start(Session *s) {
    s->helper_gen++;
    s->helper_done = false;
    s->helper_len = 0;
    if (helper_connect_socket(s) < 0 && helper_spawn(s) < 0) {
        logf_("polkit's authentication helper is missing");
        session_finish(s, RESULT_FAILED);
        return;
    }
    fcntl(s->helper_out, F_SETFL, O_NONBLOCK);
    if (write_all(s->helper_in, s->cookie, strlen(s->cookie)) < 0 || write_all(s->helper_in, "\n", 1) < 0 ||
        sd_event_add_io(event, &s->helper_src, s->helper_out, EPOLLIN, on_helper_data, s) < 0) {
        helper_stop(s);
        session_finish(s, RESULT_FAILED);
    }
}

/* --- Sessions --------------------------------------------------------------- */

static void session_start(Session *s) {
    s->started = true;
    ui_send("BEGIN", s->id, 4, s->message, s->user, s->icon, s->action);
    helper_start(s);
}

static void session_free(Session *s) {
    helper_stop(s);
    rofi_stop(s);
    s->wait_src = sd_event_source_disable_unref(s->wait_src);
    sd_bus_message_unref(s->call);
    free(s->cookie);
    free(s->action);
    free(s->message);
    free(s->icon);
    free(s->user);
    free(s->prompt);
    free(s->notice);
    free(s);
}

static void session_finish(Session *s, Result result) {
    static const char *names[] = {"success", "failed", "cancelled"};
    if (s->started) ui_send("DONE", s->id, 1, names[result]);
    if (s->call) {
        if (result == RESULT_SUCCESS)
            sd_bus_reply_method_return(s->call, NULL);
        else if (result == RESULT_CANCELLED)
            sd_bus_reply_method_errorf(s->call, ERROR_CANCELLED, "Authentication was cancelled");
        else
            sd_bus_reply_method_errorf(s->call, ERROR_FAILED, "Authentication failed");
    }
    bool was_head = queue == s;
    for (Session **p = &queue; *p; p = &(*p)->next)
        if (*p == s) {
            *p = s->next;
            break;
        }
    session_free(s);
    if (was_head && queue && !queue->started) session_start(queue);
}

/* The identity to authenticate as: yourself when polkit allows it (wheel
 * members are listed one by one), otherwise the first listed user. */
static int pick_user(sd_bus_message *m, char **user) {
    uid_t self = getuid(), first = (uid_t)-1;
    bool have_self = false;
    int r = sd_bus_message_enter_container(m, 'a', "(sa{sv})");
    if (r < 0) return r;
    while ((r = sd_bus_message_enter_container(m, 'r', "sa{sv}")) > 0) {
        const char *kind;
        if ((r = sd_bus_message_read(m, "s", &kind)) < 0) return r;
        if ((r = sd_bus_message_enter_container(m, 'a', "{sv}")) < 0) return r;
        while ((r = sd_bus_message_enter_container(m, 'e', "sv")) > 0) {
            const char *key;
            if ((r = sd_bus_message_read(m, "s", &key)) < 0) return r;
            if (strcmp(kind, "unix-user") == 0 && strcmp(key, "uid") == 0) {
                const char *contents;
                char type;
                if ((r = sd_bus_message_peek_type(m, &type, &contents)) < 0) return r;
                uint32_t uid = 0;
                if (contents && strcmp(contents, "u") == 0)
                    r = sd_bus_message_read(m, "v", "u", &uid);
                else if (contents && strcmp(contents, "i") == 0) {
                    int32_t value = 0;
                    r = sd_bus_message_read(m, "v", "i", &value);
                    uid = (uint32_t)value;
                } else
                    r = sd_bus_message_skip(m, "v");
                if (r < 0) return r;
                if ((uid_t)uid == self) have_self = true;
                if (first == (uid_t)-1) first = (uid_t)uid;
            } else if ((r = sd_bus_message_skip(m, "v")) < 0)
                return r;
            if ((r = sd_bus_message_exit_container(m)) < 0) return r;
        }
        if (r < 0) return r;
        if ((r = sd_bus_message_exit_container(m)) < 0) return r;
        if ((r = sd_bus_message_exit_container(m)) < 0) return r;
    }
    if (r < 0) return r;
    if ((r = sd_bus_message_exit_container(m)) < 0) return r;
    uid_t uid = have_self ? self : first;
    if (uid == (uid_t)-1) return -ENOENT;
    struct passwd *pw = getpwuid(uid);
    if (!pw) return -ENOENT;
    *user = xstrdup(pw->pw_name);
    return 0;
}

/* Only polkitd may start or cancel a dialog. polkitd runs as its own
 * unprivileged user (User=polkitd), not root, so the test is that the caller
 * owns polkit's bus name right now; the bus lets nobody else take it. */
static bool from_authority(sd_bus_message *m) {
    const char *sender = sd_bus_message_get_sender(m);
    if (!sender) return false;
    sd_bus_creds *creds = NULL;
    const char *owner = NULL;
    bool ok = sd_bus_get_name_creds(bus, AUTHORITY_NAME, SD_BUS_CREDS_UNIQUE_NAME, &creds) >= 0 &&
              sd_bus_creds_get_unique_name(creds, &owner) >= 0 && owner && strcmp(owner, sender) == 0;
    if (!ok) logf_("refused %s from %s: it is not polkitd", sd_bus_message_get_member(m), sender);
    sd_bus_creds_unref(creds);
    return ok;
}

static int method_begin(sd_bus_message *m, void *data, sd_bus_error *error) {
    (void)data;
    if (!from_authority(m))
        return sd_bus_error_set(error, SD_BUS_ERROR_ACCESS_DENIED, "Only polkitd may start authentication");
    const char *action, *message, *icon, *cookie;
    int r = sd_bus_message_read(m, "sss", &action, &message, &icon);
    if (r < 0) return r;
    if ((r = sd_bus_message_skip(m, "a{ss}")) < 0) return r;
    if ((r = sd_bus_message_read(m, "s", &cookie)) < 0) return r;
    char *user = NULL;
    if (pick_user(m, &user) < 0)
        return sd_bus_error_set(error, ERROR_FAILED, "No user identity to authenticate as");

    Session *s = calloc(1, sizeof(*s));
    if (!s) {
        free(user);
        return -ENOMEM;
    }
    s->id = next_id++;
    s->call = sd_bus_message_ref(m);
    s->cookie = xstrdup(cookie);
    s->action = xstrdup(action);
    s->message = xstrdup(message);
    s->icon = xstrdup(icon);
    s->user = user;
    s->helper_in = s->helper_out = s->rofi_fd = -1;
    Session **tail = &queue;
    while (*tail) tail = &(*tail)->next;
    *tail = s;
    if (queue == s) session_start(s);
    return 1; /* answered when the user is done */
}

static int method_cancel(sd_bus_message *m, void *data, sd_bus_error *error) {
    (void)data;
    if (!from_authority(m))
        return sd_bus_error_set(error, SD_BUS_ERROR_ACCESS_DENIED, "Only polkitd may cancel authentication");
    const char *cookie;
    int r = sd_bus_message_read(m, "s", &cookie);
    if (r < 0) return r;
    for (Session *s = queue; s; s = s->next)
        if (strcmp(s->cookie, cookie) == 0) {
            session_finish(s, RESULT_CANCELLED);
            break;
        }
    return sd_bus_reply_method_return(m, NULL);
}

static const sd_bus_vtable agent_vtable[] = {
    SD_BUS_VTABLE_START(0),
    SD_BUS_METHOD("BeginAuthentication", "sssa{ss}sa(sa{sv})", "", method_begin, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_METHOD("CancelAuthentication", "s", "", method_cancel, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_VTABLE_END,
};

/* --- Registration ----------------------------------------------------------- */

static const char *agent_locale(void) {
    const char *vars[] = {"LC_ALL", "LC_MESSAGES", "LANG"};
    for (size_t i = 0; i < 3; i++) {
        const char *v = getenv(vars[i]);
        if (v && *v) return v;
    }
    return "C";
}

static int append_subject(sd_bus_message *m) {
    char *session = NULL;
    const char *env = getenv("XDG_SESSION_ID");
    if (sd_pid_get_session(0, &session) < 0) {
        free(session);
        session = NULL;
        if (env && *env)
            session = xstrdup(env);
        else if (sd_uid_get_display(getuid(), &session) < 0) {
            free(session);
            session = NULL;
        }
    }
    int r;
    if (session)
        r = sd_bus_message_append(m, "(sa{sv})", "unix-session", 1, "session-id", "s", session);
    else
        r = sd_bus_message_append(m, "(sa{sv})", "unix-process", 3, "pid", "u", (uint32_t)getpid(), "start-time",
                                  "t", (uint64_t)0, "uid", "i", (int32_t)getuid());
    free(session);
    return r;
}

static int on_registered(sd_bus_message *reply, void *data, sd_bus_error *unused) {
    (void)data;
    (void)unused;
    const sd_bus_error *error = sd_bus_message_get_error(reply);
    if (error) {
        logf_("could not register with polkit (%s); retrying in %llus",
              error->message ? error->message : error->name, (unsigned long long)(retry_usec / 1000000ULL));
        schedule_register(retry_usec);
        if (retry_usec < 120 * 1000000ULL) retry_usec *= 2;
        return 0;
    }
    registered = true;
    retry_usec = 2 * 1000000ULL;
    logf_("registered at %s", AGENT_PATH);
    return 0;
}

static void register_agent(void) {
    sd_bus_message *m = NULL;
    int r = sd_bus_message_new_method_call(bus, &m, AUTHORITY_NAME, AUTHORITY_PATH, AUTHORITY_IFACE,
                                           "RegisterAuthenticationAgent");
    if (r >= 0) r = append_subject(m);
    if (r >= 0) r = sd_bus_message_append(m, "ss", agent_locale(), AGENT_PATH);
    if (r >= 0) r = sd_bus_call_async(bus, NULL, m, on_registered, NULL, 0);
    sd_bus_message_unref(m);
    if (r < 0) schedule_register(retry_usec);
}

static int on_retry(sd_event_source *src, uint64_t usec, void *data) {
    (void)src;
    (void)usec;
    (void)data;
    retry_src = sd_event_source_disable_unref(retry_src);
    if (!registered) register_agent();
    return 0;
}

static void schedule_register(uint64_t delay_usec) {
    retry_src = sd_event_source_disable_unref(retry_src);
    sd_event_add_time_relative(event, &retry_src, CLOCK_MONOTONIC, delay_usec, 0, on_retry, NULL);
}

/* polkitd restarted (an update): register with the new one. */
static int on_owner_changed(sd_bus_message *m, void *data, sd_bus_error *unused) {
    (void)data;
    (void)unused;
    const char *name, *old_owner, *new_owner;
    if (sd_bus_message_read(m, "sss", &name, &old_owner, &new_owner) < 0) return 0;
    if (strcmp(name, AUTHORITY_NAME) != 0) return 0;
    registered = false;
    while (queue) session_finish(queue, RESULT_CANCELLED);
    if (*new_owner) schedule_register(500 * 1000ULL);
    return 0;
}

static void unregister_agent(void) {
    if (!registered) return;
    sd_bus_message *m = NULL;
    sd_bus_error error = SD_BUS_ERROR_NULL;
    int r = sd_bus_message_new_method_call(bus, &m, AUTHORITY_NAME, AUTHORITY_PATH, AUTHORITY_IFACE,
                                           "UnregisterAuthenticationAgent");
    if (r >= 0) r = append_subject(m);
    if (r >= 0) r = sd_bus_message_append(m, "s", AGENT_PATH);
    if (r >= 0) r = sd_bus_call(bus, m, 2 * 1000000ULL, &error, NULL);
    if (r < 0) logf_("unregister: %s", error.message ? error.message : strerror(-r));
    sd_bus_error_free(&error);
    sd_bus_message_unref(m);
}

/* Leave while the bus is still open: sd-bus closes it when the loop exits. */
static int on_signal(sd_event_source *src, const struct signalfd_siginfo *info, void *data) {
    (void)info;
    (void)data;
    while (queue) session_finish(queue, RESULT_CANCELLED);
    unregister_agent();
    sd_event_exit(sd_event_source_get_event(src), 0);
    return 0;
}

int polkit_main(int argc, char **argv) {
    setlocale(LC_ALL, "");
    if (argc > 1 && (strcmp(argv[1], "--help") == 0 || strcmp(argv[1], "-h") == 0)) {
        printf("Usage: minimal-polkit\n"
               "Polkit authentication agent for the Minimal session. The shell shows the\n"
               "password dialog through $XDG_RUNTIME_DIR/minimal/polkit.sock; rofi is the fallback.\n");
        return 0;
    }
    /* Children (helper, rofi) are reaped by the kernel. */
    signal(SIGCHLD, SIG_IGN);
    signal(SIGPIPE, SIG_IGN);
    sigset_t mask;
    sigemptyset(&mask);
    sigaddset(&mask, SIGTERM);
    sigaddset(&mask, SIGINT);
    sigprocmask(SIG_BLOCK, &mask, NULL);

    int r = sd_event_default(&event);
    if (r < 0) {
        logf_("event loop: %s", strerror(-r));
        return 1;
    }
    if ((r = sd_bus_open_system(&bus)) < 0) {
        logf_("system bus: %s", strerror(-r));
        return 1;
    }
    if ((r = sd_bus_attach_event(bus, event, 0)) < 0 ||
        (r = sd_bus_add_object_vtable(bus, NULL, AGENT_PATH, AGENT_IFACE, agent_vtable, NULL)) < 0 ||
        (r = sd_bus_match_signal(bus, NULL, "org.freedesktop.DBus", "/org/freedesktop/DBus",
                                 "org.freedesktop.DBus", "NameOwnerChanged", on_owner_changed, NULL)) < 0) {
        logf_("setup: %s", strerror(-r));
        return 1;
    }
    if ((r = ui_listen()) < 0) logf_("shell socket: %s; prompts use rofi only", strerror(-r));
    sd_event_add_signal(event, NULL, SIGTERM, on_signal, NULL);
    sd_event_add_signal(event, NULL, SIGINT, on_signal, NULL);
    register_agent();

    r = sd_event_loop(event);
    if (ui_path[0] && ui_listen_fd >= 0) unlink(ui_path);
    sd_bus_flush_close_unref(bus);
    sd_event_unref(event);
    return r < 0 ? 1 : 0;
}
