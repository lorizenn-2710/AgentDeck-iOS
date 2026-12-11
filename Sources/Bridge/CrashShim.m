#import "CrashShim.h"

#import <execinfo.h>
#import <fcntl.h>
#import <signal.h>
#include <stdbool.h>
#import <stdatomic.h>
#import <stdint.h>
#import <stdio.h>
#import <string.h>
#import <time.h>
#import <unistd.h>

static int ADCrashFD = -1;
static char ADCrashPath[1024];
static atomic_bool ADHandlingCrash = false;

static const int ADFatalSignals[] = {SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP};
static const size_t ADFatalSignalCount = sizeof(ADFatalSignals) / sizeof(ADFatalSignals[0]);

static void ADWriteBytes(const char *bytes, size_t length) {
    if (ADCrashFD < 0 || bytes == NULL || length == 0) return;
    size_t written = 0;
    while (written < length) {
        ssize_t step = write(ADCrashFD, bytes + written, length - written);
        if (step <= 0) break;
        written += (size_t)step;
    }
}

static void ADWriteString(const char *text) {
    if (text == NULL) return;
    ADWriteBytes(text, strlen(text));
}

static void ADCrashHandler(int signalNumber, siginfo_t *info, void *context) {
    (void)context;
    if (atomic_exchange(&ADHandlingCrash, true)) {
        signal(signalNumber, SIG_DFL);
        raise(signalNumber);
        _exit(128 + signalNumber);
    }

    char header[192];
    long now = (long)time(NULL);
    int fault = info != NULL ? info->si_code : 0;
    int length = snprintf(header, sizeof(header),
                          "=== AgentDeck crash ===\nsignal=%d si_code=%d time=%ld\nbacktrace:\n",
                          signalNumber, fault, now);
    if (length > 0) {
        size_t used = (size_t)length < sizeof(header) ? (size_t)length : sizeof(header) - 1;
        ADWriteBytes(header, used);
    }
    void *frames[128];
    int count = backtrace(frames, 128);
    if (count > 0) backtrace_symbols_fd(frames, count, ADCrashFD);
    ADWriteString("=== end crash ===\n");

    signal(signalNumber, SIG_DFL);
    raise(signalNumber);
    _exit(128 + signalNumber);
}

void ADInstallCrashHandler(const char *path) {
    if (path == NULL || path[0] == '\0') return;
    strlcpy(ADCrashPath, path, sizeof(ADCrashPath));
    ADCrashFD = open(ADCrashPath, O_WRONLY | O_CREAT | O_APPEND, 0644);

    struct sigaction action;
    memset(&action, 0, sizeof(action));
    action.sa_sigaction = ADCrashHandler;
    sigemptyset(&action.sa_mask);
    action.sa_flags = SA_SIGINFO;

    for (size_t index = 0; index < ADFatalSignalCount; index++) {
        sigaction(ADFatalSignals[index], &action, NULL);
    }
}
