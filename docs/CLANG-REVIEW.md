# Clang-сборка: обзор и проверка

Дата: **2026-11-28**  
Артефакты: `vmlinuz-clang`, `initramfs-clang.img`, `test-clang.img` (11:12)  
Код на момент сборки: `6078581`; текущий HEAD на момент обзора: `11986be` (13:42)  
Метод: QEMU/KVM + probe, сравнение с GCC-сборкой

---

## 1. Коротко

Clang-вариант **работоспособен** и даёт более сильные mitigation'ы, чем GCC:
`kCFI`, `RANDSTRUCT_FULL`, ThinLTO, BTF. Ядро загружается, LKRG работает, CFI
не срабатывает на штатных модулях. Но:

- clang-артефакты собраны **до** текущего HEAD (13:42), в них нет свежих фиксов
  cmdline/sysctl/wallpaper;
- `MODVERSIONS` + `RANDSTRUCT` делают ABI модулей несовместимым с GCC: все
  out-of-tree модули нужно пересобирать;
- в clang-сборке нет `CONFIG_GCC_PLUGIN_LATENT_ENTROPY` (это GCC-плагин), поэтому
  `extra_latent_entropy` в cmdline, скорее всего, не даёт эффекта;
- `unprivileged_userns_clone=1` — намеренное изменение rootfs ради GTK/glycin;
  при SELinux **permissive** это снимает kernel-барьер без MAC-компенсации.

---

## 2. Сборка

| Параметр | Значение |
|---|---|
| Компилятор | clang 23.1.5, ld.lld 23.1.5 |
| Оптимизация | `CONFIG_LTO_CLANG_THIN=y` |
| CFI | `CONFIG_CFI=y`, `CONFIG_CFI_PERMISSIVE` не set, `CONFIG_FINEIBT=y` |
| RANDSTRUCT | `CONFIG_RANDSTRUCT_FULL=y` |
| BTF | `CONFIG_DEBUG_INFO_BTF=y` |
| MODVERSIONS | `CONFIG_MODVERSIONS=y` (у GCC-сборки — нет) |
| Предупреждения | `0 warning:` в `kernel-build-clang.log` |
| RANDSTRUCT seed | `scripts/basic/randstruct.seed`, 65 байт, sha256 `f342c16a…`; в git не хранится |
| Пакет ядра | 21 880 125 B (GCC: 22 078 484 B) |
| `vmlinuz` | 13 595 136 B (GCC: 14 070 272 B) |
| initramfs | 21 182 009 B (GCC: 22 061 563 B) |

LKRG пришлось чинить под kCFI (коммит `817f0fa`): релизный Makefile LKRG убирал
`-fpatchable-function-entry`, а с CALL_PADDING/FineIBT этот флаг задаёт layout
kCFI-преамбулы. Без него был паник:

```
CFI failure at do_one_initcall (target: init_module [lkrg])
```

После фикса LKRG собирается с флагом и загружается.

---

## 3. Runtime-проверка

Probe на `test-clang.img`:

| Проверка | Результат |
|---|---|
| Ядро | `7.3.6-hardened1-1-hardened-custom`, clang 23.1.5 |
| Boot | 2.078 s kernel + 2.209 s initrd + 3.151 s userspace = **7.439 s** |
| Lockdown | `[integrity]` |
| LSM | `lockdown,capability,landlock,yama,selinux,bpf` |
| `modules_disabled` | 1 |
| `module.sig_enforce` | Y |
| CFI | `SMP alternatives: CFI: Using rehashed retpoline kCFI` |
| RANDSTRUCT | taint `135168` = OOT + RANDSTRUCT |
| BTF | 5 379 061 B (GCC: 5 366 326 B) |
| Модули | 65 загружено / 117 в дереве |
| LKRG | загружен, pCFI enforce=1; vermagic: `… SMP preempt mod_unload modversions RANDSTRUCT_ca12ee9b…` |
| CFI failure | нет |
| Probe | **90 PASS / 2 FAIL / 0 WARN** |

Два FAIL:

1. `unprivileged_userns_clone expected=[0] actual=[1]` — ожидание probe устарело:
   в новом rootfs значение намеренно 1 (см. ниже).
2. `RETBleed: WARNING` — артефакт Intel-стенда (как и у GCC).

Все остальные проверки (lockdown, LSM, модули, sysctl, LKRG, audit, BTF,
`/dev/mem`, kexec, sysrq, debugfs, io_uring и т.д.) — PASS.

---

## 4. GCC vs Clang

| | GCC | Clang |
|---|---|---|
| Компилятор | GCC 16.2.1 | clang 23.1.5 |
| CFI | нет | **kCFI + FineIBT** |
| RANDSTRUCT | нет | **FULL** |
| LTO | none | **ThinLTO** |
| MODVERSIONS | нет | **да** |
| BTF | 5 366 326 B | 5 379 061 B |
| Taint | 4096 (OOT) | 135168 (OOT + RANDSTRUCT) |
| Probe | 91/1/0 | 90/2/0 (2 ожидаемых) |
| Boot | 7.976 s | 7.439 s |
| Пакет | 22.08 MB | 21.88 MB |

Boot-времена сравнивать нужно осторожно: GCC-образ старее (rootfs 0.3.0),
Clang-образ новее (0.5.0), поэтому разница в initrd/userspace не только из-за
компилятора. Время ядра практически одинаковое (2.09 vs 2.08 s).

`kernel-hardening-checker` на production-cmdline: **271 OK / 55 FAIL у обоих**.
Различия в FAIL — в основном ограничения чекера:

- GCC: FAIL на `RANDSTRUCT_FULL`, `CFI_CLANG` (у GCC их нет).
- Clang: FAIL на `CONFIG_GCC_PLUGIN_LATENT_ENTROPY` (это GCC-плагин) и
  `CFI_CLANG`/`CFI_PERMISSIVE` — чекер ещё не знает, что в 7.x символ
  называется `CONFIG_CFI`, а `CFI_CLANG` — transitional. Фактически CFI включён.

---

## 5. Проблемы и риски

### 5.1 Clang-артефакты старее HEAD

Сборка 11:12, HEAD — `11986be` 13:42. После неё были:

- `4995c36` — убран встроенный `CONFIG_CMDLINE`, единственный источник — файл cmdline;
- `70a45b2` — убраны sysctl для отсутствующих в ядре `sysrq`/`core_uses_pid`;
- `70953f2` — обои Arc-Dark под реальные имена мониторов;
- `2ebf9c4` — selftest toolchain.

Эти изменения не входят в проверенный clang-образ. Для релиза нужен пересбор
ядра/LKRG/образа уже с текущего HEAD.

### 5.2 Несовместимость модулей

`MODVERSIONS=y` + `RANDSTRUCT_FULL` + kCFI означают:

- GCC-модули не загрузятся (vermagic/ABI/CFI);
- LKRG нужно собирать тем же LLVM и с тем же seed (пайплайн это делает);
- любой сторонний модуль (VirtualBox, NVIDIA, DKMS) потребует CFI-совместимой
  сборки и пересборки под каждый kernel/RANDSTRUCT seed.

Это осознанная цена; её нужно зафиксировать в документации и проверять в CI.

### 5.3 Потеря latent entropy

В clang-сборке нет `CONFIG_GCC_PLUGIN_LATENT_ENTROPY`; `extra_latent_entropy`
в cmdline остаётся, но эффекта плагина нет. Варианты: убрать параметр для clang
или найти/сделать clang-эквивалент.

### 5.4 `page_alloc.shuffle=1` отсутствует в production-cmdline

В `overlay/rootfs/usr/lib/hardarch/cmdline` этого параметра нет; его добавляет
`test/run-test.sh` (`pti=on page_alloc.shuffle=1`). То есть тест проверяет не то,
что реально загружается в production. Нужно либо добавить параметр в cmdline,
либо убрать из теста.

### 5.5 `cfi=kcfi` не указан явно

`CONFIG_CFI_AUTO_DEFAULT=y`, и CFI фактически включён (dmesg). Чекер всё равно
ждёт `cfi=kcfi` в cmdline. Явный параметр сделает состояние очевидным и уберёт
FAIL чекера; проверить, что он не конфликтует с `auto`.

### 5.6 `unprivileged_userns_clone=1` + SELinux permissive

Коммит `11ec685` включил userns, потому что GTK/glycin запускает каждый
иконочный loader через bubblewrap; при 0 панель XFCE падала. Идея: «ядро
разрешает, SELinux решает» — политика разрешает userns только
`*_bubblewrap_t`, podman/crun и systemd.

Но в проверенном sysimg SELinux — **Permissive**, а Tetragon-политика
`hardarch-userns` — `monitor_only`. То есть kernel-барьер снят, MAC-барьера
фактически нет. Это осознанный компромисс ради GUI, но он должен быть закрыт
enforcing-политикой до релиза; иначе любой процесс может создавать userns.

Плюс: GUI действительно починен — в отчёте 10:38 `xfce4-panel` работает,
на скриншоте есть панель, меню Applications, часы и трей (см.
`reports/20261128T103840Z-sysimg-screen-85.ppm`).

---

## 6. Вывод

Clang-вариант стоит делать основным **после** пересбора с текущего HEAD и
фиксации правил для модулей. Он даёт реальные kCFI/RANDSTRUCT/ThinLTO, а не
только флаги в конфиге: CFI активен, RANDSTRUCT отражён в taint и vermagic
LKRG, BTF отличается от GCC. Цена — сложнее сборка и несовместимость модулей,
но для hardened-сборки это оправдано.

Перед релизом:

1. Пересобрать kernel+LKRG+testimg с HEAD `11986be`.
2. Добавить `page_alloc.shuffle=1` (и, при желании, `cfi=kcfi`) в production-cmdline.
3. Решить судьбу `extra_latent_entropy` для clang.
4. Обновить probe: `unprivileged_userns_clone` ожидать 1 (с оговоркой про SELinux).
5. Довести SELinux до enforcing и проверить политику `hardarch-userns` в
   режиме deny, а не monitor_only.
6. Зафиксировать в docs: сторонние модули только с CFI/RANDSTRUCT-совместимой
   сборкой.
