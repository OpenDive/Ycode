// libcurl's easy interface through dlopen (cycodecurl.h). Original Ycode code.
#include "cycodecurl.h"

#if defined(__linux__)
#include <dlfcn.h>
#include <pthread.h>

typedef void *(*init_fn)(void);
typedef void (*cleanup_fn)(void *);
typedef int (*setopt_fn)(void *, int, ...);
typedef int (*perform_fn)(void *);
typedef int (*getinfo_fn)(void *, int, ...);
typedef const char *(*strerror_fn)(int);
typedef void *(*append_fn)(void *, const char *);
typedef void (*free_all_fn)(void *);
typedef int (*io_fn)(void *, void *, size_t, size_t *);

static pthread_once_t once = PTHREAD_ONCE_INIT;
static const char *load_error = "libcurl was not loaded";
static init_fn p_init;
static cleanup_fn p_cleanup;
static setopt_fn p_setopt;
static perform_fn p_perform;
static getinfo_fn p_getinfo;
static strerror_fn p_strerror;
static append_fn p_append;
static free_all_fn p_free_all;
static io_fn p_send;
static io_fn p_recv;

static void load(void) {
    void *lib = dlopen("libcurl.so.4", RTLD_NOW | RTLD_LOCAL);
    if (!lib) lib = dlopen("libcurl.so", RTLD_NOW | RTLD_LOCAL);
    if (!lib) {
        load_error = "libcurl.so.4 could not be opened";
        return;
    }
    p_init = (init_fn)dlsym(lib, "curl_easy_init");
    p_cleanup = (cleanup_fn)dlsym(lib, "curl_easy_cleanup");
    p_setopt = (setopt_fn)dlsym(lib, "curl_easy_setopt");
    p_perform = (perform_fn)dlsym(lib, "curl_easy_perform");
    p_getinfo = (getinfo_fn)dlsym(lib, "curl_easy_getinfo");
    p_strerror = (strerror_fn)dlsym(lib, "curl_easy_strerror");
    p_append = (append_fn)dlsym(lib, "curl_slist_append");
    p_free_all = (free_all_fn)dlsym(lib, "curl_slist_free_all");
    p_send = (io_fn)dlsym(lib, "curl_easy_send");
    p_recv = (io_fn)dlsym(lib, "curl_easy_recv");
    if (!p_init || !p_cleanup || !p_setopt || !p_perform || !p_getinfo || !p_strerror || !p_append || !p_free_all || !p_send || !p_recv) {
        p_init = 0;
        load_error = "libcurl.so.4 lacks the easy interface";
        return;
    }
    load_error = 0;
}

int ycc_load(void) {
    pthread_once(&once, load);
    return p_init ? 0 : -1;
}

const char *ycc_load_error(void) { return load_error; }
void *ycc_easy_init(void) { return ycc_load() == 0 ? p_init() : 0; }
void ycc_easy_cleanup(void *handle) { if (p_cleanup && handle) p_cleanup(handle); }
int ycc_setopt_long(void *handle, int option, long value) { return p_setopt ? p_setopt(handle, option, value) : -1; }
int ycc_setopt_ptr(void *handle, int option, const void *value) { return p_setopt ? p_setopt(handle, option, value) : -1; }
int ycc_setopt_fn(void *handle, int option, ycc_write_fn fn) { return p_setopt ? p_setopt(handle, option, fn) : -1; }
int ycc_perform(void *handle) { return p_perform ? p_perform(handle) : -1; }
int ycc_getinfo_long(void *handle, int info, long *value) { return p_getinfo ? p_getinfo(handle, info, value) : -1; }
static int debug_callback(void *handle, int type, char *data, size_t size, void *user) {
    (void)handle;
    ycc_trace *trace = (ycc_trace *)user;
    if (type == 2 && trace && trace->sink) trace->sink(data, size, trace->context);  // CURLINFO_HEADER_OUT
    return 0;
}
int ycc_trace_headers(void *handle, ycc_trace *trace) {
    if (!p_setopt) return -1;
    int rc = p_setopt(handle, 20094, debug_callback);  // CURLOPT_DEBUGFUNCTION
    if (rc == 0) rc = p_setopt(handle, 10095, (void *)trace);  // CURLOPT_DEBUGDATA
    if (rc == 0) rc = p_setopt(handle, 41, 1L);  // CURLOPT_VERBOSE: to the callback, not stderr
    return rc;
}
int ycc_getinfo_socket(void *handle, int info, int *socket) { return p_getinfo ? p_getinfo(handle, info, socket) : -1; }
int ycc_send(void *handle, const void *buffer, size_t length, size_t *sent) { return p_send ? p_send(handle, (void *)buffer, length, sent) : -1; }
int ycc_recv(void *handle, void *buffer, size_t length, size_t *received) { return p_recv ? p_recv(handle, buffer, length, received) : -1; }
const char *ycc_strerror(int code) { return p_strerror ? p_strerror(code) : "libcurl is not loaded"; }
void *ycc_slist_append(void *list, const char *string) { return p_append ? p_append(list, string) : 0; }
void ycc_slist_free_all(void *list) { if (p_free_all && list) p_free_all(list); }

#else

int ycc_load(void) { return -1; }
const char *ycc_load_error(void) { return "libcurl is used on Linux only"; }
void *ycc_easy_init(void) { return 0; }
void ycc_easy_cleanup(void *handle) { (void)handle; }
int ycc_setopt_long(void *handle, int option, long value) { (void)handle; (void)option; (void)value; return -1; }
int ycc_setopt_ptr(void *handle, int option, const void *value) { (void)handle; (void)option; (void)value; return -1; }
int ycc_setopt_fn(void *handle, int option, ycc_write_fn fn) { (void)handle; (void)option; (void)fn; return -1; }
int ycc_perform(void *handle) { (void)handle; return -1; }
int ycc_getinfo_long(void *handle, int info, long *value) { (void)handle; (void)info; (void)value; return -1; }
int ycc_trace_headers(void *handle, ycc_trace *trace) { (void)handle; (void)trace; return -1; }
int ycc_getinfo_socket(void *handle, int info, int *socket) { (void)handle; (void)info; (void)socket; return -1; }
int ycc_send(void *handle, const void *buffer, size_t length, size_t *sent) { (void)handle; (void)buffer; (void)length; (void)sent; return -1; }
int ycc_recv(void *handle, void *buffer, size_t length, size_t *received) { (void)handle; (void)buffer; (void)length; (void)received; return -1; }
const char *ycc_strerror(int code) { (void)code; return "libcurl is used on Linux only"; }
void *ycc_slist_append(void *list, const char *string) { (void)list; (void)string; return 0; }
void ycc_slist_free_all(void *list) { (void)list; }

#endif
