#include "TarGz.h"

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zlib.h>

#define TAR_BLOCK 512

static void set_error(char **errorOut, const char *format, const char *argument) {
    if (errorOut == NULL) {
        return;
    }
    char buffer[1024];
    snprintf(buffer, sizeof(buffer), format, argument != NULL ? argument : "");
    *errorOut = strdup(buffer);
}

static int make_directories(const char *path) {
    char buffer[4096];
    size_t length = strlen(path);
    if (length == 0 || length >= sizeof(buffer)) {
        return -1;
    }
    memcpy(buffer, path, length + 1);
    for (char *cursor = buffer + 1; *cursor != '\0'; cursor++) {
        if (*cursor == '/') {
            *cursor = '\0';
            if (mkdir(buffer, 0755) != 0 && errno != EEXIST) {
                return -1;
            }
            *cursor = '/';
        }
    }
    if (mkdir(buffer, 0755) != 0 && errno != EEXIST) {
        return -1;
    }
    return 0;
}

static int is_safe_relative(const char *path) {
    if (path[0] == '/' || strstr(path, "../") != NULL || strcmp(path, "..") == 0) {
        return 0;
    }
    return 1;
}

static long long parse_octal(const char *field, size_t length) {
    long long value = 0;
    size_t index = 0;
    while (index < length && (field[index] == ' ' || field[index] == '\0')) {
        index++;
    }
    for (; index < length; index++) {
        char ch = field[index];
        if (ch < '0' || ch > '7') {
            break;
        }
        value = value * 8 + (ch - '0');
    }
    return value;
}

static void copy_field(char *destination, const char *source, size_t length) {
    size_t index = 0;
    for (; index < length && source[index] != '\0'; index++) {
        destination[index] = source[index];
    }
    destination[index] = '\0';
}

static int read_block(gzFile archive, char *block) {
    int read = gzread(archive, block, TAR_BLOCK);
    if (read != TAR_BLOCK) {
        return 0;
    }
    return 1;
}

static int skip_bytes(gzFile archive, long long count) {
    char discard[4096];
    while (count > 0) {
        int chunk = count > (long long) sizeof(discard) ? (int) sizeof(discard) : (int) count;
        int read = gzread(archive, discard, chunk);
        if (read <= 0) {
            return -1;
        }
        count -= read;
    }
    return 0;
}

static int extract_file(gzFile archive, const char *target, long long size) {
    int descriptor = open(target, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (descriptor < 0) {
        return -1;
    }
    char buffer[8192];
    long long remaining = size;
    while (remaining > 0) {
        int chunk = remaining > (long long) sizeof(buffer) ? (int) sizeof(buffer) : (int) remaining;
        int read = gzread(archive, buffer, chunk);
        if (read <= 0) {
            close(descriptor);
            return -1;
        }
        int written = 0;
        while (written < read) {
            ssize_t result = write(descriptor, buffer + written, (size_t) (read - written));
            if (result <= 0) {
                close(descriptor);
                return -1;
            }
            written += (int) result;
        }
        remaining -= read;
    }
    close(descriptor);
    long long padding = (TAR_BLOCK - (size % TAR_BLOCK)) % TAR_BLOCK;
    if (padding > 0 && skip_bytes(archive, padding) != 0) {
        return -1;
    }
    return 0;
}

int agentdeck_untar_gz(const char *archivePath, const char *destDir, char **errorOut) {
    if (errorOut != NULL) {
        *errorOut = NULL;
    }
    if (archivePath == NULL || destDir == NULL) {
        set_error(errorOut, "Thiếu đường dẫn archive hoặc thư mục đích.%s", "");
        return -1;
    }
    if (make_directories(destDir) != 0) {
        set_error(errorOut, "Không tạo được thư mục đích: %s", strerror(errno));
        return -1;
    }
    gzFile archive = gzopen(archivePath, "rb");
    if (archive == NULL) {
        set_error(errorOut, "Không mở được archive .tar.gz: %s", archivePath);
        return -1;
    }

    char block[TAR_BLOCK];
    char long_name[4096] = {0};
    char pax_path[4096] = {0};
    int result = 0;

    while (read_block(archive, block)) {
        int all_zero = 1;
        for (int i = 0; i < TAR_BLOCK; i++) {
            if (block[i] != 0) { all_zero = 0; break; }
        }
        if (all_zero) {
            break;
        }

        char name[256] = {0};
        char prefix[256] = {0};
        char linkname[256] = {0};
        char size_field[32];
        memcpy(size_field, block + 124, 12);
        copy_field(name, block, 100);
        copy_field(prefix, block + 345, 155);
        copy_field(linkname, block + 157, 100);
        char type = block[156];
        long long size = parse_octal(size_field, sizeof(size_field));

        char path[4096] = {0};
        if (long_name[0] != '\0') {
            snprintf(path, sizeof(path), "%s", long_name);
            long_name[0] = '\0';
        } else if (pax_path[0] != '\0') {
            snprintf(path, sizeof(path), "%s", pax_path);
            pax_path[0] = '\0';
        } else if (prefix[0] != '\0') {
            snprintf(path, sizeof(path), "%s/%s", prefix, name);
        } else {
            snprintf(path, sizeof(path), "%s", name);
        }

        if (type == 'L' || type == 'K') {
            size_t to_read = (size_t) size < sizeof(long_name) - 1 ? (size_t) size : sizeof(long_name) - 1;
            if (gzread(archive, long_name, (int) to_read) != (int) to_read) {
                set_error(errorOut, "Archive cụt khi đọc long name.%s", "");
                result = -1;
                break;
            }
            long_name[to_read] = '\0';
            size_t length = strlen(long_name);
            if (length > 0 && long_name[length - 1] == '\n') { long_name[length - 1] = '\0'; }
            long long padding = (TAR_BLOCK - (size % TAR_BLOCK)) % TAR_BLOCK;
            if (padding > 0 && skip_bytes(archive, padding) != 0) { result = -1; break; }
            continue;
        }
        if (type == 'x' || type == 'g') {
            char *payload = calloc((size_t) size + 1, 1);
            if (payload == NULL || gzread(archive, payload, (int) size) != (int) size) {
                free(payload);
                set_error(errorOut, "Archive cụt khi đọc pax header.%s", "");
                result = -1;
                break;
            }
            long long padding = (TAR_BLOCK - (size % TAR_BLOCK)) % TAR_BLOCK;
            if (padding > 0 && skip_bytes(archive, padding) != 0) {
                free(payload); result = -1; break;
            }
            if (type == 'x') {
                char *cursor = payload;
                while (cursor < payload + size) {
                    char *space = strchr(cursor, ' ');
                    if (space == NULL) { break; }
                    char *newline = strchr(space + 1, '\n');
                    if (newline == NULL) { break; }
                    ptrdiff_t record_length = strtol(cursor, NULL, 10);
                    *newline = '\0';
                    if (strncmp(space + 1, "path=", 5) == 0) {
                        snprintf(pax_path, sizeof(pax_path), "%s", space + 6);
                    }
                    if (record_length <= 0) { break; }
                    cursor += record_length;
                }
            }
            free(payload);
            continue;
        }

        if (path[0] == '\0' || !is_safe_relative(path)) {
            // Bỏ qua entry không an toàn; không phá vỡ image chỉ vì một entry lạ.
            goto skip_entry;
        }

        char target[8192];
        int written = snprintf(target, sizeof(target), "%s/%s", destDir, path);
        if (written <= 0 || written >= (int) sizeof(target)) {
            goto skip_entry;
        }

        if (type == '5') {
            if (make_directories(target) != 0) {
                set_error(errorOut, "Không tạo được thư mục %s: %s", strerror(errno));
                result = -1;
                break;
            }
        } else if (type == '0' || type == '\0' || type == '7') {
            char parent[8192];
            snprintf(parent, sizeof(parent), "%s", target);
            char *slash = strrchr(parent, '/');
            if (slash != NULL) { *slash = '\0'; make_directories(parent); }
            if (extract_file(archive, target, size) != 0) {
                set_error(errorOut, "Không ghi được tệp %s: %s", strerror(errno));
                result = -1;
                break;
            }
            continue;
        } else if (type == '2') {
            if (linkname[0] != '\0' && linkname[0] != '/' && strstr(linkname, "../") == NULL) {
                unlink(target);
                if (symlink(linkname, target) != 0 && errno != EEXIST) {
                    // Symlink lỗi không chặn image; fakefs đã lưu bản sao cho hầu hết file.
                }
            }
        }

    skip_entry:
        if (skip_bytes(archive, size) != 0) {
            set_error(errorOut, "Archive cụt khi bỏ qua entry.%s", "");
            result = -1;
            break;
        }
        long long padding = (TAR_BLOCK - (size % TAR_BLOCK)) % TAR_BLOCK;
        if (padding > 0 && skip_bytes(archive, padding) != 0) {
            set_error(errorOut, "Archive cụt khi bỏ qua padding.%s", "");
            result = -1;
            break;
        }
    }

    gzclose(archive);
    return result;
}

/* ---------- Đóng gói tar.gz ---------- */

#include <dirent.h>
#include <limits.h>
#include <stddef.h>
#include <time.h>
#include <sys/types.h>

static void write_octal(char *field, size_t length, long long value) {
    char buffer[32];
    snprintf(buffer, sizeof(buffer), "%0*llo", (int) (length - 1), value);
    size_t written = strlen(buffer);
    if (written > length - 1) { written = length - 1; }
    memcpy(field, buffer + (strlen(buffer) - written), written);
    field[length - 1] = '\0';
}

static void write_tar_header(gzFile archive, const char *name, const char *linkname,
                             char type, long long size, mode_t mode) {
    char header[TAR_BLOCK];
    memset(header, 0, sizeof(header));
    copy_field(header, name, 100);
    write_octal(header + 100, 8, mode & 07777);
    write_octal(header + 108, 8, 0);
    write_octal(header + 116, 8, 0);
    write_octal(header + 124, 12, size);
    write_octal(header + 136, 12, (long long) time(NULL));
    memset(header + 148, ' ', 8);
    header[156] = type;
    if (linkname != NULL) { copy_field(header + 157, linkname, 100); }
    memcpy(header + 257, "ustar", 6);
    memcpy(header + 263, "00", 2);
    unsigned sum = 0;
    for (int i = 0; i < TAR_BLOCK; i++) { sum += (unsigned char) header[i]; }
    snprintf(header + 148, 8, "%06o", sum);
    header[154] = '\0';
    gzwrite(archive, header, TAR_BLOCK);
}

static void write_padding(gzFile archive, long long size) {
    long long padding = (TAR_BLOCK - (size % TAR_BLOCK)) % TAR_BLOCK;
    if (padding > 0) {
        char zeros[TAR_BLOCK] = {0};
        gzwrite(archive, zeros, (int) padding);
    }
}

static void write_entry(gzFile archive, const char *sourceRoot, const char *relative,
                        const struct stat *info, char **errorOut) {
    char full[PATH_MAX];
    snprintf(full, sizeof(full), "%s/%s", sourceRoot, relative);

    if (strlen(relative) >= 100) {
        char long_name[4096];
        snprintf(long_name, sizeof(long_name), "%s", relative);
        size_t length = strlen(long_name) + 1;
        write_tar_header(archive, "././@LongLink", NULL, 'L', (long long) length, 0644);
        gzwrite(archive, long_name, (int) length);
        write_padding(archive, (long long) length);
    }

    if (S_ISDIR(info->st_mode)) {
        char directory[4096];
        snprintf(directory, sizeof(directory), "%s/", relative);
        write_tar_header(archive, directory, NULL, '5', 0, info->st_mode);
    } else if (S_ISLNK(info->st_mode)) {
        char target[PATH_MAX];
        ssize_t length = readlink(full, target, sizeof(target) - 1);
        if (length >= 0) {
            target[length] = '\0';
            write_tar_header(archive, relative, target, '2', 0, info->st_mode);
        }
    } else if (S_ISREG(info->st_mode)) {
        int descriptor = open(full, O_RDONLY);
        if (descriptor < 0) {
            set_error(errorOut, "Không đọc được %s: %s", full);
            return;
        }
        write_tar_header(archive, relative, NULL, '0', (long long) info->st_size, info->st_mode);
        char buffer[65536];
        ssize_t read_count;
        while ((read_count = read(descriptor, buffer, sizeof(buffer))) > 0) {
            gzwrite(archive, buffer, (int) read_count);
        }
        close(descriptor);
        write_padding(archive, (long long) info->st_size);
    }
}

static int walk_directory(gzFile archive, const char *sourceRoot, const char *relative, char **errorOut) {
    char path[PATH_MAX];
    if (relative[0] == '\0') {
        snprintf(path, sizeof(path), "%s", sourceRoot);
    } else {
        snprintf(path, sizeof(path), "%s/%s", sourceRoot, relative);
    }
    DIR *directory = opendir(path);
    if (directory == NULL) {
        set_error(errorOut, "Không mở được thư mục %s: %s", path);
        return -1;
    }
    struct dirent *entry;
    int result = 0;
    while ((entry = readdir(directory)) != NULL) {
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) { continue; }
        char child[4096];
        if (relative[0] == '\0') {
            snprintf(child, sizeof(child), "%s", entry->d_name);
        } else {
            snprintf(child, sizeof(child), "%s/%s", relative, entry->d_name);
        }
        char full[PATH_MAX];
        snprintf(full, sizeof(full), "%s/%s", sourceRoot, child);
        struct stat info;
        if (lstat(full, &info) != 0) { continue; }
        write_entry(archive, sourceRoot, child, &info, errorOut);
        if (errorOut != NULL && *errorOut != NULL) { result = -1; break; }
        if (S_ISDIR(info.st_mode)) {
            if (walk_directory(archive, sourceRoot, child, errorOut) != 0) { result = -1; break; }
        }
    }
    closedir(directory);
    return result;
}

int agentdeck_tar_gz(const char *sourceDir, const char *archivePath, char **errorOut) {
    if (errorOut != NULL) { *errorOut = NULL; }
    if (sourceDir == NULL || archivePath == NULL) {
        set_error(errorOut, "Thiếu thư mục nguồn hoặc đường dẫn archive.%s", "");
        return -1;
    }
    gzFile archive = gzopen(archivePath, "wb6");
    if (archive == NULL) {
        set_error(errorOut, "Không tạo được archive: %s", archivePath);
        return -1;
    }
    // Ghi thư mục gốc "." để bản giải nén có đủ cấu trúc.
    struct stat rootInfo;
    if (stat(sourceDir, &rootInfo) == 0) {
        write_tar_header(archive, "./", NULL, '5', 0, rootInfo.st_mode);
    }
    int result = walk_directory(archive, sourceDir, "", errorOut);
    if (result == 0) {
        char zeros[TAR_BLOCK * 2] = {0};
        gzwrite(archive, zeros, sizeof(zeros));
    }
    gzclose(archive);
    if (result != 0) {
        unlink(archivePath);
    }
    return result;
}
