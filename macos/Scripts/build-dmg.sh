#!/bin/bash
# Usage: bash macos/Scripts/build-dmg.sh path/to/CatViewer.app path/to/output.dmg
set -euo pipefail

fail() { printf '%s\n' "$*" >&2; exit 1; }
[[ $# -eq 2 && $2 == *.dmg ]] || fail "Usage: $0 path/to/CatViewer.app path/to/output.dmg"
app=$(cd "$1" && pwd -P)
dest_dir=$(cd "$(dirname "$2")" && pwd -P)
dest="$dest_dir/$(basename "$2")"
[[ "$dest" != "$app/"* ]] || fail "Write the disk image outside the app"
scripts=$(cd "$(dirname "$0")" && pwd -P)
[[ ! -e "$dest" && ! -L "$dest" ]] || fail "Output already exists: $dest"

plist="$app/Contents/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw "$plist")
minimum=$(plutil -extract LSMinimumSystemVersion raw "$plist")
[[ $(plutil -extract CFBundleIdentifier raw "$plist") == org.ehviewer.macos ]] || fail "Expected CatViewer.app"
codesign --verify --deep --strict "$app"

work=$(mktemp -d "$dest_dir/.catviewer-dmg.XXXXXX")
raw="$work/writable.dmg"
image="$work/package.dmg"
mountpoint="$work/disk"
modern=false
if diskutil image create blank --help 2>&1 | grep 'volumeName' >/dev/null; then modern=true; fi

unmount() {
    if $modern; then diskutil eject "$mountpoint" >/dev/null
    else hdiutil detach -quiet "$mountpoint"; fi
}

cleanup() {
    if mount | grep -F " on $mountpoint (" >/dev/null; then unmount || return; fi
    rm -f "$raw" "$image" "$work/guide" "$work/layout"
    rmdir "$mountpoint" 2>/dev/null || true
    rmdir "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Creating directly from a folder on macOS 27 drops Finder's layout.
# Populate a temporary, private volume without opening a Finder window.
size_mb=$(( $(du -skA "$app" | cut -f1) / 1024 + 128 ))
if $modern; then
    diskutil image create blank --size "$((size_mb * 1048576))" --fs APFS --volumeName "CatViewer $version" "$raw"
    diskutil image attach --nobrowse --mountPoint "$mountpoint" "$raw" >/dev/null
else
    hdiutil create -quiet -size "${size_mb}m" -fs APFS -volname "CatViewer $version" "$raw"
    hdiutil attach -quiet -nobrowse -mountpoint "$mountpoint" "$raw"
fi

ditto "$app" "$mountpoint/CatViewer.app"
ln -s /Applications "$mountpoint/Applications"
cp "$app/Contents/Resources/CatViewer.icns" "$mountpoint/.VolumeIcon.icns"
SetFile -a C "$mountpoint"
guide='安装与首次打开.txt'
cat > "$work/guide" <<EOF
CatViewer $version    ·    macOS $minimum 或更高版本

安装或更新

1. 如果 CatViewer 正在运行，请按 ⌘Q 退出。
2. 把 CatViewer 拖到旁边的「应用程序」文件夹。更新时选择「替换」。
3. 等待复制完成，推出安装磁盘，然后从「应用程序」打开 CatViewer。

如果桌面由 iCloud 同步，请将应用本体留在「应用程序」，在桌面放置替身。
后续更新可从 CatViewer 菜单选择「检查更新」。确认安装后，应用会自动替换并重新启动。

首次打开

此版本使用本地签名，未经 Apple 公证。若 macOS 提示无法验证开发者，
请先核对下载来源和发布页的校验值。只有确认来源可信且文件完整后，
才可前往「系统设置」→「隐私与安全性」，找到 CatViewer 并点「仍要打开」。

若系统报告文件已损坏、包含恶意软件或会损害电脑，请停止安装。
EOF

# Static Finder icon-view metadata (ds_store 1.3.1), not an executable.
# 560×334, system background, 84 pt icons. App (144,84), Applications
# (416,84), guide (280,232). Keep these filenames in sync with the layout.
base64 -D < "$scripts/finder-layout.b64" | gzip -dc > "$work/layout"
cp "$work/guide" "$mountpoint/$guide"
cp "$work/layout" "$mountpoint/.DS_Store"
unmount

if $modern; then
    diskutil image create from --format UDZO "$raw" "$image"
else
    hdiutil convert -quiet -format UDZO -o "$image" "$raw"
fi

hdiutil verify -quiet "$image"
if $modern; then
    diskutil image attach --readOnly --nobrowse --mountPoint "$mountpoint" "$image" >/dev/null
else
    hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mountpoint" "$image"
fi
codesign --verify --deep --strict "$mountpoint/CatViewer.app"
diff -rq --no-dereference "$app" "$mountpoint/CatViewer.app"
[[ $(readlink "$mountpoint/Applications") == /Applications ]] || fail "Invalid Applications shortcut"
cmp "$work/guide" "$mountpoint/$guide"
cmp "$work/layout" "$mountpoint/.DS_Store"
unmount

mv -n "$image" "$dest"
[[ ! -e "$image" ]] || fail "Could not write $dest"
shasum -a 256 "$dest"
