# User-space shadow stack (SHSTK)

## How glibc decides whether to enable the shadow stack

glibc 2.44 (Arch, `--enable-cet`) enables the user-space shadow stack for a process only if
the executable AND every library from `DT_NEEDED` (including the loader) carry the
`GNU_PROPERTY_X86_FEATURE_1_SHSTK` property in `.note.gnu.property`. A single unmarked
object is enough for the shadow stack to be silently turned off for the process (the protection is gone).

Worse: if a process already runs with the shadow stack and then calls `dlopen()` on an unmarked
object, the call FAILS (`rebuild shared object with SHSTK support enabled`).
This breaks plugins and modules: for example `libfreeblpriv3.so` (NSS) is loaded from `libsoftokn3.so`,
GStreamer/Mesa/Xorg load plugins and drivers. So unmarked plugins are not acceptable in the set:
they are either marked or removed.

Kernel: `CONFIG_X86_USER_SHADOW_STACK=y`. Needs a CPU with CET (Zen 3 and newer, Intel 11th generation and newer).

## What gets marked automatically and what does not

GCC/Clang mark C/C++ output themselves with `-fcf-protection` (on by default in Arch's flags).
Unmarked output comes from:

- assembler objects without `.note.gnu.property`;
- Rust (the standard library is built without cf-protection);
- Fortran without `-fcf-protection`;
- dependencies such as libunwind and LLVM.

Forcing the mark at link time: `-Wl,-z,shstk`. This is correct only for code with plain
`call`/`ret` (leaf SIMD/crypto functions, ordinary Rust). Code that switches stacks
(coroutines, `stacker`/`corosensei`, setjmp-like asm) must not be marked this way.
Stack unwinding through libgcc_s supports the shadow stack.

## Which packages are patched (`world/patches/<pkgbase>.sh`)

| package | reason | fix |
|---|---|---|
| zstd | `huf_decompress_amd64.S` unmarked | `LDFLAGS+=-Wl,-z,shstk` (asm: plain push/pop/call/ret) |
| gnutls | cryptogams AES-NI/GHASH/SHA asm | `-Wl,-z,shstk`, hardware acceleration stays |
| b3sum (libblake3) | SIMD asm + Rust binary | `-Wl,-z,shstk` for cmake and cargo |
| glycin, librsvg | Rust | `RUSTFLAGS+=-C link-arg=-Wl,-z,shstk`; Cargo.lock has no stack-switching crates |
| nss | asm in freebl (intel-gcm, mpi, sha) | `LDFLAGS` (gyp/ninja honours it) |
| xorg-server | libunwind is unmarked | `-D libunwind=false`, dependency removed |
| mesa | libLLVM/libclang are unmarked | only the `mesa` package, no LLVM: radeonsi (ACO) + softpipe, VA-API kept; Vulkan, rusticl and other drivers are not built |
| gstreamer | libunwind/libdw; Rust (gst-ptp-helper) | `libunwind=disabled`, `libdw=disabled`, `RUSTFLAGS` |
| lapack | Fortran without cf-protection | `-fcf-protection` in `CMAKE_Fortran_FLAGS` for both builds |
| aom, svt-av1, libvpx | SIMD asm (yasm/nasm) without `.note.gnu.property`, the projects have no CET option | `LDFLAGS+=-Wl,-z,shstk` (leaf functions, call/ret) |
| libdv | `.S` files only with `.note.GNU-stack` | `LDFLAGS+=-Wl,-z,shstk` |
| libimagequant, rav1e, aardvark-dns, netavark, zram-generator, arch-audit | Rust | `RUSTFLAGS+=-C link-arg=-Wl,-z,shstk` in build() AND package() (`cargo install`/`make install` rebuild); Cargo.lock has no stacker/psm/corosensei/context/generator/may |
| criu | `plugins/*/Makefile` set their own `PLUGIN_CFLAGS`, CFLAGS are ignored | `-fcf-protection=full` in `PLUGIN_CFLAGS` (the compiler marks the output itself) |
| libxdp | test programs `usr/share/xdp-tools/tests/libxdp/*` (statically linked) | not shipped |
| pinentry | `CXXFLAGS="-std=c++17" ./configure` wipes all makepkg flags | `CXXFLAGS="$CXXFLAGS -std=c++17"` |
| mkinitcpio-busybox | `!buildflags` and unmarked SHA1/SHA256 asm (`*_HWACCEL`) | `-fcf-protection=full` in busybox CFLAGS, `*_HWACCEL` off |
| bpf (linux-tools) | the kernel build system ignores CFLAGS, bpftool links libLLVM | `EXTRA_CFLAGS=-fcf-protection=full`, `SKIP_LLVM=1` (libbfd instead of libLLVM); only the bpf package is built |
| syslinux | `!buildflags`: host utilities without cf-protection | `-fcf-protection=full` in the linux/extlinux/mtools/utils Makefiles; boot modules (BIOS/EFI) are not Linux processes: `usr/lib/syslinux/*` in the allow-list; no efi32 (no multilib) |
| grub | `build()` does `unset CFLAGS` (needed for TARGET), and `HOST_CFLAGS` is empty: 25 host utilities (`grub-install`, `grub-mkimage`, `grub-editenv`, `grub-probe`, ...) unmarked | `./configure HOST_CFLAGS=-fcf-protection=full` plus a separate `make -C grub-core/lib/gnulib CFLAGS=-fcf-protection=full` (the bundled gnulib only takes `CFLAGS`, and one unmarked object in `libgnu.a` removes the mark from the whole binary; `CFLAGS` cannot go to configure because it would reach the 32-bit TARGET build) (`world/patches/grub.sh`); `usr/lib/grub/i386-pc/kernel.img` (BIOS image, TARGET_CFLAGS, not a Linux process) in `grub.shstk-allow` |
| python-protobuf (pkgbase protobuf) | `_message.cpython-314*.so` (upb) is built by Bazel (`//python/dist:binary_wheel`) with its own toolchain and does not see makepkg CFLAGS/LDFLAGS | `bazel_options+=(--copt=-fcf-protection=full)` (`world/patches/protobuf.sh`; Bazel links with ld.gold, which carries the IBT/SHSTK marks over from the objects; `-z shstk` is not needed and gold does not know it) |
| strace, gperftools | link with libunwind (see below) | `--with-libdw` (elfutils) / `--disable-libunwind` (frame pointers) |

### The IBT check and `.shstk-allow`

`world/build-one.sh` requires BOTH IBT and SHSTK on every ELF. Forcing the mark with `-z shstk` sets only SHSTK: IBT
stays only if all input objects carry it, and asm without `endbr64` and Rust (std) do not. Linux does not
enforce IBT in user space, and for glibc only SHSTK matters, so such files are listed in
`world/patches/<pkgbase>.shstk-allow` (aom, svt-av1, libvpx, libdv, libimagequant, rav1e, aardvark-dns, netavark,
zram-generator, arch-audit, gmp, dav1d), and SHSTK is checked by hand with `readelf -n`. Note: the earlier
zstd/gnutls/b3sum/glycin/librsvg/nss patches use the same `-z shstk` and for the same reason may show an IBT-only
mismatch; they then need a `.shstk-allow` too (or the check relaxed to SHSTK only).

After the build every ELF is checked with `readelf -n` for SHSTK. Exceptions are listed in
`world/patches/<pkgbase>.shstk-allow` (one glob per line, path inside the package).

Consequence for mesa: no Vulkan (RADV), no OpenCL, no llvmpipe. Only the AMD iGPU through radeonsi and
the software softpipe (slow).

## What stays unmarked

- Go binaries (podman, tetragon etc.): Go cannot set the mark, and the shadow stack is not enabled for these processes.
  This is not a breakage: the process just runs without the protection.
- GStreamer plugins that link unmarked external libraries (the plugins themselves
  are marked): dv (libdv), vpx (libvpx), openh264, x265, aom, svtav1, svthevcenc, onnx
  (onnxruntime), wpe2 (WPEWebKit), qmlgl (Qt5). If a process already runs with the shadow stack, `dlopen`
  of such a plugin fails, and gst-plugin-scanner simply does not register the plugin
  (the application does not crash). If an application loads such a plugin before the protection is enabled,
  the shadow stack is not enabled for it.
- libheif pulls in libx265/libaom/libopenh264: the HEIF loader in glycin runs without the shadow stack.
- libunwind (nongnu 1.8.3): no shadow stack support (no `incssp`/`rdssp` in the sources), and `unw_resume`,
  `setcontext` and `libunwind-setjmp` transfer control without a matching `ret`, i.e. they break the shadow stack. Forcing
  the mark is not allowed. A plain stack walk (`unw_step`) is safe, but the library itself stays unmarked, and any
  process that has it in DT_NEEDED loses the shadow stack. Consumers in the world: strace, gperftools (both fixed:
  libdw / frame pointers), sysprof (GUI profiler, not in the image; `libsysprof-capture` does not use libunwind),
  xorg-server and gstreamer (removed earlier). Nothing in the image may link libunwind.
- `usr/bin/captree` (libcap) is Go: `libcap.shstk-allow`. The Go binaries tetragon, podman, quadlet, rootlessport: see above.
- gmp and dav1d: SHSTK present (gmp: `-z shstk` from the PKGBUILD, dav1d: the note in x86inc.asm), only IBT is missing: `.shstk-allow`.
- lib32-* (multilib, ELFCLASS32; glibc produces 280 such objects, libtool lib32-libltdl): the Linux user-space shadow stack
  exists only for 64-bit. `tools/shstk-closure.py` skips ELF32, `tools/repo-assemble.py` does not put `lib32-*` from `world/out`
  into the repository (the images do not need them); `libtool.shstk-allow` covers `usr/lib32/libltdl.so*` until the check in build-one.sh
  skips ELF32.
- Everything not built by us and not in the list above.

## Runtime check

The build server has no CET, so it can only be checked on the target machine (needs a CPU with CET, see above):

    grep -m1 -o user_shstk /proc/cpuinfo
    cat /proc/<pid>/status | grep -i shstk      # x86_Thread_features: shstk wrss

Signs of trouble: `rebuild shared object with SHSTK support enabled` errors in stderr/journal,
failures on `dlopen` (NetworkManager, GTK applications, Xorg modules, GStreamer plugins), `SIGSEGV`
with `#CP` (control protection) in `dmesg`.

## Escape hatch

The kernel command line parameter `clearcpuid=user_shstk` turns the user-space shadow stack off
entirely (glibc sees that it is unavailable and works as before). Add it in the boot loader for one
boot without a rebuild. Permanently: in the boot loader config.

## Packages added to world for the live ISO

dialog, gptfdisk, squashfs-tools, syslinux, bpf (pkgbase linux-tools; the other split packages are not built: `world/patches/linux-tools.sh`)
were appended to `/srv/hardarch/world/bases.txt` (snapshot versions; backup `bases.txt.pre-shstk2`), the PKGBUILD repositories were fetched
with `tools/world-fetch.sh`, the dependencies downloaded with `tools/world-snap-download.sh`. The live ISO takes the SELinux variants from our repository
(`installer/iso-packages.txt`: pam, pambase, coreutils, findutils, iproute2, psmisc, shadow, util-linux, systemd, dbus, dbus-broker,
systemd-libs, systemd-sysvcompat, util-linux-libs); there are no Arch originals left in the live closure.
Note on dialog: `invisible-mirror.net` serves bots an HTML page "One moment, please..." instead of the tgz (7 KB, it lands in srcdest and
fails sha512); the source is placed into srcdest byte-identical (the sha512 from the PKGBUILD matched) from invisible-island.net.
