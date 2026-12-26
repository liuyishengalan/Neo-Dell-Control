#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../linux"
source ../.github/scripts/package-version.sh
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
out="$(cd .. && pwd)/dist"
mkdir -p "$out"

make test
cmake -S gui -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build --parallel 3
# Only the offline WebEngine fixture needs this inside CI containers.
if [[ ${GITHUB_ACTIONS:-} == true ]]; then export QTWEBENGINE_DISABLE_SANDBOX=1; fi
ctest --test-dir build -N | grep -F 'motion'
ctest --test-dir build --output-on-failure --no-tests=error
test -x build/dell-control-support
make DESTDIR="$stage/app" install
make DESTDIR="$stage/driver" install-dkms
test -x "$stage/app/usr/bin/dell-control-gui"
test -f "$stage/driver/usr/src/dell-control-$version/dell_fan.c"

case "$1" in
    deb13|ubuntu26.04)
        bash packaging/build-deb.sh "$stage" "$version" "$release.$1" "$out"
        arch=$(dpkg --print-architecture)
        app="$out/dell-control_${version}-$release.$1_$arch.deb"
        driver="$out/dell-control-dkms_${version}-$release.$1_$arch.deb"
        dpkg-deb -x "$app" "$stage/check"
        dpkg-deb -x "$driver" "$stage/check"
        apt-get -s install "$app" "$driver"
        ;;
    fc44)
        install -Dm644 ../LICENSE "$stage/app/usr/share/licenses/dell-control/LICENSE"
        rpmbuild -bb --define "_topdir $stage/rpm" --define "stage $stage" \
            --define "app_version $version" --define "app_release $release" packaging/dell-control.spec
        mkdir -p "$stage/check"
        arch=$(rpm --eval "%{_arch}")
        for name in dell-control dell-control-dkms; do
            file="$name-$version-$release.$1.$arch.rpm"
            cp "$stage/rpm/RPMS/$arch/$file" "$out/"
            [[ $(rpm -qp --qf '%{ARCH}' "$out/$file") == "$(uname -m)" ]]
            rpm -qpl "$out/$file"
            (cd "$stage/check" && rpm2cpio "$out/$file" | cpio -id --quiet)
        done
        dnf -y --setopt=tsflags=test install "$out"/*.rpm
        ;;
    *) exit 2 ;;
esac
test -x "$stage/check/usr/bin/dell-control-gui"
test -f "$stage/check/usr/lib/dell-control/dell_settings.py"
test -x "$stage/check/usr/bin/dell-control-support"
test -e "$stage/check/usr/lib/systemd/system/dell-control.service"
test -e "$stage/check/usr/lib/dell-control/dbd.py"
test -x "$stage/check/usr/lib/dell-control/dbd_boot.py"
test -e "$stage/check/usr/lib/systemd/system/sysinit.target.wants/dell-control-nvpcf.service"
test -e "$stage/check/usr/src/dell-control-$version/dell_nvpcf.c"
grep -Fx "PACKAGE_VERSION=\"$version\"" "$stage/check/usr/src/dell-control-$version/dkms.conf"
