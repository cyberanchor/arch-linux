# Репозиторий hardarch и сборка образов только из него

Цель: система и ISO собираются из пакетов одного подписанного репозитория `[hardarch]`, без `core`/`extra`.
Пакеты берутся из трёх мест (приоритет сверху вниз при одинаковом имени):

1. **own**: наши pkgbuilds (x86_64-пакеты пересобраны с флагами hardening: `tools/own-build.sh`, `/srv/hardarch/own/out/<имя>/`, pkgrel `+.1`, см. раздел "Own packages" в `docs/WORLD-BUILD.md`; старые сборки со стандартными флагами остаются в каталогах pkgbuilds и проигрывают по версии) (`/srv/hardarch/pkgbuilds/*/`, `/srv/hardarch/src/selinux/*/`): `*-selinux`, `hardarch-config` и т. д. Ядро и LKRG (`linux-hardened-custom`, `-headers`, `lkrg-linux-hardened-custom`) берутся не оттуда, а из `/srv/hardarch/pkgs/<вариант>/` (`--kernel gcc|clang`, по умолчанию gcc: у вариантов одно имя пакета, в каталоге pkgbuilds лежит то, что собрано последним). Вариант Clang экспериментальный, см. `docs/CLANG-LKRG.md`.
2. **world**: пересборка Arch с флагами hardening (`/srv/hardarch/world/out/<pkgbase>/`, статус `ok` или `fallback`), новейшая версия каждого имени.
3. **any-snapshot**: пакеты `arch=any` из замороженного снимка. С 2026-11-29 все пересобраны в world (65 pkgbase, см. WORLD-BUILD.md), так что в INVENTORY строк `any-snapshot` быть не должно; источник остаётся запасным вариантом.

Пакет `x86_64`, которого нет ни в одном из трёх мест, называется **MISSING**. Настоящий репозиторий без них не
собирается в рабочий образ. Только с флагом `--test-fill` они добавляются как немодифицированные бинарники снимка
(**только для тестовых образов**).

## Команды

    tools/repo-build.sh --inventory-only   # только INVENTORY.txt (что нужно образам и откуда это берётся)
    tools/repo-build.sh                    # /srv/hardarch/repo/hardarch/x86_64 (подписанный, без заполнения пробелов)
    tools/repo-build.sh --test-fill        # /srv/hardarch/repo/hardarch-testfill/x86_64 + MISSING.txt (громкое предупреждение)
    tools/repo-build.sh --kernel clang     # ядро+LKRG из /srv/hardarch/pkgs/clang вместо gcc (по умолчанию --kernel gcc)

Результаты рядом с репозиторием: `INVENTORY.txt` (`/srv/hardarch/repo/`), `MISSING.txt`, `hardarch-repo.asc`, `MODE` (`release` или `testfill`).
Пакеты в каталоге репозитория это жёсткие ссылки на файлы world/pkgbuilds/snap, подписи лежат рядом (`*.pkg.tar.zst.sig`).
Повторный запуск идемпотентен: подписываются только новые пакеты, база пересоздаётся.

`INVENTORY.txt` строится так: цели = списки `packages/*.txt` (вариант SELinux, как в `build-rootfs.sh`) и `installer/iso-packages.txt`
(live-система), затем `pacman -Sp` в контейнере `hardarch-builder` по временной базе репозитория и базам снимка даёт полное
замыкание зависимостей. Каждое имя из замыкания классифицируется как own / world / world-fallback / any-snapshot / MISSING
(для MISSING указана причина: статус world-сборки или «не входит в bases.txt»).

## Ключ подписи

Каталог `/opt/arch-linux/private/repo-key/` (в `.gitignore` как `/private/`, права 0700) содержит GnuPG-домашний каталог с ключом
ed25519 без пароля. Создаётся при первом запуске. Публичная часть: `keys/hardarch-repo.asc`. Подписываются все пакеты (отдельные
`.sig`) и базы (`repo-add --sign`). Закрытый ключ попадает только во временную копию внутри одноразового контейнера.
Для настоящих релизов ключ стоит заменить ключом, который владелец хранит офлайн (см. `docs/UPDATES.md`).

## Образы

    podman exec hardarch-builder /build/rootfs/build-rootfs.sh --repo hardarch-testfill   # work/rootfs-hardarch-testfill.sfs
    podman exec hardarch-builder /build/installer/build-iso.sh  --repo hardarch-testfill   # iso/hardarch-testfill-<дата>-x86_64.iso
    ISO=/srv/hardarch/iso/hardarch-testfill-*.iso installer/run-install-report.sh legacy testfill

`--repo NAME` (NAME = `hardarch` или `hardarch-testfill`): `pacstrap` и `mkarchiso` используют конфиг `conf/pacman-pacstrap.conf.in`
(только `[hardarch]`, `SigLevel = Required DatabaseRequired`, связка ключей `work/NAME-gnupg` только с нашим ключом). Целевая система
получает `conf/pacman-target.conf` и свою связку ключей с одним ключом hardarch. Для testfill-образа создаётся
`/usr/share/hardarch/TESTFILL`. Образы без `--repo` собираются как раньше.

## Проверка shadow stack

    python3 tools/shstk-closure.py /srv/hardarch/work/rootfs-hardarch-testfill --inventory /srv/hardarch/repo/INVENTORY.txt

Перечисляет объекты ELF без свойства SHSTK по пакетам и исполняемые файлы, у которых в замыкании `DT_NEEDED` (с загрузчиком)
есть такой объект: для них glibc молча отключает shadow stack. Подробнее: `docs/SHADOW-STACK.md`.
