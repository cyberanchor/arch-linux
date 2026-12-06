#!/usr/bin/python3 -I
"""Match our packages (by pkgbase, upstream version) against the Debian security tracker (sid status).

usage: scan_debian.py debian.json kev.json repo-meta.json <pkglist> <out-prefix>
pkglist: "name version" lines (pacman -Q of the image). Packages are grouped by pkgbase (repo-meta.json).
Verdicts per CVE (Debian sid entry of the mapped source package):
  older      our upstream version < upstream part of Debian's fixed_version  -> likely vulnerable
  same       equal upstream versions: Debian fixed it with a patch; we may lack that patch -> check
  open       not fixed in Debian sid (unfixed upstream, or Debian lags) -> check
Skipped: fixed_version "0" (Debian: not affected), urgency "unimportant", our version newer than the fix.
"""
import json, re, sys
import os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from scan_arch_tracker import rpmvercmp

# Arch pkgbase -> Debian source package, where the names differ
ALIAS = {
    "glib2": "glib2.0", "gtk3": "gtk+3.0", "gtk4": "gtk4", "pango": "pango1.0", "gdk-pixbuf2": "gdk-pixbuf",
    "libtiff": "tiff", "libpng": "libpng1.6", "freetype2": "freetype", "xz": "xz-utils", "gnutls": "gnutls28",
    "libgcrypt": "libgcrypt20", "gnupg": "gnupg2", "sqlite": "sqlite3", "networkmanager": "network-manager",
    "wpa_supplicant": "wpa", "lua": "lua5.4", "zstd": "libzstd", "libnl": "libnl3", "libcap": "libcap2",
    "grub": "grub2", "amd-ucode": "amd64-microcode", "cyrus-sasl": "cyrus-sasl2", "libtasn1": "libtasn1-6",
    "gstreamer": "gstreamer1.0", "gst-plugins-base": "gst-plugins-base1.0", "gst-plugins-good": "gst-plugins-good1.0",
    "gst-plugins-bad": "gst-plugins-bad1.0", "gst-plugins-ugly": "gst-plugins-ugly1.0", "gst-libav": "gst-libav1.0",
    "xorg-xwayland": "xwayland", "xorg-server": "xorg-server", "libsoup3": "libsoup3", "libsoup": "libsoup2.4",
    "python": "python3.14", "openjpeg2": "openjpeg2", "edk2": "edk2", "edk2-ovmf": "edk2", "polkit": "policykit-1",
    "webkit2gtk-4.1": "webkit2gtk", "webkitgtk-6.0": "webkit2gtk", "libjpeg-turbo": "libjpeg-turbo",
    "libx11": "libx11", "libxml2": "libxml2", "imagemagick": "imagemagick", "pcre2": "pcre2",
    "e2fsprogs": "e2fsprogs", "util-linux": "util-linux", "shadow": "shadow", "pam": "pam", "krb5": "krb5",
    "libssh": "libssh", "libssh2": "libssh2", "openssh": "openssh", "curl": "curl", "openssl": "openssl",
    "libarchive": "libarchive", "expat": "expat", "glibc": "glibc", "binutils": "binutils",
    "podman": "libpod", "containers-common": "golang-github-containers-common", "netavark": "rust-netavark",
    "aardvark-dns": "rust-aardvark-dns", "qemu": "qemu", "spice": "spice", "spice-gtk": "spice-gtk",
    "libvirt": "libvirt", "dnsmasq": "dnsmasq", "swtpm": "swtpm", "libtpms": "libtpms", "seabios": "seabios",
    "libwebp": "libwebp", "libheif": "libheif", "libde265": "libde265", "libvpx": "libvpx", "ffmpeg": "ffmpeg",
    "harfbuzz": "harfbuzz", "fontconfig": "fontconfig", "cairo": "cairo", "pixman": "pixman", "giflib": "giflib",
    "librsvg": "librsvg", "poppler": "poppler", "ghostscript": "ghostscript", "libxslt": "libxslt",
    "icu": "icu", "nss": "nss", "nspr": "nspr", "dbus": "dbus", "systemd": "systemd", "sudo": "sudo",
    "bash": "bash", "coreutils": "coreutils", "tar": "tar", "cpio": "cpio", "gzip": "gzip", "bzip2": "bzip2",
    "zlib": "zlib", "lz4": "lz4", "perl": "perl", "vim": "vim", "nano": "nano", "less": "less",
    "linux-tools": "linux", "libsndfile": "libsndfile", "pipewire": "pipewire", "wireplumber": "wireplumber",
    "mesa": "mesa", "libdrm": "libdrm", "wayland": "wayland", "libinput": "libinput", "libxkbcommon": "libxkbcommon",
    "chrony": "chrony", "nftables": "nftables", "iptables": "iptables", "iproute2": "iproute2", "tcpdump": "tcpdump",
    "libpcap": "libpcap", "elfutils": "elfutils", "strace": "strace", "audit": "audit", "aide": "aide",
    "cryptsetup": "cryptsetup", "lvm2": "lvm2", "kmod": "kmod", "busybox": "busybox", "syslinux": "syslinux",
    "unzip": "unzip", "zip": "zip", "p7zip": "p7zip", "libzip": "libzip", "libyaml": "libyaml", "json-c": "json-c",
    "jansson": "jansson", "nghttp2": "nghttp2", "nghttp3": "nghttp3", "ngtcp2": "ngtcp2", "c-ares": "c-ares",
    "libidn2": "libidn2", "libpsl": "libpsl", "brotli": "brotli", "openldap": "openldap", "gpgme": "gpgme",
    "libksba": "libksba", "libassuan": "libassuan", "libgpg-error": "libgpg-error", "nettle": "nettle",
    "gmp": "gmp", "libsodium": "libsodium", "libseccomp": "libseccomp", "libselinux": "libselinux",
    "accountsservice": "accountsservice", "udisks2": "udisks2", "gvfs": "gvfs", "upower": "upower",
    "lightdm": "lightdm", "xterm": "xterm", "vte3": "vte2.91", "thunar": "thunar", "xfce4-session": "xfce4-session",
    "xfwm4": "xfwm4", "xfce4-panel": "xfce4-panel", "xfdesktop": "xfdesktop", "libxfce4ui": "libxfce4ui",
    "mousepad": "mousepad", "gtksourceview4": "gtksourceview4", "libtirpc": "libtirpc", "libusb": "libusb-1.0",
    "usbutils": "usbutils", "pciutils": "pciutils", "dosfstools": "dosfstools", "exfatprogs": "exfatprogs",
    "ntfs-3g": "ntfs-3g", "fuse3": "fuse3", "fuse2": "fuse", "squashfs-tools": "squashfs-tools", "gptfdisk": "gdisk",
    "parted": "parted", "efibootmgr": "efibootmgr", "mtools": "mtools", "dialog": "dialog", "newt": "newt",
    "ncurses": "ncurses", "readline": "readline", "file": "file", "findutils": "findutils", "grep": "grep",
    "sed": "sed", "gawk": "gawk", "diffutils": "diffutils", "procps-ng": "procps", "psmisc": "psmisc",
    "inetutils": "inetutils", "rsync": "rsync", "wget": "wget", "htop": "htop", "lsof": "lsof",
    "ldns": "ldns", "unbound": "unbound", "suricata": "suricata", "libvpl": "libvpl", "x265": "x265",
    "aom": "aom", "dav1d": "dav1d", "svt-av1": "svt-av1", "libavif": "libavif", "libjxl": "jpeg-xl",
    "openexr": "openexr", "libraw": "libraw", "lcms2": "lcms2", "libexif": "libexif", "exiv2": "exiv2",
    "libmspack": "libmspack", "cups": "cups", "avahi": "avahi", "bluez": "bluez", "libsecret": "libsecret",
    "gnome-keyring": "gnome-keyring", "at-spi2-core": "at-spi2-core", "glycin": "glycin", "libgsf": "libgsf",
    "libtool": "libtool", "gcc": "gcc-16", "llvm": "llvm-toolchain-21", "rust": "rustc", "go": "golang-1.25",
    "bpftrace": "bpftrace", "bcc": "bpfcc", "criu": "criu", "crun": "crun", "conmon": "conmon",
    "buildah": "golang-github-containers-buildah", "skopeo": "skopeo", "passt": "passt", "slirp4netns": "slirp4netns",
    "fuse-overlayfs": "fuse-overlayfs", "virt-manager": "virt-manager", "libosinfo": "libosinfo",
    "python-cryptography": "python-cryptography", "python-urllib3": "python-urllib3", "python-requests": "requests",
    "python-jinja": "jinja2", "python-setuptools": "setuptools", "python-pip": "python-pip", "python-pillow": "pillow",
    "python-lxml": "lxml", "python-yaml": "pyyaml", "python-twisted": "twisted", "python-idna": "python-idna",
    "python-certifi": "python-certifi", "libxpm": "libxpm", "libxi": "libxi",
    "libxrender": "libxrender", "libxext": "libxext", "libxfixes": "libxfixes", "libxrandr": "libxrandr",
    "libxcb": "libxcb", "libxt": "libxt", "libxmu": "libxmu", "libxv": "libxv", "libxcursor": "libxcursor",
    "libice": "libice", "libsm": "libsm", "xorg-xrdb": "x11-xserver-utils", "xorg-xauth": "xauth",
    "xorg-xkbcomp": "x11-xkb-utils", "libfido2": "libfido2", "libcbor": "libcbor", "pcsclite": "pcsc-lite",
    "openjph": "openjph", "libsixel": "libsixel", "fribidi": "fribidi", "libass": "libass", "libbluray": "libbluray",
    "libdvdread": "libdvdread", "libmodplug": "libmodplug", "libopenmpt": "libopenmpt", "flac": "flac",
    "libvorbis": "libvorbis", "libogg": "libogg", "opus": "opus", "speex": "speex", "wavpack": "wavpack",
    "mpg123": "mpg123", "lame": "lame", "taglib": "taglib", "libsamplerate": "libsamplerate",
    "openh264": "openh264", "libmysofa": "libmysofa", "zimg": "zimg", "vid.stab": "vid.stab",
    "libvmaf": "vmaf", "libplacebo": "libplacebo", "shaderc": "shaderc", "spirv-tools": "spirv-tools",
    "glslang": "glslang", "vulkan-icd-loader": "vulkan-loader", "libva": "libva", "libvdpau": "libvdpau",
    "libepoxy": "libepoxy", "libglvnd": "libglvnd", "graphite": "graphite2", "libthai": "libthai",
    "libdatrie": "libdatrie", "hunspell": "hunspell", "enchant": "enchant-2", "aspell": "aspell",
    "tinysparql": "tinysparql", "libgudev": "libgudev", "libmbim": "libmbim", "libqmi": "libqmi",
    "modemmanager": "modemmanager", "ppp": "ppp", "iw": "iw", "dhcpcd": "dhcpcd", "libndp": "libndp",
    "libteam": "libteam", "newt": "newt", "slang": "slang2", "gpm": "gpm", "keyutils": "keyutils",
    "libnfnetlink": "libnfnetlink", "libnetfilter_conntrack": "libnetfilter-conntrack", "libmnl": "libmnl",
    "libnftnl": "libnftnl", "ipset": "ipset", "conntrack-tools": "conntrack-tools", "ethtool": "ethtool",
    "pciutils": "pciutils", "hwdata": "hwdata", "smartmontools": "smartmontools", "nvme-cli": "nvme-cli",
    "libnvme": "libnvme", "dmidecode": "dmidecode", "lm_sensors": "lm-sensors", "attr": "attr", "acl": "acl",
    "libxcrypt": "libxcrypt", "libpwquality": "libpwquality", "cracklib": "cracklib2", "passwdqc": "passwdqc",
    "pambase": None, "filesystem": None, "linux-api-headers": None, "linux-hardened-custom": None,
    "lkrg-linux-hardened-custom": "lkrg", "hardarch-config": None, "linux-firmware": None,
}


def upstream(v):
    v = v.split(":", 1)[1] if re.match(r"^\d+:", v) else v
    if "+really" in v:
        v = v.split("+really", 1)[1]
    if "-" in v:
        v = v.rsplit("-", 1)[0]
    v = re.split(r"[+~]", v, 1)[0]
    return v


def main():
    deb = json.load(open(sys.argv[1]))
    kev = {v["cveID"]: v for v in json.load(open(sys.argv[2]))["vulnerabilities"]}
    meta = json.load(open(sys.argv[3]))
    out = sys.argv[5]
    ours = {}
    for line in open(sys.argv[4]):
        if not line.strip():
            continue
        n, v = line.split()[:2]
        b = meta.get(n, {}).get("base", n)
        ours.setdefault(b, (v, []))[1].append(n)
    rows, unmapped, mapped = [], [], []
    for b, (v, names) in sorted(ours.items()):
        bb = b[:-8] if b.endswith("-selinux") and b != "libvirt-selinux" else b
        bb = {"libvirt-selinux": "libvirt", "openssl-3": "openssl", "libnghttp2": "nghttp2", "libnghttp3": "nghttp3",
              "libngtcp2": "ngtcp2", "libsasl": "cyrus-sasl", "libnewt": "newt", "pcre": "pcre3",
              "pambase": "pambase"}.get(bb, bb)
        src = ALIAS.get(bb, bb)
        if src is None:
            continue
        if src not in deb and b.startswith("python-") and b[7:] in deb:
            src = b[7:]
        if src not in deb:
            unmapped.append(b)
            continue
        mapped.append(b)
        if src == "linux":      # kernel handled separately (Debian ships its own kernel)
            continue
        ou = upstream(v)
        for cve, e in deb[src].items():
            sid = e.get("releases", {}).get("sid")
            if not sid:
                continue
            urg = sid.get("urgency", "")
            if urg.startswith("unimportant") or urg == "end-of-life":
                continue
            st, fx = sid.get("status"), sid.get("fixed_version")
            if st == "resolved":
                if fx in (None, "0"):
                    continue
                c = rpmvercmp(ou, upstream(fx))
                if c > 0:
                    continue
                if c == 0:
                    rev = fx.rsplit("-", 1)[1] if "-" in fx else ""
                    if re.fullmatch(r"1|0\.1|1\.0", rev):
                        continue    # fixed by the upstream release itself (first Debian upload of it)
                verdict = "older" if c < 0 else "same"
            elif st == "open":
                verdict = "open"
            else:
                continue
            rows.append(dict(pkgbase=b, pkgs=names, version=v, debian_src=src, cve=cve, verdict=verdict,
                             urgency=urg, debian_fixed=fx, scope=e.get("scope"),
                             kev=cve in kev, desc=(e.get("description") or "")[:240]))
    json.dump(dict(rows=rows, unmapped=unmapped, mapped=mapped), open(out + ".json", "w"), indent=1)
    from collections import Counter
    print("pkgbases:", len(ours), "mapped:", len(mapped), "unmapped:", len(unmapped))
    print("verdicts:", Counter(r["verdict"] for r in rows))
    print("KEV:", sorted({(r["pkgbase"], r["cve"], r["verdict"]) for r in rows if r["kev"]}))


if __name__ == "__main__":
    main()
