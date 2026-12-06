# arch-linux

Укреплённая сборка Arch Linux для одного конкретного ноутбука. Это офлайн-ISO с TUI-установщиком.

Сама система — KVM-хост. Tails, Debian, Ubuntu и AlmaLinux работают в QEMU-виртуалках, а браузер LibreWolf запускается в контейнере podman. Сеть выходит наружу только через туннель sing-box.

Цели сборки: минимальная поверхность атаки, несколько уровней предотвращения атак, обнаружение и алерты прямо в системе. При этом всё нужное ПО должно работать.

> Статус: **в разработке**. Что готово и что проверено, смотри в разделе [Статус](#статус).

---

## Целевое железо

| | |
|---|---|
| Ноутбук | «FLAPTOP r» |
| CPU / GPU | AMD Ryzen (Cezanne/Barcelo, Zen3), встроенная графика amdgpu, AMD IOMMU, SVM включён |
| Диск | NVMe (Silicon Motion SM2263) |
| Сеть | Встроенного Ethernet и Wi-Fi нет. Выход в сеть через USB-модем телефона (`rndis_host`, `cdc_ether`, `cdc_ncm`) |
| Ввод | Клавиатура i8042, тачпад по I2C-HID (`i2c_hid_acpi`, `hid_multitouch`) |
| Загрузка | Основная — Legacy BIOS. UEFI поддерживается как второй вариант |

Конфиг ядра собран из `lsmod` именно этого ноутбука (`kconfig/laptop-lsmod.txt`). На другом железе система может не загрузиться.

## Архитектура

```
USB-флешка (открытая)               NVMe (выглядит как случайные данные)
┌─────────────────────────┐        ┌──────────────────────────────────┐
│ GRUB (i386-pc / x86_64-efi)│      │ LUKS2 без заголовка на диске       │
│ /boot: ядро, initramfs   │ ─────► │  argon2id, aes-xts-512 / serpent  │
│ LUKS2 detached header    │        │  (dm-integrity по выбору)         │
│ эталон AIDE              │        │  └─ ext4 (один том)               │
└─────────────────────────┘        └──────────────────────────────────┘
```

**Уровни защиты:**

1. **Ядро `linux-hardened-custom`.** Это linux-hardened 7.3.x с собственным конфигом: 118 модулей вместо 6268 в штатном.
   - Вырезаны Wi-Fi, Bluetooth, звук, камера, FireWire, Thunderbolt, NFC, IR, SMB, NFS, лишние ФС и протоколы, 32-битная эмуляция, io_uring, kexec, гибернация и сон, KSM, vhost.
   - Включены lockdown=integrity, обязательная подпись модулей (SHA-512, ключ генерируется для каждой сборки отдельно) и `SCHED_CORE`.
   - Включены защиты памяти: init_on_alloc/free, KSTACK_ERASE, PAGE_TABLE_CHECK, `zero_call_used_regs`.
   - В Clang-варианте добавлены `RANDSTRUCT_FULL`, kCFI и ThinLTO.
2. **LSM-стек** `landlock,lockdown,yama,integrity,selinux,bpf`.
   - SELinux (refpolicy) в режиме enforcing. Пользователь входит как `staff_u`, `sudo` переводит в `sysadm_r`.
   - SELinux можно переключать: `setenforce 0/1`, а при загрузке `selinux=0`.
3. **LKRG.** Проверяет целостность ядра (при нарушении — panic), права процессов и pCFI (нарушителя убивает) и usermode helper. Проверка MSR выключена, потому что KVM-хост сам меняет MSR.
4. **Загрузка модулей запрещается после старта.** `hardarch-late-lockdown.service` заранее загружает нужные модули, затем ставит `kernel.modules_disabled=1` и `lkrg.block_modules=1`.
5. **sysctl и cmdline.** Настроены и на защиту, и на скорость: zram, параметры записи на dm-crypt, сеть. См. `overlay/rootfs/etc/sysctl.d/90-hardarch.conf` и `overlay/rootfs/usr/lib/hardarch/cmdline`.
6. **Обнаружение и алерты (только локально).**
   - Сенсоры: auditd (правила неизменяемы до перезагрузки, `-e 2`), Tetragon (eBPF, блокировки через BPF-LSM), AIDE, проверка пакетов `pacman -Qkk` по таймеру, журнал LKRG, отказы SELinux (AVC), nft drop, faillock.
   - Алерты приходят уведомлениями в XFCE, сводку показывает `hardarch-status`.
7. **Виртуалки.**
   - Минимум устройств: q35 + SeaBIOS, virtio-gpu только 2D, SPICE через unix-сокет без агента.
   - Нет звука, USB, общих папок и guest-agent.
   - Каждая ВМ в своём sVirt-домене со своей MCS-категорией, QEMU в seccomp-песочнице, без vhost.
   - libvirt собран минимальным.
   - Сеть: NAT с изоляцией портов, ВМ не видят хост, выход только через туннель sing-box.
8. **Браузер.** LibreWolf в rootful podman: `container_t` со своей MCS-категорией, `--userns=auto`, без capabilities, без GPU, отдельный X-сервер Xephyr на каждый запуск.

## Чужие наработки, которые учтены

| Источник | Что взято |
|---|---|
| linux-hardened (Daniel Micay, Levente Polyak) | основа ядра |
| GrapheneOS hardened_malloc | аллокатор для системных демонов (NetworkManager, chronyd, polkit, udisks2, auditd, libvirt, logind) через `LD_PRELOAD` в их юнитах. Не глобально: глобальный `ld.so.preload` ломает песочницу загрузчиков картинок GTK (bwrap под `RLIMIT_AS`). Сборка из подписанного тега |
| Kicksecure security-misc | значения sysctl и параметров загрузки, подход permission-hardener. Файлы не копируются: у проекта лицензия AGPL-3+ |
| a13xp0p0v kernel-hardening-checker | проверка kconfig, cmdline и sysctl, результаты в `reports/` |
| Openwall | LKRG, passwdqc (pam_passwdqc, pwqcheck), yescrypt |
| ComplianceAsCode RHEL 9 STIG | чек-лист для `hardarch-audit`. Пункты, противоречащие решениям владельца, помечены как исключения |

Подробная модель угроз по каждому компоненту и вытекающие из неё правила: [docs/THREAT-MODEL.md](docs/THREAT-MODEL.md).

Сборка из собственного подписанного репозитория (без core/extra) и ручные обновления: [docs/REPO.md](docs/REPO.md), [docs/UPDATES.md](docs/UPDATES.md).

## Принятые решения и компромиссы

| Решение | Почему |
|---|---|
| lockdown=**integrity**, а не confidentiality | В режиме confidentiality eBPF не может читать память ядра, и Tetragon с bpftrace не работают |
| `ptrace_scope=2`, а не 3 | strace должен работать от root |
| IPv6 есть в ядре, но выключен `ipv6.disable=1` | Таблицам nftables `inet` (netavark, sing-box) нужен `CONFIG_IPV6` |
| `SECURITY_SELINUX_DEVELOP=y`, `BOOTPARAM=y` | Требование: SELinux должно быть можно выключать и включать |
| Без пароля GRUB | Решение владельца. Дальше всё равно без пароля LUKS не пройти |
| Пароль входа от 4 символов, для LUKS строгая проверка | Вход ограничивает faillock. LUKS можно перебирать офлайн, поэтому к нему требования жёстче |
| Открытый /boot на флешке | Решение владельца. Подмену флешки ловит AIDE при загрузке, а в UEFI-варианте её предотвращают свои ключи Secure Boot |
| SMT оставлен | `SCHED_CORE` не даёт vCPU разных ВМ делить одно физическое ядро |
| Без TRIM на LUKS | Иначе по discard видно, какие блоки заняты, и detached header теряет смысл |
| Без vhost-net | Пакеты гостя обрабатывает QEMU в песочнице, а не ядро хоста |
| Без BBR | Решение владельца. CUBIC + fq_codel |
| `unprivileged_userns_clone=1`, но ограничено SELinux | Иначе не работает песочница загрузчиков картинок GTK (glycin в bubblewrap), и GTK падает на каждой иконке. Создавать user namespace могут только bubblewrap, podman и systemd (класс `user_namespace` в политике). Защита держится на режиме enforcing |
| Без `TRIM_UNUSED_KSYMS` | LKRG не собирается с ним (`#error` в его исходниках), ему нужны все символы ядра |
| GCC-вариант без RANDSTRUCT | `DEBUG_INFO_BTF` несовместим с GCC-плагином randstruct, а без BTF не работает Tetragon. В Clang такого конфликта нет |
| Браузер в контейнере, а не в ВМ | Решение владельца. Контейнер делит ядро с хостом. Встроенная песочница Firefox без непривилегированных userns работает только на seccomp |
| Без USBGuard | Решение владельца |

## Структура репозитория

```
Makefile                      инструмент сборки (make help)
kconfig/
  laptop-lsmod.txt            модули ноутбука + нужные дополнительно (основа для localmodconfig)
  10-remove.config            что вырезано из ядра
  20-hardening.config         что включено для защиты
  30-required.config          что нужно KVM, podman, LUKS, железу
  40-clang.config             только для Clang: RANDSTRUCT_FULL, kCFI, ThinLTO
  apply.sh                    сборка .config и сверка каждого значения из фрагментов
  generated/final-*.config    итоговые конфиги (хранятся в git, чтобы видеть diff)
pkgbuilds/
  linux-hardened-custom/      PKGBUILD ядра (на основе Arch linux-hardened, без docs и rust)
  lkrg-linux-hardened-custom/ LKRG, модуль подписан ключом сборки ядра; политика 01-lkrg.conf
  hardarch-config/            пакет с настройками системы из overlay/rootfs
overlay/rootfs/               файлы, которые попадают в систему (sysctl, modprobe, cmdline, юниты)
containers/monitoring/        образы мониторинга (build.sh, Suricata Containerfile)
selinux/build_hardarch.sh     сборка пакетов archlinuxhardened/selinux (без GUI, sandbox, cron)
conf/makepkg-hardening.conf   дополнительные флаги для наших пакетов
test/                         тестовый образ и загрузка в QEMU с самопроверкой
tools/                        контейнеры сборки, обзор состояния
reports/                      отчёты тестов (хранятся в git)
```

Репозиторий лежит в `/opt/arch-linux`, рабочая область сборки — в `/srv/hardarch` (она смонтирована в контейнеры как `/build`). `make sync` копирует файлы репозитория в рабочую область, цели сборки делают это сами.

**Не хранится в git:** исходники (`src/`), собранные пакеты, образы, логи. Также не хранятся **ключ подписи модулей и seed randstruct**: они существуют только в дереве сборки на сервере.

## Локальный мониторинг (Grafana + Loki + Alloy + Prometheus + node-exporter + Suricata)

Весь стек работает **только локально**: ничего не слушает на внешних адресах, Grafana не имеет TCP-порта вообще (unix-сокет `/run/hardarch-mon/grafana.sock`, группа `hmon-view`). Каждый компонент — контейнер podman (quadlet `hardarch-*.container`) с `DropCapability=all`, `ReadOnly`, `NoNewPrivileges`, фиксированным uid 970–976 и лимитом памяти. Образы лежат в ISO как OCI-архивы и загружаются при первой загрузке (`hardarch-images.service`). nftables (`hardarch-mon.nft`) не выпускает uid 970–979 никуда, кроме `lo`.

| Компонент | Что делает | Адрес |
|---|---|---|
| Loki | хранит логи 30 суток | 127.0.0.1:3100 |
| Prometheus | метрики 30 суток | 127.0.0.1:9090 |
| node-exporter | метрики хоста | 127.0.0.1:9100 |
| Alloy | читает журнал, audit, Tetragon, alertd, BPF-инвентарь, Suricata, sudo и шлёт в Loki | 127.0.0.1:12345 |
| Suricata | IDS (только оповещения) на tun0 и uplink-интерфейсе | `/var/log/suricata/eve.json` |
| Grafana | панели «hardarch: alerts / Tetragon / BPF / auditd / Suricata / node» | unix-сокет |

`hardarch-dashboard` открывает Grafana: запускает на 127.0.0.1 прокси «TCP → unix-сокет», доступный только процессам вашего uid, и браузер. Нужна группа `hmon-view` (установщик добавляет её пользователю). Подробности, настройка интерфейсов Suricata и перечень того, что ещё требует политики SELinux — в [docs/MONITORING.md](docs/MONITORING.md).

## Сборка

Нужен build-хост: Linux с podman, QEMU и KVM. Сейчас это Ubuntu 24.04, Xeon E-2236, 31 GB RAM. Контейнеры ограничены 12 GB и 10 CPU, чтобы не мешать остальным сервисам на хосте.

Пути зашиты: репозиторий должен лежать в `/opt/arch-linux`, рабочая область — `/srv/hardarch` (у части скриптов есть переменные `HARDARCH_WORK`, `HARDARCH_KEYDIR`, `W=`, `WT=`). Всё запускается от root.

Порядок полной сборки релиза (так собран RC1):

```sh
cd /opt/arch-linux
make help                  # список целей
make containers            # контейнеры сборки (hardarch-builder и др.)
make sources               # исходники linux-hardened с проверкой PGP
make kernel                # kconfig + ядро (VARIANT=gcc|clang)
make lkrg                  # LKRG под это ядро, подпись ключом этой сборки ядра
# world: пересборка всех pkgbase Arch из образа с нашими флагами, ~19.5 ч на 10 CPU
#   снимок + PKGBUILD-ы + запуск — docs/WORLD-BUILD.md (tools/world-*.sh)
tools/own-build.sh         # наши пакеты (pkgbuilds/, SELinux) с теми же флагами
tools/repo-build.sh        # подписанный репозиторий hardarch; ключ создаётся при первом запуске
make sync
podman exec hardarch-builder /build/rootfs/build-rootfs.sh --repo hardarch   # образ системы только из нашего репо
podman exec hardarch-builder /build/installer/build-iso.sh --repo hardarch   # live-слой, initramfs, ISO
# тесты: installer/run-install-report.sh, test/run-sysimg.sh, test/rc/, docs/TESTPLAN.md
make status                # обзор состояния
```

Чего нет в git и что создаётся заново при сборке на новом хосте:

- **Снимок Arch** для world (`/srv/hardarch/world/snap`, 3.5 GB, снят 2026-11-28 13:39 UTC с живого зеркала). Новый снимок даст новые версии пакетов, и часть патчей в `world/patches/` может не подойти. Чтобы быть ближе к исходному снимку, берите базы из Arch Linux Archive за 2026-11-28 или 2026-11-29 (`archive.archlinux.org/repos/2026/11/28/`); точного совпадения со снимком 13:39 UTC архив не гарантирует.
- **Ключи**: ключ подписи модулей ядра и seed RANDSTRUCT (генерируются при сборке ядра), ключ репозитория (`private/repo-key`, создаёт `tools/repo-build.sh`). Новый ключ репозитория = новый `keys/hardarch-repo.asc`.
- **Исходники, пакеты, образы** (`/src`, `/pkgs`, `/repo`, `/iso`, `/vm`) — скачиваются и собираются заново.

Сборка с нуля на чистом хосте из свежего клона одной командой не проверялась: релиз собирался по шагам на одном build-хосте.

Каждое изменение — отдельный коммит, который объясняет, что сделано и почему.

## Обновления

Решение владельца: обновления только вручную. На ноутбуке один репозиторий — локальный подписанный `hardarch`, без зеркал Arch и сети. Новые версии собираются на build-хосте и переносятся `hardarch-update`. Подробно: [docs/UPDATES.md](docs/UPDATES.md), [docs/REPO.md](docs/REPO.md).

## Статус

**RC1** (2026-11-29, [отчёт](reports/20261129T1148Z-release-candidate.md)): ISO собран, репозиторий 1182 пакета, отсутствующих 0. Установка Legacy и UEFI с LKRG, TUI, тест системного образа и smoke-тесты прошли. **RC2** — ветка `rc2`, в `main` не слита. Известные проблемы: [docs/KNOWN-ISSUES.md](docs/KNOWN-ISSUES.md).

- [x] Окружение сборки (контейнеры, QEMU)
- [x] Конфиг ядра: фрагменты + сверка
- [x] Ядро (GCC) собрано, BTF есть
- [x] LKRG собран и подписан
- [x] Ядро + LKRG загружаются в QEMU/KVM. Проверено: lockdown=integrity, LSM-стек, LKRG с нашей политикой, `modules_disabled=1`, загрузка нового модуля блокируется, IPv6 выключен (`reports/`)
- [x] World: все 494 pkgbase пересобраны с нашими флагами (0 fallback, 0 fail), проверка SHSTK-меток
- [x] Пакеты SELinux и политика refpolicy под staff_u, sVirt, container_t
- [x] Ядро на Clang (kCFI + RANDSTRUCT + ThinLTO) — экспериментальное; в релизе ядро GCC + LKRG ([docs/CLANG-LKRG.md](docs/CLANG-LKRG.md))
- [x] libvirt с SELinux, минимальный набор драйверов
- [x] Rootfs: XFCE (минимум, Arc-Dark + Papirus-Dark), LightDM, NetworkManager, nftables, sing-box, dnscrypt-proxy, chrony NTS
- [x] Мониторинг: auditd, Tetragon, AIDE, алерты, `hardarch-status`
- [x] Локальный стек Grafana/Loki/Alloy/Prometheus/Suricata
- [ ] VM-профили (`hardarch-vm`), контейнер LibreWolf (в ветке `rc2`), `vmclip`
- [x] TUI-установщик (диск, шифр, пароль, пользователь, hostname, RU/EN, часовой пояс; Legacy/UEFI)
- [x] ISO (archiso), тест установки в QEMU (Legacy + UEFI); live-режим ([docs/LIVE.md](docs/LIVE.md))
- [ ] RC2: тесты UEFI, live enforcing, сравнение с RC1, detect, smoke
