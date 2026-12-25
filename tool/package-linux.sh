#!/usr/bin/env bash
# Run from the project root after "flutter build linux --release".
set -euo pipefail
umask 022
bundle=build/linux/x64/release/bundle
pkg=dist/Dayloom-linux-amd64.deb
app_id=io.github.qianyuan1437.dayloom
version="$(awk '/^version:/ {print $2; exit}' pubspec.yaml | tr -d '\r')"
dpkg --validate-version "$version"
test "$(dpkg --print-architecture)" = amd64
test -x "$bundle/dayloom"
test -s "$bundle/lib/libapp.so"
test -s "$bundle/lib/libflutter_linux_gtk.so"
test -s "$bundle/data/icudtl.dat"
test -s assets/dayloom.png

root="$(mktemp -d)"
trap 'rm -rf -- "$root"' EXIT
chmod 755 "$root"
install -d "$root/DEBIAN" "$root/usr/lib/dayloom" "$root/usr/bin" \
  "$root/usr/share/applications"
cp -a "$bundle/." "$root/usr/lib/dayloom/"
ln -s ../lib/dayloom/dayloom "$root/usr/bin/dayloom"
install -Dm644 assets/dayloom.png "$root/usr/share/pixmaps/$app_id.png"
cat > "$root/usr/share/applications/$app_id.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Dayloom
Name[zh_CN]=日织 Dayloom
Comment=Plan your day and sync your schedule
Comment[zh_CN]=安排日程，记录进度并同步到其他设备
Exec=dayloom
Icon=$app_id
StartupWMClass=$app_id
Terminal=false
X-GNOME-UsesNotifications=true
Categories=Office;Calendar;GTK;
Keywords=Planner;Calendar;Tasks;
Keywords[zh_CN]=日程;日历;计划;待办;
EOF
cat > "$root/DEBIAN/control" <<EOF
Package: dayloom
Version: $version
Section: utils
Priority: optional
Architecture: amd64
Maintainer: QianYuan1437 <91074959+QianYuan1437@users.noreply.github.com>
Homepage: https://github.com/QianYuan1437/Dayloom
Installed-Size: $(du -sk "$root/usr" | cut -f1)
Depends: libc6 (>= 2.38), libgtk-3-0t64, libstdc++6, libsecret-1-0, libcanberra0, sound-theme-freedesktop, libayatana-appindicator3-1, libglib2.0-bin, libgl1, libegl1, ca-certificates, libgstreamer1.0-0, gstreamer1.0-plugins-base, gstreamer1.0-plugins-good
Recommends: libcanberra-pulse, gnome-keyring, fonts-noto-cjk
Description: Dayloom personal schedule planner
 Manage local calendar entries with optional Alibaba Cloud OSS sync.
EOF
mkdir -p dist
dpkg-deb --root-owner-group --build "$root" "$pkg"
test "$(dpkg-deb -f "$pkg" Version)" = "$version"
test -x "$root/usr/bin/dayloom"
