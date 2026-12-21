# arch-linux build tool. Run on the build host as root from /opt/arch-linux (this git repo).
# The repo holds everything we write; /srv/hardarch is the work area (sources, packages,
# images, logs) and is mounted as /build in the two podman containers (tools/containers.sh).
# `make sync` copies the repo into the work area; every build target syncs first.
# Long targets (kernel, selinux) are best started in tmux:  tmux new -s build 'make kernel'
SHELL   := /bin/bash
VARIANT ?= gcc
TOP     := /opt/arch-linux
WORK    := /srv/hardarch
B       := podman exec -u builder
BR      := podman exec
LOG     := $(WORK)/logs
NOW     := $(shell date -u +%Y%m%dT%H%M%SZ)
KPKG    := pkgbuilds/linux-hardened-custom
LPKG    := pkgbuilds/lkrg-linux-hardened-custom
CPKG    := pkgbuilds/hardarch-config

.PHONY: iso images help sync containers sources kconfig kernel hybrid lkrg config-pkg selinux pkgs repo rootfs testimg test sysimg systest status
.DEFAULT_GOAL := help

help: ## show targets
	@grep -hE '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  make %-12s %s\n",$$1,$$2}'
	@echo "  variables: VARIANT=gcc|clang (now: $(VARIANT))"

sync: ## copy repo files into the work area /srv/hardarch
	mkdir -p $(WORK)
	rsync -a --chown=1000:1000 kconfig conf packages $(WORK)/
	rsync -a --delete --chown=1000:1000 --exclude "*.pp" --exclude tmp/ overlay test selinux rootfs containers installer $(WORK)/
	rsync -a --chown=1000:1000 --exclude src/ --exclude pkg/ pkgbuilds/ $(WORK)/pkgbuilds/
	cp selinux/build_hardarch.sh $(WORK)/src/selinux/ 2>/dev/null || true

containers: ## create the build containers if missing
	tools/containers.sh

sources: sync ## fetch + PGP-verify linux-hardened sources (pristine tree for kconfig)
	$(B) hardarch-builder sh -c 'gpg --batch --quiet --import /build/$(KPKG)/keys/pgp/*.asc' 2>/dev/null
	$(B) -w /build/src/linux-hardened hardarch-builder makepkg -od --noconfirm > $(LOG)/kernel-fetch.log 2>&1

kconfig: sync ## generate kconfig/generated/final-$(VARIANT).config and verify every fragment value
	$(B) hardarch-builder /build/kconfig/apply.sh $(VARIANT)
	cp $(WORK)/kconfig/generated/final-$(VARIANT).config kconfig/generated/
	cp $(WORK)/kconfig/generated/final-$(VARIANT).config $(WORK)/$(KPKG)/config.x86_64
	$(B) -w /build/$(KPKG) hardarch-builder updpkgsums >/dev/null 2>&1

kernel: kconfig ## build the kernel package (VARIANT=gcc|clang)
	rm -rf $(WORK)/$(KPKG)/src $(WORK)/$(KPKG)/pkg
	$(B) hardarch-builder sh -c 'gpg --batch --quiet --import /build/$(KPKG)/keys/pgp/*.asc' 2>/dev/null
	$(B) -w /build/$(KPKG) -e MAKEFLAGS=-j10 $(if $(filter clang,$(VARIANT)),-e LLVM=1) hardarch-builder \
	  makepkg -s -f --noconfirm > $(LOG)/kernel-build-$(VARIANT).log 2>&1
	@tail -2 $(LOG)/kernel-build-$(VARIANT).log

hybrid: ## build the experimental hybrid kernel + LKRG into /srv/hardarch/pkgs/hybrid (kernel-hybrid/README.md)
	tools/hybrid-build.sh > $(LOG)/hybrid-build.log 2>&1 || { tail -30 $(LOG)/hybrid-build.log; exit 1; }
	@tail -4 $(LOG)/hybrid-build.log

lkrg: sync ## build LKRG against the kernel tree and sign it with that build's key
	$(B) -w /build/$(LPKG) -e MAKEFLAGS=-j10 $(if $(filter clang,$(VARIANT)),-e LLVM=1) hardarch-builder \
	  makepkg -f --noconfirm > $(LOG)/lkrg-build.log 2>&1
	@tail -1 $(LOG)/lkrg-build.log

config-pkg: sync ## package overlay/rootfs as hardarch-config (root-owned, explicit modes)
	$(B) -w /build/$(CPKG) hardarch-builder makepkg -f -d --noconfirm > $(LOG)/config-pkg.log 2>&1
	@tail -1 $(LOG)/config-pkg.log

selinux: sync ## build the SELinux userland + *-selinux core packages (hours)
	$(B) -w /build/src/selinux -e PATH=/usr/local/sbin:/usr/local/bin:/usr/bin:/usr/bin/site_perl:/usr/bin/vendor_perl:/usr/bin/core_perl \
	  hardarch-selinux ./build_hardarch.sh > $(LOG)/selinux-build.log 2>&1

repo: ## collect built packages into the work area repo/x86_64 (local pacman repo "hardarch")
	cd $(WORK) && mkdir -p repo/x86_64
	cd $(WORK) && cp -f pkgbuilds/*/*.pkg.tar.zst repo/x86_64/
	-cd $(WORK) && cp -f src/selinux/*/*.pkg.tar.zst repo/x86_64/ 2>/dev/null
	cd $(WORK) && rm -f repo/x86_64/hardarch.db* repo/x86_64/hardarch.files*
	$(BR) hardarch-builder bash -c 'cd /build/repo/x86_64 && repo-add -q hardarch.db.tar.zst *.pkg.tar.zst'
	@ls $(WORK)/repo/x86_64/*.pkg.tar.zst | wc -l | sed 's/^/packages: /'

pkgs: sync ## build the extra packages (aide, passwdqc, theme, hardened-malloc, tetragon, libvirt-selinux)
	for p in tetragon-bin hardened-malloc arc-gtk-theme passwdqc; do \
	  $(B) -w /build/pkgbuilds/$$p hardarch-builder makepkg -s -f --noconfirm > $(LOG)/pkg-$$p.log 2>&1 || exit 1; done
	for p in aide libvirt-selinux; do \
	  $(B) -w /build/pkgbuilds/$$p hardarch-selinux makepkg -s -f --noconfirm > $(LOG)/pkg-$$p.log 2>&1 || exit 1; done

images: sync ## build the sing-box (musl) and dnscrypt-proxy container images from verified releases
	$(BR) hardarch-builder /build/containers/build.sh

rootfs: sync repo ## build the system image work/rootfs.sfs (SELINUX=0 for a test without SELinux)
	$(BR) hardarch-builder /build/rootfs/build-rootfs.sh $(if $(filter 0,$(SELINUX)),--no-selinux)

testimg: sync repo ## build a raw test disk vm/test-$(VARIANT).img
	$(BR) hardarch-builder /build/test/mk-testimg.sh $(VARIANT)

test: ## boot vm/test-$(VARIANT).img in QEMU/KVM, save the selftest report under reports/
	$(WORK)/test/run-test.sh $(VARIANT)
	sed -n '/=====SELFTEST-BEGIN=====/,/=====SELFTEST-END=====/p' $(LOG)/qemu-$(VARIANT).log > reports/$(NOW)-$(VARIANT).txt
	@cat reports/$(NOW)-$(VARIANT).txt
	@grep -q '=====SELFTEST-END=====' reports/$(NOW)-$(VARIANT).txt || { echo 'TEST FAILED: no self-test report'; grep -aE 'CFI failure|Kernel panic|Oops|BUG:' $(LOG)/qemu-$(VARIANT).log | head; exit 1; }
	@echo "report: reports/$(NOW)-$(VARIANT).txt"

iso: sync ## build the installer ISO (iso/hardarch-*.iso) from work/rootfs.sfs and the repo
	$(BR) hardarch-builder /build/installer/build-iso.sh

sysimg: sync ## test disk from work/rootfs.sfs (MODE=permissive|enforcing), test user + autologin
	$(BR) hardarch-builder /build/test/mk-sysimg.sh $(or $(MODE),permissive)

systest: ## boot the test system to the desktop, save report + screenshot under reports/
	$(WORK)/test/run-sysimg.sh
	sed -n /=====SELFTEST-BEGIN=====/,/=====SELFTEST-END=====/p $(LOG)/sysimg-serial.log > reports/$(NOW)-sysimg-$(or $(MODE),permissive).txt
	-for f in $(LOG)/sysimg-screen-*.ppm; do cp $$f reports/$(NOW)-$$(basename $$f); done
	@wc -l reports/$(NOW)-sysimg-$(or $(MODE),permissive).txt

status: ## overview: git, containers, jobs, packages, reports
	@tools/status.sh

# archvm branch: its own targets
-include archvm.mk
