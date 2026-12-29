// Use the build target's syscall numbers and poll ABI. Older headers and
// kernels use the bounded wait in the caller.
#define _GNU_SOURCE
#include <errno.h>
#include <poll.h>
#include <sys/syscall.h>
#include <unistd.h>

int minimal_pidfd_open(int pid) {
#ifdef SYS_pidfd_open
    return (int)syscall(SYS_pidfd_open, pid, 0u);
#else
    (void)pid;
    errno = ENOSYS;
    return -1;
#endif
}

int minimal_pidfd_poll(int fd, int timeout_ms) {
    struct pollfd event = {.fd = fd, .events = POLLIN};
    int result = poll(&event, 1, timeout_ms);
    if (result > 0 && !(event.revents & (POLLIN | POLLHUP))) {
        errno = EIO;
        return -1;
    }
    return result;
}
