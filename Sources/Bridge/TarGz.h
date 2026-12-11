#ifndef AGENTDECK_TAR_H
#define AGENTDECK_TAR_H

#include <stddef.h>

/// Giải nén .tar.gz vào destDir. Bỏ qua device/fifo, giữ symlink an toàn.
/// Trả 0 nếu thành công; -1 nếu lỗi (errorOut nhận thông báo, caller free).
int agentdeck_untar_gz(const char *archivePath, const char *destDir, char **errorOut);

/// Đóng gói thư mục sourceDir thành .tar.gz (giữ đường dẫn tương đối).
int agentdeck_tar_gz(const char *sourceDir, const char *archivePath, char **errorOut);

#endif
