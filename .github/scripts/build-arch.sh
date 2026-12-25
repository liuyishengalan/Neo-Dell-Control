#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../linux"

# Only modify the disposable CI checkout for version tags.
if [[ ${GITHUB_REF_TYPE:-} == tag ]]; then
    [[ $GITHUB_REF_NAME =~ ^v([0-9]+\.[0-9]+\.[0-9]+)$ ]]
    version=${BASH_REMATCH[1]}
    current=$(sed -n 's/^pkgver=//p' PKGBUILD)
    if [[ $current != "$version" ]]; then
        sed -i "s/^pkgver=.*/pkgver=$version/;s/^pkgrel=.*/pkgrel=1/" PKGBUILD
        sed -i "s/^PACKAGE_VERSION=.*/PACKAGE_VERSION=\"$version\"/" packaging/dkms.conf
        sed -i "s|dell-control-$current/|dell-control-$version/|g" Makefile
    fi
fi

make test
makepkg --noconfirm
# The offline WebEngine fixture runs in Docker without nested namespaces.
if [[ ${GITHUB_ACTIONS:-} == true ]]; then export QTWEBENGINE_DISABLE_SANDBOX=1; fi
ctest --test-dir build --output-on-failure --no-tests=error
version=$(sed -n 's/^pkgver=//p' PKGBUILD)
release=$(sed -n 's/^pkgrel=//p' PKGBUILD)
suffix="$version-$release-x86_64.pkg.tar.zst"
app="dell-control-$suffix"
driver="dell-control-dkms-$suffix"
bsdtar -tf "$app" > build/app-files
grep -Fx usr/bin/dell-control-gui build/app-files
grep -Fx usr/bin/dell-control-support build/app-files
module="usr/src/dell-control-$version"
bsdtar -xOf "$driver" "$module/dkms.conf" | grep -Fx "PACKAGE_VERSION=\"$version\""
bsdtar -tf "$driver" "$module/dell_fan.c"
mkdir -p ../dist
cp "$app" "$driver" ../dist/
