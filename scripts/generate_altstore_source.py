#!/usr/bin/env python3
"""Generate an AltStore / SideStore / Feather / ESign compatible source.json."""

import argparse
import datetime
import json
from pathlib import Path


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", required=True, help="GitHub owner/repo")
    parser.add_argument("--tag", required=True, help="Release tag, e.g. v0.0.1")
    parser.add_argument("--version", required=True, help="App version, e.g. 0.0.1")
    parser.add_argument("--bundle-id", required=True, help="CFBundleIdentifier")
    parser.add_argument("--ipa-path", required=True, help="Path to packaged .ipa")
    parser.add_argument("--notes", default="AgentDeck iOS update", help="Changelog")
    parser.add_argument("--out", required=True, help="Output source.json path")
    args = parser.parse_args()

    ipa = Path(args.ipa_path)
    size = ipa.stat().st_size
    today = datetime.date.today().isoformat()
    download_url = f"https://github.com/{args.repo}/releases/download/{args.tag}/{ipa.name}"
    icon_url = f"https://raw.githubusercontent.com/{args.repo}/main/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png"

    source = {
        "name": "AgentDeck iOS Source",
        "identifier": f"{args.bundle_id}.source",
        "subtitle": "Termux-style Python 3.13, Codex/AGY AI CLI, Web/Audio Studio & Blackout Cam",
        "apps": [
            {
                "name": "AgentDeck",
                "bundleIdentifier": args.bundle_id,
                "developerName": "Astrix",
                "subtitle": "Python 3.13 + Codex/AGY + Web/Audio Studio + Filza Lab + Blackout Cam",
                "localizedDescription": (
                    "Modular iOS developer workstation: embedded CPython 3.13 + pip, "
                    "Codex (ChatGPT) & AGY (Gemini) multimodal AI CLIs, HTML/CSS/JS Web Studio, "
                    "background Audio Studio + Speech STT, Filza Hex/Plist/SQLite/QuickLook Lab, "
                    "Vision OCR, Net/Crypto Lab, and OLED Blackout Cam."
                ),
                "iconURL": icon_url,
                "tintColor": "34D399",
                "downloadURL": download_url,
                "version": args.version,
                "versionDate": today,
                "versionDescription": args.notes,
                "size": size,
                "versions": [
                    {
                        "version": args.version,
                        "date": today,
                        "localizedDescription": args.notes,
                        "downloadURL": download_url,
                        "size": size,
                        "minOSVersion": "18.0",
                    }
                ],
            }
        ],
        "news": [],
    }

    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(source, indent=2) + "\n", encoding="utf-8")
    print(f"Wrote {out} ({size} bytes IPA -> {download_url})")


if __name__ == "__main__":
    main()
