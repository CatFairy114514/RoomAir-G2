#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 022
output="${ROOMAIR_OUTPUT_DIR:-dist}"
mkdir -p "$output" .build
stage="$(mktemp -d "$output/.roomair.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/室内空气.app"
mkdir -p "$stage/RoomAir.iconset" "$app/Contents/MacOS" "$app/Contents/Resources"
for arch in arm64 x86_64; do
    flags=(--build-system native -c release --triple "$arch-apple-macosx14.0" --scratch-path ".build/universal-$arch")
    swift build "${flags[@]}" --product RoomAir -Xswiftc -gnone \
      -Xswiftc -file-prefix-map -Xswiftc "$PWD=." \
      -Xswiftc -debug-prefix-map -Xswiftc "$PWD=."
    bin="$(swift build "${flags[@]}" --show-bin-path)"
    cp "$bin/RoomAir" "$stage/$arch"
    # SwiftPM can embed the build machine's toolchain in LC_RPATH even
    # though the application uses the Swift runtime provided by macOS.
    while IFS= read -r search_path; do
        case "$search_path" in
            /usr/lib/swift|@loader_path|@executable_path/Frameworks) ;;
            *) install_name_tool -delete_rpath "$search_path" "$stage/$arch" ;;
        esac
    done < <(otool -l "$stage/$arch" | awk '
        $1=="cmd" {rpath=($2=="LC_RPATH")}
        rpath && $1=="path" {sub(/^ *path /,""); sub(/ \(offset [0-9]+\)$/,""); print; rpath=0}')
    strip -x "$stage/$arch"
done
swift Scripts/Icon.swift "$stage/RoomAir.iconset" "$app/Contents/Resources"
iconutil --convert icns --output "$app/Contents/Resources/RoomAir.icns" "$stage/RoomAir.iconset"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
lipo -create "$stage/arm64" "$stage/x86_64" -output "$app/Contents/MacOS/RoomAir"
chmod 755 "$app/Contents/MacOS/RoomAir"
for arch in arm64 x86_64; do
    lipo "$app/Contents/MacOS/RoomAir" -verify_arch "$arch"
done
chmod 755 "$app" "$app/Contents" "$app/Contents/MacOS" "$app/Contents/Resources"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict "$app"
if [[ -e "$output/室内空气.app" ]]; then
    echo "输出目录已存在应用。请用 ROOMAIR_OUTPUT_DIR 指定空目录。" >&2
    exit 1
fi
mv "$app" "$output/"
printf '构建完成 %s\n' "$output/室内空气.app"
