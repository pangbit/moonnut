/* Read-only differential probe using the separately installed NUT C library.
 * Original test adapter; no upstream implementation is embedded here. */
#include <stdint.h>
#include <sys/types.h>
#include <sys/time.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <upsclient.h>

/* JSON output for the complete C result vector, without losing empty tokens. */
static void print_tokens(size_t count, char **tokens)
{
    size_t i;
    putchar('[');
    for (i = 0; i < count; ++i) {
        const unsigned char *p = (const unsigned char *)tokens[i];
        if (i) putchar(',');
        putchar('"');
        for (; *p; ++p) {
            if (*p == '"' || *p == '\\') {
                putchar('\\');
                putchar(*p);
            } else if (*p < 32) {
                printf("\\u%04x", (unsigned)*p);
            } else {
                putchar(*p);
            }
        }
        putchar('"');
    }
    puts("]");
}

static int split_observation(const char *input, int addr_only)
{
    char *ups = NULL, *host = NULL, port_text[16];
    uint16_t port = 0;
    int result;
    if (addr_only) {
        result = upscli_splitaddr(input, &host, &port);
    } else {
        result = upscli_splitname(input, &ups, &host, &port);
    }
    snprintf(port_text, sizeof(port_text), "%u", (unsigned)port);
    char *values[] = {result == 0 ? "0" : "-1", ups ? ups : "",
                      host ? host : "", port_text};
    print_tokens(4, values);
    free(ups);
    free(host);
    return 0;
}

static int always_calls = 0, unique_calls = 0;
static const char *callback_mode = "";

static int token_always(char *target, size_t size, const char *token)
{
    (void)target;
    (void)size;
    (void)token;
    ++always_calls;
    return strcmp(callback_mode, "always") && strcmp(callback_mode, "both");
}

static int token_unique(char *target, size_t size, const char *token)
{
    (void)target;
    (void)size;
    (void)token;
    ++unique_calls;
    return strcmp(callback_mode, "unique") && strcmp(callback_mode, "both");
}

static int add_observation(const char *initial, const char *token,
                           const char *capacity_text, const char *mode)
{
    size_t capacity = (size_t)strtoul(capacity_text, NULL, 10);
    size_t initial_length = strlen(initial);
    size_t allocation = capacity > initial_length ? capacity : initial_length;
    char *target = calloc(allocation + 1, 1);
    char result_text[16], always_text[16], unique_text[16];
    if (!target) return 1;
    strcpy(target, initial);
    always_calls = unique_calls = 0;
    callback_mode = mode;
    int result = upscli_str_add_unique_token(
        target, capacity, token, mode ? token_always : NULL,
        mode ? token_unique : NULL);
    snprintf(result_text, sizeof(result_text), "%d", result);
    snprintf(always_text, sizeof(always_text), "%d", always_calls);
    snprintf(unique_text, sizeof(unique_text), "%d", unique_calls);
    char *values[] = {result_text, target, always_text, unique_text};
    print_tokens(4, values);
    free(target);
    return 0;
}

static int availability_observation(UPSCONN_t *connection, const char *ups)
{
    const char *query[] = {"CMD", ups};
    size_t count = 0;
    char **answer = NULL;
    char version[256];
    int available = upscli_list_start(connection, 2, query) == 0;
    if (available) {
        int next;
        do {
            next = upscli_list_next(connection, 2, query, &count, &answer);
        } while (next == 1);
        if (next < 0) return 1;
    }
    if (upscli_sendline(connection, "VER\n", 4) < 0 ||
        upscli_readline(connection, version, sizeof(version)) < 0) {
        return 1;
    }
    char *values[] = {available ? "true" : "false", version,
                      upscli_fd(connection) < 0 ? "true" : "false"};
    print_tokens(3, values);
    return 0;
}

static const char *zero_capacity_result(UPSCONN_t *connection)
{
    char reply;
    if (upscli_readline(connection, &reply, 0) == 0)
        return "returned";
    switch (upscli_upserror(connection)) {
    case UPSCLI_ERR_INVALIDARG: return "invalid-argument";
    case UPSCLI_ERR_DRVNOTCONN: return "connection-closed";
    default: return "unexpected-error";
    }
}

static int line_fragment_observation(UPSCONN_t *connection, const char *mode)
{
    char replies[7][8];
    if (!strcmp(mode, "LINE-fragments")) {
        const size_t sizes[] = {3, 8, 5, 7, 3, 8};
        char *parts[] = {replies[0], replies[1], replies[2], replies[3],
                         replies[4], replies[5], replies[6]};
        size_t i;
        const char *open_zero = zero_capacity_result(connection);
        const char *closed_zero;
        if (upscli_readline(connection, parts[0], 1) < 0 ||
            upscli_sendline(connection, "VER\n", 4) < 0)
            return 1;
        for (i = 0; i < sizeof(sizes) / sizeof(sizes[0]); ++i)
            if (upscli_readline(connection, parts[i + 1], sizes[i]) < 0)
                return 1;
        upscli_disconnect(connection);
        closed_zero = zero_capacity_result(connection);
        printf("{\"open_zero\":\"%s\",\"closed_zero\":\"%s\",\"parts\":",
               open_zero, closed_zero);
        print_tokens(sizeof(parts) / sizeof(parts[0]), parts);
        puts("}");
    } else {
        int failed, closed, subsequent_failed;
        char *outcomes[4];
        if (upscli_sendline(connection, "VER\n", 4) < 0 ||
            upscli_readline(connection, replies[0], 3) < 0)
            return 1;
        failed = upscli_readline_timeout(connection, replies[1], 4, 1) < 0;
        closed = upscli_fd(connection) < 0;
        subsequent_failed = upscli_readline(connection, replies[2], 4) < 0;
        outcomes[0] = replies[0];
        outcomes[1] = failed ? "failed" : "returned";
        outcomes[2] = closed ? "closed" : "open";
        outcomes[3] = subsequent_failed ? "read-failed" : "read-returned";
        print_tokens(sizeof(outcomes) / sizeof(outcomes[0]), outcomes);
    }
    return 0;
}

/* Calls only the public line IO API, sending fixed read requests. */
static int line_io_observation(UPSCONN_t *connection, const char *mode)
{
    char replies[3][4096];
    char *lines[3] = {replies[0], replies[1], replies[2]};
    size_t count = 0, i;
    if (!strncmp(mode, "LINE-fragment", sizeof("LINE-fragment") - 1))
        return line_fragment_observation(connection, mode);
    if (!strcmp(mode, "LINE-closed")) {
        int send_failed, read_failed;
        upscli_disconnect(connection);
        send_failed = upscli_sendline(connection, "VER\n", 4) < 0;
        read_failed = upscli_readline(connection, replies[0], sizeof(replies[0])) < 0;
        printf("{\"send_failed\":%s,\"read_failed\":%s,\"closed\":%s}\n",
               send_failed ? "true" : "false", read_failed ? "true" : "false",
               upscli_fd(connection) < 0 ? "true" : "false");
        return 0;
    }
    if (!strcmp(mode, "LINE-pipeline")) {
        if (upscli_sendline(connection, "VER\n", 4) < 0 ||
            upscli_sendline_timeout(connection, "NETVER\n", 7, 1) < 0 ||
            upscli_readline(connection, replies[0], sizeof(replies[0])) < 0 ||
            upscli_readline_timeout(connection, replies[1], sizeof(replies[1]), 1) < 0)
            return 1;
        count = 2;
    } else if (!strcmp(mode, "LINE-list")) {
        if (upscli_sendline(connection, "LI", 2) < 0 ||
            upscli_sendline(connection, "ST VAR demo\n", 12) < 0)
            return 1;
        count = 3;
        for (i = 0; i < count; ++i)
            if (upscli_readline(connection, replies[i], sizeof(replies[i])) < 0)
                return 1;
    } else if (!strcmp(mode, "LINE-raw")) {
        const char *requests[] = {"GET TRACKING\n", "GET UNKNOWN\n", "VER\n"};
        count = 3;
        for (i = 0; i < count; ++i)
            if (upscli_sendline(connection, requests[i], strlen(requests[i])) < 0 ||
                upscli_readline(connection, replies[i], sizeof(replies[i])) < 0)
                return 1;
    } else {
        int failed, subsequent_failed, closed;
        if (upscli_sendline(connection, "VER\n", 4) < 0) return 1;
        if (!strcmp(mode, "LINE-progress")) {
            if (upscli_readline_timeout(connection, replies[0], sizeof(replies[0]), 1) < 0)
                return 1;
            print_tokens(1, lines);
            return 0;
        }
        failed = upscli_readline_timeout(connection, replies[0], sizeof(replies[0]), 1) < 0;
        closed = upscli_fd(connection) < 0;
        subsequent_failed = upscli_readline(connection, replies[0], sizeof(replies[0])) < 0;
        printf("{\"failed\":%s,\"closed\":%s,\"subsequent_failed\":%s}\n",
               failed ? "true" : "false", closed ? "true" : "false",
               subsequent_failed ? "true" : "false");
        return 0;
    }
    print_tokens(count, lines);
    return 0;
}

int main(int argc, char **argv)
{
    UPSCONN_t connection;
    char reply[4096];
    int result = 1;
    if (argc == 5 && !strcmp(argv[3], "AVAIL")) {
        if (upscli_connect(&connection, argv[1],
                           (unsigned short)atoi(argv[2]), 0) < 0) {
            return 1;
        }
        result = availability_observation(&connection, argv[4]);
        upscli_disconnect(&connection);
        return result;
    }
    if (argc == 4 && !strcmp(argv[1], "CONTAINS")) {
        printf("%d\n", upscli_str_contains_token(argv[2], argv[3]));
        return 0;
    }
    if ((argc == 5 || argc == 6) && !strcmp(argv[1], "ADD")) {
        return add_observation(argv[2], argv[3], argv[4],
                               argc == 6 ? argv[5] : NULL);
    }
    if (argc == 3 && !strcmp(argv[1], "SPLITNAME")) {
        return split_observation(argv[2], 0);
    }
    if (argc == 3 && !strcmp(argv[1], "SPLITADDR")) {
        return split_observation(argv[2], 1);
    }
    if (argc == 4 && !strncmp(argv[3], "LINE-", 5)) {
        if (upscli_connect(&connection, argv[1], (unsigned short)atoi(argv[2]), 0) < 0) return 1;
        result = line_io_observation(&connection, argv[3]);
        upscli_disconnect(&connection);
        return result;
    }
    if (argc >= 5 && (!strcmp(argv[3], "GET") || !strcmp(argv[3], "VALUES") ||
                      !strcmp(argv[3], "LIST"))) {
        size_t count = 0, numq = (size_t)(argc - 4);
        char **answer = NULL;
        /* Explicit plaintext profile, matching the API fixture; no credentials. */
        if (upscli_connect(&connection, argv[1], (unsigned short)atoi(argv[2]), 0) < 0) return 1;
        if (!strcmp(argv[3], "LIST")) {
            if (!upscli_list_start(&connection, numq, (const char **)(argv + 4))) {
                int next, first = 1;
                putchar('[');
                while ((next = upscli_list_next(&connection, numq,
                            (const char **)(argv + 4), &count, &answer)) == 1) {
                    if (!first) putchar(',');
                    print_tokens(count, answer);
                    first = 0;
                }
                puts("]");
                if (next == 0) result = 0;
            }
            if (result) fprintf(stderr, "Error: %s\n", upscli_strerror(&connection));
            upscli_disconnect(&connection);
            return result;
        }
        if (!upscli_get(&connection, numq, (const char **)(argv + 4), &count, &answer)) {
            size_t skip = !strcmp(argv[3], "VALUES") ? numq : 0;
            print_tokens(count - skip, answer + skip);
            result = 0;
        } else {
            fprintf(stderr, "Error: %s\n", upscli_strerror(&connection));
        }
        upscli_disconnect(&connection);
        return result;
    }
    if (argc != 4) return 2;
    if (strcmp(argv[3], "NUMLOGINS") && strcmp(argv[3], "NETVER") &&
        strcmp(argv[3], "PROTVER") && strcmp(argv[3], "VER") &&
        strcmp(argv[3], "HELP")) return 2;
    if (upscli_connect(&connection, argv[1], (unsigned short)atoi(argv[2]), UPSCLI_CONN_TRYSSL) < 0) return 1;
    if (!strcmp(argv[3], "NUMLOGINS")) {
        const char *query[] = {"NUMLOGINS", "demo"};
        size_t count = 0;
        char **answer = NULL;
        if (!upscli_get(&connection, 2, query, &count, &answer) && count == 3) {
            puts(answer[2]);
            result = 0;
        }
    } else {
        char command[32];
        int length = snprintf(command, sizeof(command), "%s\n", argv[3]);
        if (!upscli_sendline(&connection, command, (size_t)length) &&
            !upscli_readline(&connection, reply, sizeof(reply))) {
            puts(reply);
            result = 0;
        }
    }
    upscli_disconnect(&connection);
    return result;
}
