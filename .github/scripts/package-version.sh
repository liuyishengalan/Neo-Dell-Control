# Sourced from linux/ in a disposable packaging checkout.
if [[ ${GITHUB_REF_TYPE:-} == tag ]]; then
    [[ $GITHUB_REF_NAME =~ ^v([0-9]+\.[0-9]+\.[0-9]+)$ ]]
    version=${BASH_REMATCH[1]}
    current=$(sed -n 's/^pkgver=//p' PKGBUILD)
    if [[ $current != "$version" ]]; then
        sed -i "s/^pkgver=.*/pkgver=$version/;s/^pkgrel=.*/pkgrel=1/" PKGBUILD
        sed -i "s/^PACKAGE_VERSION=.*/PACKAGE_VERSION=\"$version\"/" packaging/dkms.conf
    fi
fi

version=$(sed -n 's/^pkgver=//p' PKGBUILD)
release=$(sed -n 's/^pkgrel=//p' PKGBUILD)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $release =~ ^[1-9][0-9]*$ ]]
grep -Fx "PACKAGE_VERSION=\"$version\"" packaging/dkms.conf >/dev/null
