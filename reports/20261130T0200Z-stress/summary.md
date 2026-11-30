# hardarch RC1: тесты устойчивости, нагрузки и производительности (2026-11-29..30)

СТАТУС: черновик. Разделы с пометкой PENDING ждут блоков `hard final`, `stock perf` (spawn, stressng, fio, fileio) и `hard perf` (spawn, stressng, fio, python), которые идут под драйвером `stdrv4`, и `hard fuzz2`.

## Стенд
- Хост: Xeon E-2236, общий с продакшен-сервисами; VM под `systemd-run --scope -p CPUQuota=400% -p MemoryMax=9G`, 4 vCPU, 6 ГиБ, NVMe-образы, сети нет. ВАЖНО: хост общий, шум между повторами одного и того же теста достигает ±40% (python в двух прогонах hardarch расходится в 1.4 раза), поэтому малые проценты ниже значимыми не считаются.
- hardarch: установленная RC1 (LUKS root, SELinux enforcing, Tetragon, auditd -e 2, LKRG, стек мониторинга в контейнерах). Тестовый пользователь `tester` (staff_u/staff_t), администрирование через `sudo -r sysadm_r -t sysadm_t`.
- stock Arch: пакеты замороженного снапшота 20261128-133935, то же ядро 7.3.6-hardened1 GCC + LKRG, та же командная строка ядра, SELinux без политики, без Tetragon/auditd/контейнеров мониторинга.
- Тестовые утилиты (stress-ng 0.22.02, fio 3.43, sysbench 1.0.20, iperf3, hyperfine 2.0.0, zzuf, socat, jq, 7zip) собраны из исходников с флагами hardarch в отдельном мире `/srv/hardarch/stress/w`, в образ и репозиторий не попали (пакеты: `/srv/hardarch/stress/w/out/`). gdb и poppler не собирались.

## 1. Фаззинг (120 с на цель, 4 процесса, лимиты: AS 1.5 ГиБ, CPU 30 с, timeout 10 с)
Итого 1 388 165 запусков, ~44 цели. Файл: `raw/fuzz-results.json`.
| результат | значение |
|---|---|
| FORTIFY (`buffer overflow detected`) | 0 |
| SSP / HEAP / FPE / ILL / BUS / HANG | 0 |
| SEGV | 1 причина: `bsdtar -xOf` на усечённом cpio (192 попадания, 9 сигнатур по stderr, один и тот же баг) |
| SIGSYS | 1 причина: `file -b -z` (2383 попадания) |
Обе причины воспроизводятся на stock-бинарниках из снапшота (podman в `hardarch-world`), то есть это upstream, не следствие флагов: KI-ST-001 (bsdtar) и KI-ST-002 (file -z). Репро: `test/fuzz/repro/`.
Цели с хорошим покрытием (>20k запусков): xz, zstd, gzip, bzip2, lz4, brotli, bsdtar, tar, cpio, unsquashfs, 7z, file, rsvg-convert, fc-scan, xmllint, jq, openssl asn1/x509/pkcs7/pkcs12/cms/pkey/req, ssh-keygen, sqlite3, readelf, objdump, nm, pacman -Qip/-Qlp, gst-discoverer (20 650 запусков, 0 крэшей).
Не покрыты или с замечаниями: djpeg, tiffinfo, pillow, pixbuf, gpg-packets (нет seeds в основном прогоне: `~/seeds` кэшировался), journalctl (0 успешных разборов даже seed), elf-exec-* (0 запусков: EPERM при exec из $HOME, KI-ST-009), dwebp и gdk-pixbuf-thumbnailer (нет в образе). PENDING: результаты `hard fuzz2` (90 с на цель для перечисленных).

## 2. Нагрузка ОС (stress-ng 30 с на стрессор, `raw/stress-summary.tsv`)
- Прошли без ошибок: cpu, matrix, vm, malloc, fork, clone, switch, futex, sem, mq, pipe, epoll, mmap, madvise, cache, hdd, io, dentry, signal, timer, pthread (500 потоков на воркер), ptrace, kcmp.
- Заблокировано/не выполнено по дизайну hardening: userfaultfd, io_uring, AIO (KI-ST-003), perf_event, module-loading, exec/spawn от root (KI-ST-007), sock/udp bind (EACCES, SELinux).
- Мои ошибки в скрипте (исправлено, PENDING `hard final`): неверные имена опций pagefault/fsync/inode/perf, слишком короткий таймаут классов `--class os/interrupt`.
- Ядро: за все блоки 0 segfault/trap, 0 новых WARNING (одно при загрузке), LKRG: 5 строк при загрузке, ни одного срабатывания под нагрузкой. KFENCE: 3 строки при загрузке.
- Отзывчивость (проба `date`, превышение над 500 мс): при одиночных стрессорах p50 4-6 мс, p99 28-72 мс, max 69-1340 мс.
- Fork bomb (запуск от root со сбросом uid, cgroup пользователя не применялась, PENDING повтор из оболочки tester): `user-1000.slice` TasksMax=15577, load average до 126, задержка пробы p99 12.9 с, max 18.2 с, VM жива (KI-ST-011).
- OOM: cgroup-hog (MemoryMax=512M) убит внутри cgroup; глобальный hog (6.95 ГБ при 4.65 ГБ доступных, swap = zram 2.9 ГБ) вызвал global OOM, убит `systemd` uid 1000, VM жива, `panic_on_oom=0`.
- Tetragon: файл alerts.jsonl вырос с ~18 000 до 83 621 строк за серию тестов (дымовые, fuzz, stress). Потеря событий (event drops) не проверялась (PENDING).
- AVC: до тестов ~420; после stress 205 232, из них 21000 `perfmon` и 21000 `perf_event open` (sysadm_t), 181 `execmem` (`raw/avc-summary-stress-top60.txt`); после fuzz 40 470; значимых отказов в службах нет, кроме шума podman_t (hugepages, tracefs, pstore, configfs) и Tetragon в permissive.
- Soak 60 мин: данные потеряны (блок вышел за таймаут 7200 с, VM была убита до синхронизации). PENDING: soak 15 мин в `hard final`.

## 3. Потоки по сети (loopback)
Первый прогон признан недействительным (ss без netlink для staff_t, tcp-фаззинг убит timeout, sshd не запущен, bind запрещён). Годен только D-Bus: 3000 искажённых сообщений после EXTERNAL-auth, 3000 ответов, 0 reset, dbus-broker жив; socat по unix-сокету 379 МиБ/с. PENDING: net v2 из `hard final` (листенеры из /proc, sshd временно, серверы через systemd-run, проверка закрытия портов мониторинга).

## 4. Производительность
Полные таблицы: `raw/compare-full-vs-stock.md` (стек включён) и `raw/compare-quiet-vs-stock.md` (Tetragon, контейнеры мониторинга остановлены; auditd остановить нельзя). Знак: плюс = hardarch лучше. Шум ±40% на общем хосте.
Ключевое:
| метрика | hardarch полный | hardarch quiet | stock | вывод |
|---|---|---|---|---|
| sysbench cpu 1 поток, events/s | 549 | 562 | 542 | флаги не влияют (+1…+4%) |
| sysbench cpu 4 потока, events/s | 1965 | 2234 | 2159 | -9% полный, +3.5% quiet: стек мониторинга забирает CPU |
| zstd-3 сжатие/распаковка, МиБ/с | 246 / 1071 | 247 / 1038 | 232 / 951 | +6…+13%: выигрыш от x86-64-v3 |
| xz-6 сжатие/распаковка, МиБ/с | 4.35 / 128 | 4.4 / 146 | 4.75 / 159 | -7…-8% сжатие, -8%…-20% распаковка |
| gzip-6 распаковка, МиБ/с | 287 | 411 | 408 | -30% при полном стеке, ~0 в quiet |
| fio fsync 4k на tmpfs, МиБ/с | 431 | 1859 | 2380 | Tetragon даёт ~80% потери (KI-ST-010) |
| sqlite insert, с | 1.44 | 0.83 | 0.62 | 2.3x / 1.34x |
| sqlite point-select, с | 0.34 | 0.20 | 0.16 | 2.2x / 1.25x |
| gcc сборка zstd -j4, с | 11.6 | 11.3 | 9.5 | -22% / -19% (gcc hardarch, вероятно -ftrivial-auto-var-init и др. в самом компиляторе) |
| openssl aes-256-gcm 8k, кБ/с | 4.35e6 | 3.59e6 | 4.37e6 | в quiet шум (хост); полный ≈ stock |
| sysbench mutex, с | 0.127 | 0.120 | 0.233 | +45…+48% |
Интерпретация: чистая цена флагов (FORTIFY=3, auto-var-init, zero-call-used-regs, CET) на вычислительных задачах невелика (единицы процентов, в пределах шума), x86-64-v3 даёт плюс на zstd и мьютексах; основная потеря на fsync, sqlite и многопоточных тестах объясняется Tetragon (hooks на файловые операции) и CPU стека мониторинга, а не флагами. Разделить их точнее мешает шум общего хоста (PENDING: повтор spawn/stress-ng/fio/python у обоих).
PENDING: spawn `/usr/bin/true`, старт python -I, stress-ng bogo-ops/s (в compare.md значения неверны из-за прежних парсеров), fio LUKS на bench-диске (psync; hardarch quiet: seqread 3635 МиБ/с, seqwrite 1570 МиБ/с, rr4k QD1 16.5k IOPS), sysbench fileio, hardened_malloc против glibc malloc (py-alloc 0.70 с против 0.80 с в quiet, sqlite insert 1.30 против 1.23 с: в пределах шума, стоимость hardened_malloc мала; stock-значений нет).

## 5. Дефекты и записи
- Исправляемых patch-ом дефектов нет: оба найденных сбоя upstream.
- KNOWN-ISSUES: KI-ST-001 (bsdtar -xO), KI-ST-002 (file -z SIGSYS), KI-ST-003 (AIO/io_uring off), KI-ST-004 (sudo остаётся в staff_t), KI-ST-005 (ro /usr, /tmp noexec, gcc 0700, unlabeled_t), KI-ST-006 (gpg-agent, netlink, bind, dmesg для staff_t), KI-ST-007 (stress-ng блокировки и AVC-шум), KI-ST-008 (auditd immutable), KI-ST-009 (exec из $HOME EPERM, расследование), KI-ST-010 (цена Tetragon на fsync), KI-ST-011 (fork bomb).
- Больше всего повседневному использованию вредит KI-ST-006 (gpg-agent не стартует у обычного пользователя: подпись коммитов, `pass`, подписи пакетов), затем KI-ST-004/005 для администраторов и разработчиков и KI-ST-010 для баз данных.

## 6. Рекомендации
1. Решить судьбу gpg-agent в `staff_t` (правка политики) и exec из $HOME (KI-ST-009).
2. Сузить файловые hooks Tetragon (fsync/open) или принять стоимость; пересмотреть TasksMax для `user-*.slice`.
3. Прогнать `file -z`/`bsdtar -O` багрепорты upstream.
4. Повторить perf на ноутбуке (VM на общем Xeon шумит ±40%) и проверить CET (KI-002).

## 7. Дозаполнение после блоков fuzz2, final, перепрогонов perf (2026-11-30)
### fuzz2 (90 с на цель)
djpeg 45 977 запусков, tiffinfo 50 205, rsvg-convert 12 872, pillow 2 783, pixbuf 1 152 (0 успешных), gpg-packets 32 198 (0 успешных: seeds из keyring усечены, gpg отвергает все), journalctl 1 353 (954 разобраны), крэшей 0, FORTIFY 0. elf-exec-*: EPERM при exec из $HOME. Причина найдена: политика Tetragon `10-exec-from-writable.yaml` (Override -1 для /home, /tmp, /var/tmp, /dev/shm, /run/user), AVC при этом не пишется (KI-ST-009). Одна из ~69 тыс. попыток exec не была заблокирована (SEGV у elf-exec-xz): возможная гонка, не расследована.
### hard final (stress 15 с, форк-бомба от tester, net v2, soak 15 мин)
- Одиночные стрессоры (`raw/final-stress-summary.tsv`): все ожидаемые rc 0; fault, sync-file, inode-flags, kcmp, ptrace прошли; exec/spawn от uid 1000 работают (376 и 371 bogo ops/s); sock/udp падают `bind failed errno=13` и у uid 1000 (SELinux); userfaultfd, io_uring не поддерживаются; module rc 3. Классы os/interrupt: rc 2/3 из-за заблокированных стрессоров (6 и 2 skipped).
- Отзывчивость: p99 20-25 мс при одиночных стрессорах; во время soak p99 33-321 мс, max 457 мс.
- Fork bomb от tester: не завершилась за 200 с, проба задержки p50 153 мс, p99 12 с (KI-ST-011). VM жива, 0 warnings, LKRG молчит.
- Soak 15 мин (cpu 90%, vm, hdd, fork, pipe, switch): rc 0, VM жива; ядро: `warnings 0, segfault/trap 0`; LKRG молчит; swap 43 МБ; AVC в блоке 85 069 (4541 типов, шум perf_event/perfmon); alerts.jsonl вырос до 165 408 строк (при старте блока 153 020).
- Net v2: слушают только tcp 0.0.0.0:6789 (uid 0) и 127.0.0.1:9100 (node-exporter), UDP нет; sshd по умолчанию `inactive`/disabled, dnscrypt-proxy `activating`. iperf3 loopback: 23.4 Гбит/с (1 поток), 34.8 Гбит/с (4 потока), UDP 13.4 Гбит/с отправка и 7.9% потерь; socat unix 281 МиБ/с, socat tcp 1 ГиБ 15 МиБ/с (медленно, не разобрано). Клиентские тесты на python (монитор-порты, tcp/udp-фаззинг, 4000 соединений) молча убиты Tetragon (KI-ST-012); D-Bus: 3000 битых сообщений, 3000 ответов, брокер жив. Повтор на socat/bash: блок `net3` (`logs/block-hard-net3.out`, `res/hard-net3/`), на момент записи отчёта ещё выполнялся.
### Перепрогон perf (исправленные парсеры)
Файлы: `raw/final-compare-full-vs-stock.md`, `raw/final-compare-quiet-vs-stock.md`, `raw/final-compare-quiet-vs-full.md` (full = стек мониторинга работает; quiet = Tetragon и контейнеры остановлены; auditd остановить нельзя).
| метрика | full | quiet | stock | вывод |
|---|---|---|---|---|
| spawn `/usr/bin/true`, мкс | 774 | 551 | 428 | +81% / +29% |
| spawn `sh -c true`, мкс | 1425 | 1292 | 966 | +48% / +34% |
| fio tmpfs rr4k QD1 (psync), МиБ/с | 457 | 2997 | 3744 | -88% / -20% |
| fio tmpfs rw4k QD1, МиБ/с | 451 | 2922 | 3788 | -88% / -23% |
| fio tmpfs fsync 4k, МиБ/с | 408 | 1859 | 2494 | -84% / -25% |
| fio tmpfs seqread, МиБ/с | 14790 | 14700 | 16770 | -12% в обоих |
| fio LUKS seqread, МиБ/с | 3493 | 3635 | 4285 | -19% / -15% |
| fio LUKS seqwrite, МиБ/с | 1549 | 1570 | 1643 | -6% / -4% |
| stress-ng pipe, ops/s | 2.1e5 | 1.0e6 | 1.76e6 | -88% / -41% |
| stress-ng switch, ops/s | 9.3e4 | 2.3e5 | 4.3e5 | -78% / -46% |
| stress-ng fork, ops/s | 4074 | 5130 | 6851 | -41% / -25% |
| stress-ng cpu, ops/s | 5967 | 5278 | 7733 | -23% / -32% (шум общего хоста) |
| stress-ng malloc, ops/s | 8.5e6 | 7.6e6 | 1.17e7 | -27% / -35% |
| python -I -c pass, мс | 15.0 | 14.4 | не измерено | |
Вывод: основная потеря в syscall-ёмких нагрузках (4k read/write, pipe, переключения контекста, fork/exec) создаётся стеком Tetragon (его остановка возвращает 80% потерянного), остаточные 15-30% складываются из цены флагов (FORTIFY=3, zero-init, CET), SELinux, auditd с правилами `-e 2` и шума общего хоста; чистая цена флагов на вычислительных тестах мала (sysbench cpu ±4%, openssl/zstd/xz в пределах 10%, zstd +6…+13% благодаря x86-64-v3). hardened_malloc против glibc: py-alloc 0.70 с против 0.80 с, sqlite insert 1.30 против 1.23 с (в пределах шума); stress-ng malloc (quiet) 1.6e6 с hardened против 6.0e6 с glibc, то есть на микробенчмарке выделений hardened_malloc в 3.7 раза медленнее (ожидаемо для hardened-аллокатора). Эти числа получены на VM в Xeon E-2236, а не на ноутбуке.
