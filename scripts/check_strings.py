#!/usr/bin/env python3
"""Report UI strings that are still English inside Sources/.

Usage:
  python3 scripts/check_strings.py            # report only (exit 0)
  python3 scripts/check_strings.py --strict   # exit 1 when a non-whitelisted string is found

The whitelist is intentionally about technical terms only (API, SSH, Python, Git,
JSON...). Vietnamese text is accepted because it contains non-ASCII characters.
"""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCES = ROOT / "Sources"

# Technical terms and product names that are allowed to stay in English.
WHITELIST = {
    "api", "apis", "ssh", "scp", "sftp", "python", "python3", "pip", "pypi", "git",
    "github", "js", "javascript", "node", "npm", "json", "yaml", "toml", "xml",
    "http", "https", "url", "urls", "uri", "sdk", "id", "ids", "uuid", "ui", "ux",
    "ipad", "iphone", "ios", "macos", "linux", "alpine", "debian", "ish", "qemu",
    "sqlite", "sql", "db", "plist", "jwt", "sha", "sha256", "base64", "hex", "regex",
    "websocket", "rest", "ocr", "ai", "cpu", "gpu", "ram", "mb", "gb", "kb", "ms",
    "fps", "pdf", "zip", "tar", "gz", "utf", "markdown", "keychain", "pc", "lan",
    "wifi", "wi", "fi", "vpn", "ipv4", "ipv6", "dns", "tls", "ssl", "ca", "devtools",
    "cyberchef", "tmux", "xcode", "swift", "swiftui", "coreml", "mach", "dylib",
    "elf", "wasm", "aac", "hevc", "mov", "jpeg", "png", "svg", "html", "css", "md",
    "crlf", "eof", "gzip", "gunzip", "tty", "pty", "stdin", "stdout", "stderr",
    "oauth", "pkce", "openai", "gemini", "codex", "agy", "chatgpt", "google",
    "apple", "ollama", "lm", "studio", "openrouter", "deepseek", "groq", "xai",
    "mistral", "anthropic", "claude", "token", "tokens", "key", "keys", "agent",
    "agents", "skill", "skills", "plugin", "plugins", "shell", "terminal", "log",
    "logs", "test", "tests", "selftest", "bridge", "router", "route", "routes",
    "file", "files", "workspace", "vault", "cache", "config", "env", "path",
    "urlsession", "urlerror", "rl", "mv", "cp", "rm", "ls", "cat", "grep", "sed",
    "awk", "tar", "curl", "zip", "unzip", "find", "df", "wc", "head", "tail",
    "chmod", "sudo", "apt", "apk", "pkg", "gcc", "htop", "vim", "nano", "jq",
    # Vietnamese written without tone marks, used in short labels.
    "sau", "xem", "soi", "nhanh", "web", "video", "sf", "mono", "select", "from",
    "table", "tables", "byte", "bytes",
}

# Strings that are code samples, not UI copy.
ALLOW_PATTERNS = [
    re.compile(r"^[^\sA-Za-z]*$"),                 # symbols only
    re.compile(r"https?://\S+$"),                  # URL
    re.compile(r"^[\w.+-]+@[\w.-]+$"),             # e-mail
    re.compile(r"^[A-Za-z0-9_./:%+-]+$"),          # path/identifier/single token
    re.compile(r"^[0-9\s.,:+-]+$"),                # numbers
]

UI_CALL = re.compile(
    r"\b(?:Text|Label|Button|Section|Toggle|Picker|SecureField|TextField|"
    r"navigationTitle|alert|confirmationDialog|ContentUnavailableView|"
    r"ShareLink|Menu|Link|ProgressView)\(\s*\"([^\"]{2,120})\""
)
STRING_LITERAL = re.compile(r'^\s*"([^"]{2,120})"\s*$')


def ascii_word_ok(word: str) -> bool:
    bare = word.strip(".,:;!?()[]{}\"'`").lower()
    if not bare:
        return True
    if bare in WHITELIST:
        return True
    if any(ch.isdigit() for ch in bare):
        return True
    if any(ch in bare for ch in "./:_@#%+=&|<>\\-"):
        return True
    return False


def is_english_ui(text: str) -> bool:
    if any(ord(ch) > 127 for ch in text):
        return False
    if "\\(" in text:  # interpolated value, not static copy
        return False
    if "yyyy" in text or "HH:mm" in text:  # date format pattern, not UI copy
        return False
    if not re.search(r"[A-Za-z]{3}", text):
        return False
    if any(p.match(text.strip()) for p in ALLOW_PATTERNS):
        return False
    words = [w for w in re.split(r"\s+", text) if re.search(r"[A-Za-z]{3}", w)]
    return any(not ascii_word_ok(w) for w in words)


def scan():
    hits = []
    for path in sorted(SOURCES.rglob("*.swift")):
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            for match in UI_CALL.finditer(line):
                text = match.group(1)
                if is_english_ui(text):
                    hits.append((path.relative_to(ROOT), number, text))
            literal = STRING_LITERAL.match(line)
            if literal and is_english_ui(literal.group(1)):
                hits.append((path.relative_to(ROOT), number, literal.group(1)))
    # De-duplicate exact (file, line, text).
    return sorted(set(hits), key=lambda item: (str(item[0]), item[1], item[2]))


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--strict", action="store_true", help="exit 1 when English UI strings are found")
    args = parser.parse_args()

    hits = scan()
    for path, number, text in hits:
        print(f"{path}:{number}: {text}")
    print(f"\n{len(hits)} chuỗi UI tiếng Anh còn lại trong Sources/.")
    if args.strict and hits:
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
