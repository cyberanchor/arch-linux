# Мониторинг

Локальный стек наблюдения за системой: что запускалось (Tetragon), что загружено в BPF, что писал auditd, что видит Suricata, как загружена машина. Данные не покидают ноутбук.

## Состав и порты

| Юнит (quadlet) | Образ | Слушает | Пользователь | MemoryMax |
|---|---|---|---|---|
| `hardarch-loki` | grafana/loki 3.7.11 | 127.0.0.1:3100, gRPC 127.0.0.1:9095 | uid 970 | 900M |
| `hardarch-prometheus` | prometheus 3.16.0 | 127.0.0.1:9090 | uid 971 | 600M |
| `hardarch-alloy` | grafana/alloy 1.22.0 | 127.0.0.1:12345 | uid 972 (+группы 190, 977) | 450M |
| `hardarch-grafana` | grafana-oss 13.0.2 | только `/run/hardarch-mon/grafana.sock` | uid 973 | 600M |
| `hardarch-node-exporter` | node-exporter 1.13.1 | 127.0.0.1:9100 | uid 976 | 128M |
| `hardarch-suricata` | suricata 8.0.8 + правила ET Open | нет (af-packet) | root, только NET_RAW/NET_ADMIN/SYS_NICE | 1800M |

Все контейнеры в `Network=host`, `UserNS=host`: так uid процесса виден в nftables. Отдельная podman-сеть с `internal=true` не используется — трафик из моста не помечен uid, и правило «только loopback» не сработало бы; зато `127.0.0.1` в конфигах работает как есть. Итого около 4 ГБ образов в ISO (Grafana 1.1 ГБ, Alloy 0.7 ГБ) и до ~3,5 ГБ ОЗУ при полной нагрузке.

Образы закреплены по digest (`containers/monitoring/build.sh`, результат — `/build/work/images-mon/*.tar`, `rootfs/build-rootfs.sh` копирует их в `/usr/share/hardarch/images`). Обновление = новый digest в `build.sh` + пересборка. Правила Suricata вшиты при сборке образа; обновить их можно только пересборкой.

## Сеть

`/etc/nftables.d/hardarch-mon.nft` (подключён из `hardarch.nft`): пакеты uid 970–979 вне `lo` отбрасываются с префиксом журнала `MON-OUT DROP:`. Те же правила закрывают TCP-порты стека на loopback (3100, 9090, 9095, 9100, 12345): подключаться к ним могут только root и uid 970–979 (иначе любой локальный процесс читал бы логи без аутентификации); префикс журнала `MON-PORT DROP:`. Единственный вход для пользователя — сокет Grafana. Ошибка в файле = ошибка загрузки всего набора правил = fail-closed (drop-all). Suricata работает от root и под это правило не попадает; сетью она не пользуется, а всё, что уходит не через tun, режет kill switch.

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

Alloy читает только смонтированные read-only файлы: журнал (группа 190 `systemd-journal`) и `audit`, `tetragon`, `hardarch`, `suricata`, `sudo.log` через ACL группы `hmon-read` (977) из `tmpfiles.d/hardarch-mon.conf` (default-ACL переживают ротацию).

## SELinux: что потребует политики

В enforcing-режиме с `container_t` часть этого не заработает, пока нет модулей (в `selinux/` пока ничего не добавлено):
1. Чтение хостовых логов контейнером Alloy: `var_log_t`, `auditd_log_t`, `tetragon` (нестандартный тип), `journal` — типы для `/var/log/{audit,tetragon,hardarch,suricata}`, права `container_t` (или отдельный `hmon_alloy_t`) на `read`/`getattr`/`search` и ACL.
2. node-exporter: чтение `/proc`, `/sys`, `statfs` всех ФС через bind `/` (`container_t` → `proc_t`, `sysfs_t`, `fs_t`), `hwmon`.
3. Suricata: `container_t` + `net_raw`, `net_admin`, `sys_nice`, `packet_socket create/bind/setopt`, запись в `/var/log/suricata` (отдельный тип `suricata_log_t`).
4. Bind-mount `/run/hardarch-mon` и сокет Grafana: `unix_stream_socket` `bind/listen/setattr` для uid 973; доступ клиента `staff_t` к `connectto` для `hardarch-dashboard`.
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

Остальные политики: `10`/`11` (Override при exec из `/tmp`, memfd) и `50` (kill при `tcp_connect` из shell/python) смотрят на путь бинарника; в запущенных контейнерах стека (Go-бинарники, Suricata) они не срабатывали; `90-system-writes` - только оповещение, теперь только для host_ns. `40-ptrace-modules` без фильтров сообщает о каждом ptrace/`security_kernel_module_request` (шум, не связан с образами).
- Правила ET Open обновляются только пересборкой образа.
- Нет оповещений Alertmanager/Grafana: срабатывания видны на панелях, а рабочий стол уведомляют `hardarch-alertd` и `hardarch-notify`.
- Для `hardarch-dashboard` нужен браузер на хосте (см. выше).
