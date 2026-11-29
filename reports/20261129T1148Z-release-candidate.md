# hardarch release candidate rc1 (2026-11-29)

## Образ

| | |
|---|---|
| ISO | `/srv/hardarch/iso/hardarch-2026.11.29-x86_64.iso` (без `-testfill`) |
| Размер | 2454470656 байт (2,29 GiB) |
| sha256 | `7e2d5fb13f9282ab1428640cb28181b336caead456198ef9550a8fa646554593` |
| Сборка | `tools/repo-build.sh` (release, `--kernel gcc`) -> `build-rootfs.sh --repo hardarch` -> `build-iso.sh --repo hardarch` под `nice -n 10` |
| База | main `bc1044a` + ветка `rc1` (см. "Дефекты и исправления") |
| Ядро | `linux-hardened-custom 7.3.6.hardened1-1` (GCC) + `lkrg-linux-hardened-custom 1.0.1.r0ec24e8-3` |

## Репозиторий

- Режим `MODE=release`, `MISSING = 0`, test-fill не использовался, ни одного бинарного пакета Arch.
- 1182 пакета в `/srv/hardarch/repo/hardarch/x86_64`; замыкание образов 593 имени: own 38, world 555, world-fallback 0, any-snapshot 0, MISSING 0. В rootfs 585 пакетов.
- Ключ подписи (публичная часть): ed25519 `62A0 1672 3CDB E150 278B 7E1B D3F2 68C5 4320 B4EB`, `keys/hardarch-repo.asc`.
- Подписи: все 1182 `.sig` проверены публичным ключом, 0 ошибок; `hardarch.db.sig` верна. Первый запуск подписал все пакеты заново (каталог репозитория был пуст), второй подписал только новый `hardarch-config`.
- slang 2.3.3-4.1, gdbm 1.26-2.1, grub 2:2.16-1.1, protobuf/python-protobuf 36.1-1.1, iproute2-selinux 7.3.0-1.1, llvm 23.1.5-1.1: каждый файл репозитория это жёсткая ссылка на новейшую сборку в `world/out` или `own/out` (время сборки slang 07:53, gdbm 08:22, iproute2-selinux 08:42, protobuf 10:33, grub 10:42, llvm 10:49 UTC) и корректно подписан. Подробности: `reports/20261129T1148Z-repo-rc1.txt`.

## Дефекты и исправления

1. **hardarch-config был старее overlay** (реальный дефект, найден первым прогоном selftest). Пакет `0.6.0-1` собран 28.11 20:41, до слияния ветки fx; pkgver не менялся, поэтому `repo-build` брал старый пакет. В образе были старые `20-credential-files.yaml`, `90-system-writes.yaml`, `hardarch-images.service`, `hardarch-suricata.container`: tetragon убивал `podman` при распаковке слоёв (загрузилось 2 образа из 8: grafana/loki/prometheus/alloy/node-exporter/suricata не стартовали), suricata уходила в restart-loop. Исправление: `pkgrel=2` в `pkgbuilds/hardarch-config/PKGBUILD`, пакет `0.6.0-2-any` пересобран (`makepkg -f -d` в `hardarch-builder`, как `make config-pkg`, но без `make sync`, который затёр бы pkgrel), репозиторий пересобран (подписан 1 новый пакет), rootfs и ISO собраны заново. Повторный selftest: 8/8 образов за один boot, стек мониторинга up, suricata inactive без tun0 и стартует/останавливается с tun0, системная запись в `/etc/passwd` в host mount ns убивается, в отдельном mount ns нет. Урок: **после любого изменения `overlay/` нужно поднимать pkgrel `hardarch-config`**, иначе `repo-build` не заметит (в `docs/TESTPLAN.md` P2-1 это уже описано).
2. `installer/run-install-test.sh`: отчёт обрывался на эхо `echo ==END==` и терял результаты `findmnt`/`lsblk`. Теперь конечный маркер строится оболочкой (`==EN""D==`), ожидание 420 с, добавлены `lockdown`, число модулей lkrg, число failed units, `pacman.conf`, `pacman -Qkk`; логи отдельной папкой `logs/rc` и копией по режимам (`vm/inst-rc`), чтобы не пересекаться с другими прогонами (кто-то параллельно использовал `vm/inst`).
3. `test/sysimg-selftest`: ложный `TOOLCHAIN-RESULT: FAIL` из-за собственного файла `/usr/local/bin/sysimg-selftest` в списке "extra". Исправлено в rc1 (исключены собственные скрипты), повторно НЕ запускалось: в прогоне все настоящие бинарники toolchain имеют статус DENIED.

## Матрица тестов

| Тест | Результат |
|---|---|
| 3a. Установка legacy, LKRG on (`reports/*-install-legacy-rc1.txt`) | PASS: LUKS-запрос, логин, SELinux Enforcing, `staff_u:staff_r:staff_t`, LKRG loaded, failed units 0, `/usr` ro, `/boot` ro,nosuid,nodev,noexec, lockdown `[integrity]` |
| 3a. Установка UEFI, LKRG on (`reports/*-install-uefi-rc1.txt`) | PASS (те же проверки) |
| 3b. TUI на русском до сводки (`reports/*-tui-ru-rc1.txt`) | PASS: 20 экранов, сводка "Проверьте перед установкой", отмена без записи; скриншоты не коммитятся |
| 3c. sysimg selftest (`reports/*-sysimg-rc1.txt`) | PASS: XFCE/LightDM + сессия tester в `staff_t`, NetworkManager, nftables `hardarch` и `hardarch_mon`, kill switch ON, Tetragon 10 политик enforce/monitor, 8 образов за один boot (`hardarch-images` active, Result=success, NRestarts=0), loki/prometheus/alloy/grafana/node-exporter up, targets up, порты только на 127.0.0.1, suricata inactive без tun0, AIDE last check success, auditd enabled=2, LKRG active validate=3 enforce=2, TOOLCHAIN: все бинарники DENIED (см. п.3 выше) |
| 3c. hardened_malloc на системных службах | PASS: auditd, chronyd, NetworkManager, polkit, systemd-logind, udisks2 имеют hardened_malloc в maps; virt* socket-activated, на момент проверки неактивны (SKIP) |
| 3d. `smoke-binaries.sh all` (`reports/*-smoke-rc1/`) | PASS с оговоркой: 1826 бинарников, 10962 запусков; сервисы 81 PASS / 2 FAIL (`tc`, `ping`: те же, что и в прошлом QA) / 0 CRASH. Падения (SIGSEGV 38, SIGABRT 26+2) это тот же набор, что в `20261129T083327Z-smoke-testfill-qa-after-fixes` (imlib2_*, at-spi*, gst-hotdoc-plugins-scanner, xfce4-find-cursor, llvm-gpu-loader, llvm-ifs, pp-trace, pzstd FILE, unixcmd, v4l2-sysfs-path, gi-decompile-typelib); исчезли orc-bugreport, spirv-as, showjournal. Нового одно: `spirv-link FILE` SIGSEGV: причина найдена, это нулевой `/usr/lib/os-release` в тестовом образе (в ходе smoke какой-то инструмент с аргументом FILE обнулил его), `spirv-link` разыменовывает NULL на пустом входе (SEGV_MAPERR addr 0x10), на непустых входах чистая ошибка. Апстрим-баг на пустом файле, не hardening. `buffer overflow detected` нет, SIGILL нет, FORTIFY-ошибок нет |
| 3e. SHSTK closure (`reports/*-shstk-closure-rc1.txt`) | PASS: без метки только 12 объектов: podman (podman, podman-remote, quadlet, rootlessport), tetragon-bin (tetra, tetragon), libcap `captree`, `checksec`, compiler-rt (asan, hwasan, hwasan_aliases, tsan). Всё это Go-бинарники и рантаймы санитайзеров. dnscrypt-proxy, libomp, libunwind в списке нет (dnscrypt-proxy уже с меткой, libomp и libunwind в образе отсутствуют). Неожиданного ничего. grub и python-protobuf: метки есть |
| 3f. `pacman -Qkk` (`reports/*-qkk-rc1.txt`) | PASS с пояснением: потерянных файлов и изменений содержимого нет. Расхождения только ожидаемые: права 0750 на toolchain (gcc, clang, llvm, binutils), снятые suid/gid (fusermount, utempter и т.п.), backup-файлы (`/etc/pacman.conf`, fstab, mkinitcpio, passwd и т.д.), `/usr/lib/os-release` (брендинг) |
| 3f. `pacman.conf` | PASS: только `[hardarch]`, `SigLevel = Required DatabaseRequired`, `LocalFileSigLevel = Required`; в keyring только локальный мастер-ключ pacman и ключ hardarch, ключей Arch нет |
| 3f. `hardarch-update` на копии репозитория на втором диске | PASS: подпись базы OK, `pacman -Syu`: "there is nothing to do", `pacman -Qu` пусто. Негативный тест (испорченный `hardarch.db`): "database signature is NOT valid", rc=1 |

## Известные ограничения

- **CET/SHSTK проверяется только на ноутбуке**: сервер (Xeon E-2236) и QEMU не имеют shadow stack; бинарники промаркированы, но реальное включение на железе не проверено.
- Вариант ядра Clang экспериментальный (`docs/CLANG-LKRG.md`), релиз на GCC.
- Ключ подписи репозитория лежит на сервере без пароля (`/opt/arch-linux/private/repo-key/`): владельцу стоит заменить его ключом из офлайна (`docs/UPDATES.md`), затем пересобрать репозиторий и образ.
- Остаточные риски Tetragon (`docs/MONITORING.md`): Sigkill политики `credential-files` действует только в mount namespace хоста; root с `CAP_SYS_ADMIN` может создать новый mount namespace (`unshare -m`) и записать настоящий `/etc/passwd` оттуда, его не убьют, будет только оповещение (проверено selftest: rc=0 и alert POST), защищают SELinux и lockdown; белого списка по `/proc/self/exe` нет; ручной `podman load` от root в обычной оболочке по-прежнему убивается (нужен `systemd-run -p PrivateMounts=yes`); политики 10/11/50 не видят внутри контейнеров стека; Suricata ~1,3 ГБ ОЗУ, смотрит только `tun0` и без туннеля не работает.
- Политика `40-ptrace-modules` шумит: десятки тысяч событий `KPROBE_ACTION_POST` за boot (systemctl, ss, systemd, journald); алерты есть в `alerts.jsonl`, но их нужно фильтровать.
- `sudo` из `staff_u` не даёт доступа к состоянию systemd (`Failed to retrieve unit state: Access denied` в `hardarch-status`): для администрирования нужна смена роли; в тестовой установке `hardarch-status` из staff показывает неполные данные.
- Установка проверена одной конфигурацией (aes-xts-plain64, без integrity, без random fill), оба режима загрузки, USB-стик + NVMe.
- В тестовом образе smoke-тест обнуляет `/usr/lib/os-release` и подменяет `/etc/os-release` сокетом (побочный эффект инструмента, на установленную систему не влияет).

## Что должен сделать владелец на ноутбуке

1. Записать ISO (сверить sha256 выше), установить, загрузиться.
2. Проверить CET: `grep x86_Thread_features /proc/<pid>/status` для нескольких процессов (например `systemd`, `NetworkManager`, `Xorg`, `xfce4-session`, `bash`): ожидается `shstk`. Для Go-бинарников (podman, tetragon) метки не будет, это ожидаемо.
3. Если что-то не стартует из-за shadow stack: в меню GRUB добавить к командной строке `clearcpuid=user_shstk` (аварийный выход) и сообщить, какой процесс упал.
4. Сверить отпечаток ключа репозитория по независимому каналу и заменить ключ на офлайн-ключ перед реальным использованием.

## Коммиты ветки rc1

Ветка `rc1` в `/opt/arch-linux-wt/rc1` (от main `bc1044a`), в main не слита, не отправлена.
