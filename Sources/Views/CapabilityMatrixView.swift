import SwiftUI

enum CapabilityState: String {
    case verified = "Chạy thật (đã kiểm tra tĩnh/CI)"
    case devicePending = "Chưa kiểm chứng trên iPhone"
    case needsBridge = "Cần SSH / PC Bridge"

    var symbol: String {
        switch self {
        case .verified: return "checkmark.seal.fill"
        case .devicePending: return "questionmark.circle.fill"
        case .needsBridge: return "network.slash"
        }
    }
}

struct CapabilityItem: Identifiable {
    let id: String
    let name: String
    let detail: String
    let state: CapabilityState
}

/// Single source of truth shown in the app so no screen promises a feature
/// that the build cannot deliver. Updated by hand with each release.
enum CapabilityCatalog {
    static let items: [CapabilityItem] = [
        CapabilityItem(
            id: "builtins",
            name: "Lệnh Terminal",
            detail: "Builtin native + ios_system (ls, cat, grep, sed, tar, curl…) + lệnh Linux đã cài (awk, jq, gcc, git…) tự chọn engine. `which -a` in mọi nơi; `native`/`emu` để ép.",
            state: .devicePending
        ),
        CapabilityItem(
            id: "tar",
            name: "tar / gzip / gunzip",
            detail: "Chạy trong CPython 3.13 nhúng (tarfile/gzip); chặn giải nén ra ngoài Workspace và bỏ symlink.",
            state: .verified
        ),
        CapabilityItem(
            id: "python",
            name: "Python 3.13 + SSL/SQLite/zlib",
            detail: "Py_Initialize cách ly, hàng đợi riêng, timeout 120 giây và hủy được. Đã typecheck/CI, chưa chạy trên máy thật.",
            state: .devicePending
        ),
        CapabilityItem(
            id: "pip",
            name: "pip + wheel thuần Python",
            detail: "Cài vào Documents/AgentDeck/lib/python3/site-packages, chỉ nhận wheel *-none-any; lỗi kèm chẩn đoán từng tầng (pkg doctor).",
            state: .devicePending
        ),
        CapabilityItem(
            id: "native",
            name: "apt / apk trong Alpine i386 (iSH)",
            detail: "Môi trường Linux giả lập i386: apt→apk, cài gói, gcc, python3, git. Image không nằm trong IPA; tải ở Công cụ → Môi trường Linux. Đã kiểm tra engine trên CI Linux; chưa xác nhận trên iPhone.",
            state: .devicePending
        ),
        CapabilityItem(
            id: "native_ios",
            name: "ios_system native",
            detail: "Framework lệnh đã ký trong IPA: ls, cat, grep, sed, awk, tar, curl (kèm libssh2/openssl). Build CI macOS; chưa chạy trên iPhone.",
            state: .devicePending
        ),
        CapabilityItem(
            id: "ssh",
            name: "SSH native",
            detail: "Chưa nhúng libssh2/Citadel trong bản này. Dùng Remote Bridge HTTPS (scripts/remote_bridge.py) để chạy lệnh Linux thật.",
            state: .needsBridge
        ),
        CapabilityItem(
            id: "chatgpt",
            name: "Đăng nhập ChatGPT",
            detail: "OAuth PKCE công khai của openai/codex + loopback 127.0.0.1:1455; đổi id_token thành API key. Chưa kiểm chứng trên thiết bị.",
            state: .devicePending
        ),
        CapabilityItem(
            id: "google",
            name: "Đăng nhập Google",
            detail: "Cần client_secret (Google bắt buộc cho installed-app). Build phải nhận GOOGLE_OAUTH_CLIENT_SECRET hoặc bạn lưu secret trong Keychain; nếu thiếu, nút bị khóa và app chỉ rõ.",
            state: .needsBridge
        ),
        CapabilityItem(
            id: "apikey",
            name: "API key providers",
            detail: "OpenAI, Gemini AI Studio, OpenRouter, DeepSeek, Groq, xAI, Mistral, Ollama LAN. Có nút Kiểm tra kết nối gọi /models.",
            state: .devicePending
        ),
        CapabilityItem(
            id: "agent",
            name: "Agent gọi công cụ",
            detail: "Vòng function-calling OpenAI/Gemini, phê duyệt, timeout, checkpoint resume, nén ngữ cảnh. Mỗi lần gọi tool được ghi vào Chẩn đoán.",
            state: .devicePending
        ),
        CapabilityItem(
            id: "git",
            name: "Git",
            detail: "git init/status/add/commit/log/diff/checkout là snapshot cục bộ trong .agentgit. Không có git clone từ mạng và không tương thích repo Git thật.",
            state: .needsBridge
        ),
        CapabilityItem(
            id: "bridge",
            name: "Remote Bridge HTTPS",
            detail: "Chạy scripts/remote_bridge.py trên Mac/Linux, chỉ cho phép argv trong allow-list. Đây là đường có apt/htop/docker thật.",
            state: .verified
        ),
        CapabilityItem(
            id: "media",
            name: "Camera, OCR, ghi âm",
            detail: "Dùng AVFoundation/Vision/Speech của hệ thống; cần quyền và chưa kiểm chứng trên thiết bị.",
            state: .devicePending
        ),
        CapabilityItem(
            id: "diagnostics",
            name: "Chẩn đoán & crash",
            detail: "Bắt tín hiệu fatal bằng C, MetricKit, xuất ZIP thật. Đã kiểm tra tĩnh/CI.",
            state: .verified
        )
    ]
}

struct CapabilityMatrixView: View {
    private let appearance = DeckAppearance()

    var body: some View {
        List {
            Section {
                ForEach(CapabilityCatalog.items) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: item.state.symbol)
                                .foregroundStyle(color(for: item.state))
                            Text(item.name).font(.subheadline.weight(.semibold))
                            Spacer()
                        }
                        Text(item.state.rawValue)
                            .font(.caption2.monospaced())
                            .foregroundStyle(color(for: item.state))
                        Text(item.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                }
            } footer: {
                Text("“Chưa kiểm chứng trên iPhone” nghĩa là mã đã build và kiểm tra tĩnh nhưng chưa có phản hồi từ thiết bị thật. Không có mục nào được đánh dấu hoàn thành bằng suy đoán.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Trạng thái tính năng")
    }

    private func color(for state: CapabilityState) -> Color {
        switch state {
        case .verified: return appearance.accent
        case .devicePending: return appearance.warning
        case .needsBridge: return .secondary
        }
    }
}
