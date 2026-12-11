#!/usr/bin/env bash
set -euo pipefail
xc="$PROJECT_DIR/Vendor/Python.xcframework"
app="$TARGET_BUILD_DIR/$WRAPPER_NAME"
frameworks="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
stdlib="$app/python-stdlib"
case "$PLATFORM_NAME" in
  iphoneos) slice=ios-arm64; supported_platform=iPhoneOS ;;
  iphonesimulator) slice=ios-arm64_x86_64-simulator; supported_platform=iPhoneSimulator ;;
  *) exit 1 ;;
esac

mkdir -p "$stdlib" "$frameworks"
# Remove generated modules dropped by a dependency or architecture change in an incremental build.
shopt -s nullglob
for marker in "$stdlib/lib-dynload/"*.fwork; do
  marker_file="${marker##*/}"
  module="${marker_file%%.*}"
  [[ "$module" =~ ^[A-Za-z0-9_]+$ ]] || continue
  target="$frameworks/$module.framework"
  if [[ -f "$target/$module.origin" ]] && [[ "$(cat "$target/$module.origin")" == "python-stdlib/lib-dynload/$marker_file" ]]; then
    rm -r -- "$target"
  fi
done
rsync -a --delete "$xc/lib/python3.13/" "$stdlib/"

# CPython test-only extension modules are shipped by the upstream archive but
# unused by the app. Remove their markers and any previously generated
# frameworks so the IPA does not carry test binaries (and stale incremental
# frameworks cannot survive).
forbidden_modules=(
  _testclinic_limited _testmultiphase _xxtestfuzz xxlimited xxlimited_35
  _testcapi _testbuffer _testinternalcapi _posixsubprocess
)
for module in "${forbidden_modules[@]}"; do
  rm -f -- "$stdlib/lib-dynload/$module.fwork" "$stdlib/lib-dynload/$module.so"
  rm -rf -- "$frameworks/$module.framework"
done

arch_list="${ARCHS:?Xcode did not supply ARCHS}"
read -r -a archs <<< "$arch_list"
first="${archs[0]:?Missing architecture}"
cp "$xc/$slice/lib-$first/python3.13/"_sysconfigdata*.py "$stdlib/"
for arch in "${archs[@]:1}"; do
  cp "$xc/$slice/lib-$arch/python3.13/"_sysconfigdata*.py "$stdlib/"
done

modules="$xc/$slice/lib-$first/python3.13/lib-dynload"
mkdir -p "$stdlib/lib-dynload"
originals=("$modules/"*.so)
(( ${#originals[@]} > 0 )) || { echo "No CPython extension modules in $modules" >&2; exit 1; }
for original in "${originals[@]}"; do
  file="${original##*/}"
  module="${file%%.*}"
  if [[ " ${forbidden_modules[*]} " == *" $module "* ]]; then
    continue
  fi
  framework="$frameworks/$module.framework"
  mkdir -p "$framework"
  binary="$framework/$module"
  inputs=()
  for arch in "${archs[@]}"; do inputs+=("$xc/$slice/lib-$arch/python3.13/lib-dynload/$file"); done
  if (( ${#inputs[@]} > 1 )); then
    xcrun lipo -create "${inputs[@]}" -output "$binary"
  else
    cp "$original" "$binary"
  fi
  cp "$xc/build/iOS-dylib-Info-template.plist" "$framework/Info.plist"
  /usr/bin/plutil -replace CFBundlePackageType -string FMWK "$framework/Info.plist"
  /usr/bin/plutil -replace CFBundleSupportedPlatforms -json "[\"$supported_platform\"]" "$framework/Info.plist"
  /usr/bin/plutil -replace CFBundleExecutable -string "$module" "$framework/Info.plist"
  safe_module="${module#_}"
  safe_module="${safe_module//_/-}"
  /usr/bin/plutil -replace CFBundleIdentifier -string "$PRODUCT_BUNDLE_IDENTIFIER.py-$safe_module" "$framework/Info.plist"
  if [[ -f "$modules/$module.xcprivacy" ]]; then
    cp "$modules/$module.xcprivacy" "$framework/PrivacyInfo.xcprivacy"
  fi
  printf 'Frameworks/%s.framework/%s\n' "$module" "$module" > "$stdlib/lib-dynload/${file%.so}.fwork"
  printf 'python-stdlib/lib-dynload/%s.fwork\n' "${file%.so}" > "$framework/$module.origin"
  if [[ "${CODE_SIGNING_ALLOWED:-YES}" != NO && -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]]; then
    /usr/bin/codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" --timestamp=none "$framework"
  fi
done
