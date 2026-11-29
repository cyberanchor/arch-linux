#!/usr/bin/python3 -I
"""Generate the imported Tetragon library policies (6x-8x-lib-*.yaml) into
overlay/rootfs/etc/tetragon/tetragon.tp.d. Run from the repo root; the YAML is committed.

Origin of the ideas and of several kprobe definitions: cilium/tetragon v1.8.0
(commit a5a667837d4b1ecd9018797994bb4e39b98702e1), examples/policylibrary/* and
examples/tracingpolicy/* (Apache-2.0). Every file header names the upstream example it
derives from. All allow-lists live here, in one place."""
import json, os

OUT = "overlay/rootfs/etc/tetragon/tetragon.tp.d"
SRC = "cilium/tetragon v1.8.0 (a5a6678)"

def q(v): return json.dumps(v)
def lst(vs): return "[" + ", ".join(q(v) for v in vs) + "]"

# --- allow-lists -------------------------------------------------------------
SYSTEMD = ["/usr/lib/systemd/systemd", "/usr/lib/systemd/systemd-executor"]
CONTAINER = ["/usr/bin/podman", "/usr/bin/crun", "/usr/bin/conmon", "/usr/bin/netavark", "/usr/bin/aardvark-dns", "/usr/bin/bwrap"]
LOGIN = ["/usr/bin/sudo", "/usr/bin/su", "/usr/bin/login", "/usr/bin/lightdm", "/usr/bin/doas", "/usr/bin/runuser",
         "/usr/bin/newgrp", "/usr/bin/pkexec", "/usr/lib/polkit-1/polkit-agent-helper-1", "/usr/bin/unix_chkpwd"]
SETUID_OK = LOGIN + ["/usr/bin/crond", "/usr/bin/at", "/usr/bin/crontab", "/usr/lib/systemd/systemd-logind",
                     "/usr/bin/mount", "/usr/bin/umount", "/usr/bin/fusermount3"] + SYSTEMD + CONTAINER
PKG = ["/usr/bin/pacman"]
BPF_OK = ["/usr/bin/tetragon", "/usr/bin/bpftrace", "/usr/bin/bpftool", "/usr/bin/crun", "/usr/bin/virtqemud", "/usr/bin/netavark"] + SYSTEMD
MOUNT_OK = SYSTEMD + CONTAINER + ["/usr/bin/mount", "/usr/bin/umount", "/usr/bin/fusermount3", "/usr/bin/udisksd",
            "/usr/lib/udisks2/udisksd", "/usr/lib/systemd/systemd-udevd", "/usr/bin/tetragon", "/usr/bin/virtqemud", "/usr/bin/passt",
            "/usr/lib/systemd/systemd-logind", "/usr/lib/systemd/systemd-homed", "/usr/bin/login"]
NS_OK = SYSTEMD + CONTAINER + ["/usr/lib/systemd/systemd-udevd", "/usr/bin/tetragon", "/usr/bin/virtqemud", "/usr/bin/passt", "/usr/lib/systemd/systemd-logind"]
SSH_TOOLS = ["/usr/bin/ssh", "/usr/bin/ssh-agent", "/usr/bin/ssh-add", "/usr/bin/ssh-keygen", "/usr/bin/scp", "/usr/bin/sftp", "/usr/bin/sshd", "/usr/bin/ssh-keyscan"]
SHELLS = ["/usr/bin/bash", "/usr/bin/sh", "/usr/bin/dash", "/usr/bin/zsh", "/usr/bin/fish", "/usr/bin/rbash", "/usr/bin/busybox"]
INTERP = ["/usr/bin/perl", "/usr/bin/ruby", "/usr/bin/php", "/usr/bin/lua", "/usr/bin/luajit", "/usr/bin/node", "/usr/bin/nodejs",
          "/usr/bin/tclsh", "/usr/bin/wish", "/usr/bin/awk", "/usr/bin/gawk", "/usr/bin/openssl"]
NETTOOLS = ["/usr/bin/nc", "/usr/bin/ncat", "/usr/bin/netcat", "/usr/bin/socat", "/usr/bin/telnet", "/usr/bin/nmap", "/usr/bin/pwncat"]

# --- tiny emitter ------------------------------------------------------------
def margs(*items):
    """items: (index, operator, [values])"""
    return [dict(i=i, op=o, v=v) for i, o, v in items]

def sel(args=None, bins=None, host_ns=False, post=True, rate="1m", actions=None, parent=None):
    return dict(args=args or [], bins=bins, host_ns=host_ns, post=post, rate=rate, actions=actions, parent=parent)

def kp(call, args, selectors, syscall=True, ignore=False, comment=None):
    return dict(call=call, args=args, sel=selectors, syscall=syscall, ignore=ignore, comment=comment)

def render_sel(s, ind):
    p = " " * ind
    out = [p + "- "]
    first = True
    lines = []
    if s["args"]:
        lines.append("matchArgs:")
        for a in s["args"]:
            lines += ["- index: %d" % a["i"], "  operator: %s" % q(a["op"]), "  values: %s" % lst(a["v"])]
    if s["bins"]:
        op, vals = s["bins"][0], s["bins"][1]
        follow = len(s["bins"]) > 2 and s["bins"][2]
        lines += ["matchBinaries:", "- operator: %s" % q(op), "  values: %s" % lst(vals)]
        if follow:
            lines.append("  followChildren: true")
    if s["host_ns"]:
        lines += ["matchNamespaces:", "- namespace: Mnt", "  operator: \"In\"", "  values: [\"host_ns\"]"]
    acts = s["actions"] or ([("Post", s["rate"])] if s["post"] else [])
    if acts:
        lines.append("matchActions:")
        for a, r in acts:
            lines.append("- action: %s" % a)
            if r:
                lines.append("  rateLimit: %s" % q(r))
    # lists nest one level deeper under their key
    res = []
    top = True
    inlist = False
    for ln in lines:
        if not ln.startswith(("- ", "  ")):
            inlist = ln in ("matchArgs:", "matchBinaries:", "matchNamespaces:", "matchActions:")
            res.append((p + "- " if top else p + "  ") + ln); top = False
        else:
            res.append(p + "  " + ln)
    return "\n".join(res)

def render_kp(k, ind=2):
    p = " " * ind
    o = []
    if k["comment"]:
        o += [p + "# " + k["comment"]]
    o += [p + "- call: %s" % q(k["call"]), p + "  syscall: %s" % ("true" if k["syscall"] else "false")]
    if k["ignore"]:
        o += [p + "  ignore:", p + "    callNotFound: true"]
    if k["args"]:
        o.append(p + "  args:")
        for i, t in k["args"]:
            o += [p + "  - index: %d" % i, p + "    type: %s" % q(t)]
    if k["sel"]:
        o.append(p + "  selectors:")
        for s in k["sel"]:
            o.append(render_sel(s, ind + 2))
    return "\n".join(o)

def write(num, name, upstream, why, kprobes, lsm=None):
    hdr = ["# hardarch library policy %s-lib-%s" % (num, name),
           "# Origin: %s, %s (Apache-2.0)." % (SRC, upstream),
           "# Adapted for hardarch: allow-lists of this image, Post (no enforcement), 1 min rate limit."]
    hdr += ["# " + ln for ln in why]
    hdr += ["# Generated by tools/gen-tetragon-lib.py - edit the generator, not this file."]
    body = ["apiVersion: cilium.io/v1alpha1", "kind: TracingPolicy", "metadata:", "  name: hardarch-lib-%s" % name, "spec:", "  kprobes:"]
    body += [render_kp(k) for k in kprobes]
    with open("%s/%s-lib-%s.yaml" % (OUT, num, name), "w") as f:
        f.write("\n".join(hdr + body) + "\n")

I4 = [(0, "int")]
def sysnum(call, nargs, types=None):
    return kp(call, [(i, (types or ["int"] * nargs)[i]) for i in range(nargs)], [])

# 61 setuid/setgid to root
def to_root(call, n, idxs):
    return kp(call, [(i, "int") for i in range(n)],
              [sel(margs((i, "Equal", ["0"])), ("NotIn", SETUID_OK)) for i in idxs])
write("61", "setuid-root", "examples/policylibrary/privileges/privileges-setuid-root.yaml + examples/tracingpolicy/sys_setuid.yaml",
      ["A process that is not root switches to uid/gid 0 with setuid/setgid/setreuid/setresuid and is not a login/privilege helper,",
       "systemd or the container runtime: classic exploit finishing step."],
      [to_root("__x64_sys_setuid", 1, [0]), to_root("__x64_sys_setgid", 1, [0]),
       to_root("__x64_sys_setreuid", 2, [0, 1]), to_root("__x64_sys_setresuid", 3, [0, 1])])

# 62 setuid/setgid bit set by chmod
def chmod_kp(call, n, modeidx, first_type, ignore=False):
    names = {"__x64_sys_chmod": ["string", "int"], "__x64_sys_fchmod": ["int", "int"], "__x64_sys_fchmodat": ["int", "string", "int"],
             "__x64_sys_fchmodat2": ["int", "string", "int", "int"]}[call]
    args = list(enumerate(names))
    return kp(call, args, [sel(margs((modeidx, "Mask", ["2048", "1024"])), ("NotIn", PKG + ["/usr/bin/systemd-tmpfiles"], True), True)], ignore=ignore)
write("62", "setuid-bit", "examples/policylibrary/privileges/privileges-raise.yaml (idea) + examples/tracingpolicy/sys_setuid.yaml (syscall form)",
      ["chmod/fchmod/fchmodat with the setuid (04000) or setgid (02000) bit: the way an attacker leaves a root backdoor.",
       "pacman (with its hooks and scriptlets) and systemd-tmpfiles are the only legitimate callers.",
       "Host mount namespace only: podman unpacking an image layer (own mount namespace, chroot) restores setuid files such as /usr/bin/su."],
      [chmod_kp("__x64_sys_chmod", 2, 1, "string"), chmod_kp("__x64_sys_fchmod", 2, 1, "int"),
       chmod_kp("__x64_sys_fchmodat", 3, 2, "int"), chmod_kp("__x64_sys_fchmodat2", 4, 2, "int", ignore=True)])

# 63 persistence writes (host mount namespace only, like 20/90)
PERSIST_PREFIX = ["/etc/cron.d/", "/etc/cron.daily/", "/etc/cron.hourly/", "/etc/cron.weekly/", "/etc/cron.monthly/", "/etc/crontab", "/var/spool/cron/",
                  "/var/spool/at/", "/etc/anacrontab", "/etc/profile", "/etc/profile.d/", "/etc/bash.bashrc", "/etc/bashrc", "/etc/environment", "/etc/ld.so.conf",
                  "/etc/xdg/autostart/", "/etc/udev/rules.d/", "/etc/modules-load.d/", "/etc/modprobe.d/", "/etc/NetworkManager/dispatcher.d/", "/etc/polkit-1/",
                  "/etc/security/", "/etc/systemd/user/", "/etc/containers/systemd/", "/etc/sysctl.d/", "/etc/hardarch/", "/etc/nftables.d/", "/etc/ssh/"]
PERSIST_HOME = ["/.bashrc", "/.bash_profile", "/.bash_login", "/.profile", "/.zshrc", "/.zprofile", "/.xprofile", "/.xinitrc", "/.xsessionrc", "/authorized_keys", "/authorized_keys2"]
PERSIST_UNITS = [".service", ".timer", ".path", ".socket"]
PERSIST_OK = ("NotIn", PKG, True)
fp = lambda s: kp("security_file_permission", [(0, "file"), (1, "int")], s, syscall=False)
write("63", "persistence-writes", "examples/tracingpolicy/filename_monitoring_filtered.yaml + examples/tracingpolicy/openat_write.yaml",
      ["Writes (MAY_WRITE) that plant persistence: cron/at, shell profiles and rc files, authorized_keys, udev/modprobe/modules-load,",
       "NetworkManager dispatcher, polkit, user and container systemd units, /etc/hardarch and nftables. Only pacman and its children are exempt.",
       "Host mount namespace only (see 20-credential-files): image-layer unpacking writes into a chroot."],
      [fp([sel(margs((0, "Prefix", PERSIST_PREFIX), (1, "Mask", ["2"])), PERSIST_OK, True),
           sel(margs((0, "Postfix", PERSIST_HOME), (1, "Mask", ["2"])), PERSIST_OK, True),
           sel(margs((0, "Postfix", PERSIST_UNITS), (1, "Mask", ["2"])), PERSIST_OK, True)])])

# 64 tamper writes
KHOOKS = ["/proc/sys/kernel/core_pattern", "/proc/sys/kernel/modprobe", "/proc/sys/kernel/hotplug", "/proc/sys/kernel/poweroff_cmd",
          "/proc/sys/kernel/yama/ptrace_scope", "/proc/sys/kernel/kptr_restrict", "/proc/sys/kernel/randomize_va_space", "/proc/sys/vm/mmap_min_addr",
          "/proc/sysrq-trigger", "/sys/kernel/uevent_helper"]
SYSCTL_OK = ("NotIn", ["/usr/lib/systemd/systemd-sysctl"] + PKG, True)
write("64", "tamper-writes", "examples/tracingpolicy/openat_write.yaml + examples/tracingpolicy/host-changes (idea)",
      ["Writes that disarm the host: kernel helper hooks (core_pattern, modprobe, uevent_helper, binfmt_misc, usermodehelper, cgroup release_agent),",
       "security sysctls, the SELinux enforce/disable/load files, and the audit and Tetragon logs. Exempt: systemd-sysctl, the SELinux tools,",
       "auditd and Tetragon themselves."],
      [fp([sel(margs((0, "Equal", KHOOKS), (1, "Mask", ["2"])), SYSCTL_OK, True),
           sel(margs((0, "Prefix", ["/proc/sys/kernel/usermodehelper/", "/proc/sys/fs/binfmt_misc/"]), (1, "Mask", ["2"])), SYSCTL_OK, True),
           sel(margs((0, "Postfix", ["/release_agent"]), (1, "Mask", ["2"])), SYSCTL_OK, True),
           sel(margs((0, "Equal", ["/sys/fs/selinux/enforce", "/sys/fs/selinux/disable", "/sys/fs/selinux/load"]), (1, "Mask", ["2"])),
               ("NotIn", ["/usr/lib/systemd/systemd", "/usr/bin/load_policy", "/usr/bin/semodule", "/usr/bin/setsebool", "/usr/bin/setfiles", "/usr/bin/restorecon"])),
           sel(margs((0, "Prefix", ["/var/log/audit/", "/var/log/tetragon/"]), (1, "Mask", ["2"])),
               ("NotIn", ["/usr/bin/auditd", "/usr/bin/tetragon", "/usr/bin/logrotate"]))])])

# 65 process memory
write("65", "process-memory", "examples/tracingpolicy/sys_ptrace.yaml (idea; process_vm_* and ptrace write requests are new)",
      ["Writing or reading another process' memory without ptrace attach: process_vm_writev/readv, and the ptrace requests that modify a tracee",
       "(POKETEXT/POKEDATA/POKEUSER/SETREGS/SETFPREGS/SETREGSET) - code injection. Nobody on this image does this routinely (no gdb, no strace in the base)."],
      [kp("__x64_sys_process_vm_writev", [], [sel()]),
       kp("__x64_sys_process_vm_readv", [], [sel(bins=("NotIn", ["/usr/bin/tetragon"]))]),
       kp("__x64_sys_ptrace", [(0, "int"), (1, "int")], [sel(margs((0, "Equal", ["4", "5", "6", "13"]))), sel(margs((0, "Equal", ["15", "16901"])))])])

# 66 secret reads
BROWSERS = ["/librewolf", "/firefox", "/chromium", "/chrome", "/keepassxc", "/thunderbird", "/gnome-keyring-daemon", "/gcr-prompter"]
write("66", "secret-reads", "examples/tracingpolicy/lsm_file_open.yaml (hook), examples/tracingpolicy/filename_monitoring_filtered.yaml",
      ["Opens of private keys and stored secrets by a program that is not the owner of those files: ssh/host private keys,",
       "browser password and cookie stores, KeePass databases, NetworkManager connection secrets, TLS private keys.",
       "(/etc/shadow reads are already reported by 20-credential-files.)"],
      [kp("security_file_open", [(0, "file")], [
          sel(margs((0, "Postfix", ["/id_rsa", "/id_ed25519", "/id_ecdsa", "/id_dsa", "/ssh_host_rsa_key", "/ssh_host_ed25519_key", "/ssh_host_ecdsa_key"])), ("NotIn", SSH_TOOLS)),
          sel(margs((0, "Postfix", ["/logins.json", "/key4.db", "/cookies.sqlite", "/Login Data", "/Cookies", ".kdbx"])), ("NotPostfix", BROWSERS)),
          sel(margs((0, "Prefix", ["/etc/NetworkManager/system-connections/", "/etc/ssl/private/"])),
              ("NotIn", ["/usr/bin/NetworkManager", "/usr/bin/lightdm"] + SYSTEMD))], syscall=False)])

# 67 module loading
write("67", "module-load", "examples/policylibrary/modules.yaml + examples/tracingpolicy/host-changes/monitor-kernel-modules.yaml",
      ["Kernel code from outside /usr/lib/modules (READING_MODULE file reads), init_module/delete_module, kexec_load/kexec_file_load.",
       "On a booted image modules_disabled=1 blocks all of them; the attempt itself is the signal (finit_module is in 40-ptrace-modules)."],
      [kp("security_kernel_read_file", [(0, "file"), (1, "int")],
          [sel(margs((0, "NotPrefix", ["/usr/lib/modules/"]), (1, "Equal", ["2"])))], syscall=False),
       kp("__x64_sys_init_module", [(0, "int")], [sel()]),
       kp("__x64_sys_delete_module", [(0, "string")], [sel()]),
       kp("__x64_sys_kexec_load", [(0, "int")], [sel()], ignore=True),
       kp("__x64_sys_kexec_file_load", [(0, "int")], [sel()], ignore=True)])

# 68 mounts
write("68", "mount-ops", "examples/tracingpolicy/sys_mount.yaml + examples/tracingpolicy/sys_pivot_root.yaml",
      ["mount/umount2/move_mount/pivot_root/chroot by anything but systemd, the container runtime, mount tools and udisks.",
       "This is the first step of 'unshare -m' tricks against the file-path rules (see docs/MONITORING.md, residual risk)."],
      [kp("__x64_sys_mount", [(0, "string"), (1, "string"), (2, "string")], [sel(bins=("NotIn", MOUNT_OK))]),
       kp("__x64_sys_umount", [(0, "string")], [sel(bins=("NotIn", MOUNT_OK))], ignore=True),
       kp("__x64_sys_move_mount", [(0, "int")], [sel(bins=("NotIn", MOUNT_OK))], ignore=True),
       kp("__x64_sys_pivot_root", [(0, "string"), (1, "string")], [sel(bins=("NotIn", MOUNT_OK))]),
       kp("__x64_sys_chroot", [(0, "string")], [sel(bins=("NotIn", MOUNT_OK))])])

# 69 namespaces
write("69", "namespace-ops", "examples/tracingpolicy/sandbox/linux-namespaces/*.yaml (idea) + examples/policylibrary/privileges/privileges-raise.yaml",
      ["unshare() that creates a mount, PID, network, IPC, UTS or cgroup namespace, and setns(), by anything but systemd, the container runtime and",
       "bubblewrap. (User namespaces are reported by 60-userns.)"],
      [kp("__x64_sys_unshare", [(0, "int")],
          [sel(margs((0, "Mask", ["1845624832"])), ("NotIn", NS_OK))]),
       kp("__x64_sys_setns", [(0, "int"), (1, "int")], [sel(bins=("NotIn", NS_OK))])])

# 71 memfd_create by shells/interpreters (fileless stagers)
MEMFD_BINS = SHELLS + ["/usr/bin/perl", "/usr/bin/ruby", "/usr/bin/php", "/usr/bin/lua", "/usr/bin/luajit", "/usr/bin/awk", "/usr/bin/gawk"] + NETTOOLS
write("71", "memfd-create", "examples/tracingpolicy/lsm_bprm_check.yaml (idea; memfd_create is new)",
      ["memfd_create() by a shell, perl, ruby, php, lua, awk or netcat/socat: staging an in-memory payload for fileless execution.",
       "Why here and not in 11-fileless-exec: Tetragon reports an EMPTY path for a memfd in the bprm_check_security hook, so the path rules",
       "of 11-fileless-exec never match a memfd exec (verified in the test VM); the exec itself is caught by the Loki rule HardarchFilelessExec.",
       "python is not listed: libffi/ctypes use memfd_create legitimately."],
      [kp("__x64_sys_memfd_create", [(0, "string"), (1, "int")], [sel(bins=("In", MEMFD_BINS))])])

# 72 net tools connect
write("72", "nettools-connect", "examples/tracingpolicy/tcp-connect.yaml + examples/tracingpolicy/tcp-connect-with-selectors.yaml",
      ["TCP connect from netcat/socat/telnet/nmap/ruby/php/lua/node. 50-reverse-shell already kills shells, python, perl, awk and openssl;",
       "this reports the rest of the usual reverse-shell and tunnel tools."],
      [kp("tcp_connect", [(0, "sock")], [sel(bins=("In", NETTOOLS + ["/usr/bin/ruby", "/usr/bin/php", "/usr/bin/lua", "/usr/bin/luajit", "/usr/bin/node", "/usr/bin/nodejs", "/usr/bin/tclsh"]))], syscall=False)])

# 73 listen
write("73", "listen-interpreters", "examples/tracingpolicy/tcp-listen.yaml (idea; listen() syscall instead of inet_csk_listen_start, which is not hit on the 7.x kernel)",
      ["A shell or interpreter or netcat/socat starts listening on a TCP port (bind shell, ad-hoc file server, tunnel end point)."],
      [kp("__x64_sys_listen", [(0, "int"), (1, "int")], [sel(bins=("In", SHELLS + INTERP + NETTOOLS)), sel(bins=("Prefix", ["/usr/bin/python"]))])])

# 74 bpf attach
write("74", "bpf-attach", "examples/policylibrary/bpf.yaml",
      ["bpf() commands that ATTACH or hook programs: PROG_ATTACH (8), PROG_DETACH (9), RAW_TRACEPOINT_OPEN (17), LINK_CREATE (28) by a program",
       "that is not Tetragon, systemd or the BPF tooling. Complements 70-bpf-load (PROG_LOAD)."],
      [kp("__x64_sys_bpf", [(0, "int")], [sel(margs((0, "Equal", ["8", "9", "17", "28"])), ("NotIn", BPF_OK))])])

# 75 credential links
CREDS = ["/etc/passwd", "/etc/shadow", "/etc/gshadow", "/etc/sudoers", "/etc/group"]
write("75", "credential-links", "examples/tracingpolicy/hardlink-observe.yaml + examples/tracingpolicy/symlink-observe.yaml",
      ["Hard or symbolic links to the account databases and sudoers (a way around path-based rules and a classic privilege-escalation primitive)."],
      [kp("__x64_sys_symlinkat", [(0, "string"), (1, "int"), (2, "string")], [sel(margs((0, "Equal", CREDS)), ("NotIn", PKG, True))]),
       kp("__x64_sys_linkat", [(0, "int"), (1, "string"), (2, "int"), (3, "string")], [sel(margs((1, "Equal", CREDS)), ("NotIn", PKG, True))]),
       kp("__x64_sys_link", [(0, "string"), (1, "string")], [sel(margs((0, "Equal", CREDS)), ("NotIn", PKG, True))]),
       kp("__x64_sys_symlink", [(0, "string"), (1, "string")], [sel(margs((0, "Equal", CREDS)), ("NotIn", PKG, True))])])

# 76 container escape / exploit primitives
write("76", "exploit-primitives", "examples/tracingpolicy/fd_install_ns_host.yaml (idea)",
      ["Syscalls used in container escapes and kernel exploits and unused on a desktop: open_by_handle_at (shocker), pidfd_getfd (steal fds),",
       "userfaultfd (race widening). Exempt: container runtime, systemd, QEMU/libvirt (userfaultfd for post-copy migration)."],
      [kp("__x64_sys_open_by_handle_at", [(0, "int")], [sel(bins=("NotIn", SYSTEMD + CONTAINER))]),
       kp("__x64_sys_pidfd_getfd", [(0, "int"), (1, "int")], [sel(bins=("NotIn", SYSTEMD + CONTAINER))]),
       kp("__x64_sys_userfaultfd", [(0, "int")], [sel(bins=("NotIn", ["/usr/bin/qemu-system-x86_64", "/usr/bin/virtqemud"]))])])

if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    print("wrote", OUT)
