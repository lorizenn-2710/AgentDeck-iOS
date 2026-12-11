# QA Checklist — AgentDeck-iOS v0.3.0 / v0.4.0

Dùng cho người test trên iPhone/iPad thật. Mỗi bước đánh **Đạt/Lỗi**; nếu Lỗi, ghi mã bước + ảnh chụp +
file ZIP chẩn đoán (bước 33). Không đánh “Đạt” cho bước chưa làm.

**Thiết bị:** ______ · **iOS:** ______ · **Build:** ______ · **Ngày:** ______

## Chuẩn bị

1. Cài IPA bằng SideStore/AltStore/Feather (bundle ID có thể đã đổi — app phải vẫn chạy).
2. Mở app lần đầu; cấp quyền khi được hỏi (Local Network, Camera, Mic, Face ID, Photos Add).
   **Mong đợi:** hộp thoại quyền hiện **tiếng Việt**.

## A. Mở lần đầu → nhập key → chat

3. Mở app: xác nhận không crash, vào được tab Terminal, thấy `hello.py` và `notes/bat-dau.md` trong Tệp tin.
4. Hệ thống → provider OpenAI → dán API key → **Lưu** → **Kiểm tra kết nối**.
   **Mong đợi:** báo thành công hoặc lỗi nêu đúng nguyên nhân (401/403/429/mạng).
5. Trợ lý AI → gửi “Xin chào, bạn là model gì?”. **Mong đợi:** stream chữ dần, không treo; nút Dừng hoạt động.
6. Bấm Dừng giữa lúc stream; sau đó gửi lại. **Mong đợi:** dừng ngay, lượt sau vẫn chạy.

## B. Đăng nhập ChatGPT / Google

7. Hệ thống → OpenAI → Đăng nhập tài khoản. **Mong đợi:** mở web, đăng nhập xong quay lại app, có key.
8. Hủy giữa luồng đăng nhập. **Mong đợi:** app không treo, có thể thử lại.
9. Google: nếu nút bị khóa, xác nhận app giải thích đúng là thiếu client secret (không phải lỗi mạng).

## C. Agent tạo và chạy Python

10. Trợ lý AI → yêu cầu “tạo tệp hello.py in ra 2+2 rồi chạy”. **Mong đợi:** hiện diff trước khi ghi, hỏi duyệt.
11. Từ chối duyệt. **Mong đợi:** không có tệp nào bị ghi.
12. Duyệt lần này. **Mong đợi:** tệp xuất hiện trong Tệp tin; Agent chạy và trả kết quả `4`.
13. Kill app giữa lúc Agent chạy, mở lại. **Mong đợi:** có banner “Tiếp tục lượt bị gián đoạn”, không tự chạy lại tool.

## D. Terminal: `pkg install` và lệnh

14. Terminal → `help`. **Mong đợi:** danh sách lệnh hiện đúng, không có lệnh “ma”.
15. `pkg install cowsay` rồi `cowsay Xin chao`. **Mong đợi:** cài từ PyPI và chạy được (cần mạng).
16. `pkg doctor`. **Mong đợi:** chỉ rõ tầng lỗi nếu có (Python/CA/pip/PyPI), không báo thành công giả.
17. `python3 -c "import ssl,sqlite3;print(ssl.OPENSSL_VERSION)"`. **Mong đợi:** in phiên bản, không crash.
18. `ls -la | grep hello && echo OK`. **Mong đợi:** pipe và `&&` chạy đúng.
19. `set -o pipefail; false | true; echo $?`. **Mong đợi:** trả mã khác 0.

## E. Môi trường Linux / `apt` / SSH

20. Công cụ → Môi trường Linux → **Tải lại danh mục**. **Mong đợi:** thấy Alpine nhẹ và Alpine Dev
    (nếu báo 404 → ghi Lỗi kèm mã AD-D01).
21. Tạo **Alpine nhẹ**: theo dõi tiến độ MB/s, thời gian còn lại. **Mong đợi:** tải xong, SHA-256 khớp, tạo được.
22. Mở terminal của môi trường: `uname -a`, `apk --version`. **Mong đợi:** `i686 Linux`, `apk-tools`.
23. `apk update && apk add jq && jq --version`. **Mong đợi:** cài được (cần mạng trong guest).
24. Quay lại Terminal chính: `apt install jq` rồi `jq --version`. **Mong đợi:** apt→apk, gõ thẳng `jq` chạy.
25. `which -a jq`, `native ls`, `emu uname -a`. **Mong đợi:** nhãn `[native]`/`[giả lập]` đúng.
26. SSH: nhập endpoint/token PC Bridge → `remote git status`. **Mong đợi:** chạy qua HTTPS bridge;
    nếu chưa cấu hình, báo rõ “cần PC Bridge”, không giả thành công.

## F. Tệp tin + app Tệp

27. Tệp tin → nhập một ảnh/tệp từ app Tệp. **Mong đợi:** tệp xuất hiện trong workspace, mở được.
28. Mở `hello.py`, sửa, Lưu; mở lại từ app Tệp. **Mong đợi:** nội dung mới, không mất.
29. Mở tệp .plist/.db → Hex/Plist/SQLite. **Mong đợi:** xem được; không sửa được DB nguồn.
30. Chia sẻ một tệp ra ngoài. **Mong đợi:** Share Sheet hoạt động.

## G. Git

31. `git init`, `git add .`, `git commit -m "test"`, `git log`. **Mong đợi:** snapshot cục bộ, log có commit.
32. `git clone https://github.com/octocat/Hello-World.git`. **Mong đợi:** báo rõ **không hỗ trợ clone**
    (đây là giới hạn đã biết, không phải lỗi mới — nhưng ghi lại thông điệp).

## H. Xuất nhật ký lỗi

33. Công cụ → Tự kiểm & Lỗi → **Chạy tất cả bài test** → **Xuất nhật ký lỗi (.zip)** → Chia sẻ ra ngoài.
    **Mong đợi:** ZIP mở được, có telemetry/diagnostics/crash; **không chứa API key/token**.

## I. Tương thích & mạng

34. Đặt máy **chế độ Sáng** rồi mở app. **Mong đợi:** giao diện sáng, chữ đọc được (hiện tại dự kiến **Lỗi**
    nếu build chưa sửa AD-A01/A02).
35. Đặt **cỡ chữ AX3** (Cài đặt → Trợ năng → Cỡ chữ). **Mong đợi:** không cắt chữ ở chat, terminal, settings.
36. Xoay **ngang** ở Terminal và Editor. **Mong đợi:** layout không vỡ, bàn phím không che ô nhập.
37. iPad: mở **Split View 1/3**. **Mong đợi:** danh sách/nội dung đọc được; ghi lại nếu tab bar chiếm chỗ.
38. Bật **mất mạng** giữa lúc chat stream. **Mong đợi:** báo lỗi rõ, không tự gửi lại gây lặp chữ;
    có mạng lại thì có thể gửi tiếp.
39. Đổi **Wi-Fi ↔ 4G** khi đang chat/terminal. **Mong đợi:** không crash; lượt sau chạy.
40. Về **nền** khi Agent đang chạy 30–60 s rồi quay lại. **Mong đợi:** lượt chạy xong hoặc báo trạng thái;
    không mất toàn bộ nội dung đã stream.

## Ghi lỗi

| Bước | Mô tả lỗi | Ảnh/ZIP | Mức tự đánh giá |
|---|---|---|---|
| | | | P0/P1/P2 |

Gửi kèm: model máy, phiên bản iOS, build, và ZIP ở bước 33. Lỗi sẽ được thêm vào
`docs/AUDIT-v0.4.0.md` rồi sửa + thêm test hồi quy.
