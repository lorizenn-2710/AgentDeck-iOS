// Cầu nối tối giản giữa AgentDeck (Swift) và nhân iSH.
// Chỉ dùng API đã đọc trong ish-app/ish@35bf43d; không JIT, không fork host.

#include "IshBridge.h"

#include <errno.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#if __has_include("ish-built.h") && __has_include("kernel/init.h") && !defined(AGENTDECK_ISH_DISABLED)

#define ISH_INTERNAL
#include "fs/devices.h"
#include "fs/fake.h"
#include "fs/fd.h"
#include "fs/path.h"
#include "fs/real.h"
#include "fs/tty.h"
#include "kernel/calls.h"
#include "kernel/errno.h"
#include "kernel/fs.h"
#include "kernel/init.h"
#include "kernel/task.h"

#define BRIDGE_MAX_OUTPUT (8u * 1024u * 1024u)
#define BRIDGE_MAX_SESSIONS 16

typedef struct {
    uint64_t id;
    pid_t_ pid;
    struct tty *tty;
    int status;
    bool closed;
    pthread_mutex_t lock;
    pthread_cond_t cond;
    char *output;
    size_t output_start;
    size_t output_length;
    size_t output_capacity;
} bridge_session;

static pthread_mutex_t g_boot_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t g_sessions_lock = PTHREAD_MUTEX_INITIALIZER;
static bridge_session *g_sessions[BRIDGE_MAX_SESSIONS];
static uint64_t g_next_id = 1;
static bool g_booted = false;
static char g_boot_root[4096] = {0};
static __thread bridge_session *tls_starting = NULL;

static void bridge_log(const char *message) {
    fprintf(stderr, "IshBridge: %s\n", message);
}

static int bridge_console_write(struct tty *tty, const void *buffer, size_t length, bool blocking) {
    (void) tty;
    (void) buffer;
    (void) blocking;
    return (int) length;
}

static int bridge_console_init(struct tty *tty) {
    tty->data = NULL;
    return 0;
}

static void bridge_console_cleanup(struct tty *tty) {
    tty->data = NULL;
}

static const struct tty_driver_ops bridge_console_ops = {
    .init = bridge_console_init,
    .write = bridge_console_write,
    .cleanup = bridge_console_cleanup,
};
DEFINE_TTY_DRIVER(bridge_console_driver, &bridge_console_ops, TTY_CONSOLE_MAJOR, 64);

static bridge_session *session_for_id_locked(uint64_t id) {
    for (int i = 0; i < BRIDGE_MAX_SESSIONS; i++) {
        if (g_sessions[i] != NULL && g_sessions[i]->id == id) {
            return g_sessions[i];
        }
    }
    return NULL;
}

static bridge_session *session_for_pid_locked(pid_t_ pid) {
    for (int i = 0; i < BRIDGE_MAX_SESSIONS; i++) {
        if (g_sessions[i] != NULL && g_sessions[i]->pid == pid) {
            return g_sessions[i];
        }
    }
    return NULL;
}

static void session_finish(bridge_session *session, int status) {
    pthread_mutex_lock(&session->lock);
    if (session->status < 0) {
        session->status = status;
    }
    pthread_cond_broadcast(&session->cond);
    pthread_mutex_unlock(&session->lock);
}

static int bridge_tty_init(struct tty *tty) {
    bridge_session *session = tls_starting;
    if (session == NULL) {
        return _EINVAL;
    }
    session->tty = tty;
    tty->data = session;
    return 0;
}

static int bridge_tty_write(struct tty *tty, const void *buffer, size_t length, bool blocking) {
    (void) blocking;
    bridge_session *session = (bridge_session *) tty->data;
    if (session == NULL || length == 0) {
        return (int) length;
    }
    pthread_mutex_lock(&session->lock);
    if (session->closed) {
        pthread_mutex_unlock(&session->lock);
        return (int) length;
    }
    if (session->output_length + length > BRIDGE_MAX_OUTPUT) {
        size_t drop = session->output_length + length - BRIDGE_MAX_OUTPUT;
        if (drop > session->output_length) {
            drop = session->output_length;
        }
        session->output_start += drop;
        session->output_length -= drop;
    }
    if (session->output_start > 0) {
        memmove(session->output, session->output + session->output_start, session->output_length);
        session->output_start = 0;
    }
    size_t needed = session->output_length + length;
    if (needed > session->output_capacity) {
        size_t capacity = session->output_capacity == 0 ? 65536 : session->output_capacity;
        while (capacity < needed) {
            capacity *= 2;
        }
        if (capacity > BRIDGE_MAX_OUTPUT) {
            capacity = BRIDGE_MAX_OUTPUT;
        }
        char *grown = realloc(session->output, capacity);
        if (grown == NULL) {
            pthread_mutex_unlock(&session->lock);
            return -1;
        }
        session->output = grown;
        session->output_capacity = capacity;
    }
    memcpy(session->output + session->output_length, buffer, length);
    session->output_length += length;
    pthread_cond_broadcast(&session->cond);
    pthread_mutex_unlock(&session->lock);
    return (int) length;
}

static void bridge_tty_cleanup(struct tty *tty) {
    tty->data = NULL;
}

static const struct tty_driver_ops bridge_tty_ops = {
    .init = bridge_tty_init,
    .write = bridge_tty_write,
    .cleanup = bridge_tty_cleanup,
};
static struct tty_driver bridge_pty_driver = {.ops = &bridge_tty_ops};

static void bridge_exit_hook(struct task *task, int code) {
    if (task->parent != NULL && task->parent->parent != NULL) {
        return;
    }
    pthread_mutex_lock(&g_sessions_lock);
    bridge_session *session = session_for_pid_locked(task->pid);
    pthread_mutex_unlock(&g_sessions_lock);
    if (session != NULL) {
        session_finish(session, code);
    }
}

int ish_bridge_is_booted(void) {
    pthread_mutex_lock(&g_boot_lock);
    bool booted = g_booted;
    pthread_mutex_unlock(&g_boot_lock);
    return booted ? 1 : 0;
}

int ish_bridge_boot(const char *rootDir, const char *workspaceDir, const char *homeDir) {
    if (rootDir == NULL || rootDir[0] == '\0') {
        return -_EINVAL;
    }
    pthread_mutex_lock(&g_boot_lock);
    if (g_booted) {
        bool sameRoot = strcmp(g_boot_root, rootDir) == 0;
        pthread_mutex_unlock(&g_boot_lock);
        return sameRoot ? 0 : -16; // EBUSY: iSH không thể đổi root trong cùng tiến trình
    }

    char data_path[4096];
    snprintf(data_path, sizeof(data_path), "%s/data", rootDir);
    int err = mount_root(&fakefs, data_path);
    if (err < 0) {
        bridge_log("mount_root(fakefs) thất bại");
        pthread_mutex_unlock(&g_boot_lock);
        return err;
    }

    err = become_first_process();
    if (err < 0) {
        bridge_log("become_first_process thất bại");
        pthread_mutex_unlock(&g_boot_lock);
        return err;
    }

    create_some_device_nodes();
    do_mount(&procfs, "proc", "/proc", "", 0);
    do_mount(&devptsfs, "devpts", "/dev/pts", "", 0);

    generic_mkdirat(AT_PWD, "/workspace", 0755);
    if (workspaceDir != NULL && workspaceDir[0] != '\0') {
        int mount_err = do_mount(&realfs, workspaceDir, "/workspace", "", 0);
        if (mount_err < 0) {
            bridge_log("mount /workspace thất bại; guest vẫn chạy nhưng không chia sẻ tệp");
        }
    }
    if (homeDir != NULL && homeDir[0] != '\0') {
        generic_mkdirat(AT_PWD, "/root", 0755);
        int mount_err = do_mount(&realfs, homeDir, "/root", "", 0);
        if (mount_err < 0) {
            bridge_log("mount /root thất bại; ~ trong guest không chia sẻ với native");
        }
    }

    tty_drivers[TTY_CONSOLE_MAJOR] = &bridge_console_driver;
    set_console_device(TTY_CONSOLE_MAJOR, 1);
    err = create_stdio("/dev/console", TTY_CONSOLE_MAJOR, 1);
    if (err < 0) {
        bridge_log("create_stdio(console) thất bại");
        pthread_mutex_unlock(&g_boot_lock);
        return err;
    }

    exit_hook = bridge_exit_hook;
    snprintf(g_boot_root, sizeof(g_boot_root), "%s", rootDir);
    g_booted = true;
    pthread_mutex_unlock(&g_boot_lock);
    return 0;
}

static char *flatten_arguments(const char *const *values, int count) {
    size_t total = 0;
    for (int i = 0; i < count; i++) {
        total += strlen(values[i]) + 1;
    }
    total += 1;
    char *flat = calloc(total, 1);
    if (flat == NULL) {
        return NULL;
    }
    char *cursor = flat;
    for (int i = 0; i < count; i++) {
        size_t length = strlen(values[i]);
        memcpy(cursor, values[i], length);
        cursor += length;
        *cursor++ = '\0';
    }
    *cursor = '\0';
    return flat;
}

uint64_t ish_bridge_start(const char *const *argv, int argc, int cols, int rows) {
#ifdef ISH_BRIDGE_DEBUG
    bridge_log("start: enter");
#endif
    if (!ish_bridge_is_booted() || argv == NULL || argc <= 0) {
        return 0;
    }

    bridge_session *session = calloc(1, sizeof(bridge_session));
    if (session == NULL) {
        return 0;
    }
    pthread_mutex_init(&session->lock, NULL);
    pthread_cond_init(&session->cond, NULL);
    session->status = -1;
    pthread_mutex_lock(&g_sessions_lock);
    session->id = g_next_id++;
    bool registered = false;
    for (int i = 0; i < BRIDGE_MAX_SESSIONS; i++) {
        if (g_sessions[i] == NULL) {
            g_sessions[i] = session;
            registered = true;
            break;
        }
    }
    pthread_mutex_unlock(&g_sessions_lock);
    if (!registered) {
        pthread_mutex_destroy(&session->lock);
        pthread_cond_destroy(&session->cond);
        free(session);
        return 0;
    }

    tls_starting = session;
#ifdef ISH_BRIDGE_DEBUG
    bridge_log("start: before become_new_init_child");
#endif
    int err = become_new_init_child();
    if (err < 0) {
        bridge_log("become_new_init_child thất bại");
        tls_starting = NULL;
        session_finish(session, (1 << 8));
        return session->id;
    }
#ifdef ISH_BRIDGE_DEBUG
    bridge_log("start: before pty_open_fake");
#endif
    struct tty *tty = pty_open_fake(&bridge_pty_driver);
    if (IS_ERR(tty)) {
        bridge_log("pty_open_fake thất bại");
        tls_starting = NULL;
        session_finish(session, (1 << 8));
        return session->id;
    }
    char stdio_path[64];
    snprintf(stdio_path, sizeof(stdio_path), "/dev/pts/%d", tty->num);
    err = create_stdio(stdio_path, TTY_PSEUDO_SLAVE_MAJOR, tty->num);
    if (err < 0) {
        bridge_log("create_stdio(pty) thất bại");
        tls_starting = NULL;
        session_finish(session, (1 << 8));
        return session->id;
    }
    session->tty = tty;
    session->pid = current->pid;
    tty->winsize = (struct winsize_) {.row = (word_t) (rows > 0 ? rows : 24),
                                      .col = (word_t) (cols > 0 ? cols : 80),
                                      .xpixel = 0,
                                      .ypixel = 0};

    const char *environment[] = {
        "HOME=/root",
        "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
        "TERM=xterm-256color",
        "LANG=C.UTF-8",
        "SHELL=/bin/sh",
        NULL,
    };
    char *flat_argv = flatten_arguments(argv, argc);
    char *flat_envp = flatten_arguments(environment, 5);
    if (flat_argv == NULL || flat_envp == NULL) {
        free(flat_argv);
        free(flat_envp);
        tls_starting = NULL;
        session_finish(session, (1 << 8));
        return session->id;
    }
#ifdef ISH_BRIDGE_DEBUG
    bridge_log("start: before do_execve");
#endif
    err = do_execve(argv[0], (size_t) argc, flat_argv, flat_envp);
    free(flat_argv);
    free(flat_envp);
    tls_starting = NULL;
    if (err < 0) {
        bridge_log("do_execve thất bại");
        session_finish(session, (2 << 8));
        return session->id;
    }
#ifdef ISH_BRIDGE_DEBUG
    bridge_log("start: before task_start");
#endif
    task_start(current);
    current = NULL;
#ifdef ISH_BRIDGE_DEBUG
    bridge_log("start: done");
#endif
    return session->id;
}

static ssize_t bridge_read_impl(uint64_t id, void *buffer, size_t length, int timeoutMs) {
    if (buffer == NULL || length == 0) {
        return -1;
    }
    pthread_mutex_lock(&g_sessions_lock);
    bridge_session *session = session_for_id_locked(id);
    pthread_mutex_unlock(&g_sessions_lock);
    if (session == NULL) {
        return -1;
    }
    pthread_mutex_lock(&session->lock);
    if (timeoutMs >= 0) {
        struct timespec deadline;
        clock_gettime(CLOCK_REALTIME, &deadline);
        deadline.tv_sec += timeoutMs / 1000;
        deadline.tv_nsec += (long) (timeoutMs % 1000) * 1000000L;
        if (deadline.tv_nsec >= 1000000000L) {
            deadline.tv_sec += 1;
            deadline.tv_nsec -= 1000000000L;
        }
        while (session->output_length == 0 && session->status < 0 && !session->closed) {
            int wait = pthread_cond_timedwait(&session->cond, &session->lock, &deadline);
            if (wait == ETIMEDOUT) {
                bool closed = session->closed || session->status >= 0;
                pthread_mutex_unlock(&session->lock);
                return closed ? 0 : -2;
            }
        }
    } else {
        while (session->output_length == 0 && session->status < 0 && !session->closed) {
            pthread_cond_wait(&session->cond, &session->lock);
        }
    }
    if (session->output_length > 0) {
        size_t count = session->output_length < length ? session->output_length : length;
        memcpy(buffer, session->output + session->output_start, count);
        session->output_start += count;
        session->output_length -= count;
        if (session->output_length == 0) {
            session->output_start = 0;
        }
        pthread_mutex_unlock(&session->lock);
        return (ssize_t) count;
    }
    bool closed = session->closed || session->status >= 0;
    pthread_mutex_unlock(&session->lock);
    return closed ? 0 : -1;
}

ssize_t ish_bridge_read(uint64_t id, void *buffer, size_t length) {
    return bridge_read_impl(id, buffer, length, -1);
}

ssize_t ish_bridge_read_timeout(uint64_t id, void *buffer, size_t length, int timeoutMs) {
    return bridge_read_impl(id, buffer, length, timeoutMs);
}

ssize_t ish_bridge_write(uint64_t id, const void *buffer, size_t length) {
#ifdef ISH_BRIDGE_DEBUG
    bridge_log("write: enter");
#endif
    pthread_mutex_lock(&g_sessions_lock);
    bridge_session *session = session_for_id_locked(id);
    pthread_mutex_unlock(&g_sessions_lock);
    if (session == NULL || session->tty == NULL) {
        return -1;
    }
#ifdef ISH_BRIDGE_DEBUG
    bridge_log("write: before tty_input");
#endif
    // tty_input tự giữ tty->lock; giữ khóa ngoài sẽ deadlock.
    ssize_t written = tty_input(session->tty, (const char *) buffer, length, false);
    return written;
}

void ish_bridge_resize(uint64_t id, int cols, int rows) {
    pthread_mutex_lock(&g_sessions_lock);
    bridge_session *session = session_for_id_locked(id);
    pthread_mutex_unlock(&g_sessions_lock);
    if (session == NULL || session->tty == NULL) {
        return;
    }
    lock(&session->tty->lock);
    tty_set_winsize(session->tty, (struct winsize_) {.row = (word_t) rows, .col = (word_t) cols});
    unlock(&session->tty->lock);
}

int ish_bridge_status(uint64_t id) {
    pthread_mutex_lock(&g_sessions_lock);
    bridge_session *session = session_for_id_locked(id);
    pthread_mutex_unlock(&g_sessions_lock);
    if (session == NULL) {
        return -1;
    }
    pthread_mutex_lock(&session->lock);
    int status = session->status;
    pthread_mutex_unlock(&session->lock);
    return status;
}

void ish_bridge_hangup(uint64_t id) {
    pthread_mutex_lock(&g_sessions_lock);
    bridge_session *session = session_for_id_locked(id);
    pthread_mutex_unlock(&g_sessions_lock);
    if (session == NULL || session->tty == NULL) {
        return;
    }
    lock(&session->tty->lock);
    tty_hangup(session->tty);
    unlock(&session->tty->lock);
    session_finish(session, (1 << 8) | 1);
}

void ish_bridge_release(uint64_t id) {
    pthread_mutex_lock(&g_sessions_lock);
    bridge_session *session = session_for_id_locked(id);
    if (session != NULL) {
        for (int i = 0; i < BRIDGE_MAX_SESSIONS; i++) {
            if (g_sessions[i] == session) {
                g_sessions[i] = NULL;
            }
        }
    }
    pthread_mutex_unlock(&g_sessions_lock);
    if (session == NULL) {
        return;
    }
    pthread_mutex_lock(&session->lock);
    session->closed = true;
    pthread_cond_broadcast(&session->cond);
    pthread_mutex_unlock(&session->lock);
    // Giữ vùng nhớ session để thread đọc đang chờ không truy cập con trỏ đã free.
}

void ish_bridge_shutdown(void) {
    pthread_mutex_lock(&g_sessions_lock);
    bridge_session *sessions[BRIDGE_MAX_SESSIONS];
    memcpy(sessions, g_sessions, sizeof(sessions));
    pthread_mutex_unlock(&g_sessions_lock);
    for (int i = 0; i < BRIDGE_MAX_SESSIONS; i++) {
        if (sessions[i] != NULL) {
            ish_bridge_hangup(sessions[i]->id);
        }
    }
}

#else

int ish_bridge_is_booted(void) { return 0; }
int ish_bridge_boot(const char *rootDir, const char *workspaceDir, const char *homeDir) {
    (void) rootDir;
    (void) workspaceDir;
    (void) homeDir;
    return -38; // ENOSYS
}
uint64_t ish_bridge_start(const char *const *argv, int argc, int cols, int rows) {
#ifdef ISH_BRIDGE_DEBUG
    bridge_log("start: enter");
#endif
    (void) argv; (void) argc; (void) cols; (void) rows;
    return 0;
}
ssize_t ish_bridge_read(uint64_t session, void *buffer, size_t length) {
    (void) session; (void) buffer; (void) length;
    return -1;
}
ssize_t ish_bridge_read_timeout(uint64_t session, void *buffer, size_t length, int timeoutMs) {
    (void) session; (void) buffer; (void) length; (void) timeoutMs;
    return -1;
}
ssize_t ish_bridge_write(uint64_t session, const void *buffer, size_t length) {
    (void) session; (void) buffer; (void) length;
    return -1;
}
void ish_bridge_resize(uint64_t session, int cols, int rows) { (void) session; (void) cols; (void) rows; }
int ish_bridge_status(uint64_t session) { (void) session; return -1; }
void ish_bridge_hangup(uint64_t session) { (void) session; }
void ish_bridge_release(uint64_t session) { (void) session; }
void ish_bridge_shutdown(void) {}

#endif
