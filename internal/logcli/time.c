#include <moonbit.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#ifdef _WIN32
#include <winsock2.h>
#include <process.h>
#else
#include <unistd.h>
#endif

MOONBIT_FFI_EXPORT moonbit_bytes_t moonnut_upslog_format_time(moonbit_bytes_t input, int64_t now)
{
    size_t n = (size_t)Moonbit_array_length(input);
    char *format = malloc(n + 1);
    if (!format) return moonbit_make_bytes_raw(0);
    for (size_t i = 0; i < n; ++i) {
        format[i] = input[i] == '@' ? '%' : (char)input[i];
    }
    format[n] = '\0';
    time_t tod = (time_t)now;
    struct tm tm_value;
#ifdef _WIN32
    localtime_s(&tm_value, &tod);
#else
    localtime_r(&tod, &tm_value);
#endif
    char output[512];
    size_t length = strftime(output, sizeof(output), format, &tm_value);
    free(format);
    moonbit_bytes_t result = moonbit_make_bytes_raw((int32_t)length);
    if (length) memcpy(result, output, length);
    return result;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t moonnut_upslog_hostname(void)
{
    char output[256];
    output[0] = '\0';
    if (gethostname(output, sizeof(output)) != 0) return moonbit_make_bytes_raw(0);
    output[sizeof(output) - 1] = '\0';
    size_t length = strlen(output);
    moonbit_bytes_t result = moonbit_make_bytes_raw((int32_t)length);
    if (length) memcpy(result, output, length);
    return result;
}

MOONBIT_FFI_EXPORT int32_t moonnut_upslog_pid(void)
{
#ifdef _WIN32
    return (int32_t)_getpid();
#else
    return (int32_t)getpid();
#endif
}
