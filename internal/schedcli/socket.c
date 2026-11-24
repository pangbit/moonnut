#include <moonbit.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

static int32_t sched_errno(void) {
    return errno > 0 ? -errno : -1;
}

static int64_t sched_now_ms(void) {
    struct timespec value;
    if (clock_gettime(CLOCK_MONOTONIC, &value) != 0) return 0;
    return (int64_t)value.tv_sec * 1000 + value.tv_nsec / 1000000;
}

static int32_t sched_path(moonbit_bytes_t input, char *output, size_t capacity) {
    size_t length = (size_t)Moonbit_array_length(input);
    if (length == 0 || length >= capacity || memchr(input, '\0', length) != NULL) {
        return -ENAMETOOLONG;
    }
    memcpy(output, input, length);
    output[length] = '\0';
    return 0;
}

static void sched_no_sigpipe(int fd) {
#ifdef __APPLE__
    int enabled = 1;
    (void)setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, sizeof(enabled));
#endif
}

static int32_t sched_wait_until(int fd, short events, int64_t deadline) {
    for (;;) {
        int64_t remaining = deadline - sched_now_ms();
        if (remaining <= 0) return 0;
        if (remaining > 2147483647LL) remaining = 2147483647LL;
        struct pollfd item;
        item.fd = fd;
        item.events = events;
        item.revents = 0;
        int result = poll(&item, 1, (int)remaining);
        if (result > 0) return 1;
        if (result == 0) return 0;
        if (errno != EINTR) return sched_errno();
    }
}

static int32_t sched_wait(int fd, short events, int32_t timeout_ms) {
    return sched_wait_until(fd, events, sched_now_ms() + timeout_ms);
}

struct sched_listener {
    int fd;
    int directory_fd;
    int owns_path;
    dev_t device;
    ino_t inode;
    char name[sizeof(((struct sockaddr_un *)0)->sun_path)];
};

static int32_t sched_stat_directory(int fd, struct stat *info) {
    if (fstat(fd, info) != 0) return sched_errno();
    if ((info->st_uid != 0 && info->st_uid != geteuid()) ||
        ((info->st_mode & (S_IWGRP | S_IWOTH)) && !(info->st_mode & S_ISVTX))) {
        return -EACCES;
    }
    return 0;
}

static int sched_owns_path(const struct sched_listener *listener) {
    struct stat directory, entry;
    return listener->owns_path &&
        sched_stat_directory(listener->directory_fd, &directory) == 0 &&
        fstatat(listener->directory_fd, listener->name, &entry, AT_SYMLINK_NOFOLLOW) == 0 &&
        S_ISSOCK(entry.st_mode) && entry.st_uid == geteuid() &&
        entry.st_dev == listener->device && entry.st_ino == listener->inode;
}

static void sched_release_listener(const struct sched_listener *listener) {
    // POSIX has no atomic unlink-by-inode. Use the original directory and
    // check the entry while the listener still holds the socket open.
    if (sched_owns_path(listener)) {
        (void)unlinkat(listener->directory_fd, listener->name, 0);
    }
    if (listener->fd >= 0) (void)close(listener->fd);
    if (listener->directory_fd >= 0) (void)close(listener->directory_fd);
}

MOONBIT_FFI_EXPORT struct sched_listener *moonnut_sched_server_open(
    moonbit_bytes_t path, int32_t *status) {
    struct sockaddr_un address = {0};
    *status = sched_path(path, address.sun_path, sizeof(address.sun_path));
    if (*status < 0) return NULL;
    address.sun_family = AF_UNIX;

    struct sched_listener listener = {.fd = -1, .directory_fd = -1};
    char parent[sizeof(address.sun_path)] = ".";
    const char *slash = strrchr(address.sun_path, '/');
    const char *name = address.sun_path;
    if (slash != NULL) {
        size_t length = slash == address.sun_path ? 1 : (size_t)(slash - address.sun_path);
        memcpy(parent, address.sun_path, length);
        parent[length] = '\0';
        name = slash + 1;
    }
    if (*name == '\0') {
        *status = -EINVAL;
        return NULL;
    }
    strcpy(listener.name, name);

    listener.directory_fd = open(parent, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (listener.directory_fd < 0) {
        *status = sched_errno();
        return NULL;
    }
    struct stat directory, entry;
    *status = sched_stat_directory(listener.directory_fd, &directory);
    if (*status < 0) goto fail;
    if (fstatat(listener.directory_fd, name, &entry, AT_SYMLINK_NOFOLLOW) == 0) {
        *status = -EADDRINUSE;
        goto fail;
    }
    if (errno != ENOENT) goto system_error;

    listener.fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (listener.fd < 0) goto system_error;
    sched_no_sigpipe(listener.fd);
    if (bind(listener.fd, (struct sockaddr *)&address, sizeof(address)) != 0) {
        goto system_error;
    }
    if (stat(parent, &entry) != 0) goto system_error;
    if (entry.st_dev != directory.st_dev || entry.st_ino != directory.st_ino) {
        *status = -ESTALE;
        goto fail;
    }
    if (fstatat(listener.directory_fd, name, &entry, AT_SYMLINK_NOFOLLOW) != 0) {
        goto system_error;
    }
    if (!S_ISSOCK(entry.st_mode) || entry.st_uid != geteuid()) {
        *status = -ESTALE;
        goto fail;
    }
    listener.device = entry.st_dev;
    listener.inode = entry.st_ino;
    listener.owns_path = 1;

    if (!sched_owns_path(&listener)) {
        *status = -ESTALE;
        goto fail;
    }
    if (fchmodat(listener.directory_fd, name, 0660, AT_SYMLINK_NOFOLLOW) != 0 ||
        listen(listener.fd, 16) != 0) {
        goto system_error;
    }
    if (!sched_owns_path(&listener)) {
        *status = -ESTALE;
        goto fail;
    }

    struct sched_listener *result = malloc(sizeof(*result));
    if (result == NULL) {
        *status = -ENOMEM;
        goto fail;
    }
    *result = listener;
    return result;

system_error:
    *status = sched_errno();
fail:
    sched_release_listener(&listener);
    return NULL;
}

MOONBIT_FFI_EXPORT int32_t moonnut_sched_connect(moonbit_bytes_t path) {
    struct sockaddr_un address;
    memset(&address, 0, sizeof(address));
    int32_t status = sched_path(path, address.sun_path, sizeof(address.sun_path));
    if (status < 0) return status;
    address.sun_family = AF_UNIX;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return sched_errno();
    sched_no_sigpipe(fd);
    if (connect(fd, (struct sockaddr *)&address, sizeof(address)) != 0) {
        status = sched_errno();
        (void)close(fd);
        return status;
    }
    return fd;
}

MOONBIT_FFI_EXPORT int32_t moonnut_sched_accept(
    const struct sched_listener *listener, int32_t timeout_ms) {
    int fd = listener->fd;
    int32_t ready = sched_wait(fd, POLLIN, timeout_ms);
    if (ready <= 0) return ready;
    int client = accept(fd, NULL, NULL);
    if (client < 0) return sched_errno();
    sched_no_sigpipe(client);
    return client;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t moonnut_sched_read_line(
    int32_t fd, int32_t timeout_ms, int32_t *status) {
    char data[4096];
    size_t length = 0;
    int64_t deadline = sched_now_ms() + timeout_ms;
    *status = 0;
    while (length < sizeof(data)) {
        int32_t ready = sched_wait_until(fd, POLLIN, deadline);
        if (ready < 0) {
            *status = ready;
            return moonbit_make_bytes_raw(0);
        }
        if (ready == 0) {
            *status = -ETIMEDOUT;
            return moonbit_make_bytes_raw(0);
        }
        unsigned char ch;
        ssize_t count = read(fd, &ch, 1);
        if (count == 0) return moonbit_make_bytes_raw(0);
        if (count < 0) {
            if (errno == EINTR) continue;
            *status = sched_errno();
            return moonbit_make_bytes_raw(0);
        }
        data[length++] = (char)ch;
        if (ch == '\n') break;
    }
    if (length == sizeof(data) && data[length - 1] != '\n') {
        *status = -EMSGSIZE;
        return moonbit_make_bytes_raw(0);
    }
    moonbit_bytes_t result = moonbit_make_bytes_raw((int32_t)length);
    if (length > 0) memcpy(result, data, length);
    *status = (int32_t)length;
    return result;
}

MOONBIT_FFI_EXPORT int32_t moonnut_sched_write_all(int32_t fd, moonbit_bytes_t data) {
    size_t length = (size_t)Moonbit_array_length(data);
    size_t offset = 0;
    while (offset < length) {
#ifdef MSG_NOSIGNAL
        int flags = MSG_NOSIGNAL;
#else
        int flags = 0;
#endif
        ssize_t count = send(fd, (const char *)data + offset, length - offset, flags);
        if (count > 0) {
            offset += (size_t)count;
            continue;
        }
        if (count < 0 && errno == EINTR) continue;
        if (count == 0) return -EPIPE;
        return sched_errno();
    }
    return 0;
}

MOONBIT_FFI_EXPORT void moonnut_sched_close(int32_t fd) {
    (void)close(fd);
}

MOONBIT_FFI_EXPORT void moonnut_sched_close_server(struct sched_listener *listener) {
    sched_release_listener(listener);
    free(listener);
}
