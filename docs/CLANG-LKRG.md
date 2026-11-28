# LKRG на Clang-ядре (kCFI, RANDSTRUCT_FULL, ThinLTO): паника `_stext hash changed`

Релизный образ по умолчанию: ядро GCC + LKRG (`pkgs/gcc`). Clang-ядро остаётся вторым, экспериментальным вариантом
(`tools/repo-build.sh --kernel clang`, пакеты в `/srv/hardarch/pkgs/clang`).

## Симптом
Образ с Clang-ядром и LKRG паникует через 15-22 с после загрузки: `_stext hash changed unexpectedly`, затем
`Module hash changed unexpectedly, name nf_nat / nf_conntrack`, `Kernel panic - not syncing: Kernel: 7 checksums changed`.
С `module_blacklist=lkrg` всё работает. Без сетевой карты в QEMU паники нет, с `usb-net` (NetworkManager, nftables) есть.

## Диагноз
LKRG пересчитывает хэш `_stext` и текста модулей после каждого законного патча текста, для этого он вешает kretprobe на
`arch_jump_label_transform_apply()` (пакетное переключение static key / jump label). В ядре 7.3 это функция из двух строк:

    void arch_jump_label_transform_apply(void) { mutex_lock(&text_mutex); smp_text_poke_batch_finish(); mutex_unlock(&text_mutex); }

ThinLTO встраивает её в `__jump_label_update()` (kernel/jump_label.c, другая единица трансляции; GCC без LTO так не делает).
`objdump -d vmlinux` Clang-сборки: у отдельной функции `arch_jump_label_transform_apply` нет ни одного вызова,
`__jump_label_update` вызывает `smp_text_poke_batch_finish` напрямую. Hook не срабатывает, патч текста ядра остаётся
незамеченным, при первом `static_branch_enable()` (регистрация netfilter-хуков при загрузке nf_nat/nf_conntrack) LKRG на
ближайшей проверке (раз в `lkrg.interval` = 15 с) видит «изменённый» `_stext` и по `kint_enforce = 2` паникует.

Не причина (проверено в QEMU, образ testfill с Clang-ядром и lkrg 1.0.1-2):
- FineIBT/kCFI-переписывание: `cfi=kcfi` (без FineIBT) паника остаётся;
- RANDSTRUCT: раскладка `smp_text_poke_loc` / `smp_text_poke_array` в vmlinux (pahole) совпадает с зеркалом в LKRG;
- символы: `text_poke_array` в System.map есть без суффикса `.llvm.*`.

## Исправление
`pkgbuilds/lkrg-linux-hardened-custom/PKGBUILD`: если в `.config` ядра `CONFIG_LTO_CLANG=y`, те же обработчики вешаются
на `smp_text_poke_batch_finish` (его вызывает обёртка, сам он остаётся отдельной функцией). Проверка: тот же образ,
тот же QEMU, паники нет (`reports/*-clang-lkrg-hookfix.txt`). Побочный эффект: обработчик срабатывает и на другие вызовы
`smp_text_poke_batch_finish` (ftrace, kprobes), там он просто пересчитывает хэш после законного патча.
Альтернатива без изменения LKRG (не проверялась, нужна пересборка ядра): в `prepare()` ядра пометить
`arch_jump_label_transform_apply` как `noinline`.

## Что не проверено
Длительная работа (часы), kprobes/Tetragon под нагрузкой, ftrace включение/выключение при активном hook.
