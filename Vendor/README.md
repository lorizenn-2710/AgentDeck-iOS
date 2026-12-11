# Vendor — mã bên thứ ba

Mọi mã nguồn/framework nhúng phải ghi commit/tag + checksum ở đây. Không sửa file trong thư mục
`Vendor/` bằng tay; dùng script trong `scripts/` để tải lại đúng phiên bản.

## ios_system (BSD-3-Clause)

- Repo: `holzschu/ios_system`
- Commit đọc/neo: `922d0912973891724ce32e0026a6ba1e45de33d2`
- Bản phát hành dùng để nhúng: `v3.0.6` (tag `v3.0.7` không còn asset; checksum trùng với `v3.0.6`)
- Tải: `bash scripts/fetch_ios_system.sh`
- Đích: `Vendor/ios_system/<tên>.xcframework`
- Framework: `ios_system`, `files`, `shell`, `tar`, `text`, `awk`, `curl_ios`, `libssh2`, `openssl`
  (`curl_ios` phụ thuộc động `libssh2.framework` + `openssl.framework`; thiếu là crash lúc dyld).
- Checksum SHA-256: xem `scripts/fetch_ios_system.sh` (lấy từ GitHub API của release `v3.0.6`).
- Giấy phép: BSD-3-Clause, giữ nguyên `THIRD_PARTY_NOTICES.md`.

Nếu cần vá ios_system, build từ mã nguồn theo cách a-shell làm
(`holzschu/a-shell@b28865e:ci/native-frameworks.sh`): tải
`https://codeload.github.com/holzschu/ios_system/tar.gz/922d0912...`, build target `ios_system` cho
`iphoneos` và `iphonesimulator` với `CODE_SIGNING_ALLOWED=NO`, rồi đặt `.framework` vào
`Vendor/ios_system/`.

## iSH (GPLv3 + điều khoản iOS)

- Repo: `ish-app/ish`
- Commit neo: `35bf43d137364ebbbc155be7d1d7aa980b49333d`
- Tải mã nguồn: `bash scripts/fetch_ish.sh` → `Vendor/ish-src/`
- Build iOS: `bash scripts/build_ish_ios.sh iphoneos` và `iphonesimulator` → `Vendor/ish/lib/<sdk>/`
- Build CLI Linux (để tạo image): `bash scripts/build_ish_cli.sh` → `Vendor/ish/build-linux/ish`
- Không bật JIT, không thêm entitlement. Chỉ dùng interpreter `asbestos`.
- Rootfs do CI tạo bằng `tools/fakefsify` rồi đóng gói `data/` + `meta.db`; app không cần libarchive
  khi chạy.

iSH là GPLv3. AgentDeck-iOS là app cá nhân sideload, không phát hành App Store; nếu phát hành rộng
phải tuân thủ GPLv3 (phát hành mã nguồn tương ứng). Ghi rõ trong `THIRD_PARTY_NOTICES.md`.

## UTM (Apache-2.0)

- Repo: `utmapp/UTM`
- Commit neo: `3d4b8d8cb1ce93a8b1a9610695c12487685f0c15`
- Chỉ dùng tham chiếu cách build QEMU/TCI; chưa nhúng QEMU trong v0.3.0.
- Khi nhúng: `scripts/build_dependencies.sh:1054` (`--enable-tcg-threaded-interpreter`),
  `Services/UTMJailbreak.m:74,97` (`csops`, `CS_DEBUGGED`) để phát hiện JIT.

## Python (PSF-2.0)

- `Vendor/Python.xcframework` (CPython 3.13) do `scripts/fetch_python_ios.sh` tải; không thay đổi.
