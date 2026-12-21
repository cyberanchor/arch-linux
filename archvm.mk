# archvm targets (docs/archvm/PLAN.md), included by the Makefile with one line so that merges of main stay clean.
.PHONY: vmimage sync-archvm

sync-archvm: sync
	rsync -a --delete --chown=1000:1000 vmimage overlay-archvm $(WORK)/

vmimage: sync-archvm ## archvm guest image (FLAVOUR=release|debug, REPO=hardarch-hybrid); P0 skeleton, no initrd yet
	$(BR) hardarch-builder /build/vmimage/build-vmimage.sh --flavour $(or $(FLAVOUR),release) $(if $(REPO),--repo $(REPO))
