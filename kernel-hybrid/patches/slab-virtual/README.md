# SLAB_VIRTUAL port for linux-hardened 7.3.6.hardened1 (hardarch)

Date: 2026-12-07. Source: Jann Horn / Matteo Rizzo, branch `slub-virtual-v7.2`
(github.com/thejh/linux, head 6cd35973d68, 16 patches on v7.2), ported to 7.3.6.

## Base it applies to
Pristine linux-7.3.6 + `linux-hardened-v7.3.6-hardened1.patch` (what PKGBUILD prepare() produces, plus the
`localversion.*` files, which the patches do not touch). Verified: the 17 numbered patches applied in order with
`patch -Np1` on a fresh copy of that tree, and `linux-slab-virtual-v7.3.6.combined.patch` (single diff, same result),
both give a tree byte-identical to the one that was compiled.
Install in PKGBUILD: add `linux-slab-virtual-v7.3.6.combined.patch` to `source=()` after the hardened patch
(prepare() loops over `*.patch`), or the 17 files in order.

## Patches
| # | Subject | Author | Port change |
|---|---|---|---|
| 0001-0003, 0005-0010, 0012-0016 | as upstream series | Horn / Rizzo | none needed (clean 3-way cherry-pick) |
| 0004 | mm: use virt_to_slab instead of folio_slab | Horn / Rizzo | conflict in `kvfree_rcu_cb()` (7.3 rewrote it around `kvmalloc_obj_start_addr()`): dropped the 7.2 hunk, converted the new 7.3 body from `page_slab(virt_to_page(obj))` to `virt_to_slab(obj)` |
| 0011 | mm/slub: allocate slabs from virtual memory | Horn / Rizzo | conflict in `mm/slab.h slab_nid()` (7.3: `memdesc_nid(&slab->flags)`, pointer arg): resolved, SLAB_VIRTUAL branch keeps `folio_nid(slab_folio(slab))`; `__alloc_pages_node()` -> `alloc_pages_node()` (removed in 7.3) |
| 0017 | hardarch: mm/slub: SLAB_VIRTUAL: refuse slab allocation when !allow_spin | hardarch (new) | NOT upstream: makes kmalloc_nolock() fail instead of taking spinlocks / allocating page tables in NMI or raw-lock context |

Note: 0004 and 0011 are the only patches whose textual content changed. Patches 0008 and 0016 add Kconfig symbols
(`SLAB_VIRTUAL`, `KMALLOC_SPLIT_VARSIZE`, the latter `default y`).

## Config lines needed
```
CONFIG_SLAB_VIRTUAL=y
# CONFIG_KFENCE is not set          (Kconfig: SLAB_VIRTUAL depends on !KFENCE; with KFENCE=y the option silently drops)
# CONFIG_SLAB_MERGE_DEFAULT is not set   (already so; required)
# CONFIG_KASAN is not set           (already so; required)
```
`CONFIG_KMALLOC_SPLIT_VARSIZE=y` appears by default after `make olddefconfig` (patch 0016). Remove
`kfence.sample_interval=100` from the kernel command line (and `slab_debug=FZ` is a debug flag, see allocator.md).
`config.slab-virtual.full` is the resulting .config (release final-gcc.config minus KFENCE_* plus the two lines).

## Review notes: linux-hardened vs SLAB_VIRTUAL
Full review in slab-virtual-port.md (same text as the report to the caller). Summary:
* SLAB_CANARY, sheaf canary states, SLAB_SANITIZE_VERIFY, ctor-after-verify, init_on_free memset, `__check_heap_object`
  canary check: all operate on object virtual addresses and slab metadata fields; none uses the page/folio of the
  slab. No change needed (inferred from reading all 62 hunks, not runtime-tested).
* Sanitize-verify requires zeroed new slab memory: the SLAB_VIRTUAL alloc_slab_page() always adds `__GFP_ZERO`, so
  the `BUG_ON(memchr_inv(...))` at allocation holds.
* Freepointer sanity check (patch 0013) vs hardened `set_freepointer(.., NULL)` / canary: compatible.
* kmalloc_nolock()/kfree_nolock(): needs patch 0017.

## Compile results (build container hardarch-builder, GCC 16.2.1, out-of-tree O=)
* `make -j5 mm/`: rc=0, no warnings.
* `make -j5 vmlinux` (full, release config + SLAB_VIRTUAL=y, KFENCE off): rc=0, no warnings or errors in the log;
  mm/slub.o, mm/slab_common.o, mm/usercopy.o, kernel/resource.o, arch/x86 touched files recompiled in that run.
  vmlinux 391,798,440 bytes. `struct slab` = 128 bytes, `freelist` at offset 96 (16-byte aligned for cmpxchg16b),
  stride sizeof(struct slab) divides evenly (checked with pahole/gdb on vmlinux).
* Not done: modules, bzImage, boot, KUnit (SLUB_KUNIT_TEST is not in the release config).

## Must be tested at boot (nothing was booted)
dmesg for the slab virtual region / `init_slub_page_reclaim` kworker; `/sys/kernel/slab/*/deallocated_pages`;
KASLR (`slub_addr_base` randomisation); slabtop; init_on_free + SLAB_SANITIZE_VERIFY + canary caches (a BUG at first
allocation means the zero-page assumption broke); BPF/Tetragon load (kmalloc_nolock now fails more often);
DMA on kmalloc memory (virtio, USB, NVMe, amdgpu), hibernate/suspend; LKRG rebuilt against this kernel; KUnit slub_kunit
(build with SLUB_KUNIT_TEST=y).
