#ifndef AGENTDECK_ISH_BRIDGE_H
#define AGENTDECK_ISH_BRIDGE_H

#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Khởi động nhân iSH trên một fakefs root đã giải nén.
/// rootDir trỏ tới thư mục chứa data/ và meta.db.
/// workspaceDir (có thể NULL) được mount vào /workspace trong guest.
/// homeDir (có thể NULL) được mount vào /root để `~` giống native.
/// Trả 0 nếu thành công, mã lỗi âm (errno) nếu thất bại.
int ish_bridge_boot(const char *rootDir, const char *workspaceDir, const char *homeDir);

int ish_bridge_is_booted(void);

/// Chạy argv trong một PTY mới. Trả session id > 0, hoặc 0 nếu lỗi.
uint64_t ish_bridge_start(const char *const *argv, int argc, int cols, int rows);

/// Đọc output. Trả >0 số byte, 0 khi session đã kết thúc và hết output, -1 lỗi.
ssize_t ish_bridge_read(uint64_t session, void *buffer, size_t length);

/// Như ish_bridge_read nhưng chờ tối đa timeoutMs; trả -2 nếu hết thời gian.
ssize_t ish_bridge_read_timeout(uint64_t session, void *buffer, size_t length, int timeoutMs);

/// Ghi input (bàn phím) vào PTY. Trả số byte đã nhận hoặc -1.
ssize_t ish_bridge_write(uint64_t session, const void *buffer, size_t length);

void ish_bridge_resize(uint64_t session, int cols, int rows);

/// Trạng thái kiểu waitpid: -1 đang chạy; >=0 đã kết thúc (code << 8 | signal).
int ish_bridge_status(uint64_t session);

/// Ngắt session bằng SIGHUP tới PTY.
void ish_bridge_hangup(uint64_t session);

/// Giải phóng session; gọi sau khi status >= 0 và đã đọc hết output.
void ish_bridge_release(uint64_t session);

/// Tắt toàn bộ bridge (không thể boot lại trong cùng tiến trình).
void ish_bridge_shutdown(void);

#ifdef __cplusplus
}
#endif

#endif
