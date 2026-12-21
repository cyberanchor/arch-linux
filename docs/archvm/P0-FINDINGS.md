# archvm P0 defect report

Baseline `1b0a17c`, 2026-12-21. All items remain open. The [analysis](P0-ANALYSIS.md) gives evidence limits.
The review changed no production code. The [offline model](../../test/archvm-model.sh) at `c6d7d47` reproduces
four build problems. Six diagnostic lines include three file modes caused by one copy operation.

## Decisions needed before the first usable guest

### KI-AV-007 · Hybrid kernel and the planned QEMU devices disagree

**High priority, confirmed configuration conflict.** PLAN A1/A5/A10 combine the inherited hybrid kernel and
virtio-only devices. In `kconfig/generated/final-hybrid.config`, lines 2229, 3800 and 4551 disable
`VIRTIO_NET`, `DRM_VIRTIO_GPU` and `VIRTIO_INPUT`. The Bochs driver mentioned in C9 is also off at 3784.
The virtio PCI bus and console are present. A working serial shell would prove very little about the desktop.
Changing the network backend between passt and user networking cannot supply the missing guest NIC driver.

Choose a supported device set or approve the minimal guest driver changes before P1. Verify the actual NIC,
keyboard, pointer, display and mode switching on a diskless boot with the chosen launcher. Preserve the shared
kernel unless the owner changes A1.

### KI-AV-008 · Overlay copies the checkout's directory permissions into the guest

**High priority, reproduced.** `vmimage/build-vmimage.sh:69` preserves source modes while resetting ownership.
The model starts with a 0755 root and simulates a checkout made with umask 0027, also observed here.
After a real SquashFS round trip, `/` and `/etc` were 0750 and the SSH drop-in was 0640. When owned by root
as intended, these directory modes exclude a regular desktop user outside the owning group. The model ran
unprivileged and checked modes only.

Install each file with a declared mode, retaining package-owned directory modes. See the pattern in
`pkgbuilds/hardarch-config/PKGBUILD`. Compare two builds with checkout umasks 0022 and 0027, then verify
that the guest desktop user can traverse the root and read the SSH client configuration.

### KI-AV-009 · A missing package list does not stop image creation

**High priority, reproduced.** The process substitution at `vmimage/build-vmimage.sh:46–50` loses the status
of the package reader. Removing only `archvm-apps.txt` from the temporary tree produced 65 direct requests
instead of 74 and still produced an SFS. The real pacstrap may fail later for other inputs.

Check every selected list and propagate the entire reader's exit code before touching the target root. Require a
nonempty package set. Test missing, unreadable and empty mandatory inputs and require failure before pacstrap.

### KI-AV-010 · The release flavour accepts a test-fill repository

**High priority, reproduced at the builder boundary.** `tools/repo-build.sh:27–28` selects the same hybrid output
directory for ordinary and test-fill runs. `tools/repo-assemble.py:416` records the distinction in `MODE`.
The image builder at lines 26–39 does not consult that file. The model passed a fixture marked `testfill`
and received `archvm-release.sfs`. No real repository contents or signatures were evaluated.

Give test outputs a separate destination. Require the intended repository mode for release and distinguish local
test builds in artifact names. Check release, testfill, missing MODE and local inputs independently. A test image
must be distinguishable before any handoff.

### KI-AV-011 · Kernel selection depends on directory order

**Medium priority, reproduced with two kernels.** `vmimage/build-vmimage.sh:81–82` selects the first module
directory. With `6-other` and `7-hybrid`, the model exported the former. A normal single-kernel image may never
encounter this. Use the installed kernel package's `pkgbase`, release and corresponding LKRG tree to identify
one valid pair. Reject a missing or ambiguous match. Confirm the exported kernel release against the running VM.

## Integration and documentation

### KI-AV-012 · The debug banner promises an unavailable feature

**Confirmed wording mismatch.** `vmimage/customize.sh:21–29` locks root in both flavours and writes a debug
banner claiming a root console. No serial administration unit is installed by the archvm overlay. README lines
47–48 describe the future build. Describe the current debug marker accurately until P2/P3 and then test the
debug console and the release distinction separately.

### KI-AV-013 · The final resolver file needs an SELinux label check

**Confirmed difference, runtime effect unverified.** `rootfs/build-rootfs.sh:131–142` finalizes the resolver,
labels the root and handles the actual guest resolver outside the chroot because of the resolver bind mount.
`vmimage/build-vmimage.sh:74–86` has only the chroot pass and finalizes machine-id later. A newly created file
may miss that pass. Truncating an existing file does not by itself imply a lost label.

Finalize generated files before labeling. Compare the actual lower-layer resolver, symlink target if applicable,
and machine-id against the image's policy. Recheck the live upper layer. Record mismatches before changing labels.

## Draft requirements to reconcile in P4 and P7

These are acceptance criteria for drafts. No traffic was measured.

- **KI-AV-014.** PLAN A2 calls for a uniform explicit IPv6 prohibition. The draft in
  `overlay-archvm/rootfs/etc/nftables.d/archvm.nft:14–34` does not express this consistently across chains.
  Specify the policy independently of log rate limits and verify both the guest command line and active table.
- **KI-AV-015.** The static profile in `ROADMAP-DRAFT.md:134,196,334` and the DHCP assumptions in
  `archvm.nft:18–19,28` describe different network setups. Choose one addressing model and check it with both
  planned QEMU backends.
- **KI-AV-016.** PLAN C1 assigns dirmngr its own SOCKS endpoint. The draft `torrc:16–22` names six TCP
  endpoints and one Unix socket, with no dedicated dirmngr mapping. Decide the mapping and verify the packaged
  client settings together with the Tor configuration.

The existing **KI-AV-006** covers missing archvm dependency resolution in the repository pipeline. See the
[analysis](P0-ANALYSIS.md) for the measured difference between target lists. Missing resolution does not prove
which package files are absent from a particular server.
