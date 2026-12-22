# overlay-archvm

Files copied over the archvm guest image by `vmimage/build-vmimage.sh`, with the same paths as in the image
(`rootfs/etc/...` becomes `/etc/...`). archvm does not install `hardarch-config`; whatever it needs from hardarch's
`overlay/rootfs` is copied here when the phase that needs it is built.

Every file says in its header which phase of `docs/archvm/PLAN.md` it belongs to and whether it has been tested.
The files marked **draft** have not been built or booted yet.

`etc/ld.so.preload` has no header because ld.so does not read comments in it. It belongs to PLAN.md A13 (P2, draft): it
loads hardened_malloc into every dynamically linked process. Its companions are `etc/sysctl.d/60-archvm-malloc.conf` and
`etc/environment` (`PYTHONMALLOC=malloc`).
