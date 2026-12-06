# Isolation: recommendations for hardening

**QEMU to the maximum and the path to Qubes level**  
Date: 2026-11-28  
Status: **recommendations, not implemented in code**  
Related documents: [`TESTPLAN.md`](TESTPLAN.md), [`THREAT-MODEL.md`](THREAT-MODEL.md)

---

## 0. TL;DR

- "QEMU to the maximum" is not one flag but five layers: a minimal build, a minimal
  device model, containment (sVirt/seccomp/caps/namespaces), KVM parameters and, where
  possible, replacing QEMU with a microVM VMM.
- This raises isolation from about **3/10 to 6-7/10** and gives good containment for an
  RCE in QEMU, but **does not turn KVM into Xen**.
- Qubes level (**9/10**) needs a different architecture: Xen Type-1, a minimal offline
  dom0, driver domains (`sys-net`, `sys-usb`), stubdomains for QEMU, qrexec, GuiVM,
  templates and DisposableVMs.
- A sensible order: first enable what is already written (SELinux enforcing,
  libvirt, Tetragon, ro `/usr`), then "QEMU to the maximum", and only then decide
  whether moving to Xen/Qubes is needed.

| Level | What is done | Isolation score |
|---|---|---|
| Now | KVM + container + QEMU on the host, SELinux permissive | ~3/10 |
| + minimal QEMU, sVirt, seccomp, caps drop | VMM containment | ~6/10 |
| + microVM/Cloud Hypervisor, netns, KVM parameters | strong VMM containment | ~7/10 |
| Xen + stubdomain + driver domains (Qubes) | architectural isolation | ~9/10 |

---

## 1. Starting point (from the test results)

From [`TESTPLAN.md`](TESTPLAN.md):

- kernel and attack surface are strong (117 modules, no io_uring/kexec/sysrq/devmem/debugfs,
  module lockdown, LKRG enforce);
- SELinux is **permissive**; enforcing breaks NetworkManager, LightDM and dnscrypt;
- libvirt does not connect: there is no `/run/libvirt/virtqemud-sock`;
- podman storage is broken after moving the rootfs (`/build/work/rootfs/...`);
- Tetragon does not start: there is no `/var/log/tetragon`;
- `/usr` and `/boot` are read-write;
- there is no ISO and no installer.

Hence an important conclusion: **until SELinux is enforcing, any sVirt and
sandbox recommendations give little**: the QEMU process will not be confined by a MAC policy.

---

## 2. The QEMU ceiling

QEMU is a userspace process on the host. It can be compromised through:

1. emulated devices (virtio, block, net, display, USB, audio);
2. QEMU itself (C, millions of lines, a history of CVEs);
3. the host's KVM code (APICv, MMU, nested, PMU);
4. side channels (Spectre, L1TF, cache);
5. DMA of passed-through devices (VFIO).

Hardening QEMU closes (1) and (2) and partly (5), but not (3) and (4). In Xen, QEMU
is additionally moved into a stubdomain, and the driver domains are separated from dom0; the
KVM scheme does not give that.

**A realistic goal:** "strong VMM containment", not "Qubes level".

---

## 3. Layer 0: prerequisites

Without these the rest is almost pointless:

1. **SELinux to enforcing.** Work through ~290 AVCs, fix NetworkManager, LightDM,
   dnscrypt, the policy for `staff_u`, `xdm_t`, `syslogd_t`, `systemd_tmpfiles_t`.
2. **Fix libvirt**: create `/run/libvirt` (tmpfiles or `RuntimeDirectory`),
   check `virtqemud.sock`, `virsh -c qemu:///system list`.
3. **Fix podman**: build the storage with `--root /var/lib/containers/storage` or
   run `podman system reset` on first boot.
4. **Fix Tetragon**: tmpfiles `d /var/log/tetragon 0750`, remove the dependency of
   `ReadWritePaths` on a missing directory.
5. **ro `/usr` and `/boot`**: create the ro bind early at boot, not only in
   pacman hooks.

---

## 4. Layer 1: a minimal QEMU build

The fewer subsystems are compiled, the smaller the surface. An example configuration
(the set of flags depends on the version, check `./configure --help`):

```sh
./configure --target-list=x86_64-softmmu \
  --disable-tcg \
  --disable-docs --disable-tools --disable-guest-agent \
  --disable-vhost-net --disable-vhost-vsock --disable-vhost-user \
  --disable-vhost-scsi --disable-vhost-crypto --disable-vhost-vdpa \
  --disable-libiscsi --disable-libnfs --disable-glusterfs --disable-rbd \
  --disable-curl --disable-libssh --disable-opengl --disable-virglrenderer \
  --disable-sdl --disable-gtk --disable-vnc --disable-curses \
  --disable-usb-redir --disable-smartcard --disable-libusb \
  --disable-capstone --disable-tpm --disable-numa \
  --enable-kvm --enable-seccomp
```

- `--disable-tcg` removes the JIT translator; guests run through KVM anyway.
- Keep SPICE only if needed (`--enable-spice`), without GL, without the agent.
- If SPICE is not needed: `--disable-spice` and `-display none` + an own output
  channel (like the GuiVM in Qubes).
- `--enable-seccomp` is mandatory: `-sandbox` is built on it.

**Price:** a minimal QEMU may not support an exotic guest; test
every profile (Linux, Windows, Alma).

---

## 5. Layer 2: a minimal device model

Every emulated device is a potential vulnerability. An example start for an
AppVM/browser:

```sh
qemu-system-x86_64 \
  -machine q35,accel=kvm,kernel_irqchip=split,vmport=off,smm=off \
  -cpu host,-pmu,-svm,-vmx \
  -nodefaults -no-user-config -no-reboot \
  -global ICH9-LPC.disable_s3=1 -global ICH9-LPC.disable_s4=1 \
  -device virtio-blk-pci,disable-legacy=on,drive=disk0 \
  -drive if=none,id=disk0,file=appvm.qcow2,format=qcow2,cache=none,io=native \
  -netdev tap,id=n0,ifname=tap0,script=no,downscript=no \
  -device virtio-net-pci,netdev=n0,disable-legacy=on \
  -device virtio-gpu-pci,disable-legacy=on \
  -spice unix=on,addr=/run/qemu/appvm.spice,disable-ticketing=on,gl=off,playback-compression=off \
  -sandbox on,obsolete=deny,elevateprivileges=deny,spawn=deny,resourcecontrol=deny \
  -serial none -monitor none -parallel none
```

| Device/subsystem | Why remove it | Replacement |
|---|---|---|
| USB (xhci/ehci) | Large surface, passthrough to the host | `sys-usb` VM + VFIO |
| Audio (HDA) | Sound emulation | `sys-audio` VM, or not needed |
| 9p / virtiofs | Shared folders = access to the host filesystem | qrexec / file copy |
| Guest agent | A host<->guest channel | qrexec |
| vhost-net | Backend in the host kernel | userspace virtio |
| `-netdev user` (slirp) | A network stack inside QEMU | tap / VFIO / netns |
| VNC / SPICE-GL | Extra protocols and GL | SPICE over unix without GL |
| Balloon / rng / serial / parallel | Extra devices | Remove |
| IDE / SCSI / NVMe emulation | Extra controllers | virtio-blk |
| TPM (swtpm) | A separate process and channel | Only if really needed |
| SeaBIOS / UEFI | Firmware is surface | Direct `-kernel` for Linux |
| SMM | A separate CPU mode | `smm=off` unless Secure Boot is needed |

### microVM

For one-off Linux tasks (browser, PDF, looking at a USB stick) a microVM is better:

```sh
-M microvm,x-option-roms=off,pit=off,pic=off,rtc=on,pcie=off
```

No PCI, ACPI, SMM, BIOS: only virtio-mmio. Needs a direct kernel boot
(`-kernel`), not every ISO fits; for a Linux AppVM this is acceptable.

---

## 6. Layer 3: containment

### 6.1 libvirt / SELinux sVirt

`/etc/libvirt/qemu.conf`:

```ini
security_driver = "selinux"
security_default_confined = 1
security_require_confined = 1
user = "qemu"
group = "qemu"
dynamic_ownership = 1
remember_owner = 0
seccomp_sandbox = 1
clear_emulator_capabilities = 1
max_processes = 20
max_files = 1024
```

Domain XML:

```xml
<seclabel type='dynamic' model='selinux' relabel='yes'/>
```

This gives `svirt_t:s0:cX,cY` and MCS isolation between VMs. **It works only with
SELinux enforcing**; in permissive it is decoration.

### 6.2 System wrapping of QEMU

If QEMU is started directly (without libvirt), the most locked-down unit:

```ini
[Service]
User=qemu
Group=qemu
NoNewPrivileges=yes
CapabilityBoundingSet=
AmbientCapabilities=
DevicePolicy=closed
DeviceAllow=/dev/kvm rw
DeviceAllow=/dev/net/tun rw
DeviceAllow=/dev/vfio/vfio rw
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateMounts=yes
ReadWritePaths=/var/lib/libvirt/images /run/qemu
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectKernelLogs=yes
ProtectControlGroups=yes
ProtectClock=yes
ProtectHostname=yes
RestrictNamespaces=yes
RestrictRealtime=yes
RestrictSUIDSGID=yes
LockPersonality=yes
SystemCallArchitectures=native
SystemCallFilter=@system-service ~@mount ~@module ~@raw-io ~@reboot ~@swap ~@obsolete ~@cpu-emulation ~@debug
SystemCallErrorNumber=EPERM
RestrictAddressFamilies=AF_UNIX
IPAddressDeny=any
MemoryMax=8G
TasksMax=64
LimitNOFILE=4096
LimitMEMLOCK=infinity
```

Important caveats:

- `PrivateDevices=yes` **does not fit**: `/dev/kvm` would not get into the private `/dev`.
  Use `DevicePolicy=closed` + `DeviceAllow`.
- `MemoryDenyWriteExecute=yes` may break QEMU; check it. With `--disable-tcg` it often
  passes.
- `RestrictAddressFamilies=AF_UNIX` only if QEMU has no user-mode networking; for tap
  it is usually enough, but check.
- `IPAddressDeny=any` if QEMU itself must not go to the network (network through tap/a proxy).
- `LimitMEMLOCK=infinity` is needed for VFIO/SEV.
- `SystemCallFilter` is a starting point; the set has to be tuned to the actual devices
  and checked with `strace`/`ausearch`.

### 6.3 Capabilities

QEMU must not have `CAP_SYS_ADMIN`, `CAP_NET_ADMIN`, `CAP_SYS_MODULE`,
`CAP_SYS_RAWIO`. For tap: an fd from libvirt/openvswitch; for VFIO: access to `/dev/vfio/*`
without `CAP_SYS_RAWIO`. Better not to use `qemu-bridge-helper` (setuid).

### 6.4 Namespaces and cgroups

- Every VM in its own network namespace with a veth to the firewall bridge.
- Mount namespace: only the images and `/run/qemu`.
- PID namespace: QEMU does not see the host's processes.
- cgroup v2: `MemoryMax`, `TasksMax`, `LimitNOFILE`, `CPUQuota`.
- A user namespace with KVM is possible but complex; start with mount/net/pid.

---

## 7. Layer 4: KVM and the host

```sh
# /etc/modprobe.d/kvm-hardening.conf
options kvm_amd nested=0 avic=0 enable_pmu=0 vls=0
options kvm_intel nested=0 enable_apicv=0 enable_pmu=0 enable_ipiv=0
options kvm nx_huge_pages=force
```

- `nested=0`: already on the cmdline for AMD.
- `avic=0` / `enable_apicv=0`: less APICv surface, at a performance cost.
- `enable_pmu=0`: do not give the PMU to guests.
- `nx_huge_pages=force`: iTLB multi-hit mitigation.
- `kvm-intel.vmentry_l1d_flush=always`: for L1TF.
- `iommu=strict`, `amd_iommu=force_isolation`, `iommu.passthrough=0`: already there;
  do not use `pcie_acs_override` unless absolutely necessary.

In QEMU additionally `-cpu host,-pmu,-svm,-vmx`, so that the guest sees neither the PMU nor
nested virtualisation.

VFIO only when needed:

```sh
-device vfio-pci,host=0000:03:00.0,x-no-mmap=on
```

`x-no-mmap=on` lowers the risk of BAR mmap, but may cost performance and break
some devices.

---

## 8. Alternative VMMs

If the goal is specifically to lower the QEMU risk, it is more logical to replace it with a smaller VMM:

| VMM | Pros | Cons |
|---|---|---|
| **Cloud Hypervisor** (Rust) | minimal devices, virtio-pci, VFIO, direct boot, memory-safe | no SPICE/rich GUI, fewer ready-made scenarios |
| **crosvm** (Rust) | sandbox, virtio, Wayland GUI, used in ChromeOS | Linux guests, specific tooling |
| **Firecracker** | very small, seccomp, microVM | no PCI/GPU, headless only |
| **QEMU microvm** | already available, familiar tooling | still C, but almost no devices |

A practical hybrid for hardarch:

- browser/PDF: QEMU microvm or crosvm;
- service Linux VMs: Cloud Hypervisor;
- Windows/Alma with UEFI: QEMU q35 with minimal devices.

---

## 9. What this gives and what it does not

**Gives:**

- a sharp reduction of the emulation surface (devices, legacy, slirp, USB, audio, 9p);
- containment for an RCE in QEMU: seccomp + caps drop + sVirt + cgroup + netns;
- a lower risk of "QEMU exploit -> root on the host";
- better testability and manageability.

**Does not give:**

- the host's KVM code stays in the TCB: a bug in KVM/the kernel is still an escape;
- QEMU without a stubdomain is still in dom0; in Xen, QEMU lives in a separate domain;
- side channels (Spectre/L1TF/cache) are not solved;
- the DMA risks of VFIO stay (IOMMU strict is mandatory);
- Qubes level is not reached.

Score after "QEMU to the maximum": **6-7/10**, provided SELinux is enforcing and
libvirt is fixed. For containment of a QEMU RCE specifically: up to **8/10** (seccomp + caps +
sVirt + no shared FS). Qubes (9/10) only with Xen.

---

## 10. The path to Qubes level

### 10.1 Why the current scheme is fundamentally weaker

| Component | Now | Qubes | Consequence |
|---|---|---|---|
| Hypervisor | Linux + KVM (Type-2) | Xen (Type-1) | In KVM the host kernel is both the hypervisor and the driver domain |
| Browser | podman container | AppVM / DisposableVM | The container shares the kernel with the host |
| Network | NetworkManager + sing-box + dnscrypt on the host | sys-net + sys-firewall | The host parses packets and the USB modem |
| USB | host | sys-usb | Any USB device attacks the host kernel |
| GUI | Xorg/XFCE on the host | GuiVM | Xephyr still runs on the host X |
| QEMU | process in dom0 | stubdomain | A QEMU exploit in Qubes stays in the stubdomain |
| dom0 | a full desktop with network | minimal, no network/USB | Host compromise = everything |
| Exchange | shared folders/clipboard | qrexec with a policy | No controlled IPC barrier |

### 10.2 The mandatory minimum

1. **Xen Type-1**, not KVM.
2. **A minimal offline dom0**: no network, USB, browser or extra packages.
3. **Stubdomains for QEMU**.
4. **Driver domains**: `sys-net`, `sys-usb`, `sys-audio`, `sys-gui`.
5. **Every VM has its own kernel**; no containers for untrusted code.
6. **A qrexec policy**: clipboard/file copy/split-GPG/split-SSH only by explicit
   rules.
7. **GuiVM**: windows and input isolated, no shared X.
8. **Templates and DisposableVMs**: minimal templates, disposable browser/PDF/USB.
9. **UEFI + Secure Boot + TPM measured boot + anti-evil-maid**.
10. **Hardware**: AMD-Vi/IOMMU + ACS, separate USB controllers, TPM 2.0, 32 GB RAM.

### 10.3 Three paths

| Path | What it gives | Time | Score |
|---|---|---|---|
| **A. Take Qubes OS** + Arch/hardened templates | the real Qubes level | days to weeks | 9/10 |
| **B. Own Xen distribution** from Qubes components | Qubes level, but own | 6-12+ months | 9/10 |
| **C. KVM "Qubes-lite"** | compartmentalisation, one kernel | 1-3 months | 6-7/10 |

Path A: Qubes OS on the target laptop, minimal Arch templates with linux-hardened/LKRG,
sys-net/sys-usb/sys-firewall, USB modem passthrough, a qrexec policy, DisposableVMs for the
browser, AEM/TPM, detached LUKS. Cons: Fedora dom0, the custom kernel/LKRG is not in dom0,
performance and HCL risks.

Path B: Xen + libxl, dom0 on Arch (SELinux enforcing, LKRG, minimal packages),
porting qrexec/qubesdb/gui-daemon/stubdomains, PVH templates, salt, updates.
This is effectively a fork of Qubes; for one project almost certainly not justified.

Path C: move the browser from the container into a VM, make sys-usb/sys-net KVM guests with
VFIO, keep only KVM/libvirt/a minimal GUI proxy on the host, isolate the GUI,
add a qrexec-like broker, templates and disposables. This gives 6-7/10, not 9/10:
the KVM host kernel and QEMU on the host remain.

### 10.4 Step-by-step plan (if building our own, Xen)

| Phase | Content | Estimate |
|---|---|---|
| 0 | SELinux enforcing, libvirt, Tetragon, podman, ro `/usr`/`/boot`, a clean build | 1-2 weeks |
| 1 | KVM compartmentalisation: browser in a VM, sys-usb/sys-net, host without network/USB, GUI proxy | 1-2 months |
| 2 | Xen + libxl, minimal dom0, stubdomains, driver domains, qrexec/GuiVM/qubesdb | 3-6 months |
| 3 | UEFI/Secure Boot/TPM/AEM, IOMMU/ACS validation, HCL, USB modem | 1-2 months |
| 4 | Templates, disposables, salt, backup, qrexec policy, audit | ongoing |

### 10.5 Acceptance criteria for Qubes level

1. An AppVM cannot read the memory/disks of dom0 and of other VMs.
2. An AppVM without a netvm has no network; a compromised sys-net does not get the traffic of other VMs.
3. A malicious USB stick in sys-usb does not affect dom0.
4. A browser exploit kills only the DisposableVM.
5. An AppVM cannot keylog other windows.
6. Clipboard/file copy only through a qrexec confirmation.
7. Changes in a DisposableVM disappear after it is closed.
8. A swapped `/boot` is detected by TPM/AEM.
9. dom0 has no network and no USB by construction.

---

## 11. Priority backlog

### P0: without these the rest makes no sense

1. SELinux enforcing: work through the AVCs, fix NetworkManager/LightDM/dnscrypt
   (see `TESTPLAN.md`, defect P1-3).
2. libvirt: create `/run/libvirt` (P1-2).
3. Tetragon: `/var/log/tetragon` through tmpfiles (P1-1).
4. podman: fix the storage after the rootfs move (P1-6).
5. ro `/usr` and `/boot` early at boot (P1-4).
6. Build pipeline: `podman`/`fuse-overlayfs` in `tools/containers.sh`,
   `make rootfs` depends on `make config-pkg` (P0-2, P2-1).

### P1: "QEMU to the maximum"

7. A minimal QEMU build or a microvm variant.
8. `security_require_confined=1`, sVirt/MCS, qemu user, caps drop.
9. `-sandbox`, systemd hardening, cgroup limits, netns.
10. KVM parameters (`nested=0`, `avic=0`, `enable_pmu=0`, `nx_huge_pages=force`).
11. Remove USB/audio/agent/9p/vhost/balloon/rng from the XML; SPICE over unix without GL.
12. The browser into a separate VM, not a container.

### P2: architecture

13. Decision: Qubes OS / a Xen fork / KVM-lite.
14. Verified boot: UEFI + Secure Boot + TPM + AEM.
15. Templates, DisposableVMs, a qrexec policy, split-GPG/split-SSH.
16. ISO, installer, LUKS layout, install test in QEMU (Legacy + UEFI).
17. HCL validation: IOMMU/ACS, USB controllers, TPM, graphics.

---

## 12. Verification checklist

For every domain after the rollout:

```sh
# the QEMU process
pid=$(pgrep -f 'qemu-system-x86_64.*appvm' | head -1)

# seccomp: 2 = the filter is active
grep -E 'Seccomp|NoNewPrivs|CapEff' /proc/$pid/status

# SELinux context: svirt_t:s0:cX,cY expected
cat /proc/$pid/attr/current

# no extra devices
virsh dumpxml appvm | grep -E 'usb|audio|filesystem|channel|redirdev|smartcard|tpm'

# escape attempts from the guest: modprobe/kexec/mount/reboot must not affect the host
# only expected AVCs
ausearch -m AVC,USER_AVC -ts recent

# QEMU must have no capabilities
capsh --print 2>/dev/null | grep Current
```

Criteria:

- `Seccomp: 2`, `NoNewPrivs: 1`, `CapEff: 0000000000000000`;
- `/proc/$pid/attr/current` = `svirt_t:s0:cX,cY`;
- no USB/audio/filesystem/agent in the XML;
- `ausearch` shows no new AVCs after typical actions;
- the guest cannot open host files outside its image;
- an RCE simulation in QEMU (e.g. through a test virtio bug) does not give root on the host.

---

## 13. Risks and limits

- **QEMU stays C code.** Even a minimal build contains virtio, block, net,
  display; that is surface.
- **The KVM code is not isolated.** A bug in KVM/the kernel is an escape regardless of QEMU.
- **No stubdomain.** Unlike Xen, QEMU under KVM lives on the host.
- **Side channels** (Spectre, L1TF, cache) are not solved by QEMU configuration.
- **VFIO/DMA** need a strict IOMMU; `x-no-mmap=on` may break devices.
- **Compatibility.** A minimal QEMU/microvm may not support Windows/Alma/ISOs;
  test every profile.
- **Performance.** `avic=0`, `enable_pmu=0`, `x-no-mmap=on`, seccomp and
  no vhost lower the speed; for a browser/desktop this may be noticeable.
- **Maintenance.** An own minimal QEMU and libvirt patches are extra
  load; on updates check that flags and devices have not drifted apart.
- **The main residual risk** is not QEMU but boot integrity: an open `/boot`,
  Legacy BIOS, no verified boot. Without this even a perfect VMM does not protect against an
  evil maid.

---

## 14. References

- [`TESTPLAN.md`](TESTPLAN.md): test plan, run matrix, defects.
- [`THREAT-MODEL.md`](THREAT-MODEL.md): threat model and accepted trade-offs.
- `overlay/rootfs/usr/lib/systemd/system/`: the current VM/libvirt unit files.
- `overlay/rootfs/usr/lib/hardarch/`: nft-load, sys-rw, nft-guard.
- `pkgbuilds/libvirt-selinux/`: the libvirt build.
- `pkgbuilds/tetragon-bin/`: Tetragon.
- `test/`: test images and probe scripts.

External references (to study, not to copy):

- Qubes OS: the Xen + dom0 + qrexec + GuiVM + DisposableVM architecture.
- Xen Project: stubdomains, driver domains, PVH.
- Cloud Hypervisor, crosvm, Firecracker: microVM VMMs in Rust.
- QEMU: `-sandbox`, seccomp, `-M microvm`, `virtio-*`.
