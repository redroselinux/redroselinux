# This is the worst Makefile I ever wrote.
# Please wait the tiny bit of time before I make a proper builder like archiso.

REDROSE_VERSION = 0.8

ROOTFS_DIR = rootfs
FS_DIR = filesystem
INITRAMFS_DIR = initramfs
OUTPUT_DIR := .
DIST_DIR := $(OUTPUT_DIR)/dist
ROOTFS_FS_DIR = $(ROOTFS_DIR)/$(FS_DIR)

GZIP_PATH := gzip
GZIP_PLAIN_COMMAND := $(word 1,$(GZIP_PATH))
CC := gcc
CCFLAGS := -std=c23 -O3 -Wall -Wextra -Werror

INITRAMFS_CPIO := $(OUTPUT_DIR)/initramfs.cpio
INITRAMFS_GZ := $(OUTPUT_DIR)/initramfs.cpio.gz
ISO := $(DIST_DIR)/redrose_linux.iso
ROOTFS := $(DIST_DIR)/rootfs.tar.zst
QCOW2_IMG := redrose_linux.qcow2

FEDORA := $(shell grep -q 'ID=fedora' /etc/os-release 2>/dev/null && echo 1 || echo 0)

GRUB := $(shell command -v grub2-mkrescue >/dev/null 2>&1 && echo grub2-mkrescue || echo grub-mkrescue)

DOCKER_PRE_CMD :=

all: dep clean installer install-packages squash-root initramfs iso vm
no-vm: dep clean installer squash-root initramfs iso
docker: dep clean installer install-packages squash-root docker-image

help:
	@echo "=> Run 'make' to compile"

dep:
	@rm -rf $(ROOTFS_FS_DIR)
	@mkdir -p $(ROOTFS_FS_DIR)
	@mkdir -p $(DIST_DIR)
	@mkdir -p strap_packages
	@echo "=> Creating rootfs package..."
	@mkdir -p strap_packages/rootfs
	@test -f $(ROOTFS_DIR)/base-fs/etc/shadow && chmod 600 $(ROOTFS_DIR)/base-fs/etc/shadow || true
	@tar -C $(ROOTFS_DIR) -I zstd -cf strap_packages/rootfs/$(REDROSE_VERSION).car.tar.zst base-fs
	@sha256sum strap_packages/rootfs/$(REDROSE_VERSION).car.tar.zst
	@cp strap_packages/rootfs/$(REDROSE_VERSION).car.tar.zst $(DIST_DIR)/rootfs.car.tar.zst
	@mkdir -p $(ROOTFS_FS_DIR)/lib64
	@mkdir -p $(ROOTFS_FS_DIR)/lib
	@mkdir -p $(ROOTFS_FS_DIR)/etc
	@mkdir -p $(ROOTFS_FS_DIR)/etc/car
	@mkdir -p $(ROOTFS_FS_DIR)/var/cache
	@mkdir -p $(ROOTFS_FS_DIR)/usr/
	@mkdir -p $(ROOTFS_FS_DIR)/usr/lib
	@mkdir -p $(ROOTFS_FS_DIR)/usr/lib/grub
	@echo "=> Checking dependencies..."
	@if [ "$(FEDORA)" = "1" ]; then \
		cmd_list="grub2-mkrescue wget curl bash $(GZIP_PLAIN_COMMAND) $(CC) car qemu-img qemu-system-x86_64 python3 cpio fakeroot xorriso file"; \
	else \
		cmd_list="grub-mkrescue wget curl bash $(GZIP_PLAIN_COMMAND) $(CC) car qemu-img qemu-system-x86_64 python3 cpio fakeroot xorriso"; \
	fi; \
	for cmd in $$cmd_list; do \
		if command -v $$cmd >/dev/null 2>&1; then \
			echo "  => Found $$cmd"; \
		else \
			if [ "$(FEDORA)" = "1" ]; then \
				echo "  => Missing $$cmd, installing..."; \
				sudo dnf install -y $$cmd || exit 1; \
			else \
				echo "  => Missing $$cmd"; \
				exit 1; \
			fi; \
		fi; \
	done
	@echo ""

initramfs: dep squash-root
	@echo "==> Building initramfs..."
	@mkdir -p $(INITRAMFS_DIR)/proc $(INITRAMFS_DIR)/sys $(INITRAMFS_DIR)/mnt
	@test -f $(INITRAMFS_DIR)/bin/sgdisk || ( \
		echo "  -> $(INITRAMFS_DIR)/bin/sgdisk" && \
		curl -s -L -o $(INITRAMFS_DIR)/bin/sgdisk https://github.com/redroselinux/car-coreutils-repo/raw/refs/heads/main/sgdisk-static-bin && \
		chmod +x $(INITRAMFS_DIR)/bin/sgdisk \
	)
	@test -f $(INITRAMFS_DIR)/bin/mkfs.vfat || ( \
		echo "  -> $(INITRAMFS_DIR)/bin/mkfs.vfat" && \
		curl -s -L -o $(INITRAMFS_DIR)/bin/mkfs.vfat https://github.com/redroselinux/car-coreutils-repo/raw/refs/heads/main/mkfs.fat && \
		chmod +x $(INITRAMFS_DIR)/bin/mkfs.vfat \
	)
	@chmod +x $(INITRAMFS_DIR)/bin/init
	@ln -sf bin/init $(INITRAMFS_DIR)/init
	@chmod +x $(INITRAMFS_DIR)/bin/*
	@chmod +x $(ROOTFS_FS_DIR)/bin/*
	@chmod +x $(ROOTFS_FS_DIR)/bin/sh
	@test -f $(ROOTFS_FS_DIR)/bin/adduser && chmod +x $(ROOTFS_FS_DIR)/bin/adduser || true
	@chmod +x $(INITRAMFS_DIR)/init
	@cd $(INITRAMFS_DIR) && find . -print0 | cpio --null -o -H newc > ../$(INITRAMFS_CPIO)
	@gzip -f $(INITRAMFS_CPIO)
	@echo "  -> $(INITRAMFS_GZ)"

install-packages: dep
	@echo "==> Installing packages..."
	car repo pick --never-interact --root rootfs/filesystem \
		repo listup --root rootfs/filesystem \
		install --local strap_packages/rootfs/$(REDROSE_VERSION).car.tar.zst \
		install acl attr brotli bzip2 ca-certificates curl cryptsetup cyrus-sasl dbus e2fsprogs \
		expat fastfetch file gcc-libs glib glibc grep groff grub ireallyloverunit iwd \
		json-c kbd kmod less libbsd libcap libffi libgcrypt libpsl libslang libidn libidn2 \
		libunistring libmd libxcrypt libseccomp linux-stable lvm2 lz4 nano ncurses sqlite3 \
		news-reader newt nss nspr nullinitrd nghttp2 mkfstab openldap openssl pcre2 readline \
		runit sed tar terminus-font wireless-regdb wget2 util-linux-libs-only xz zlib zstd \
		libb2 libarchive openssl-4-base-libs-only libxml2 \
		--root rootfs/filesystem --cache-dir strap_packages
	car repo pick --never-interact repo listup --root filesystem \
		install linux-stable --cache-dir strap_packages
	car repo pick --never-interact --root initramfs repo listup \
		install installer.static-e2fsprogs --root initramfs --cache-dir strap_packages
	sed -i 's/^hosts:.*/hosts: files dns/' rootfs/filesystem/etc/nsswitch.conf
	wget https://github.com/redroselinux/car3-pkgs/raw/refs/heads/main/4.0-packages/coreutils.car.tar.zst \
		-O $(ROOTFS_FS_DIR)/coreutils.car.tar.zst
	wget https://github.com/redroselinux/car3-pkgs/raw/refs/heads/main/4.0-packages/findutils.car.tar.zst \
		-O $(ROOTFS_FS_DIR)/findutils.car.tar.zst
	wget https://github.com/redroselinux/car3-pkgs/raw/refs/heads/main/4.0-packages/uu-coreutils.car.tar.zst \
		-O $(ROOTFS_FS_DIR)/uu-coreutils.car.tar.zst
	wget https://github.com/redroselinux/car3-pkgs/raw/refs/heads/main/4.0-packages/uu-findutils.car.tar.zst \
		-O $(ROOTFS_FS_DIR)/uu-findutils.car.tar.zst
	@echo "  -> $(ROOTFS_FS_DIR)/etc/repro.car"

squash-root: dep
	@echo "=> Merging /usr paths"
	@mkdir -p $(ROOTFS_FS_DIR)/usr/bin $(ROOTFS_FS_DIR)/usr/sbin $(ROOTFS_FS_DIR)/usr/lib $(ROOTFS_FS_DIR)/usr/lib64
	@echo "  ==> Copying /bin"
	@shopt -s dotglob && [ -d $(ROOTFS_FS_DIR)/bin ]   && cp -a -n $(ROOTFS_FS_DIR)/bin/* $(ROOTFS_FS_DIR)/usr/bin/ >/dev/null 2>&1 || true
	@echo "  ==> Copying /sbin"
	@shopt -s dotglob && [ -d $(ROOTFS_FS_DIR)/sbin ]  && cp -a -n $(ROOTFS_FS_DIR)/sbin/* $(ROOTFS_FS_DIR)/usr/sbin/ >/dev/null 2>&1 || true
	@echo "  ==> Copying /lib"
	@shopt -s dotglob && [ -d $(ROOTFS_FS_DIR)/lib ]   && cp -a $(ROOTFS_FS_DIR)/lib/* $(ROOTFS_FS_DIR)/usr/lib/ >/dev/null 2>&1 || true
	@echo "  ==> Copying /lib64"
	@shopt -s dotglob && [ -d $(ROOTFS_FS_DIR)/lib64 ] && cp -a $(ROOTFS_FS_DIR)/lib64/* $(ROOTFS_FS_DIR)/usr/lib64/ >/dev/null 2>&1 || true
	@echo "  ==> Copying /usr/etc"
	@# in this case the /usr path is the symlink
	@[ -d $(ROOTFS_FS_DIR)/etc ] && cp -a $(ROOTFS_FS_DIR)/usr/etc/* $(ROOTFS_FS_DIR)/etc/ >/dev/null 2>&1 || true
	@echo "  ==> Removing original / paths"
	@rm -rf $(ROOTFS_FS_DIR)/bin $(ROOTFS_FS_DIR)/sbin $(ROOTFS_FS_DIR)/lib $(ROOTFS_FS_DIR)/lib64 $(ROOTFS_FS_DIR)/usr/etc
	@echo "  ==> Symlinking new /usr paths"
	@ln -s usr/bin   $(ROOTFS_FS_DIR)/bin
	@ln -s usr/sbin  $(ROOTFS_FS_DIR)/sbin
	@ln -s usr/lib   $(ROOTFS_FS_DIR)/lib
	@ln -s usr/lib64 $(ROOTFS_FS_DIR)/lib64
	@ln -s ../etc $(ROOTFS_FS_DIR)/usr/etc
	@echo "=> Installing car"
	@cp /usr/bin/car $(ROOTFS_FS_DIR)/bin/car
	@mkdir -p $(ROOTFS_FS_DIR)/lib64
	@mkdir -p $(ROOTFS_FS_DIR)/lib
	@mkdir -p $(ROOTFS_FS_DIR)/usr/
	@mkdir -p $(ROOTFS_FS_DIR)/usr/lib
	@mkdir -p $(ROOTFS_FS_DIR)/usr/lib/grub
	@echo "=> Adding libcrypt.so.2 compat soname"
	@test -f $(ROOTFS_FS_DIR)/usr/lib/libcrypt.so.1 && ln -sf libcrypt.so.1 $(ROOTFS_FS_DIR)/usr/lib/libcrypt.so.2 || true
	@echo "=> Running ldconfig"
	@ldconfig -r rootfs/filesystem
	@echo "=> Fetching RepoMirrors"
	@curl --progress-bar -Lo $(ROOTFS_FS_DIR)/car_repos.json https://github.com/redroselinux/car3-pkgs/raw/refs/heads/main/repos.json
	@echo "=> Creating /var/cache"
	@mkdir -p $(ROOTFS_FS_DIR)/var/cache
	@echo "=> Installing redrose-known-issues"
	@cp src/known-issues-reader/main.sh $(ROOTFS_FS_DIR)/usr/bin/redrose-known-issues
	@chmod +x $(ROOTFS_FS_DIR)/usr/bin/redrose-known-issues
	@echo "=> Creating rootfs tgz..."
	@echo "  ==> Creating uncompressed rootfs.tar"
	@fakeroot tar -cpf $(INITRAMFS_DIR)/rootfs.tar -C $(ROOTFS_DIR) $(FS_DIR)
	@echo "  ==> Compressing rootfs.tar"
	@$(GZIP_PATH) -f $(INITRAMFS_DIR)/rootfs.tar
	@rm -f $(INITRAMFS_DIR)/rootfs.tar
	@echo "  -> $(INITRAMFS_DIR)/rootfs.tar.gz"

docker-image: install-packages squash-root
	@echo "=> Building docker image..."
	@$(DOCKER_PRE_CMD) docker build -t redrose-linux -f Dockerfile .
	@echo "=> Running Image"
	@$(DOCKER_PRE_CMD) docker run --rm -it redrose-linux /bin/sh

iso: squash-root initramfs
	@echo "=> Building ISO..."
	@echo "  ==> Copying initramfs"
	@cp $(INITRAMFS_GZ) $(FS_DIR)/boot/
	@echo "  ==> Creating ISO with grub-mkrescue"
	@$(GRUB) -o $(ISO) $(FS_DIR) --xorriso /usr/bin/xorriso >/dev/null
	@echo "  -> $(ISO)"

installer: dep
	@$(CC) src/installer/*.c $(CCFLAGS) -o $(INITRAMFS_DIR)/bin/install -static 2>&1
	@echo "  -> $(INITRAMFS_DIR)/bin/install"

run-installer:
	@echo "=> Running installer..."
	$(INITRAMFS_DIR)/bin/install

# an ancient piece of old redrose shit
clean:
	@echo "=> Cleaning..."
	@rm -f $(ROOTFS_FS_DIR)/etc/repro.car
	@rm -f $(INITRAMFS_CPIO) $(INITRAMFS_GZ) $(ISO)
	@rm -f $(INITRAMFS_DIR)/bin/install $(FS_DIR)/boot/initramfs.cpio.gz $(FS_DIR)/boot/vmlinuz-* $(QCOW2_IMG)
	@rm -f $(ROOTFS_FS_DIR)/boot/initramfs_rootfs.cpio.gz $(ROOTFS_FS_DIR)/boot/vmlinuz-*
	@rm -f initramfs_rootfs.cpio.gz initramfs_rootfs.cpio $(INITRAMFS_DIR)/rootfs.sqsh.
	@echo "  => Done"

clean-downloads:
	@echo "=> Cleaning downloads..."
	@rm -f $(INITRAMFS_DIR)/bin/sgdisk

clean-all: clean clean-downloads
bare-build: installer squash-root initramfs iso
no-clean: installer squash-root initramfs iso vm
short-build: installer squash-root initramfs iso vm

installed-vm: $(QCOW2_IMG)
	@echo "=> Starting VM from disk..."
	@qemu-system-x86_64 -drive file=$(QCOW2_IMG),format=qcow2 -m 2048 -boot c -enable-kvm -smp $$(nproc) -display gtk

vm: $(ISO)
	@echo "  -> $(QCOW2_IMG)"
	@qemu-img create -f qcow2 $(QCOW2_IMG) 2G
	@echo "  => Starting VM from ISO..."
	@qemu-system-x86_64 -cdrom $(ISO) -drive file=$(QCOW2_IMG),format=qcow2 -m 2048 -boot d -enable-kvm -smp $$(nproc) -display gtk

.PHONY: all no-vm docker initramfs iso clean vms installer run-installer clean-downloads clean-all bare-build no-clean short-build vm help installed-vm squash-root dep install-packages docker-image
