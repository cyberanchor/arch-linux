# hardarch threat model

For every program that runs on the laptop this describes:
- **Input:** where data an attacker can plant reaches it from;
- **Vector:** how it is usually exploited (vulnerability classes and real examples);
- **Protection and monitoring:** what stops the attack and what raises an alert.

Layers that work for all programs at once:
- kernel: minimal config, lockdown, signed modules with loading locked after boot, LKRG;
- SELinux in enforcing mode (MCS);
- systemd service isolation;
- nftables kill switch;
- Tetragon;
- auditd and AIDE;
- hardened_malloc for system daemons.

## 1. Network services (data comes from the internet)

| Component | Input | Vector | Protection and monitoring |
|---|---|---|---|
| **sing-box** | VPN server responses, parsing of TLS/uTLS/REALITY, QUIC (hysteria2), VLESS, SS-2022 | memory and logic bugs in protocol parsers, server spoofing | Go, static musl build in a container without a shell. Own user, only `CAP_NET_ADMIN`, systemd sandbox, seccomp. Tetragon: executing anything is forbidden (`hardarch-daemons-no-exec`). nftables: only the sing-box uid goes out, and only to the VPN servers |
| **dnscrypt-proxy** | DoH responses, resolver certificates | DNS and TLS parsing, cache poisoning | static build in a container, listens on 127.0.0.1 only, `DynamicUser` and sandbox. DNSSEC, `require_nolog` and `nofilter`. Tetragon: exec forbidden. All guest DNS is forced to the host |
| **chronyd (NTS)** | NTS-KE (TLS) and NTP packets | time spoofing (breaks TLS and log verification), packet parsing | NTS only, `minsources 2`, `authselectmode require`, control port closed (`cmdport 0`). Tetragon: exec forbidden. auditd: key `time_change` |
| **NetworkManager + DHCP** | DHCP replies from the phone, USB modem state | known bugs in DHCP option parsing, dispatcher script execution | NM does not manage DNS, IPv6 or connectivity checks. The only dispatcher script is our routing one. auditd: key `netconf` |

## 2. Hypervisor (data comes from the guest: Windows, Tails, Debian, Ubuntu)

| Component | Input | Vector | Protection and monitoring |
|---|---|---|---|
| **QEMU device emulation** | any guest access to virtual hardware | VM escape through a device: VENOM CVE-2015-3456 (floppy), USB and usbredir bugs, virtio-net/vhost | minimal devices: no floppy, sound, USB redirection, balloon or shared folders. vhost off, networking handled by sandboxed QEMU. sVirt: `svirt_t` with its own MCS category, seccomp (`spawn`/`elevateprivileges` = deny), separate mount namespace. Tetragon: QEMU cannot execute anything; an AVC from `svirt_t` raises an alert |
| **SPICE server (in QEMU)** | agent channel, cursor, image compression | decompression bugs (e.g. CVE-2020-14355 in the QUIC decoder) | image compression off, streaming off, GL off. The agent is only needed for screen resizing. Clipboard and file transfer are enabled per VM, off by default, and every switch is logged |
| **swtpm (win11 only)** | TPM commands from the guest | TPM command parsing | separate process under sVirt, Tetragon: exec forbidden |
| **libvirt (virtqemud etc.)** | VM XML, client sockets | privilege escalation through the API | minimal build (QEMU only, no remote access), local sockets only, polkit requires the admin password. auditd: key `libvirt` |
| **dnsmasq (VM network)** | DHCP and DNS from guests | known DNS and DHCP RCEs | listens on `virbr1` only, guests are isolated from each other, nothing goes outside |

## 3. Desktop (data comes from files, removable media, the browser)

| Component | Input | Vector | Protection and monitoring |
|---|---|---|---|
| **Xorg (runs as root via LightDM)** | X protocol from local clients | many CVEs in X extensions with escalation to root | X listens on neither TCP nor the abstract socket. Untrusted programs (the browser in a container) get their own Xephyr, not the main X. Under SELinux Xorg runs in the `xserver_t` domain |
| **LightDM + greeter** | input on the login screen | authentication bypass | no guest and no autologin, faillock. auditd: key `logins` |
| **Thunar, gvfs, udisks2** | files and filesystems on USB sticks | exploits in kernel filesystem drivers (vfat, exfat, iso9660), thumbnailers, LPE through udisks (CVE-2025-6019, `allow_active` + loop-setup) | no thumbnails (tumbler not installed), mounts with nosuid, nodev, noexec. polkit: only mount, eject and power-off without a password; everything else in udisks needs the admin password. No unneeded filesystem drivers in the kernel |
| **LibreWolf (container)** | the whole web | JS engine exploit, then container escape through the kernel | rootful podman, `container_t` with its own MCS category, `--userns=auto`, no capabilities, read-only root, no GPU, own Xephyr, network only through the tunnel. Tetragon: reverse shells and execution from writable directories are killed |
| **mousepad, nano** | opened files | encoding parsing | normal user rights, staff_t |

## 4. Local privilege escalation

| Vector | Protection |
|---|---|
| SUID programs (PwnKit CVE-2021-4034 in pkexec, Baron Samedit CVE-2021-3156 in sudo) | SUID is kept only on sudo, su, passwd, unix_chkpwd and the polkit helper. pkexec has SUID removed. A pacman hook strips extra SUID bits again after every update |
| glibc bugs when starting SUID programs (Looney Tunables CVE-2023-4911) | minimal SUID programs, hardened_malloc, auditd: key `setuid_exec` |
| Kernel exploits through user namespaces | the kernel allows them (the GTK image loader sandbox does not work without them), but our login domains (staff_t, sysadm_t) cannot create one themselves: they get a user namespace only through bubblewrap (staff_bubblewrap_t). In all, the policy grants `user_namespace:create` to 47 domains (refpolicy modules such as init_t, xserver_t, xdm_t, mozilla_t, unconfined_*; sesearch on the RC4 image, 2026-12-07); the earlier text said only bubblewrap, podman/crun and systemd. The user session and daemons cannot create a namespace; any other creator raises a Tetragon alert |
| Kernel exploits | minimal config (about 2000 built-in options instead of the stock 3100, and 118 modules instead of 6268), no io_uring, userfaultfd or unprivileged BPF (unprivileged userns: see the row above). UBSAN with trap, KFENCE, `slab_debug`, `init_on_free`. LKRG: a credential change kills the process, a kernel integrity violation causes a panic |
| Own code (building an exploit on the machine) | gcc, clang, llvm and binutils are installed (bpftrace and bcc need them), but only root can run and read them (mode 0700, restored after every update). A pacman hook refuses to install other compilers and build systems. Execution from /home, /tmp, /dev/shm, /run/user and from memory (memfd) is forbidden through Tetragon; /tmp, /dev/shm and, on the installed system, /home are also mounted noexec (/run/user and the RAM root of Live, which holds /home/live, only through Tetragon) |
| Loading a rootkit | module signatures are mandatory; module loading is forbidden after boot. Tetragon: alert on BPF loaders that are not on the expected list |

## 5. Persistence and data exfiltration

| Vector | Detection and protection |
|---|---|
| Autostart, systemd user units, `.bashrc`, `authorized_keys` | Tetragon `hardarch-user-persistence`: alert on writes to these files |
| Replacing system files | Tetragon `hardarch-system-writes`: a write to /usr, /boot, /etc/selinux, units, PAM or sudoers not by pacman raises an alert at once. AIDE compares against the baseline on the USB stick |
| Credential theft | a write to shadow or passwd not by the shadow utilities kills the process; a foreign read of shadow raises an alert |
| Reverse shell | a TCP connection from bash, sh, perl, python or awk kills the process |
| Leaks past the VPN | only the sing-box process goes out through the physical link, and only to the VPN servers. Established traffic is accepted only through tun. If the nftables rules fail to load, an emergency "deny all" set is loaded. An interface-level table (netdev egress) catches raw packets. A timer watchdog restores a deleted table |

## Out of scope

- **An attacker with the LUKS password and physical access.**
- **Attacks on the laptop firmware (BIOS/EC).** The BIOS password is set by the owner.
- **A kernel bug in code that is kept** (KVM, network, amdgpu). LKRG catches part of it.
- **root obtained legitimately through sudo.** It can only be observed: auditd, Tetragon and alerts.
