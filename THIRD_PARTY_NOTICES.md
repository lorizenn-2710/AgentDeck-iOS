# Third-party notices

AgentDeck bundles or links the following components. v0.3.0 adds ios_system
(native commands) and iSH (Linux i386 emulation). QEMU is not embedded yet.

| Component | Version | License | Use |
|---|---|---|---|
| CPython | 3.13 (PEP 730 iOS build) | PSF-2.0 | Embedded Python runtime, `Resources/pip.whl` |
| pip | 26.2.2 (wheel) | MIT | Installing pure-Python wheels |
| SwiftTerm | 1.99.5 | MIT | Terminal rendering |
| Runestone | 0.5.2 | MIT | Code editor |
| MarkdownUI | 2.4.1 | MIT | Assistant markdown |
| CA bundle | certifi-derived `cacert.pem` | MPL-2.0 | TLS trust for Python |
| ios_system | 3.0.6 (`holzschu/ios_system@922d0912`) | BSD-3-Clause | Native `ls`, `cat`, `grep`, `tar`, `curl`, `ssh`… in-process |
| iSH | `ish-app/ish@35bf43d1` | GPLv3 + iOS terms | i386 user-mode Linux engine for Alpine/Debian |
| zlib | system `libz.tbd` | Zlib | gzip for `.tar.gz` image import/export |

OAuth presets reproduce public client identifiers from open-source CLIs:

- `openai/codex` (Apache-2.0) — `codex-rs/login` OAuth flow.
- `google-gemini/gemini-cli` (Apache-2.0) — Code Assist installed-app OAuth flow.

iSH là GPLv3. Bản này là app cá nhân sideload, không phát hành App Store. Nếu phát hành rộng, phải
cung cấp mã nguồn tương ứng theo GPLv3 (mã nguồn iSH lấy bằng `scripts/fetch_ish.sh`, commit neo ghi
trong `Vendor/README.md`).

No third-party client secret is committed to this repository.
