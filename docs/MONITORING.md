# Мониторинг

Локальный стек наблюдения за системой: что запускалось (Tetragon), что загружено в BPF, что писал auditd, что видит Suricata, как загружена машина. Данные не покидают ноутбук.

## Состав и порты

| Юнит (quadlet) | Образ | Слушает | Пользователь | MemoryMax |
|---|---|---|---|---|
| `hardarch-loki` | grafana/loki 3.7.11 | 127.0.0.1:3100, gRPC 127.0.0.1:9095 | uid 900 | 900M |
| `hardarch-prometheus` | prometheus 3.16.0 | 127.0.0.1:9090 | uid 901 | 600M |
| `hardarch-alloy` | grafana/alloy 1.22.0 | 127.0.0.1:12345 | uid 902 (+группа 907 hmon-read) | 450M |
| `hardarch-grafana` | grafana-oss 13.0.2 | только `/run/hardarch-mon/grafana.sock` | uid 903 | 600M |
| `hardarch-node-exporter` | node-exporter 1.13.1 | 127.0.0.1:9100 | uid 906 | 128M |
| `hardarch-suricata` | suricata 8.0.8 + правила ET Open | нет (af-packet) | root, только NET_RAW/NET_ADMIN/SYS_NICE | 1800M |

Все контейнеры в `Network=host`, `UserNS=host`: так uid процесса виден в nftables. Отдельная podman-сеть с `internal=true` не используется — трафик из моста не помечен uid, и правило «только loopback» не сработало бы; зато `127.0.0.1` в конфигах работает как есть. Итого около 4 ГБ образов в ISO (Grafana 1.1 ГБ, Alloy 0.7 ГБ) и до ~3,5 ГБ ОЗУ при полной нагрузке.

Образы закреплены по digest (`containers/monitoring/build.sh`, результат — `/build/work/images-mon/*.tar`, `rootfs/build-rootfs.sh` копирует их в `/usr/share/hardarch/images`). Обновление = новый digest в `build.sh` + пересборка. Правила Suricata вшиты при сборке образа; обновить их можно только пересборкой.

## Сеть

`/etc/nftables.d/hardarch-mon.nft` (подключён из `hardarch.nft`): пакеты uid 900–909 вне `lo` отбрасываются с префиксом журнала `MON-OUT DROP:`. Те же правила закрывают TCP-порты стека на loopback (3100, 9090, 9095, 9100, 12345): подключаться к ним могут только root и uid 900–909 (иначе любой локальный процесс читал бы логи без аутентификации); префикс журнала `MON-PORT DROP:`. Единственный вход для пользователя — сокет Grafana. Ошибка в файле = ошибка загрузки всего набора правил = fail-closed (drop-all). Suricata работает от root и под это правило не попадает; сетью она не пользуется, а всё, что уходит не через tun, режет kill switch.

## Настройка

- Интерфейсы Suricata: `/etc/hardarch/mon/suricata-interfaces` (по строке на интерфейс; `@uplink` = физический интерфейс маршрута по умолчанию). Затем `systemctl restart hardarch-suricata`. Лимиты памяти и вывод — `suricata-local.yaml`.
- Какие логи читает Alloy и какие метки ставит — `config.alloy`. Метки только с малой кардинальностью (`source`, `kind`, `policy`, `severity`, `event_type`); остальное парсится в запросе (`| json`).
- Хранение: Loki 720 ч (`loki.yaml`), Prometheus 30 д / 2 ГБ (аргументы в quadlet).
- Панели генерирует `tools/gen-mon-dashboards.py` (JSON лежит в `/usr/share/hardarch/mon/dashboards`, правка в интерфейсе отключена).
- Инвентарь BPF: `hardarch-bpf-inventory.timer` раз в 5 минут пишет `bpftool prog/map show` в `/var/log/hardarch/bpf-inventory.jsonl`.

## Доступ

```
sudo usermod -aG hmon-view $USER   # установщик делает это сам; нужен новый вход в систему
hardarch-dashboard                 # прокси + браузер (BROWSER, xdg-open, librewolf, firefox, chromium)
hardarch-dashboard --print-password
```

Вход: `admin` и случайный пароль из `/var/lib/hardarch-mon/grafana-admin-password` (создаётся при первом запуске, читают только владелец-Grafana и группа `hmon-view`). Прокси принимает соединения только от сокетов вашего uid (проверка по `/proc/net/tcp`). Изолированный LibreWolf (`hardarch-browser`) до 127.0.0.1 хоста не дотянется — у него своя сеть; нужен браузер на хосте.

## Права на логи

Alloy читает только смонтированные read-only файлы: журнал (группа 907 `hmon-read`, ACL на `/var/log/journal`) и `audit`, `tetragon`, `hardarch`, `suricata`, `sudo.log` через ACL группы `hmon-read` (977) из `tmpfiles.d/hardarch-mon.conf` (default-ACL переживают ротацию).

## SELinux: что потребует политики

В enforcing-режиме с `container_t` часть этого не заработает, пока нет модулей (в `selinux/` пока ничего не добавлено):
1. Чтение хостовых логов контейнером Alloy: `var_log_t`, `auditd_log_t`, `tetragon` (нестандартный тип), `journal` — типы для `/var/log/{audit,tetragon,hardarch,suricata}`, права `container_t` (или отдельный `hmon_alloy_t`) на `read`/`getattr`/`search` и ACL.
2. node-exporter: чтение `/proc`, `/sys`, `statfs` всех ФС через bind `/` (`container_t` → `proc_t`, `sysfs_t`, `fs_t`), `hwmon`.
3. Suricata: `container_t` + `net_raw`, `net_admin`, `sys_nice`, `packet_socket create/bind/setopt`, запись в `/var/log/suricata` (отдельный тип `suricata_log_t`).
4. Bind-mount `/run/hardarch-mon` и сокет Grafana: `unix_stream_socket` `bind/listen/setattr` для uid 903; доступ клиента `staff_t` к `connectto` для `hardarch-dashboard`.
5. `/var/lib/hardarch-mon/*` — свой тип данных с `container_file_t` или переход (сейчас `var_lib_t`, нужна метка `:Z`/`container_file_t` через `semanage fcontext`).
6. `hardarch-bpf-inventory` (`bpftool`, `bpf` syscall, `cap_bpf`) — домен `init_t` скрипта с запретом всего прочего; сам вызов `bpftool` уже разрешён в Tetragon-политике `70-bpf-load`.
7. Генерация учётной записи/пароля `mon-grafana-password` и `mon-suricata-conf` (запись в `/run/hardarch-mon`).

## Известные ограничения

- Suricata с полным набором ET Open занимает около 1,3 ГБ ОЗУ (замер: `mpm-algo: ac-ks`; Hyperscan компилирует правила десятки минут). Для слабых машин отключайте группы правил при сборке образа (`suricata-update disable.conf`).
- Suricata смотрит `tun0` (открытый трафик до VPN) и uplink (зашифрованный туннель, полезен как контроль утечек); IPS-режима нет.
- Suricata запускается только при наличии `tun0`: юнит `hardarch-suricata` подтягивается устройством `sys-subsystem-net-devices-tun0.device` (`WantedBy=` в `[Install]`) и привязан к нему через `BindsTo=`. Нет туннеля (VPN выключен, профиля ещё нет) - юнит неактивен, а не перезапускается каждые 20 с с ошибкой `no capture interface available`; пропал `tun0` - Suricata останавливается вместе с ним, вернулся - стартует снова. Uplink без `tun0` она не слушает: мониторинг шифрованного канала без туннеля не имеет смысла.

### Tetragon: политики и контейнеры

Путь в хуках `security_file_permission` определяется относительно корня процесса. Когда podman распаковывает слой образа (`storage-untar`: повторный запуск `/proc/self/exe` с chroot в каталог слоя), запись в `etc/passwd` слоя выглядит как запись в `/etc/passwd`. Раньше `hardarch-credential-files` убивал такой процесс (`unpacking failed (error: signal: killed)`), `hardarch-images` падал, а Loki, Prometheus, Grafana, Alloy и Suricata не стартовали.

Важно: `storage-untar` только делает `chroot` в каталог слоя и остаётся в mount namespace родителя (проверено в VM: фильтр «только host_ns» сам по себе не помог, процесс всё равно убивали). Поэтому исправление из двух частей:

1. `hardarch-images.service` запускается с `PrivateMounts=yes` - загрузчик образов работает в собственном mount namespace (он ничего не монтирует).
2. `Sigkill` в `20-credential-files.yaml` стоит на селекторе `matchNamespaces: Mnt In host_ns` (процессы в mount namespace хоста); те же записи из любого другого mount namespace (загрузчик образов, контейнеры, песочницы systemd, `unshare -m`) только сообщаются (`Post`, источник `tetragon:hardarch-credential-files`).

Белого списка по бинарнику нет: любой процесс может запустить сам себя как `/proc/self/exe`. Тот же фильтр `host_ns` добавлен в `90-system-writes` (запись в `/usr/bin/` из chroot слоя давала `critical`-оповещение при каждой первой загрузке). Остаточный риск: root с `CAP_SYS_ADMIN` может создать новый mount namespace (`unshare -m`) и писать в настоящий `/etc/passwd` оттуда - его не убьют, но оповещение будет (`Post`); от этого защищают SELinux (домены без `sys_admin`) и lockdown. Ручной `podman load/pull/build` от root в обычной оболочке по-прежнему убивается политикой: запускайте `systemd-run --wait --pty -p PrivateMounts=yes podman load ...` (не проверялось).

Остальные политики: `10`/`11` (Override при exec из `/tmp`, memfd) и `50` (kill при `tcp_connect` из shell/python) смотрят на путь бинарника; в запущенных контейнерах стека (Go-бинарники, Suricata) они не срабатывали; `90-system-writes` - только оповещение, теперь только для host_ns. `40-ptrace-modules` теперь сообщает только о ATTACH-доступе ptrace и о нештатных автозагрузках модулей (см. раздел «Импортированное детектирование»).
- Правила ET Open обновляются только пересборкой образа.
- Нет Alertmanager и оповещений Grafana: срабатывания видны на панелях, а рабочий стол уведомляют `hardarch-alertd`, `hardarch-ruler-bridge` (правила Loki ruler, в том числе Sigma) и `hardarch-notify`.
- Для `hardarch-dashboard` нужен браузер на хосте (см. выше).

## Импортированное детектирование (Tetragon library + Sigma)

Владелец одобрил импорт готового содержимого; Falco не используется. Источники, версии и лицензии лежат на образе в `/usr/share/doc/hardarch/detection/` (`SOURCES.md`, `LICENSE-Apache-2.0`, `LICENSE-DRL-1.1`, `NOTICE-sigma`).

### Tetragon: 15 политик `61`-`76-lib-*.yaml`

Источник: `cilium/tetragon`, тег v1.8.0 (коммит `a5a667837d4b1ecd9018797994bb4e39b98702e1`, совпадает с версией `tetragon-bin`), `examples/policylibrary/` и `examples/tracingpolicy/`, лицензия Apache-2.0. Библиотека мала и универсальна (6 файлов), поэтому из неё взяты хуки и идеи, а селекторы написаны под этот образ; в заголовке каждого файла указан исходный пример. Файлы генерирует `tools/gen-tetragon-lib.py` (все белые списки в одном месте) - править генератор, не YAML.

Все политики только `Post` (оповещение, без блокировки), `rateLimit: 1m`; имя политики начинается с `hardarch-lib-`, поэтому `hardarch-alertd` подхватывает их сам (severity `high`) и они попадают в `alerts.jsonl`, уведомления и панели.

| Файл | Что ловит |
|---|---|
| `61-lib-setuid-root` | setuid/setgid/setreuid/setresuid в 0 вне login/sudo/su/systemd/runtime |
| `62-lib-setuid-bit` | chmod/fchmod/fchmodat(2) с битом setuid/setgid вне pacman (только host mount ns) |
| `63-lib-persistence-writes` | запись в cron/at, профили shell, authorized_keys, udev/modprobe, юниты `.service/.timer/.path/.socket`, `/etc/hardarch`, nftables (кроме pacman) |
| `64-lib-tamper-writes` | запись в `core_pattern`, `modprobe`, `uevent_helper`, `release_agent`, binfmt_misc, ptrace_scope и др. sysctl, `/sys/fs/selinux/{enforce,disable,load}`, логи audit и Tetragon |
| `65-lib-process-memory` | `process_vm_writev/readv`, ptrace POKE*/SETREGS (инъекция кода) |
| `66-lib-secret-reads` | открытие приватных ключей ssh, хранилищ паролей браузера, `.kdbx`, секретов NetworkManager не владельцем |
| `67-lib-module-load` | чтение модуля вне `/usr/lib/modules`, `init_module`, `delete_module`, `kexec_*` |
| `68-lib-mount-ops` | `mount/umount/move_mount/pivot_root/chroot` вне systemd, runtime, mount-утилит |
| `69-lib-namespace-ops` | `unshare` mount/pid/net/ipc/uts/cgroup и `setns` вне systemd и runtime (остаточный риск `unshare -m`) |
| `71-lib-memfd-create` | `memfd_create` из shell/perl/ruby/php/lua/awk/nc/socat (заготовка fileless-нагрузки; python исключён - libffi/ctypes) |
| `72-lib-nettools-connect` | `tcp_connect` из nc/ncat/socat/telnet/nmap/ruby/php/lua/node (shell, python, perl, awk убивает `50`) |
| `73-lib-listen-interpreters` | `listen()` (syscall) из shell/интерпретатора/nc/socat (bind-shell) |
| `74-lib-bpf-attach` | `bpf()` PROG_ATTACH/DETACH, RAW_TRACEPOINT_OPEN, LINK_CREATE вне Tetragon/systemd (дополняет `70`) |
| `75-lib-credential-links` | hard/symlink на `/etc/passwd`, `shadow`, `sudoers` |
| `76-lib-exploit-primitives` | `open_by_handle_at`, `pidfd_getfd`, `userfaultfd` |

Ограничения Tetragon 1.8, на которые наткнулись: не более 5 селекторов на kprobe; `Equal` принимает не более 4 значений (для флагов - один `Mask` с суммой битов); одна запись `matchBinaries` на селектор, `followChildren` только для `In/NotIn`. **Ошибка в любой политике останавливает запуск всего Tetragon** (проверено), поэтому после правки загружайте образ в VM (`tetra tracingpolicy list`, `journalctl -u tetragon`).

Путь, который видит хук файла, относителен корню процесса (см. раздел выше): `62` и `63` ограничены host mount ns, иначе распаковка слоёв podman даёт шум (проверено: до фильтра 13 срабатываний `62` при первой загрузке).

Что не получилось (проверено в VM): `dup2` сокета на fd 0/1/2 (классический признак reverse shell) не выразить - для `fd`-аргумента Tetragon не отдаёт путь сокета, только права `srwxrwxrwx`, поэтому такая политика была заменена на `71-lib-memfd-create`; `inet_csk_listen_start` на ядре 7.x не срабатывает, `73` повешена на syscall `listen`. **Существующая `11-fileless-exec` не ловит exec из memfd:** в хуке `bprm_check_security` путь memfd пустой, префиксы `/memfd:` и `/proc/self/fd/` не совпадают, и exec проходит (`os.execv("/proc/self/fd/N")` вернул 0). Поэтому добавлено правило Loki `HardarchFilelessExec` (`rules/fake/hardarch-local.yaml`): оно видит событие `process_exec` с binary `/proc/self/fd/N`, `/dev/fd/N`, `/memfd:` и оповещает (severity critical), но не блокирует.

### Настройка `40-ptrace-modules` (шум)

`security_ptrace_access_check` вызывается при каждом чтении `/proc/<pid>/{stat,environ,fd,exe}` (режим PTRACE_MODE_READ: 1, 9, 13), systemd и journald делают это тысячи раз за загрузку (в RC1 33761 событие на загрузку; в VM 2106 за ~6 минут: journald 1175, systemd 941). Теперь политика срабатывает только при бите ATTACH (0x02): ptrace PTRACE_ATTACH/SEIZE, открытие `/proc/<pid>/mem`, `process_vm_*`. Добавлен `security_ptrace_traceme` (`strace cmd`). Для `security_kernel_module_request` исключены автозагрузки Go runtime и podman (`net-pf-10` - IPv6 отключён в cmdline, `net-pf-2-proto-262` - MPTCP) и `net-pf-40` (AF_VSOCK, `systemd-ssh-generator`); любая другая автозагрузка модуля по-прежнему сообщается.

### Sigma -> правила Loki ruler

Источник: `SigmaHQ/sigma`, релиз r2026-07-01 (в `tools/sigma-to-loki.py` регулярные выражения Sigma `|re` оборачиваются в `(?s).*(?:...).*`: сопоставление меток LogQL якорное, а `re` ищет подстроку) (коммит `552f3fee420ef232a8e5790c4fae591847e32347`), `rules/linux/`, лицензия DRL 1.1: идентификатор, название и автор каждого правила остаются в метках и аннотациях алерта, список - `NOTICE-sigma`; автор добавляется и в текст оповещения (требование DRL).

- Конвертация: `tools/sigma-to-loki.py` (pySigma 2.1.2, pySigma-backend-loki 0.17.0, sigma-cli 4.0.1, версии в `tools/sigma/requirements.txt`; одноразовый venv, `python -I`). Список правил - `tools/sigma/selected.txt` (65 из 122 правил process_creation и 4 из 22 правил builtin; остальные отброшены: ESXi, веб-серверы, apt, ufw, Kaspersky, TeamViewer, «discovery»/low-шум, правила, которые не могут сработать - exec из /tmp блокируется раньше, чем появится событие).
- Источник событий: process_creation считается по событиям Tetragon `process_exec` (`{source="tetragon", kind="process_exec"} | json`), поля `Image`, `ParentImage`, `CommandLine` (= binary + arguments), `CurrentDirectory` отображены в `tools/sigma/pipeline-tetragon.yml`; ключевые правила журнала - по `{source="journal"}`. Правила `auditd`, `file_event`, `network_connection` не импортированы: в журнале нет execve-аудита и событий создания файлов/соединений в нужном виде.
- Файлы: `/etc/hardarch/mon/rules/fake/sigma-tetragon.yaml`, `sigma-journal.yaml` и собственное правило `hardarch-local.yaml` (каталог арендатора `fake`, т.к. `auth_enabled: false`); Loki монтирует их в `/etc/loki/rules`, `ruler` в `loki.yaml` (проверка каждые 30 с, окно 2 мин). Alertmanager нет.
- Доставка: `hardarch-ruler-bridge.service` опрашивает `/prometheus/api/v1/alerts` у Loki (через `curl`: `50-reverse-shell` убивает python при `tcp_connect`) и дописывает новые срабатывания в `alerts.jsonl` (`source: sigma:<правило>` или `loki:<правило>` для собственных, severity из `level` Sigma: critical/high/medium, low и informational -> medium). Дальше - как у остальных: уведомление на рабочем столе, панель `hardarch: alerts` (Sigma по правилам, события библиотечных политик). Задержка до ~1 минуты.
- Настройка: правило отключается удалением из `tools/sigma/selected.txt` и перегенерацией. На первой загрузке и в обычной сессии VM срабатываний новых правил нет.

### Обновление наборов

```
# Tetragon: правка белых списков/политик
tools/gen-tetragon-lib.py                          # из корня репозитория; затем проверка в VM
# Sigma: новый релиз
git clone --depth 1 --branch <тег> https://github.com/SigmaHQ/sigma  /path/sigma
python3 -m venv /path/venv && /path/venv/bin/python -m pip install -r tools/sigma/requirements.txt
/path/venv/bin/python -I tools/sigma-to-loki.py /path/sigma /path/out
cp /path/out/sigma-*.yaml overlay/rootfs/etc/hardarch/mon/rules/fake/; cp /path/out/NOTICE-sigma overlay/rootfs/usr/share/doc/hardarch/detection/
```
Затем обновить версию/коммит в `SOURCES.md` и в этом разделе, поднять `pkgrel` у `hardarch-config` (иначе repo-build не подхватит overlay), прогнать `test/detect-selftest.sh` в тестовом образе.

### Проверка: `test/detect-selftest.sh`

Запускается от root внутри тестового образа после загрузки рабочего стола. Часть 1 печатает уже существующие срабатывания нового набора (в обычной сессии - пусто), часть 2 выполняет безвредные симуляции (sudoers.d, cron, systemd timer, reverse shell на 127.0.0.1, exec из /dev/shm, memfd, чтение shadow, ptrace, setuid в /tmp, `unshare -m`, insmod и др.; всё созданное удаляется) и печатает матрицу «симуляция - оповещение - задержка».

### Замеченные дефекты вне этой задачи

- Alloy не читал ни журнал, ни файлы: `GroupAdd=190` и `977` в `hardarch-alloy.container` не совпали с реальными gid групп `systemd-journal` (981) и `hmon-read` (969) в тестовом rootfs. Без этого Loki пуст и Sigma не работает; в образе из актуального `hardarch-config` (sysusers `hmon-read 977`) проверьте `getent group`. В тестовом образе gid подставляются при сборке.
- Tetragon создаёт `tetragon.log` с режимом 0600, ACL-маска скрывает запись `hmon-read`, Alloy не читает событие Tetragon. Добавлена строка tmpfiles `f /var/log/tetragon/tetragon.log 0640` в `hardarch-mon.conf`.
- При первой загрузке `hardarch-credential-files` по-прежнему сообщает (`Post`) о распаковке слоёв образов podman (`/proc/self/exe`, 12 оповещений `high`): документированное поведение вне host mount ns, но это шум первой загрузки.
- Ошибка в любой политике Tetragon останавливает его запуск целиком (проверено).

### Стоимость (замер в тестовой VM, 4 vCPU)

- Tetragon без 15 библиотечных политик / с ними: простой 3 тика CPU за 60 с (0,05 %) в обоих случаях; нагрузка (чтение ~всех файлов + 1500 exec) - 76 тиков в обоих случаях, то есть разница не измерима; RSS 94 МБ -> 153 МБ (+59 МБ).
- Loki ruler (69 правил, интервал 30 с, окно 2 мин): в простое 1,8 % одного ядра, память Loki ~110 МБ из 900 МБ. После всплеска в ~3000 exec (сборка, массовые скрипты) нагрузка Loki на несколько минут достигает ~65 % одного ядра (KI-DET-005).
- Задержка оповещения: Tetragon - около 1 с; Sigma/правила Loki - 12-37 с (интервал ruler 30 с + опрос моста 15 с).
