import SwiftUI

/// Three-step first-run flow. It only explains what the app can do locally and
/// what needs a key/bridge; it never asks for a credential itself.
struct OnboardingView: View {
    @AppStorage("deckOnboardingDone") private var done = false
    @State private var page = 0

    private let pages: [(icon: String, title: String, body: String)] = [
        (
            "terminal.fill",
            "Chào mừng tới AgentDeck",
            "Một terminal thật, Python 3.13 và trợ lý AI ngay trên iPhone. Mọi tệp nằm trong Workspace riêng của app."
        ),
        (
            "sparkles",
            "Kết nối trợ lý AI",
            "Dùng API key (OpenAI, Gemini, OpenRouter…), đăng nhập tài khoản, hoặc Apple Intelligence trên iOS 26. Lệnh Linux nâng cao có thể chạy qua PC Bridge."
        ),
        (
            "folder.fill",
            "Bắt đầu trong 3 bước",
            "1) Mở Terminal gõ `help`. 2) Vào Tệp tin để sửa `hello.py`. 3) Cấu hình provider ở Hệ thống rồi chat với Trợ lý AI."
        )
    ]

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                ForEach(pages.indices, id: \.self) { index in
                    VStack(spacing: 18) {
                        Spacer()
                        Image(systemName: pages[index].icon)
                            .font(.system(size: 64, weight: .semibold))
                            .foregroundStyle(.tint)
                            .accessibilityHidden(true)
                        Text(pages[index].title)
                            .font(.title2.weight(.semibold))
                            .multilineTextAlignment(.center)
                        Text(pages[index].body)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                        Spacer()
                    }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            HStack {
                Button("Bỏ qua") { finish() }
                    .foregroundStyle(.secondary)
                Spacer()
                Button(page < pages.count - 1 ? "Tiếp" : "Bắt đầu") {
                    if page < pages.count - 1 {
                        withAnimation { page += 1 }
                    } else {
                        finish()
                    }
                }
                .buttonStyle(.borderedProminent)
                .accessibilityHint(page < pages.count - 1 ? "Sang bước tiếp theo" : "Mở ứng dụng")
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
        }
        .background(Color(.systemBackground))
        .interactiveDismissDisabled()
    }

    private func finish() {
        done = true
    }
}
