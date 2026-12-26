#!/usr/bin/env bash
# Run in linux/ after staging both payloads with make install and install-dkms.
set -euo pipefail
stage=$1
version=$2
revision=$3
out=$4
arch=$(dpkg --print-architecture)
[[ $arch == amd64 || $arch == arm64 ]]
app="$stage/app"
driver="$stage/driver"
install -d "$app/DEBIAN" "$driver/DEBIAN" "$stage/debian"
install -Dm644 ../LICENSE "$app/usr/share/doc/dell-control/copyright"
strip --strip-unneeded "$app"/usr/bin/dell-control-{gui,support}
# Resolve the actual ABI requirements against this distribution's packages.
cat > "$stage/debian/control" <<EOF
Source: dell-control
Maintainer: Yisheng Liu <liuyishengalan@users.noreply.github.com>

Package: dell-control
Architecture: $arch
Description: Dell laptop monitoring and fan control
EOF
libs=$(cd "$stage" && dpkg-shlibdeps -O app/usr/bin/dell-control-{gui,support})
[[ $libs == shlibs:Depends=* ]]
cat > "$app/DEBIAN/control" <<EOF
Package: dell-control
Version: $version-$revision
Architecture: $arch
Section: utils
Priority: optional
Maintainer: Yisheng Liu <liuyishengalan@users.noreply.github.com>
Homepage: https://github.com/liuyishengalan/Neo-Dell-Control
Depends: ${libs#shlibs:Depends=}, python3, python3-dbus, python3-gi, polkitd, systemd, qt6-qpa-plugins, qml6-module-qtcore, qml6-module-qtqml-workerscript, qml6-module-qtquick, qml6-module-qtquick-window, qml6-module-qtquick-controls, qml6-module-qtquick-templates, qml6-module-qtquick-layouts, qml6-module-qtquick-shapes
Recommends: qt6-wayland, pkexec
Suggests: dell-control-dkms
Description: Dell laptop monitoring and fan control
 Qt desktop, command line monitor and D-Bus fan service for Dell laptops.
EOF
cat > "$driver/DEBIAN/control" <<EOF
Package: dell-control-dkms
Version: $version-$revision
Architecture: $arch
Section: kernel
Priority: optional
Maintainer: Yisheng Liu <liuyishengalan@users.noreply.github.com>
Depends: dkms (>= 3.0)
Description: Dell LegacyDiags fan driver sources for DKMS
 Optional kernel module for manual fan control on compatible Dell laptops.
EOF
cat > "$app/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = configure ]; then
    systemd-sysusers dell-control.conf
    if [ -d /run/systemd/system ]; then systemctl daemon-reload; fi
fi
EOF
cat > "$app/DEBIAN/prerm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = remove ]; then
    if [ -d /run/systemd/system ]; then systemctl stop dell-control.service; fi
    systemctl disable dell-control.service || true
fi
EOF
cat > "$app/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = remove ] && [ -d /run/systemd/system ]; then systemctl daemon-reload; fi
EOF
chmod 755 "$app/DEBIAN/postrm"
cat > "$driver/DEBIAN/postinst" <<EOF
#!/bin/sh
set -e
if [ "\$1" = configure ]; then
    /usr/lib/dkms/common.postinst dell-control $version /usr/share/dell-control-dkms "" "\$2"
fi
EOF
cat > "$driver/DEBIAN/prerm" <<EOF
#!/bin/sh
set -e
case "\$1" in
    remove|upgrade|deconfigure)
        if [ -n "\$(dkms status -m dell-control -v $version)" ]; then
            dkms remove -m dell-control -v $version --all
        fi ;;
esac
EOF
for tree in "$app" "$driver"; do
    for script in "$tree"/DEBIAN/{postinst,prerm}; do
        chmod 755 "$script"
        sh -n "$script"
    done
    dpkg-deb --root-owner-group --build "$tree" "$out/"
done
