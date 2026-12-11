# Third-party notices

AgentDeck bundles or links the following components. This release does **not**
include ios_system, libgit2, libssh2 or WASM runtimes.

| Component | Version | License | Use |
|---|---|---|---|
| CPython | 3.13 (PEP 730 iOS build) | PSF-2.0 | Embedded Python runtime, `Resources/pip.whl` |
| pip | 26.2.2 (wheel) | MIT | Installing pure-Python wheels |
| SwiftTerm | 1.99.5 | MIT | Terminal rendering |
| Runestone | 0.5.2 | MIT | Code editor |
| MarkdownUI | 2.4.1 | MIT | Assistant markdown |
| CA bundle | certifi-derived `cacert.pem` | MPL-2.0 | TLS trust for Python |

OAuth presets reproduce public client identifiers from open-source CLIs:

- `openai/codex` (Apache-2.0) — `codex-rs/login` OAuth flow.
- `google-gemini/gemini-cli` (Apache-2.0) — Code Assist installed-app OAuth flow.

No third-party client secret is committed to this repository.
