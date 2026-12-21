# overlay-archvm

Files copied over the archvm guest image by `vmimage/build-vmimage.sh`, with the same paths as in the image
(`rootfs/etc/...` becomes `/etc/...`). archvm does not install `hardarch-config`; whatever it needs from hardarch's
`overlay/rootfs` is copied here when the phase that needs it is built.

Every file says in its header which phase of `docs/archvm/PLAN.md` it belongs to and whether it has been tested.
The files marked **draft** have not been built or booted yet.
