#include <moonbit.h>
#ifndef _WIN32
#include <errno.h>
#include <sched.h>
#include <signal.h>
#include <stdatomic.h>
#include <unistd.h>

_Static_assert(ATOMIC_INT_LOCK_FREE == 2, "poll notification needs lock-free int atomics");
static atomic_int write_fd = -1;
static atomic_int active_handlers = 0;
static atomic_int waiting = 0;
static atomic_int pending = 0;
static atomic_int stopping = 0;
enum { SAMPLE = 1, REOPEN = 2 };
static const int poll_signals[] = { SIGHUP, SIGUSR1, SIGINT };
enum { SIGNAL_COUNT = sizeof(poll_signals) / sizeof(poll_signals[0]) };
static struct sigaction previous[SIGNAL_COUNT];

static void notify_poll(int signo)
{
    int saved_errno = errno;
    atomic_fetch_add(&active_handlers, 1);
    int fd = atomic_load(&write_fd);
    if (fd >= 0 && (signo != SIGUSR1 || atomic_load(&waiting))) {
        if (signo == SIGINT)
            atomic_store(&stopping, 1);
        int event = signo == SIGHUP ? REOPEN : SAMPLE;
        /* One byte wakes the poller. Preserve a concurrent reopen request. */
        if (atomic_fetch_or(&pending, event) == 0) {
            const char byte = 1;
            ssize_t n;
            do {
                n = write(fd, &byte, 1);
            } while (n < 0 && errno == EINTR);
        }
    }
    atomic_fetch_sub(&active_handlers, 1);
    errno = saved_errno;
}

static void remove_handlers(int count)
{
    atomic_store(&write_fd, -1);
    while (count > 0) {
        --count;
        sigaction(poll_signals[count], &previous[count], NULL);
    }
    /* A handler on another runtime thread may still be using the old fd. */
    while (atomic_load(&active_handlers) != 0)
        sched_yield();
    atomic_store(&pending, 0);
    atomic_store(&stopping, 0);
}

MOONBIT_FFI_EXPORT int32_t moonnut_upslog_install_signals(int32_t fd)
{
    struct sigaction action = {0};
    action.sa_handler = notify_poll;
    sigemptyset(&action.sa_mask);
    action.sa_flags = SA_RESTART;
    atomic_store(&write_fd, fd);
    for (int i = 0; i < SIGNAL_COUNT; ++i) {
        if (sigaction(poll_signals[i], &action, &previous[i]) < 0) {
            remove_handlers(i);
            return -1;
        }
    }
    return 0;
}

MOONBIT_FFI_EXPORT void moonnut_upslog_remove_signals(void)
{
    remove_handlers(SIGNAL_COUNT);
}

MOONBIT_FFI_EXPORT int32_t moonnut_upslog_stopping(void)
{
    return atomic_load(&stopping);
}

MOONBIT_FFI_EXPORT void moonnut_upslog_set_waiting(int32_t value)
{
    /* Like an interrupted sleep, SIGUSR1 during an active sample adds no round. */
    atomic_store(&waiting, value);
}

MOONBIT_FFI_EXPORT int32_t moonnut_upslog_consume_reopen(void)
{
    return (atomic_exchange(&pending, 0) & REOPEN) != 0;
}

MOONBIT_FFI_EXPORT int32_t moonnut_upslog_try_read_wake(int32_t fd)
{
    char byte;
    ssize_t n;
    do {
        n = read(fd, &byte, 1);
    } while (n < 0 && errno == EINTR);
    if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK))
        return 0;
    return (int32_t)n;
}
#endif
