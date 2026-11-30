# Полная функциональная проверка hardarch RC1 (2026-11-29)

Стенд: RC1 установлен в чистый диск QEMU (`/srv/hardarch/vm/fc`, LUKS, SELinux Enforcing, root-оболочка `sysadm_r:sysadm_t` на ttyS1, рабочий стол XFCE пользователя `tester` в `staff_t`). Скрипты: `test/fullcheck/g01..g14`. Логи: `logs-final/` (после исправлений), `logs-first-pass/` (до исправлений и прогоны с `setenforce 0`/permissive-доменами для выяснения, что скрывает политика). Скриншоты (не в git): `/srv/hardarch/logs/fc/shots/` (список в `screenshots-on-server.txt`).

| Группа | PASS | FAIL | SKIP | Примечание |
|---|---|---|---|---|
| g01 coreutils/find/grep/sed/awk/diff/patch/file | 109 | 4 | 0 | нет `patch` и `hostname` в образе |
| g02 архиваторы | 31 | 1 | 5 | нет squashfs-tools, 7z, unzip, lzip, lzop, pigz |
| g03 пользователи/auth | 38 | 5 | 1 | enforcing; permissive: 40/3/1 |
| g04 systemd | 53 | 6 | 0 | permissive: 56/3/0 |
| g05 хранилище | 26 | 16 | 3 | enforcing; с permissive fsadm/lvm/mount: 41/2/3 |
| g06 процессы/отладка | 33 | 3 | 5 | нет htop, gdb, ltrace, perf, bcc |
| g07 сеть | 36 | 15 | 5 | permissive: 43/9/2 |
| g08 криптография | 28 | 14 | 4 | gpg у sysadm_t не работает (политика) |
| g09 pacman | 13 | 7 | 1 | репозиторий-диск: симлинки на неразмеченной ФС (KI-FC-013) |
| g10 стек безопасности | 33 | 6 | 0 | tetra недоступен для sysadm_t |
| g11 контейнеры | 28 | 6 | 0 | после исправлений 6 юнитов active |
| g12 виртуализация | 9 | 11 | 1 | libvirt: SCHED_CORE/нет SMT (окружение) |
| g13 GUI | ~77 | ~18 | ~5 | 40 .desktop: 28 запускаются, остальное в KI-FC-014 |
| g14 языки/toolchain | 40 | 0 | 3 | gcc с флагами hardening, FORTIFY abort, SHSTK-нота, tester запрещён |

## Реальные дефекты (исправлены, по одному коммиту)

1. `fix(monitoring)` hmon-* пользователи/группы не создавались (двоеточие в GECOS) и блок 970-979 пересекался с динамическими uid systemd; Alloy без журнала (KI-DET-001: подтверждён на установленной RC1, gid 981/969 против 190/977). Теперь 900-909 + ACL на журнал.
2. `fix(selinux)` контейнеры стека не могли писать состояние (Prometheus в crash-loop, ~200000 отказов, Alloy не запускался): модуль `hardarch_containers`, фиксированные MCS-уровни.
3. `fix(installer)` honeyfiles создавали `~/.config`, `~/.ssh`, `~/.local` от root: рабочий стол не стартует у первого пользователя.
4. `fix(selinux)` сессия XFCE падает в Enforcing сразу после входа (glycin-загрузчик, memfd, активация D-Bus xfconfd): правки `hardarch_desktop.te`.
5. `fix(selinux)` `/etc/shadow` получает `shadow_history_t` после каждого `passwd`/`chpasswd`: модуль `hardarch_auth`.

Проверено вживую в VM (применено поверх RC1 и перезапущено); пакеты `hardarch-config` (pkgrel 4) и `selinux-hardarch-local` (pkgrel 2) нужно пересобрать и слить репозиторий/ISO вручную (репозиторий для меня read-only).

## Не исправлено

См. `docs/KNOWN-ISSUES.md`, KI-FC-001..014 (отсутствующие пакеты, tetra/sysadm, права на tetragon.log после ротации, libvirt, пробелы sysadm_t, newgrp, podman run от root, шум AVC, звуковой сервер отсутствует, hardarch-update с носителя, список GUI-приложений).

## Что проверить только на ноутбуке

CET/SHSTK, libvirt с SMT и KVM, реальное железо (звук, V4L, Wi-Fi, GPU), `hardarch-update` с FAT-флешки, блокировка экрана с вводом пароля, LibreWolf (образ браузера в этой установке не загружен).
