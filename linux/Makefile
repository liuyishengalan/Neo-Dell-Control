obj-m := dell_fan.o
obj-m += dell_nvpcf.o
KDIR ?= /lib/modules/$(shell uname -r)/build

.PHONY: all clean test
all:
	$(MAKE) -C $(KDIR) M=$(CURDIR) modules
clean:
	$(MAKE) -C $(KDIR) M=$(CURDIR) clean
test:
	python3 -m unittest -v

.PHONY: gui install install-dkms
gui:
	cmake -S gui -B build -DCMAKE_BUILD_TYPE=Release
	cmake --build build --parallel

install:
	python3 packaging/install_icons.py "$(DESTDIR)/usr/share/icons/hicolor"
	install -Dm755 build/dell-control-gui "$(DESTDIR)/usr/bin/dell-control-gui"
	if test -x build/dell-control-support; then install -Dm755 build/dell-control-support "$(DESTDIR)/usr/bin/dell-control-support"; fi
	install -Dm755 dell-control "$(DESTDIR)/usr/lib/dell-control/dell-control"
	ln -sfn ../lib/dell-control/dell-control "$(DESTDIR)/usr/bin/dell-control"
	install -m644 service.py client.py control.py dell_settings.py dbd.py "$(DESTDIR)/usr/lib/dell-control/"
	install -m755 dbd_boot.py "$(DESTDIR)/usr/lib/dell-control/"
	install -Dm644 packaging/dell-control.desktop "$(DESTDIR)/usr/share/applications/dell-control.desktop"
	install -Dm644 packaging/dell-control.service "$(DESTDIR)/usr/lib/systemd/system/dell-control.service"
	install -Dm644 packaging/dell-control-nvpcf.service "$(DESTDIR)/usr/lib/systemd/system/dell-control-nvpcf.service"
	install -d "$(DESTDIR)/usr/lib/systemd/system/sysinit.target.wants"
	ln -sfn ../dell-control-nvpcf.service "$(DESTDIR)/usr/lib/systemd/system/sysinit.target.wants/dell-control-nvpcf.service"
	install -Dm644 packaging/org.dellcontrol.Fans.conf "$(DESTDIR)/usr/share/dbus-1/system.d/org.dellcontrol.Fans.conf"
	install -Dm644 packaging/org.dellcontrol.manage.policy "$(DESTDIR)/usr/share/polkit-1/actions/org.dellcontrol.manage.policy"
	install -Dm644 packaging/60-dell-control.rules "$(DESTDIR)/usr/share/polkit-1/rules.d/60-dell-control.rules"
	install -Dm644 packaging/dell-control.conf "$(DESTDIR)/usr/lib/sysusers.d/dell-control.conf"

DKMS_VERSION = $(shell sed -n 's/^PACKAGE_VERSION="\(.*\)"/\1/p' packaging/dkms.conf)
install-dkms:
	test -n "$(DKMS_VERSION)"
	install -Dm644 packaging/dkms.conf "$(DESTDIR)/usr/src/dell-control-$(DKMS_VERSION)/dkms.conf"
	install -m644 Makefile dell_fan.c dell_nvpcf.c "$(DESTDIR)/usr/src/dell-control-$(DKMS_VERSION)/"
