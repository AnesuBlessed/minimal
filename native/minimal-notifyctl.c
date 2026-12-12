#define _POSIX_C_SOURCE 200809L
/*
 * Thin notification bridge client.
 *
 * Quickshell keeps `minimal-native notifyctl --stream` alive and sends it
 * tab-delimited command/JSON lines; the client forwards each one as a JSON
 * line to the Rust `minimal-native notify daemon` Unix socket and prints one
 * reply line. One-shot command mode remains available to shell scripts. The
 * persistent mode keeps process startup off the notification event path.
 */
#include <ctype.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/time.h>
#include <unistd.h>

static const char *socket_path(void) {
    const char *runtime = getenv("XDG_RUNTIME_DIR");
    const char *cache = getenv("XDG_CACHE_HOME");
    const char *home = getenv("HOME");
    static char path[512];
    if (runtime && *runtime)
        snprintf(path, sizeof(path), "%s/minimal/notify.sock", runtime);
    else if (cache && *cache)
        snprintf(path, sizeof(path), "%s/minimal/notify-runtime/notify.sock", cache);
    else if (home && *home)
        snprintf(path, sizeof(path), "%s/.cache/minimal/notify-runtime/notify.sock", home);
    else
        path[0] = '\0';
    return path;
}

/* Largest reply accepted from the daemon. Replies are small today, but a
 * single recv() can legally return a partial message, so read until the
 * terminating newline instead of trusting one call. */
#define MAX_REPLY (1024 * 1024)

static const char *const COMMANDS[] = {
    "sync", "hold", "release", "clear", "dismiss", "ping", "quit", NULL
};

static int notifyctl_stream_mode;
static int notifyctl_stream_replied;
static int notifyctl_stream_main(void);

static int known_command(const char *command) {
    for (size_t i = 0; COMMANDS[i] != NULL; i++)
        if (strcmp(command, COMMANDS[i]) == 0)
            return 1;
    return 0;
}

static const char *skip_space(const char *text) {
    while (*text && isspace((unsigned char)*text))
        text++;
    return text;
}

/* Returns 1 for "{}" with any surrounding/inner whitespace. */
static int empty_object(const char *payload) {
    const char *p = skip_space(payload);
    if (*p != '{')
        return 0;
    p = skip_space(p + 1);
    if (*p != '}')
        return 0;
    return *skip_space(p + 1) == '\0';
}

static int usage(void) {
    fprintf(stderr,
        "Usage: minimal-notifyctl <command> [json-object]\n"
        "Commands: sync, hold, release, clear, dismiss, ping, quit\n");
    return 2;
}

int notifyctl_main(int argc, char **argv) {
    if (argc == 2 && strcmp(argv[1], "--stream") == 0)
        return notifyctl_stream_main();
    if (argc < 2)
        return usage();

    const char *command = argv[1];
    /* The command is inserted into JSON verbatim, so only known names. */
    if (!known_command(command)) {
        fprintf(stderr, "minimal-notifyctl: unknown command '%s'\n", command);
        return usage();
    }
    char *input = NULL;
    size_t capacity = 0;
    const char *payload = argc > 2 ? argv[2] : "{}";
    if (strcmp(payload, "-") == 0) {
        ssize_t length = getline(&input, &capacity, stdin);
        if (length <= 0 || length > 2 * 1024 * 1024) {
            fprintf(stderr, "minimal-notifyctl: invalid or oversized input\n");
            free(input);
            return 2;
        }
        if (input[length - 1] == '\n') input[--length] = '\0';
        payload = input;
    }
    payload = skip_space(payload);
    if (payload[0] != '{') {
        fprintf(stderr, "minimal-notifyctl: payload must be a JSON object\n");
        free(input);
        return 2;
    }

    /* Flatten the payload into the request: {"cmd":"sync","cards":[...]}.
     * The daemon reads command fields directly from the top-level object. */
    size_t json_size = strlen(command) + strlen(payload) + 32;
    char *json = malloc(json_size);
    if (json == NULL) {
        fprintf(stderr, "minimal-notifyctl: out of memory\n");
        free(input);
        return 1;
    }
    int printed;
    if (empty_object(payload))
        printed = snprintf(json, json_size, "{\"cmd\":\"%s\"}", command);
    else
        printed = snprintf(json, json_size, "{\"cmd\":\"%s\",%s",
            command, payload + 1);
    free(input);
    if (printed < 0 || (size_t)printed >= json_size - 1) {
        fprintf(stderr, "minimal-notifyctl: request too large\n");
        free(json);
        return 1;
    }

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) {
        perror("minimal-notifyctl: socket");
        free(json);
        return 1;
    }

    struct timeval timeout = { .tv_sec = 2, .tv_usec = 0 };
    (void)setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    (void)setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    const char *path = socket_path();
    if (strlen(path) >= sizeof(addr.sun_path)) {
        fprintf(stderr, "minimal-notifyctl: socket path too long\n");
        close(fd);
        free(json);
        return 1;
    }
    strncpy(addr.sun_path, path, sizeof(addr.sun_path) - 1);

    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        fprintf(stderr, "minimal-notifyctl: cannot reach notify daemon: %s\n",
            strerror(errno));
        close(fd);
        free(json);
        return 1;
    }

    /* The daemon reads one JSON line, so terminate with a newline, not NUL. */
    strcat(json, "\n");
    size_t sent = 0;
    size_t total = strlen(json);
    while (sent < total) {
        ssize_t written = send(fd, json + sent, total - sent, 0);
        if (written <= 0) {
            if (errno == EINTR)
                continue;
            perror("minimal-notifyctl: send");
            close(fd);
            free(json);
            return 1;
        }
        sent += (size_t)written;
    }
    free(json);

    size_t reply_capacity = 4096, reply_length = 0;
    char *buffer = malloc(reply_capacity);
    if (buffer == NULL) {
        close(fd);
        fprintf(stderr, "minimal-notifyctl: out of memory\n");
        return 1;
    }
    for (;;) {
        if (reply_length + 1 >= reply_capacity) {
            if (reply_capacity >= MAX_REPLY) {
                fprintf(stderr, "minimal-notifyctl: reply too large\n");
                free(buffer);
                close(fd);
                return 1;
            }
            char *grown = realloc(buffer, reply_capacity * 2);
            if (grown == NULL) {
                fprintf(stderr, "minimal-notifyctl: out of memory\n");
                free(buffer);
                close(fd);
                return 1;
            }
            buffer = grown;
            reply_capacity *= 2;
        }
        ssize_t count = recv(fd, buffer + reply_length, reply_capacity - reply_length - 1, 0);
        if (count < 0 && errno == EINTR)
            continue;
        if (count < 0) {
            perror("minimal-notifyctl: recv");
            free(buffer);
            close(fd);
            return 1;
        }
        if (count == 0)
            break;
        reply_length += (size_t)count;
        buffer[reply_length] = '\0';
        if (memchr(buffer, '\n', reply_length) != NULL)
            break;
    }
    close(fd);
    buffer[reply_length] = '\0';
    if (reply_length == 0) {
        fprintf(stderr, "minimal-notifyctl: daemon closed the connection\n");
        free(buffer);
        return 1;
    }

    /* Strip the trailing newline before echoing the response. */
    char *newline = strchr(buffer, '\n');
    if (newline != NULL)
        *newline = '\0';
    if (notifyctl_stream_mode)
        notifyctl_stream_replied = 1;
    printf("%s\n", buffer);

    int ok = strstr(buffer, "\"ok\":true") != NULL;
    free(buffer);
    return ok ? 0 : 1;
}

/* Persistent QML-side client: one process handles many tab-delimited
 * command/payload lines, avoiding a fresh exec for every notification state
 * change. It still opens a short Unix-socket connection per request, keeping
 * daemon restarts and per-request timeouts simple. */
static int notifyctl_stream_main(void) {
    char *line = NULL;
    size_t capacity = 0;
    ssize_t length;
    notifyctl_stream_mode = 1;

    while ((length = getline(&line, &capacity, stdin)) > 0) {
        if (length > 2 * 1024 * 1024) {
            fputs("{\"ok\":false}\n", stdout);
            fflush(stdout);
            continue;
        }
        if (line[length - 1] == '\n') line[--length] = '\0';
        if (length > 0 && line[length - 1] == '\r') line[--length] = '\0';
        char *separator = strchr(line, '\t');
        if (separator == NULL) {
            fputs("{\"ok\":false}\n", stdout);
            fflush(stdout);
            continue;
        }
        *separator++ = '\0';
        char *request_argv[] = { (char *)"minimal-notifyctl", line, separator };
        notifyctl_stream_replied = 0;
        int result = notifyctl_main(3, request_argv);
        if (result != 0 && !notifyctl_stream_replied)
            fputs("{\"ok\":false}\n", stdout);
        fflush(stdout);
    }

    free(line);
    return 0;
}
