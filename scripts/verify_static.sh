#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
swift_executable="${AGENTDECK_SWIFTC:-swiftc}"
swift_files=()
while IFS= read -r -d '' file; do swift_files+=("$file"); done < <(find Sources -name '*.swift' -print0)
"$swift_executable" -frontend -parse "${swift_files[@]}"
portable=(Sources/Services/{AgentStreaming,AgentTurnPolicy,DiagnosticsArchive,HTTPStaticRequest,MachOInspector,SecretRedactor,ShellSyntax,WorkspaceStore,WebPackageInstaller,WebSearchParser}.swift)
swift_flags=(-swift-version 5)
if [[ "$(uname -s)" == Darwin ]]; then
  portable+=(Sources/Services/{BoundedHTTP,SQLiteInspector}.swift)
elif [[ -n "${AGENTDECK_SQLITE_MODULE:-}" ]]; then
  portable+=(Sources/Services/SQLiteInspector.swift)
  swift_flags+=(-I "$AGENTDECK_SQLITE_MODULE" -L "$AGENTDECK_SQLITE_MODULE")
fi
"$swift_executable" "${swift_flags[@]}" -typecheck "${portable[@]}" Sources/Models/{AgentModels,SystemModels}.swift
printf 'Swift parser: %d files. Portable Foundation core typechecked.\n' "${#swift_files[@]}"

for script in scripts/*.sh; do bash -n "$script"; done
if command -v shellcheck >/dev/null; then shellcheck scripts/*.sh; fi
ruby -rpsych -e 'ARGV.each { |name| abort(name) unless Psych.safe_load(File.read(name), aliases: true).is_a?(Hash); puts "YAML: #{name}" }' \
  project.yml .github/workflows/build-ipa.yml
PYTHONDONTWRITEBYTECODE=1 python3 scripts/verify_static.py
PYTHONDONTWRITEBYTECODE=1 python3 scripts/check_strings.py --strict
if [[ "$(uname -s)" == Darwin ]]; then
  sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
  xcrun --sdk iphoneos clang -arch arm64 -isysroot "$sdk" -miphoneos-version-min=18.0 \
    -F "$PWD/Vendor/Python.xcframework/ios-arm64" -fobjc-arc -fsyntax-only -Werror Sources/Bridge/PythonBridge.m
  printf 'Objective-C: Apple iPhoneOS headers and embedded Python headers.\n'
elif [[ -n "${AGENTDECK_OBJC_CHECK:-}" ]]; then
  "$AGENTDECK_OBJC_CHECK"
  printf 'Objective-C: host Foundation/Python headers.\n'
else
  printf 'Objective-C iPhoneOS SDK check requires the macOS CI runner.\n'
fi

if [[ -d Vendor/Python.xcframework ]]; then
  python3 scripts/verify_bundle.py --vendor Vendor/Python.xcframework
fi

scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
"$swift_executable" "${swift_flags[@]}" "${portable[@]}" Sources/Models/{AgentModels,SystemModels}.swift \
  scripts/verify_protocols.swift -o "$scratch/verify_protocols"
"$scratch/verify_protocols"
