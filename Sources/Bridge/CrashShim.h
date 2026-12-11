#ifndef AgentDeck_CrashShim_h
#define AgentDeck_CrashShim_h

#include <stddef.h>

/// Installs async-signal-safe handlers for fatal signals that append a plain
/// text crash record (signal number, fault code, backtrace) to `path`.
void ADInstallCrashHandler(const char *path);

#endif
