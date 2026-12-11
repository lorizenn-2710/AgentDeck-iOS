# Bảng thuật ngữ — AgentDeck iOS

Dùng thống nhất trong UI, tài liệu và commit. Không dịch tên riêng/sản phẩm.

| Thuật ngữ | Dùng trong UI | Không dùng | Ghi chú |
|---|---|---|---|
| Trợ lý AI | “Trợ lý AI”, “Agent” trong ngữ cảnh kỹ thuật | “Bot”, “AI Assistant” | Tên lớp/tool giữ `Agent` |
| Môi trường Linux | “Môi trường Linux” | “Máy ảo”, “VM” | iSH user-mode, không phải VM |
| Giả lập / emulated | “giả lập”, nhãn `[giả lập]` | “emu”, “ảo hóa” trong UI | `emu` chỉ là lệnh Terminal |
| Native | “native”, `[native]` | “gốc”, “máy” | Lệnh chạy trong tiến trình |
| PC Bridge | “PC Bridge”, “Máy chủ điều khiển từ xa” | “Remote Host”, “SSH bridge” | Là HTTPS bridge, không phải SSH |
| Kho gói | “Kho Gói”, “PyPI” | “Store”, “Market” | |
| Skills | “Skill”, “Kỹ năng” (lần đầu) | “Plugins” | Skill = markdown; Plugin = JS |
| Plugin JS | “JS Plugin” | “Tiện ích” | |
| Vault | “Tệp tin” (tab), “Vault” (khóa) | “Files” trần | |
| Bản ghi | “Bản ghi”, “Bản ghi âm” | “Recording” trong UI | |
| Chẩn đoán | “Chẩn đoán”, “Tự kiểm” | “Diagnostics” trong UI | |
| Tác vụ | “tác vụ”, “lượt” | “job”, “task” trong UI | |
| Duyệt | “Cho phép lần này”, “Từ chối” | “Approve”, “Allow” | |
| Mất kết nối | “Mất kết nối” | “Offline” trong UI | |
| Đăng nhập | “Đăng nhập” | “Login” | |
| API key | “API key”, “Khóa API” | “Token” (trừ OAuth) | Token dành cho OAuth/bridge |

## Quy ước

- Định dạng ngày: `dd/MM/yyyy`, giờ `HH:mm` theo `vi_VN`; tên tệp dùng `yyyyMMdd-HHmmss`.
- Dung lượng: `ByteCountFormatter` với locale `vi_VN` (MB/GB).
- Câu lỗi: nguyên nhân + hành động (“Thử lại”, “Mở Cài đặt”, “Đăng nhập lại”).
- Không viết hoa toàn bộ câu; chỉ nhãn ngắn trong badge.
