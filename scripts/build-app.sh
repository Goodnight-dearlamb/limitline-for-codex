#!/bin/zsh
set -euo pipefail

project_dir="${0:A:h:h}"
configuration="${1:-release}"
architecture="${2:-$(uname -m)}"
app_dir="$project_dir/dist/Limitline.app"
contents_dir="$app_dir/Contents"

cd "$project_dir"
export SWIFTPM_MODULECACHE_OVERRIDE="$project_dir/.build/ModuleCache"
export CLANG_MODULE_CACHE_PATH="$project_dir/.build/ModuleCache"

case "$architecture" in
    arm64) target_triple="arm64-apple-macosx13.0" ;;
    x86_64) target_triple="x86_64-apple-macosx13.0" ;;
    *)
        echo "Unsupported architecture: $architecture (expected arm64 or x86_64)" >&2
        exit 2
        ;;
esac

swift build --disable-sandbox -c "$configuration" --triple "$target_triple"
binary_dir="$(swift build --disable-sandbox -c "$configuration" --triple "$target_triple" --show-bin-path)"

mkdir -p "$contents_dir/MacOS" "$contents_dir/Resources"
install -m 755 "$binary_dir/CodexMeter" "$contents_dir/MacOS/CodexMeter"
install -m 644 "$project_dir/Resources/Info.plist" "$contents_dir/Info.plist"
install -m 644 "$project_dir/Resources/AppIcon.icns" "$contents_dir/Resources/AppIcon.icns"

codesign --force --deep --sign - "$app_dir"
echo "$app_dir ($architecture)"
