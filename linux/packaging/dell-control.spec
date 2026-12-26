%global debug_package %{nil}

Name:           dell-control
Version:        %{app_version}
Release:        %{app_release}%{?dist}
Summary:        Dell laptop monitoring and fan control
License:        GPL-3.0-only
URL:            https://github.com/liuyishengalan/Neo-Dell-Control
ExclusiveArch:  x86_64 aarch64
Requires:       python3 python3-dbus python3-gobject-base polkit systemd
Requires:       qt6-qtbase-gui qt6-qtdeclarative qt6-qtwebengine
Requires(post): systemd
Requires(preun): systemd
Requires(postun): systemd

%description
Qt desktop, command line monitor and D-Bus fan service for Dell laptops.

%package dkms
Summary:        Dell LegacyDiags fan driver sources for DKMS
License:        GPL-2.0-only
Requires:       dkms
Requires(post): dkms
Requires(preun): dkms

%description dkms
Optional kernel module for manual fan control on compatible Dell laptops.

%install
mkdir -p %{buildroot}
cp -a %{stage}/app/usr %{buildroot}/
cp -a %{stage}/driver/usr %{buildroot}/

%post
systemd-sysusers dell-control.conf || :
systemctl daemon-reload || :

%preun
if [ "$1" -eq 0 ]; then
    systemctl disable --now dell-control.service || :
fi

%postun
systemctl daemon-reload || :

%post dkms
/usr/lib/dkms/common.postinst dell-control %{version} /usr/share/dell-control-dkms "" "$1"

%preun dkms
# An upgrade of just the packaging revision shares the same DKMS version.
if [ "$1" -eq 0 ] || [ "$(rpm -q --qf '%%{VERSION}\n' dell-control-dkms | grep -Fxc '%{version}')" -le 1 ]; then
    if [ -n "$(dkms status -m dell-control -v %{version})" ]; then
        dkms remove -m dell-control -v %{version} --all
    fi
fi

%files
/usr/bin/dell-control
/usr/bin/dell-control-gui
/usr/bin/dell-control-support
/usr/lib/dell-control/
/usr/lib/systemd/system/dell-control.service
/usr/lib/systemd/system/dell-control-nvpcf.service
/usr/lib/systemd/system/sysinit.target.wants/dell-control-nvpcf.service
/usr/lib/sysusers.d/dell-control.conf
/usr/share/applications/dell-control.desktop
/usr/share/dbus-1/system.d/org.dellcontrol.Fans.conf
/usr/share/icons/hicolor/*/apps/dell-control.png
/usr/share/polkit-1/actions/org.dellcontrol.manage.policy
/usr/share/polkit-1/rules.d/60-dell-control.rules
%license /usr/share/licenses/dell-control/LICENSE

%files dkms
/usr/src/dell-control-%{version}/
