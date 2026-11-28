# Тестирование сборки hardarch

Дата прогона: **2026-11-28**  
Проверенный код: `0678f0d` + исправление `a31096c` (см. раздел «Найденные дефекты»)  
Стенд: build-хост Ubuntu 24.04, Xeon E-2236, 31 GB RAM, QEMU 8.2.2 + KVM, контейнеры podman

Рекомендации по усилению изоляции: [ISOLATION-ROADMAP.md](ISOLATION-ROADMAP.md)
Матрица параметров ядра: [CMDLINE-MATRIX.md](CMDLINE-MATRIX.md)
Clang-сборка: [CLANG-REVIEW.md](CLANG-REVIEW.md)

---

## 1. Краткий вывод

Сборка проверена на уровне ядра, загрузки, LKRG, SELinux, сервисов, сети, десктопа и
сборочного конвейера. Ядро и его runtime-настройки — **сильная часть проекта**: 91 проверка PASS,
единственный FAIL — предупреждение RETBleed на Intel-стенде; ослабить защиту через
параметры загрузки не удалось.
Системная часть — **незавершённая**: SELinux в enforcing ломает сеть и графику, Tetragon
не запускается, libvirt не работает, `/usr` и `/boot` не переведены в read-only, а ISO
и установщика пока не существует.

| Слой | Оценка | Комментарий |
|---|---|---|
| Ядро и attack surface | **9/10** | 117 модулей вместо ~6000, нет io_uring/kexec/sysrq/devmem/debugfs, подпись модулей, lockdown |
| Runtime-целостность (LKRG) | **8/10** | LKRG в enforce, block_modules, политика применена |
| MAC (SELinux) | **4/10** | Политика есть, но permissive; enforcing ломает NetworkManager, LightDM, dnscrypt |
| Мониторинг | **4/10** | auditd/AIDE работают, Tetragon не стартует, алерты только локальные |
| Изоляция (VM/контейнеры) | **3/10** | libvirt не подключается, podman-хранилище с битым путём, браузерный контейнер не проверен |
| Загрузочная целостность | **5/10** | LUKS2 с detached header — хорошо; открытый `/boot`, Legacy BIOS, нет GRUB-пароля, нет verified boot |
| Сборочный конвейер | **4/10** | Два блокера сборки, нет ISO/установщика, rootfs собирается из устаревшего `hardarch-config` |
| Итог «как готовый продукт» | **6/10** | Отличный прототип, но защита ещё не «включена» целиком |

Для сравнения: обычный Arch Linux / Ubuntu в этом смысле вообще не укреплены (тысячи
модулей, доступные debugfs/devmem/kexec, нет MAC и LKRG). Fedora сильнее по SELinux
enforcing и Secure Boot «из коробки», но слабее по attack surface. Kicksecure — ближайший
по философии, но hardarch агрессивнее вырезает подсистемы. Qubes выигрывает по изоляции,
но это другая архитектура. Tails решает задачу анонимности, а не укрепления ядра.

---

## 2. Что тестировалось

| Артефакт | Размер | Версия / примечание |
|---|---|---|
| `vmlinuz-gcc` | 14 MB | `7.3.6-hardened1-1-hardened-custom`, собран 2026-11-28 07:18 |
| `initramfs-gcc.img` | 22 MB | тестовый initramfs без `autodetect` |
| `rootfs.sfs` | 1.2 GB | пересобран из HEAD, squashfs+zstd |
| `sysimg.img` | 16 GB | ext4, полная система + тестовый пользователь `tester` |
| `test-gcc.img` | 6 GB | минимальный образ для проверок ядра |
| Контейнеры | 40 MB | `hardarch-sing-box:1.14.6`, `hardarch-dnscrypt-proxy:2.1.21` |

### ISO-образа нет

Это важный результат, а не оплошность тестирования:

- каталог `/srv/hardarch/iso/` пуст;
- в `Makefile` нет цели `iso` (есть только `testimg`, `sysimg`);
- в `README.md` пункт «ISO (archiso), полный тест установки в QEMU» не отмечен;
- `find / -name '*.iso'` не находит ничего, кроме пустого `/tmp/vmt/dummy.iso`.

Поэтому тестировались реально существующие загрузочные артефакты: минимальный тестовый
диск и полная система, собранная из `rootfs.sfs`. Установщик и LUKS-разметка не
проверялись — их ещё нет в коде.

---

## 3. Стенд и ограничения

- QEMU/KVM, `-machine q35`, `-cpu host`, NVMe, последовательная консоль `ttyS0`.
- Тестовое ядро грузится с `root=LABEL=...`, `console=ttyS0` и полным production-cmdline
  из `overlay/rootfs/usr/lib/hardarch/cmdline`.
- Проверки выполняются probe-скриптом по systemd-таймеру (`OnBootSec=25s/45s`), чтобы
  `systemd-analyze` успевал зафиксировать окончание загрузки. Результат пишется в
  `ttyS0` и в `/var/log/probe.log` на диске.
- Формат строк: `PROBE|PASS|имя|детали`, `PROBE|FAIL|...`, `PROBE|WARN|...`,
  `PROBE|INFO|...`.

Ограничения, которые важно учитывать при чтении результатов:

1. **Хост Intel, целевое железо AMD.** Поэтому в логах есть `kvm_amd: CPU 0 isn't AMD or
   Hygon` и предупреждение RETBleed. На целевом ноутбуке этих строк, скорее всего, не
   будет; это артефакт стенда, а не дефект сборки.
2. **Минимальный тестовый образ** не содержит SELinux-userland и auditd. Проверки
   SELinux и auditd сделаны на полной системе.
3. `mk-sysimg.sh` перезаписывает `/etc/fstab`, поэтому read-only `/usr` и `/boot`
   проверялись только как «есть ли отдельное монтирование»; в тестовом образе его нет.
4. `hardarch-config` в проверенном rootfs — версия **0.3.0, собранная до коммита
   `0678f0d`**. Поэтому в образе нет `hardarch-honeyfiles`, `hardarch-cve-check.timer` и
   panic-button, хотя в git они есть. Это дефект конвейера, а не отсутствие кода.

---

## 4. Сценарии прогона

| ID | Сценарий | Cmdline | Что проверялось |
|---|---|---|---|
| T1 | Базовая загрузка | production + `hwtest=baseline` | ядро, lockdown, LSM, модули, sysctl, LKRG, audit, тайминги |
| T2 | Без SELinux | `+ selinux=0` | загрузка без SELinux, состав LSM |
| T3 | Попытка ослабить защиту | `+ lockdown=none module.sig_enforce=0` | можно ли снять lockdown/подпись модулей |
| T4 | Полная система, permissive | `hwtest=permissive` | SELinux, сервисы, сеть, десктоп, libvirt/podman |
| T5 | Полная система, enforcing | `hwtest=enforcing`, `SELINUX=enforcing` | готова ли политика к enforcing |
| B1 | Сборка | — | `make rootfs`, `make images`, `make sysimg` |

---

## 5. Результаты прогонов

### 5.1 Загрузка ядра

| Метрика | T1 baseline | T2 `selinux=0` | T3 weak flags |
|---|---|---|---|
| PASS / FAIL / WARN | **91 / 1 / 0** | **91 / 1 / 0** | **90 / 2 / 0** |
| Ядро (kernel) | 2.103 s | 2.081 s | 2.078 s |
| initramfs | 2.468 s | 2.473 s | 2.447 s |
| userspace | 3.532 s | 3.392 s | 3.384 s |
| **Всего до graphical** | **8.105 s** | **7.946 s** | **7.910 s** |
| LSM | `lockdown,capability,landlock,yama,selinux,bpf` | без `selinux` | с `selinux` |
| lockdown | `integrity` | `integrity` | **`integrity`** (не снялся) |
| `modules_disabled` | 1 | 1 | 1 |
| `module.sig_enforce` | Y | Y | **Y** (не снялся) |

Единственный FAIL в T1/T2 — предупреждение ядра
`RETBleed: WARNING: Spectre v2 mitigation leaves CPU vulnerable...` на Intel-хосте.
Это ожидаемо для стенда с `-cpu host` и `spectre_v2=on`; на AMD-ноутбуке требует
отдельной проверки.

T3 — важный результат: параметры `lockdown=none` и `module.sig_enforce=0` **не
ослабили защиту**. `lockdown` остался `integrity`, подпись модулей осталась `Y`,
`modules_disabled=1`, `modprobe`/`insmod`/`rmmod` по-прежнему получают `EPERM`.
То есть даже при попытке подсунуть «мягкий» cmdline ядро не даёт снять ключевые
ограничения.

### 5.2 Что прошло в T1 (сокращённо)

- Ядро и init: `7.3.6-hardened1-1-hardened-custom`, PID 1 = systemd, multi-user active,
  failed units — нет.
- Lockdown `integrity`, LSM-стек в нужном порядке, `modules_disabled=1`,
  `sig_enforce=Y`, LKRG загружен.
- Ядро без `DEBUG_FS`, `KEXEC`, `KEXEC_FILE`, `MAGIC_SYSRQ`, `DEVMEM`, `KSM`,
  `HIBERNATION`, `SUSPEND`, `IO_URING`.
- Включены `MODULE_SIG_FORCE`, `HARDENED_USERCOPY`, `FORTIFY_SOURCE`,
  `STACKPROTECTOR_STRONG`, `STRICT_KERNEL_RWX`, `STRICT_MODULE_RWX`, `RANDOMIZE_BASE`,
  `RANDOMIZE_MEMORY`, `VMAP_STACK`, `PAGE_TABLE_CHECK(_ENFORCED)`, `KSTACK_ERASE`,
  `ZERO_CALL_USED_REGS`, `SCHED_CORE`, `INIT_ON_ALLOC/FREE_DEFAULT_ON`,
  `SHUFFLE_PAGE_ALLOCATOR`, `SLAB_FREELIST_HARDENED/RANDOM`,
  `SECURITY_LOCKDOWN_LSM`, `SECURITY_YAMA`, `SECURITY_LANDLOCK`, `SECURITY_SELINUX`,
  `BPF_UNPRIV_DEFAULT_OFF`, `SECURITY_DMESG_RESTRICT`.
- Нет `/dev/mem`, `/dev/kmem`, `/dev/port`, `/proc/sysrq-trigger`,
  `/proc/sys/kernel/kexec_load_disabled` (CONFIG_KEXEC off), `/proc/sys/net/ipv6`.
- `kptr_restrict=2`, `dmesg_restrict=1`, `perf_event_paranoid=3`,
  `unprivileged_bpf_disabled=1`, `bpf_jit_harden=2`, `unprivileged_userns_clone=0`,
  `ptrace_scope=2`, `panic_on_oops=1`, `panic=10`, `mmap_min_addr=65536`.
- THP = `madvise`, zswap = `N`, vsyscall отсутствует, BTF = 5.37 MB,
  адреса в `/proc/kallsyms` обнулены, `io_uring` — только weak-заглушки `ni_syscall`.
- `/proc/kcore` не читается, `debugfs` не монтируется, `lockdown` не переключается
  записью в `/sys/kernel/security/lockdown`.
- Все 79 значений из `/etc/sysctl.d/90-hardarch.conf` совпали с runtime.
- LKRG: `profile_validate=3`, `profile_enforce=2`, `block_modules=1`,
  `kint_validate=3`, `pcfi_enforce=1`, `pint_enforce=1`, `msr_validate=0` — всё как в
  политике; в dmesg `LKRG initialized successfully`.
- audit: `enabled=1`, backlog 8192 (в минимальном образе нет auditd/rules; в полной
  системе — `enabled=2`, 54 правила).
- zram: 983 MB swap в минимальном образе, 2.9 GB в полном; zswap выключен.
- Модулей: **117 в дереве**, 65 загружено в минимальном образе. README говорит про 124 —
  расхождение в документации.

### 5.3 Полная система

| Метрика | T4 permissive | T5 enforcing |
|---|---|---|
| PASS / FAIL / WARN | 26 / 1 / 5 | 17 / 3 / 12 |
| SELinux | Permissive, policy `hardarch` | **Enforcing** |
| AVC за загрузку | ~201 | ~290 |
| Boot (kernel+initrd+userspace) | 3.739 + 2.566 + 5.090 = **11.395 s** | загрузка не завершилась |
| NetworkManager | active | **inactive** |
| LightDM / Xorg / XFCE | active / running / running | **activating / нет / нет** |
| dnscrypt-proxy | active | **inactive** |
| auditd | active, `enabled=2`, 54 правила | active |
| nftables | таблица `inet hardarch` загружена | загружена |
| Kill switch | **ON** (по `hardarch-status`); egress в этом прогоне не измерялся | ON |
| Desktop-сессия | `staff_u:staff_r:staff_t` (подтверждено AVC) | не запустилась |
| libvirt | `virsh` не подключается: нет `/run/libvirt/virtqemud-sock` | то же |
| podman | ошибка: static dir `/build/work/rootfs/...` не совпадает с `/var/lib/...` | то же |
| Tetragon | `activating`, в journal 59 ошибок | `activating` |
| `/usr`, `/boot` | read-write, отдельного монтирования нет | то же |

**Главный вывод по SELinux:** политика собрана и загружается, `staff_u`/`staff_t`
работают, `setenforce 0/1` переключается, `tester` не может вызвать `setenforce`. Но в
enforcing система теряет сеть, менеджер входа и графическую сессию — политика ещё не
готова к боевому режиму. Текущий permissive — вынужденный компромисс, а не «почти
enforcing».

**Главный вывод по изоляции:** libvirt и podman в текущем образе нефункциональны.
Это значит, что заявленные Tails/Debian/Ubuntu/Alma в QEMU и браузер в контейнере
сейчас работать не могут, даже если ядро и SELinux это позволяют.

### 5.4 Сборочный конвейер

| Шаг | Результат |
|---|---|
| `make testimg` | успешно, 6 GB, ядро + LKRG + hardarch-config 0.3.0 |
| `make images` | успешно после установки `podman`/`fuse-overlayfs` в build-контейнер |
| `make rootfs` (первый запуск) | **FAIL**: `customize.sh: line 74: syntax error near unexpected token '('` |
| `make rootfs` (после фикса) | **FAIL**: `build-rootfs.sh: line 35: podman: command not found` |
| `make rootfs` (после установки podman) | успешно: 4.3 GB rootfs, 1.2 GB `rootfs.sfs`, 583 пакета |
| `make sysimg` | успешно, 16 GB |

Два блокера сборки — это не «мелочи»: на чистом build-хосте `make rootfs` не
проходит без ручных действий. Первый исправлен коммитом `a31096c`, второй — пока
workaround (в `tools/containers.sh` не устанавливаются `podman` и `fuse-overlayfs`,
хотя `build-rootfs.sh` и `containers/build.sh` их используют).

---

## 6. Каталог тестов

Ниже — набор проверок, который имеет смысл гонять на каждом релизе. Столбец
«Результат» — фактический статус на 2026-11-28.

### A. Артефакты и сборка

| ID | Проверка | Метод | Ожидание | Результат |
|---|---|---|---|---|
| A1 | Ядро нужной версии | `uname -r` | `*-hardened-custom` | PASS |
| A2 | BTF присутствует | `/sys/kernel/btf/vmlinux` | > 1 MB | PASS (5.37 MB) |
| A3 | Число модулей | `find modules/kernel -name '*.ko*'` | близко к заявленному | WARN: 117 vs 124 в README |
| A4 | Подпись модулей включена | `/proc/config.gz`, `sig_enforce` | `MODULE_SIG_FORCE=y` | PASS |
| A5 | initramfs собирается | `mkinitcpio -P` | без ошибок | PASS |
| A6 | `rootfs.sfs` собирается | `make rootfs` | успех | PASS после 2 фиксов |
| A7 | ISO собирается | `make iso` | успех | **N/A: цели нет** |
| A8 | Установщик есть | файлы/цель | успех | **N/A: TODO** |
| A9 | Пакеты контейнеров | `podman load` | успех | PASS (после podman/fuse) |
| A10 | `hardarch-config` соответствует HEAD | сравнить файлы в образе с git | совпадение | **FAIL: пакет старее HEAD** |

### B. Загрузка

| ID | Проверка | Ожидание | Результат |
|---|---|---|---|
| B1 | Ядро стартует | без panic/oops | PASS |
| B2 | initramfs монтирует root | `root=LABEL` | PASS |
| B3 | systemd доходит до multi-user | active | PASS |
| B4 | graphical.target | active | PASS (permissive) |
| B5 | Нет failed units | пусто | PASS (permissive) |
| B6 | Время загрузки | < 15 s | PASS: 8.1 s minimal, 11.4 s full |
| B7 | Серийная консоль | работает | PASS |
| B8 | Повторная загрузка | без деградации | PASS (T4/T5) |

### C. Ядро и hardening

| ID | Проверка | Ожидание | Результат |
|---|---|---|---|
| C1 | `lockdown=integrity` | integrity | PASS |
| C2 | LSM-стек | `landlock,lockdown,yama,integrity,selinux,bpf` (фактически порядок иной) | PASS |
| C3 | `modules_disabled=1` | 1 | PASS |
| C4 | `module.sig_enforce=1` | Y | PASS |
| C5 | Нет `DEBUG_FS` | not set | PASS |
| C6 | Нет `DEVMEM`/`DEVKMEM` | not set | PASS |
| C7 | Нет `KEXEC`/`KEXEC_FILE` | not set | PASS |
| C8 | Нет `MAGIC_SYSRQ` | not set | PASS |
| C9 | Нет `IO_URING` | not set | PASS |
| C10 | Нет `KSM`, `HIBERNATION`, `SUSPEND` | not set | PASS |
| C11 | `INIT_ON_ALLOC/FREE` | y | PASS |
| C12 | `KSTACK_ERASE`, `ZERO_CALL_USED_REGS` | y | PASS |
| C13 | `PAGE_TABLE_CHECK(_ENFORCED)` | y | PASS |
| C14 | `SLAB_FREELIST_HARDENED/RANDOM` | y | PASS |
| C15 | `VMAP_STACK`, `STRICT_*_RWX` | y | PASS |
| C16 | `RANDOMIZE_BASE/MEMORY` | y | PASS |
| C17 | `SCHED_CORE` | y | PASS |
| C18 | `BPF_UNPRIV_DEFAULT_OFF`, `bpf_jit_harden=2` | y/2 | PASS |
| C19 | `SECURITY_DMESG_RESTRICT` | y | PASS |
| C20 | `RANDSTRUCT_FULL`/`CFI_CLANG` | только clang-вариант | N/A для GCC |

### D. Attack surface / negative

| ID | Проверка | Ожидание | Результат |
|---|---|---|---|
| D1 | `/dev/mem` | отсутствует | PASS |
| D2 | `/dev/kmem` | отсутствует | PASS |
| D3 | `/dev/port` | отсутствует | PASS |
| D4 | `/proc/sysrq-trigger` | отсутствует | PASS |
| D5 | `kexec_load_disabled` | недоступен | PASS |
| D6 | `debugfs` | не монтируется | PASS |
| D7 | `/proc/kcore` | не читается | PASS |
| D8 | IPv6 | выключен | PASS |
| D9 | vsyscall | отсутствует | PASS |
| D10 | `kptr_restrict` | 2 | PASS |
| D11 | `dmesg_restrict` | 1 | PASS |
| D12 | `perf_event_paranoid` | 3 | PASS |
| D13 | `unprivileged_userns_clone` | 0 | PASS |
| D14 | `ptrace_scope` | 2 | PASS |
| D15 | `lockdown` нельзя ослабить записью | EPERM | PASS |
| D16 | `modprobe`/`insmod`/`rmmod` | EPERM | PASS |
| D17 | `lockdown=none module.sig_enforce=0` | не ослабляет | PASS |

### E. Память

| ID | Проверка | Ожидание | Результат |
|---|---|---|---|
| E1 | `mmap_min_addr` | 65536 | PASS |
| E2 | THP | `madvise` | PASS |
| E3 | zswap | выключен | PASS |
| E4 | zram swap | активен | PASS (983 MB / 2.9 GB) |
| E5 | `mmap_rnd_bits` | 32 | PASS |
| E6 | `max_map_count` | 1048576 | PASS |

### F. LKRG

| ID | Проверка | Ожидание | Результат |
|---|---|---|---|
| F1 | Модуль загружен | `lkrg` в lsmod | PASS |
| F2 | `profile_validate/enforce` | 3/2 | PASS |
| F3 | `block_modules` | 1 | PASS |
| F4 | `kint_validate/enforce` | 3/2 | PASS |
| F5 | `pcfi/pint` | 2/1, 1/1 | PASS |
| F6 | `msr_validate` | 0 (KVM-хост) | PASS |
| F7 | Сообщение инициализации | dmesg | PASS |

### G. Модули

| ID | Проверка | Ожидание | Результат |
|---|---|---|---|
| G1 | `kernel.modules_disabled` | 1 | PASS |
| G2 | `modprobe` существующего модуля | EPERM | PASS |
| G3 | `insmod` файла `.ko.zst` | EPERM | PASS |
| G4 | `rmmod` загруженного | EPERM | PASS |
| G5 | Подпись SHA-512 | config | PASS |
| G6 | Дерево модулей | минимальное | PASS (117) |

### H. SELinux

| ID | Проверка | Ожидание | Результат |
|---|---|---|---|
| H1 | Политика загружена | `hardarch` | PASS |
| H2 | Permissive boot | Permissive | PASS |
| H3 | Enforcing boot | Enforcing | PASS (режим), но система нерабочая |
| H4 | `staff_u` для `tester` | seusers | PASS |
| H5 | Сессия `staff_r:staff_t` | AVC/ps | PASS (подтверждено AVC) |
| H6 | `setenforce 0/1` | работает | PASS |
| H7 | `tester` не может `setenforce` | denied | PASS |
| H8 | AVC при permissive | есть, осмысленные | PASS: ~201 |
| H9 | AVC при enforcing | нет критичных | **FAIL: ~290, сеть/графика ломаются** |
| H10 | `dnscrypt-proxy` в enforcing | active | **FAIL: inactive** |
| H11 | NetworkManager в enforcing | active | **FAIL: inactive** |
| H12 | LightDM/Xorg в enforcing | active | **FAIL: activating/нет** |

### I. Audit / integrity

| ID | Проверка | Ожидание | Результат |
|---|---|---|---|
| I1 | auditd active | active | PASS (full) |
| I2 | `enabled=2` (immutable) | 2 | PASS (full) |
| I3 | Число правил | > 0 | PASS: 54 |
| I4 | AIDE last check | success | PASS |
| I5 | CVE-таймер | exists/enabled | **FAIL: нет в образе (пакет старее HEAD)** |
| I6 | Honeyfiles | созданы | **FAIL: скрипт есть, вызова нет** |
| I7 | Tetragon | active | **FAIL: namespace/`/var/log/tetragon`** |
| I8 | Alert-фид | пишется | PASS |

### J. Файловая система

| ID | Проверка | Ожидание | Результат |
|---|---|---|---|
| J1 | `/usr` read-only | ro | **FAIL: rw (нет отдельного монтирования)** |
| J2 | `/boot` read-only | ro | **FAIL: rw** |
| J3 | `/tmp` | `nosuid,nodev,noexec` | PASS |
| J4 | `/dev/shm` | `nosuid,nodev,noexec` | PASS |
| J5 | `/proc` | `hidepid=invisible` (в fstab образа) | PASS |
| J6 | Запись в `/usr` | denied | **FAIL: разрешена** |

### K. Сеть

| ID | Проверка | Ожидание | Результат |
|---|---|---|---|
| K1 | Таблица `inet hardarch` | есть | PASS |
| K2 | Kill switch | ON | PASS |
| K3 | Прямой egress | заблокирован | N/A: в этом прогоне не измерялся |
| K4 | `nftables.service` | active | WARN: inactive by design (oneshot без RemainAfterExit), таблица загружена |
| K5 | dnscrypt-proxy | active | PASS (permissive) |
| K6 | sing-box | active | WARN: inactive без VPN-конфига |
| K7 | IPv6 | отсутствует | PASS |
| K8 | Listening sockets | минимум | PASS: 0 нелокальных |

### L. Десктоп

| ID | Проверка | Ожидание | Результат |
|---|---|---|---|
| L1 | LightDM | active | PASS (permissive) |
| L2 | Xorg | running | PASS |
| L3 | XFCE-сессия | running | PASS |
| L4 | Автологин тестового пользователя | работает | PASS |
| L5 | Сессия в `staff_t` | да | PASS |

### M. Виртуализация и контейнеры

| ID | Проверка | Ожидание | Результат |
|---|---|---|---|
| M1 | `virtqemud.socket` | active | PASS (unit) |
| M2 | `virsh` подключается | да | **FAIL: нет `/run/libvirt/virtqemud-sock`** |
| M3 | Изолированная сеть libvirt | есть | **FAIL: нет соединения** |
| M4 | podman работает | да | **FAIL: static dir mismatch** |
| M5 | Образы sing-box/dnscrypt | загружены | PASS (load), но storage сломан |

### N. Производительность

| ID | Проверка | Ожидание | Результат |
|---|---|---|---|
| N1 | Boot minimal | < 15 s | PASS: 8.1 s |
| N2 | Boot full | < 20 s | PASS: 11.4 s |
| N3 | RAM minimal | < 1 GB | PASS: ~314 MB |
| N4 | RAM full | < 4 GB | PASS: ~1.3 GB |
| N5 | `slab_debug=FZ` | нет в production | **WARN: debug-флаг в cmdline** |

### O. Сборка

| ID | Проверка | Ожидание | Результат |
|---|---|---|---|
| O1 | `make testimg` | успех | PASS |
| O2 | `make images` | успех | PASS (после podman/fuse) |
| O3 | `make rootfs` | успех | **FAIL → PASS после 2 фиксов** |
| O4 | `make sysimg` | успех | PASS |
| O5 | `make iso` | успех | **N/A: цели нет** |
| O6 | Повторяемость | с чистого хоста | **FAIL: нужны ручные podman/fuse** |

---

## 7. Найденные дефекты

| ID | Severity | Дефект | Доказательство | Рекомендация |
|---|---|---|---|---|
| P0-1 | Blocker | `customize.sh` не парсится: незакавыченные `(...)` в двух `log` | `bash -n`, падение `make rootfs` на строке 74 | Исправлено в `a31096c`; добавить `bash -n` в CI |
| P0-2 | Blocker | `build-rootfs.sh` требует `podman`/`fuse-overlayfs`, но `tools/containers.sh` их не ставит | `podman: command not found`; `overlay is not supported over overlayfs` | Добавить пакеты и `mount_program` в `containers.sh` |
| P0-3 | Blocker | Нет ISO и установщика | пустой `iso/`, нет цели, README TODO | Реализовать archiso-профиль и installer |
| P1-1 | High | Tetragon не стартует | `ReadWritePaths=/var/log/tetragon` при отсутствующем каталоге; 59 err в journal | tmpfiles.d `d /var/log/tetragon 0750` или `StateDirectory=tetragon` |
| P1-2 | High | libvirt не подключается | нет `/run/libvirt`, tmpfiles создаёт только `/var/lib/libvirt/qemu` | Добавить `d /run/libvirt 0755 root root -` или `RuntimeDirectory=libvirt` |
| P1-3 | High | Enforcing ломает сеть и графику | NetworkManager inactive, LightDM activating, Xorg нет, 290 AVC | Довести политику, включить enforcing по умолчанию |
| P1-4 | High | `/usr` и `/boot` не read-only | оба `rw`, нет отдельного монтирования | Реализовать ro-bind в установщике/раннем boot, а не только в pacman-хуках |
| P1-5 | High | Honeyfiles не создаются | скрипт есть, вызовов нет | Вызвать из создания пользователя/установщика |
| P1-6 | High | podman storage сломан после переноса rootfs | static dir `/build/work/rootfs/...` | Собирать с `--root /var/lib/containers/storage` или `podman system reset` на первом boot |
| P2-1 | Medium | `hardarch-config` в rootfs старее HEAD | нет cve-timer/honeyfiles/panic | `make rootfs` должен зависеть от `make config-pkg` |
| P2-2 | Medium | README: 124 модуля, фактически 117 | подсчёт `.ko` | Обновить документацию |
| P2-3 | Medium | `slab_debug=FZ`, `kfence.sample_interval=100` в production cmdline | cmdline | Убрать или гейтить debug-режимом |
| P2-4 | Low | Дублирование `page_alloc.shuffle=1` | test runner + cmdline | Убрать дубль |
| P2-5 | Low | `nftables.service` inactive | oneshot без `RemainAfterExit` | Добавить `RemainAfterExit=yes` для мониторинга |
| P2-6 | Low | Много UNSAFE unit'ов | `systemd-analyze security` | Ужесточить sandboxing |
| P3-1 | Info | RETBleed warning на Intel-стенде | dmesg | Проверить на целевом AMD |
| P3-2 | Info | `kvm_amd` не грузится на Intel | dmesg | Ожидаемо для стенда |
| P3-3 | Info | probe дал false negative по контексту сессии | AVC показывает `staff_t` | Исправить probe (читать `/proc/pid/attr/current`) |

---

## 8. Сравнение с другими сборками

| Критерий | Arch default | Ubuntu LTS | Fedora | Kicksecure | Qubes | hardarch |
|---|---|---|---|---|---|---|
| Attack surface ядра | огромный | большой | большой | средний | средний | **минимальный** |
| Подпись модулей | нет | частично | да | да | да | **да, force** |
| Запрет загрузки модулей | нет | нет | нет | нет | нет | **да, после boot** |
| Нет io_uring/kexec/sysrq/devmem | нет | нет | нет | частично | частично | **да** |
| MAC | AppArmor (опц.) | AppArmor | SELinux enforcing | AppArmor | SELinux | SELinux **permissive** |
| LKRG | нет | нет | нет | опц. | нет | **да, enforce** |
| Verified boot | нет | Secure Boot | Secure Boot | опц. | да | **нет (Legacy BIOS)** |
| Изоляция приложений | слабая | слабая | средняя | средняя | **сильная (VM)** | слабая (контейнер) |
| Готовность «из коробки» | высокая | высокая | высокая | высокая | средняя | **низкая (WIP)** |

Оценка по слоям:

- **Ядро и attack surface — 9/10.** Это сильнее, чем у Arch/Ubuntu/Fedora и, пожалуй,
  агрессивнее Kicksecure. 117 модулей, отсутствие целых подсистем, module lockdown,
  подпись SHA-512, KSTACK_ERASE, PAGE_TABLE_CHECK, INIT_ON_FREE — это уровень
  специализированных hardened-ядер.
- **MAC — 4/10 сейчас, потенциал 8/10.** Политика и `staff_u` есть, но permissive, а
  enforcing ломает сеть и вход. Пока это «заготовка», а не работающий барьер.
- **Целостность и мониторинг — 4–6/10.** LKRG силён, auditd/AIDE работают, но Tetragon
  сломан, алерты локальные, AIDE-эталон лежит на той же флешке.
- **Изоляция — 3/10 сейчас.** libvirt и podman нерабочие; браузер в контейнере делит
  ядро с хостом. До Qubes здесь очень далеко.
- **Загрузочная целостность — 5/10.** LUKS2 с detached header и argon2id — хорошо, но
  открытый `/boot` на USB, Legacy BIOS и отсутствие GRUB-пароля означают, что evil maid
  может подменить ядро/initramfs. AIDE это заметит post factum, если эталон не подменён.
- **Готовность — 4/10.** Нет ISO, установщика, LUKS-разметки; сборка требует ручных
  фиксов; часть заявленных функций отсутствует в образе.

**Итог:** как **исследовательский hardening-прототип** — очень достойно, заметно выше
обычных дистрибутивов по защите ядра. Как **готовый продукт для ежедневного ноутбука** —
пока нет: несколько ключевых слоёв (MAC, мониторинг, изоляция, verified boot) не
доведены до рабочего состояния, а сборочный конвейер не воспроизводится с чистого хоста.

---

## 9. Как воспроизвести

```sh
# 1. Сборка
cd /opt/arch-linux
make containers          # нужны podman + fuse-overlayfs в контейнере
make sources             # исходники ядра
make kernel              # ядро (VARIANT=gcc|clang)
make lkrg
make config-pkg          # ВАЖНО: пересобрать hardarch-config перед rootfs
make repo
make images
make rootfs
make sysimg MODE=permissive

# 2. Минимальные тесты ядра
make testimg
# установить probe в test-<variant>.img и загрузить:
#   qemu-system-x86_64 -enable-kvm -machine q35 -cpu host -smp 2 -m 2048 \
#     -kernel vm/vmlinuz-gcc -initrd vm/initramfs-gcc.img \
#     -append "root=LABEL=testroot rw console=ttyS0 hwtest=baseline $(cat overlay/rootfs/usr/lib/hardarch/cmdline)" \
#     -drive file=vm/test-gcc.img,if=none,id=d0,format=raw -device nvme,drive=d0 -nographic

# 3. Полная система
#    таймер probe-sysimg (OnBootSec=45s) -> ttyS0 + /var/log/probe.log
#    для enforcing: sed -i 's/^SELINUX=.*/SELINUX=enforcing/' /etc/selinux/config
```

Критерии приёмки для следующих прогонов:

1. T1–T3: `FAIL=0` (кроме документированных артефактов стенда), `PASS >= 90`.
2. T4: все core-сервисы active, desktop работает, `virsh` и `podman` отвечают.
3. T5: enforcing без потери сети/графики, AVC только ожидаемые.
4. Сборка: `make rootfs` и `make images` с чистого хоста без ручных действий.
5. Появление `make iso` и установочного теста в QEMU.

---

## 10. Приложение: kernel-hardening-checker

Прогон по `kconfig/generated/final-gcc.config` + production-cmdline:

```
OK   : 272
FAIL : 54
```

54 FAIL — не все являются дефектами. Категории:

- **Осознанные компромиссы:** `lockdown=integrity` вместо confidentiality,
  `SECURITY_SELINUX_DEVELOP/BOOTPARAM=y`, `MODULES=y`, `VT/FB=y` (нужен TTY/графика),
  `USER_NS/BPF_SYSCALL/FTRACE/KPROBES=y` (podman, Tetragon, отладка).
- **Только для clang-варианта:** `RANDSTRUCT_FULL`, `CFI_CLANG`, `LTO_CLANG`.
- **Аппаратные/платформенные:** `INTEL_IOMMU*`, `HW_RANDOM_TPM`, `X86_INTEL_TSX_MODE_OFF` —
  не применимо к AMD-ноутбуку.
- **Шум чекера:** `mitigations=auto` vs `auto,nosmt`, `nosmt`, `nomodule` — сознательный
  выбор (SMT оставлен, модули нужны до late-lockdown).
- **Реальные кандидаты:** `CONFIG_WERROR`, `STATIC_USERMODEHELPER`,
  `RANDOM_KMALLOC_CACHES`, `UBSAN_TRAP`, `TRIM_UNUSED_KSYMS` (последний несовместим с
  LKRG).

Это стоит разобрать по пунктам и либо принять с комментарием, либо включить.

---

## 11. Что делать дальше (приоритет)

1. **P0:** починить `tools/containers.sh` (podman + fuse-overlayfs + storage.conf),
   чтобы `make rootfs`/`make images` шли с чистого хоста.
2. **P0:** `make rootfs` должен зависеть от `make config-pkg`, иначе образ отстаёт от
   HEAD (уже поймано: нет CVE-таймера и honeyfiles).
3. **P1:** Tetragon — создать `/var/log/tetragon` через tmpfiles; libvirt — создать
   `/run/libvirt`.
4. **P1:** довести SELinux до enforcing: разобрать 290 AVC, починить
   NetworkManager/dnscrypt/LightDM.
5. **P1:** реализовать ro-bind `/usr` и `/boot` на раннем boot, а не только в
   pacman-хуках.
6. **P1:** починить podman storage после переноса rootfs.
7. **P2:** ISO + установщик + LUKS + проверка загрузки в QEMU (Legacy и UEFI).
8. **P2:** verified boot / подпись ядра и initramfs, либо честно зафиксировать остаточный
   риск evil maid в threat model.
9. **P2:** убрать `slab_debug=FZ`/`kfence` из production-cmdline или вынести в debug.
10. **P3:** обновить README (117 модулей), добавить `bash -n` и `make test` в CI.
