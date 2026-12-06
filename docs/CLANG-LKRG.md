# LKRG on the Clang kernel (kCFI, RANDSTRUCT_FULL, ThinLTO): `_stext hash changed` panic

The release image defaults to the GCC kernel + LKRG (`pkgs/gcc`). The Clang kernel stays a second, experimental variant
(`tools/repo-build.sh --kernel clang`, packages in `/srv/hardarch/pkgs/clang`).

## Symptom
An image with the Clang kernel and LKRG panics 15-22 s after boot: `_stext hash changed unexpectedly`, then
`Module hash changed unexpectedly, name nf_nat / nf_conntrack`, `Kernel panic - not syncing: Kernel: 7 checksums changed`.
With `module_blacklist=lkrg` everything works. Without a network card in QEMU there is no panic; with `usb-net` (NetworkManager, nftables) there is.

## Diagnosis
LKRG recomputes the hash of `_stext` and of module text after every legitimate text patch. For that it puts a kretprobe on
`arch_jump_label_transform_apply()` (batched static key / jump label switching). In kernel 7.3 this is a two-line function:

    void arch_jump_label_transform_apply(void) { mutex_lock(&text_mutex); smp_text_poke_batch_finish(); mutex_unlock(&text_mutex); }

ThinLTO inlines it into `__jump_label_update()` (kernel/jump_label.c, a different translation unit; GCC without LTO does not do that).
`objdump -d vmlinux` of the Clang build: the standalone `arch_jump_label_transform_apply` has no callers at all,
`__jump_label_update` calls `smp_text_poke_batch_finish` directly. The hook never fires, the kernel text patch goes
unnoticed, and after the first `static_branch_enable()` (netfilter hooks registered when nf_nat/nf_conntrack load) LKRG sees a
"changed" `_stext` at the next check (every `lkrg.interval` = 15 s) and panics because of `kint_enforce = 2`.

Not the cause (checked in QEMU, testfill image with the Clang kernel and lkrg 1.0.1-2):
- FineIBT/kCFI rewriting: with `cfi=kcfi` (no FineIBT) the panic stays;
- RANDSTRUCT: the layout of `smp_text_poke_loc` / `smp_text_poke_array` in vmlinux (pahole) matches the mirror in LKRG;
- symbols: `text_poke_array` is in System.map without a `.llvm.*` suffix.

## Fix
`pkgbuilds/lkrg-linux-hardened-custom/PKGBUILD`: if the kernel `.config` has `CONFIG_LTO_CLANG=y`, the same handlers are attached
to `smp_text_poke_batch_finish` (the wrapper calls it, and it stays a separate function). Check: same image,
same QEMU, no panic (`reports/*-clang-lkrg-hookfix.txt`). Side effect: the handler also fires on the other callers of
`smp_text_poke_batch_finish` (ftrace, kprobes); there it just recomputes the hash after a legitimate patch.
Alternative without changing LKRG (not tested, needs a kernel rebuild): mark `arch_jump_label_transform_apply` as `noinline`
in the kernel's `prepare()`.

## Not tested
Long runs (hours), kprobes/Tetragon under load, ftrace on/off while the hook is active.
