#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../linux"

source ../.github/scripts/package-version.sh

make test
PKGEXT=.pkg.tar.zst makepkg --noconfirm
# The offline WebEngine fixture runs in Docker without nested namespaces.
if [[ ${GITHUB_ACTIONS:-} == true ]]; then export QTWEBENGINE_DISABLE_SANDBOX=1; fi
ctest --test-dir build --output-on-failure --no-tests=error
suffix="$version-$release-$(uname -m).pkg.tar.zst"
app="dell-control-$suffix"
driver="dell-control-dkms-$suffix"
bsdtar -tf "$app" > build/app-files
grep -Fx usr/bin/dell-control-gui build/app-files
grep -Fx usr/lib/dell-control/dell_settings.py build/app-files
grep -Fx usr/lib/dell-control/dbd.py build/app-files
grep -Fx usr/lib/dell-control/dbd_boot.py build/app-files
grep -Fx usr/lib/systemd/system/dell-control-nvpcf.service build/app-files
grep -Fx usr/lib/systemd/system/sysinit.target.wants/dell-control-nvpcf.service build/app-files
grep -Fx usr/bin/dell-control-support build/app-files
module="usr/src/dell-control-$version"
bsdtar -xOf "$driver" "$module/dkms.conf" | grep -Fx "PACKAGE_VERSION=\"$version\""
bsdtar -tf "$driver" "$module/dell_fan.c"
bsdtar -tf "$driver" "$module/dell_nvpcf.c"
mkdir -p ../dist
cp "$app" "$driver" ../dist/
