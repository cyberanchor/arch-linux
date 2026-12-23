# archvm targets (docs/archvm/PLAN.md), included by the Makefile with one line so that merges of main stay clean.
# Run from the archvm worktree (/opt/arch-linux-wt/archvm on the build server): `sync-archvm` copies THIS worktree's files into the
# work area, never the whole tree of `make sync` (that one deletes test/, selinux/, overlay/, ... in /srv/hardarch and would replace
# them by whatever branch is checked out here).
.PHONY: vmrepo vmimage vmiso sync-archvm

sync-archvm:
	mkdir -p $(WORK)
	rsync -a --chown=1000:1000 packages conf $(WORK)/
	rsync -a --delete --chown=1000:1000 vmimage overlay-archvm $(WORK)/
	mkdir -p $(WORK)/selinux-archvm && rsync -a --delete --chown=1000:1000 --include='archvm_*' --exclude='*' selinux/modules/ $(WORK)/selinux-archvm/

vmrepo: ## signed repository of the archvm lists + archvm kernel: /srv/hardarch/repo/archvm-archvm (also in tmux; needs make kernel-like world packages)
	tools/repo-build.sh --target archvm --kernel archvm

vmimage: sync-archvm ## archvm guest image (FLAVOUR=release|debug, REPO=archvm-archvm; TESTCONSOLE=1: RELEASE-TEST image with a root console on ttyS0, never shipped): squashfs + kernel + initrd in work/archvm
	$(BR) hardarch-builder /build/vmimage/build-vmimage.sh --flavour $(or $(FLAVOUR),release) $(if $(REPO),--repo $(REPO)) $(if $(TESTCONSOLE),--test-console)

vmiso: vmimage ## archvm ISO (BIOS+UEFI) of that image into /srv/hardarch/archvm/iso (FLAVOUR, REPO as above)
	$(BR) hardarch-builder /build/vmimage/build-iso.sh --flavour $(or $(FLAVOUR),release) $(if $(REPO),--repo $(REPO)) $(if $(TESTCONSOLE),--test-console)
