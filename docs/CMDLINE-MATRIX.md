# Матрица параметров ядра: результаты и анализ boot-логов

Дата: **2026-11-28**  
Образ: `test-gcc.img` (минимальная система, ядро `7.3.6-hardened1-1-hardened-custom`)  
Метод: QEMU/KVM, `-snapshot`, серийная консоль, probe по таймеру, 16 вариантов cmdline

---

## 1. Зачем

Проверить, какие параметры ядра реально принимаются, что из них работает, что
игнорируется, и как это меняет защиту. Отдельно — найти параметры, которые
выглядят «доступными», но на самом деле вырезаны из ядра или перекрыты
compile-time настройками.

---

## 2. Методика

- База: production-cmdline из `overlay/rootfs/usr/lib/hardarch/cmdline` плюс
  `root=LABEL=testroot rw console=ttyS0`.
- Каждый вариант — отдельная загрузка с `-snapshot` (диск не меняется),
  `-display none`, `-serial file:logs/cmd-<variant>.log`.
- Probe запускается systemd-таймером (`OnBootSec=25s`), проверяет runtime,
  печатает `PROBE|...` в `ttyS0`, затем выключает VM.
- Для вариантов, где нужно убрать параметр из базы (lockdown, ipv6), строка
  собирается заново, а не дополняется: иначе более поздний параметр не всегда
  перекрывает ранний.
- Загрузки шли по 4 параллельно, поэтому времена в таблице — ориентир (±0.5 s),
  а не точный benchmark.

---

## 3. Сводная таблица

`lockdown` — фактическое значение `/sys/kernel/security/lockdown`; `IPv6` —
наличие `/proc/sys/net/ipv6`; `audit` — `auditctl -s`; `meltdown`/`spectre2` —
`/sys/devices/system/cpu/vulnerabilities/*`; `PASS/FAIL` — счётчик probe.

| Вариант | Что изменено | lockdown | IPv6 | audit | zswap / THP | meltdown | spectre_v2 | Boot | PASS/FAIL |
|---|---|---|---|---|---|---|---|---|---|
| control | — | integrity | нет | enabled=1 | N / madvise | PTI | mitigated | 9.11 s | 91/1 |
| conf | `lockdown=confidentiality` | **confidentiality** | нет | 1 | N / madvise | PTI | mitigated | 8.96 s | 90/2 |
| nolock | параметр `lockdown` удалён | **integrity** | нет | 1 | N / madvise | PTI | mitigated | 9.04 s | 91/1 |
| ipv6on | `ipv6.disable` удалён | integrity | **есть** | 1 | N / madvise | PTI | mitigated | 8.91 s | 90/2 |
| mitig_off | `mitigations=off` | integrity | нет | 1 | N / madvise | PTI | mitigated | 8.82 s | **92/0** |
| pti_off | `pti=off` | integrity | нет | 1 | N / madvise | **Vulnerable** | mitigated | 9.06 s | 91/1 |
| spectre_off | `spectre_v2=off` | integrity | нет | 1 | N / madvise | PTI | **Vulnerable; BHI Vulnerable** | 8.89 s | 91/1 |
| audit_off | `audit=0` | integrity | нет | **disabled** | N / madvise | PTI | mitigated | 8.91 s | 89/3 |
| vsyscall_em | `vsyscall=emulate` | integrity | нет | 1 | N / madvise | PTI | mitigated | 9.15 s | 91/1 |
| zswap_thp | `zswap.enabled=1 transparent_hugepage=always` | integrity | нет | 1 | **Y / always** | PTI | mitigated | 9.42 s | 89/3 |
| sig_off | `module.sig_enforce=0` | integrity | нет | 1 | N / madvise | PTI | mitigated | 9.11 s | 91/1 |
| slub_off | `slub_debug=- kfence.sample_interval=0` | integrity | нет | 1 | N / madvise | PTI | mitigated | 9.00 s | 91/1 |
| loglevel7 | `loglevel=7 ignore_loglevel` | integrity | нет | 1 | N / madvise | PTI | mitigated | 9.05 s | 91/1 |
| nokaslr | `nokaslr` | integrity | нет | 1 | N / madvise | PTI | mitigated | 8.89 s | 91/1 |
| oops_warn | `oops=warn` | integrity | нет | 1 | N / madvise | PTI | mitigated | 8.79 s | 91/1 |
| selinux_off | `selinux=0` | integrity | нет | 1 | N / madvise | PTI | mitigated | 8.83 s | 91/1 |

Во всех вариантах сохранились:

- `modules_disabled=1`;
- `module.sig_enforce=Y`;
- LSM-стек `lockdown,capability,landlock,yama,selinux,bpf` (кроме `selinux=0`);
- отсутствие `/dev/mem`, `/dev/kmem`, `/dev/port`, `debugfs`, `kexec`, `sysrq`;
- `kptr_restrict=2`, `dmesg_restrict=1`, `ptrace_scope=2`, `panic_on_oops=1`.

---

## 4. Что реально работает

### 4.1 `lockdown` нельзя ослабить

- `lockdown=none` / удаление параметра → runtime всё равно `[integrity]`.
- Причина: `CONFIG_LOCK_DOWN_KERNEL_FORCE_INTEGRITY=y`.
- `lockdown=confidentiality` → `[confidentiality]`, то есть **уровень можно
  поднять, но нельзя опустить**.

Это сильнее, чем описано в README (там указан просто `lockdown=integrity`).
Для physical-атакующего, который может править cmdline, это важное свойство.

### 4.2 Подпись модулей нельзя отключить

`module.sig_enforce=0` → runtime `sig_enforce=Y`. Причина:
`CONFIG_MODULE_SIG_FORCE=y`. Параметр не перекрывает compile-time force.

### 4.3 `ipv6.disable=1` — единственный барьер

`CONFIG_IPV6=y`; если убрать `ipv6.disable=1`, `/proc/sys/net/ipv6` появляется,
IPv6 работает. То есть IPv6 выключен **только cmdline**, а не сборкой. При
незащищённом `/boot` это снимается правкой cmdline.

### 4.4 `vsyscall` вырезан из ядра

`vsyscall=emulate` попадает в `Unknown kernel command line parameters`.
Причина: `CONFIG_LEGACY_VSYSCALL_NONE=y`; параметр `vsyscall=` не
зарегистрирован. Это хорошая новость: вернуть vsyscall нельзя.

### 4.5 `pti=off` и `spectre_v2=off` работают

- `pti=off` → `meltdown: Vulnerable`.
- `spectre_v2=off` → `spectre_v2: Vulnerable`, `BHI: Vulnerable`.

Это ожидаемо, но важно для threat model: **кто контролирует cmdline, тот может
отключить CPU-митигации**. Без verified boot это реальный вектор.

### 4.6 `mitigations=off` не всё отключает

`mitigations=off` не убрал PTI и Spectre-митигации, потому что в базе явно
стоят `pti=on` и `spectre_v2=on` (они имеют приоритет). Зато исчезло
предупреждение `RETBleed: WARNING`, и probe дал 92/0 — единственный вариант без
FAIL.

### 4.7 `audit=0`, `selinux=0`, `zswap`, THP

- `audit=0` → аудит выключен, `auditctl -s` не отвечает.
- `selinux=0` → LSM без `selinux`, остальное работает.
- `zswap.enabled=1` → `Y`, `transparent_hugepage=always` → `always`.
  Оба параметра перекрывают базу, то есть «последний выигрывает».

### 4.8 `slub_debug=-`, KFENCE

`slub_debug=-` принят (не в списке unknown), но эффект не измерен: в probe нет
чтения атрибутов `/sys/kernel/slab/*`. KFENCE всё равно инициализируется
(`kfence: initialized ... 255 objects`), даже при `kfence.sample_interval=0`;
вопрос, отключает ли 0 сэмплирование, требует отдельной проверки.

### 4.9 `loglevel=7`

Лог вырос с ~32 KB до ~82 KB, появились строки `audit: enabled`, `SLUB`,
`kfence`, `SELinux`, но время загрузки не изменилось (~9 s). Полезно для
разбора, но в production не нужно.

---

## 5. Аномалии и открытые вопросы

### 5.1 `nokaslr` — «unknown», но это не обязательно отключено

Основное ядро пишет:

```
Unknown kernel command line parameters "nokaslr hwtest=matrix"
```

В `vmlinux` нет строки `nokaslr`, но есть `Kernel Offset` и
`kernel_randomize_memory`. `nokaslr` обрабатывается **decompressor'ом**
(`arch/x86/boot/compressed`), который в `vmlinux` не входит, поэтому main kernel
может честно не знать этот параметр.

При этом в verbose-логе **нет строки `Kernel Offset`**, хотя строка в бинарнике
есть. Это означает, что фактическое состояние KASLR нужно проверять отдельно:
сравнить адрес `_stext`/`startup_64` в двух загрузках при `kptr_restrict=0`.
Пока это **открытый вопрос**, а не подтверждённый дефект.

### 5.2 `oops=warn` не снял `panic_on_oops`

`oops=panic` в базе, затем `oops=warn` — runtime `panic_on_oops=1`.
Либо значение `warn` не поддерживается, либо `oops=panic` имеет приоритет.
Нужна проверка по `kernel-parameters.txt` для конкретной версии; для
production это не критично (panic на oops — желаемое поведение).

### 5.3 `vsyscall=emulate` — ожидаемо unknown

См. 4.4: поддержка vsyscall вырезана, параметр не зарегистрирован.

### 5.4 `debugfs`/`kexec`/`sysrq`

Их параметры не тестировались отдельно, потому что соответствующие `CONFIG_*`
выключены; `Unknown` для них ожидаем. В текущей базе этих параметров нет.

---

## 6. Что это значит для защиты

1. **Compile-time force работает:** lockdown и подпись модулей нельзя ослабить
   cmdline. Это лучше, чем у большинства hardened-дистрибутивов.
2. **Cmdline остаётся точкой атаки:** `ipv6.disable`, `pti`, `spectre_v2`,
   `audit`, `selinux` снимаются правкой cmdline. Без verified boot / подписи
   cmdline (или UKI) физический атакующий может отключить часть защиты.
3. **`/boot` открыт** — это главный остаточный риск, а не конфиг ядра. См.
   `ISOLATION-ROADMAP.md`, раздел про verified boot.
4. **`vsyscall` и `io_uring` вырезаны** — это реальное сокращение поверхности,
   а не косметика.
5. **`nokaslr` требует проверки**: если KASLR действительно выключен, это
   снижает энтропию для эксплойтов; если включён — параметр просто не нужен.

---

## 7. Рекомендации

| Приоритет | Что | Зачем |
|---|---|---|
| P1 | Проверить KASLR сравнением адресов двух загрузок | Закрыть открытый вопрос 5.1 |
| P1 | Добавить проверку `/sys/kernel/slab/*` для `slub_debug` и `/sys/module/kfence/parameters/sample_interval` | Понять, работает ли `slub_debug=-`/`kfence...=0` |
| P2 | Зафиксировать в README, что lockdown форсирован compile-time | Документация сильнее, чем есть |
| P2 | Добавить в CI boot-матрицу (хотя бы control/nolock/ipv6on/selinux_off) | Ловить регрессии cmdline |
| P2 | Решить, нужен ли `oops=warn`; если нет — убрать из тестов | Меньше ложных ожиданий |
| P3 | Для production убрать `loglevel=7` (использовать только для разбора) | Шум и размер лога |

---

## 8. Как воспроизвести

```sh
# на build-хосте, из /root/hwtest
./run-cmdline.sh control keep ""
./run-cmdline.sh conf conf ""
./run-cmdline.sh nolock nolock ""
./run-cmdline.sh ipv6on noipv6 ""
./run-cmdline.sh mitig_off keep "mitigations=off"
./run-cmdline.sh pti_off keep "pti=off"
./run-cmdline.sh spectre_off keep "spectre_v2=off"
./run-cmdline.sh audit_off keep "audit=0"
./run-cmdline.sh vsyscall_em keep "vsyscall=emulate"
./run-cmdline.sh zswap_thp keep "zswap.enabled=1 transparent_hugepage=always"
./run-cmdline.sh sig_off keep "module.sig_enforce=0"
./run-cmdline.sh slub_off keep "slub_debug=- kfence.sample_interval=0"
./run-cmdline.sh loglevel7 keep "loglevel=7 ignore_loglevel"
./run-cmdline.sh nokaslr keep "nokaslr"
./run-cmdline.sh oops_warn keep "oops=warn"
./run-cmdline.sh selinux_off keep "selinux=0"
```

Логи: `/srv/hardarch/logs/cmd-<variant>.log`.  
Разбор: `/root/hwtest/parse_cmdline.py`, `/root/hwtest/analyze_boot.py`.

---

## 9. Связанные документы

- [`TESTPLAN.md`](TESTPLAN.md) — общий план тестов и дефекты.
- [`ISOLATION-ROADMAP.md`](ISOLATION-ROADMAP.md) — QEMU/Qubes-рекомендации.
- [`THREAT-MODEL.md`](THREAT-MODEL.md) — модель угроз и остаточные риски.
