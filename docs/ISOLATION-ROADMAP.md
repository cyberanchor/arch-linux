# Изоляция: рекомендации по усилению

**QEMU до максимума и путь к Qubes-уровню**  
Дата: 2026-11-28  
Статус: **рекомендации, в код не внедрено**  
Связанные документы: [`TESTPLAN.md`](TESTPLAN.md), [`THREAT-MODEL.md`](THREAT-MODEL.md)

---

## 0. TL;DR

- «Максимум QEMU» — это не один флаг, а пять слоёв: минимальная сборка, минимальная
  модель устройств, containment (sVirt/seccomp/caps/namespaces), параметры KVM и, при
  возможности, замена QEMU на microVM-VMM.
- Это поднимает изоляцию примерно с **3/10 до 6–7/10** и даёт хороший containment при
  RCE в QEMU, но **не превращает KVM в Xen**.
- Qubes-уровень (**9/10**) требует смены архитектуры: Xen Type-1, минимальный offline
  dom0, driver domains (`sys-net`, `sys-usb`), stubdomains для QEMU, qrexec, GuiVM,
  шаблоны и DisposableVM.
- Рациональный порядок: сначала включить то, что уже написано (SELinux enforcing,
  libvirt, Tetragon, ro `/usr`), затем «максимум QEMU», и только потом решать,
  нужен ли переход на Xen/Qubes.

| Уровень | Что сделано | Оценка изоляции |
|---|---|---|
| Сейчас | KVM + контейнер + QEMU в хосте, SELinux permissive | ~3/10 |
| + минимальный QEMU, sVirt, seccomp, caps drop | containment VMM | ~6/10 |
| + microVM/Cloud Hypervisor, netns, KVM-параметры | сильный VMM-контейнмент | ~7/10 |
| Xen + stubdomain + driver domains (Qubes) | архитектурная изоляция | ~9/10 |

---

## 1. Исходное состояние (по результатам тестов)

Из [`TESTPLAN.md`](TESTPLAN.md):

- ядро и attack surface — сильные (117 модулей, нет io_uring/kexec/sysrq/devmem/debugfs,
  module lockdown, LKRG enforce);
- SELinux — **permissive**, enforcing ломает NetworkManager, LightDM и dnscrypt;
- libvirt не подключается: нет `/run/libvirt/virtqemud-sock`;
- podman storage сломан после переноса rootfs (`/build/work/rootfs/...`);
- Tetragon не стартует: нет `/var/log/tetragon`;
- `/usr` и `/boot` — read-write;
- ISO и установщика нет.

Отсюда важный вывод: **до включения SELinux enforcing любые рекомендации по sVirt и
sandbox дают мало** — QEMU-процесс не будет ограничен MAC-политикой.

---

## 2. Потолок QEMU

QEMU — userspace-процесс на хосте. Он может быть скомпрометирован через:

1. эмулируемые устройства (virtio, block, net, display, USB, audio);
2. сам QEMU (C, миллионы строк, исторические CVE);
3. KVM-ядро хоста (APICv, MMU, nested, PMU);
4. side channels (Spectre, L1TF, cache);
5. DMA проброшенных устройств (VFIO).

Хардненинг QEMU закрывает (1) и (2) и частично (5), но не (3) и (4). В Xen QEMU
дополнительно вынесен в stubdomain, а драйверные домены отделены от dom0 — этого
KVM-схема не даёт.

**Реалистичная цель:** «сильный VMM-контейнмент», а не «Qubes-уровень».

---

## 3. Слой 0: предпосылки

Без этого остальное почти бессмысленно:

1. **SELinux → enforcing.** Разобрать ~290 AVC, починить NetworkManager, LightDM,
   dnscrypt, политику для `staff_u`, `xdm_t`, `syslogd_t`, `systemd_tmpfiles_t`.
2. **Починить libvirt**: создать `/run/libvirt` (tmpfiles или `RuntimeDirectory`),
   проверить `virtqemud.sock`, `virsh -c qemu:///system list`.
3. **Починить podman**: собирать storage с `--root /var/lib/containers/storage` или
   делать `podman system reset` на первом boot.
4. **Починить Tetragon**: tmpfiles `d /var/log/tetragon 0750`, убрать зависимость
   `ReadWritePaths` от несуществующего каталога.
5. **ro `/usr` и `/boot`**: создавать ro-bind на раннем boot, а не только в
   pacman-хуках.

---

## 4. Слой 1: минимальная сборка QEMU

Чем меньше подсистем скомпилировано, тем меньше поверхность. Пример конфигурации
(набор флагов зависит от версии, проверить `./configure --help`):

```sh
./configure --target-list=x86_64-softmmu \
  --disable-tcg \
  --disable-docs --disable-tools --disable-guest-agent \
  --disable-vhost-net --disable-vhost-vsock --disable-vhost-user \
  --disable-vhost-scsi --disable-vhost-crypto --disable-vhost-vdpa \
  --disable-libiscsi --disable-libnfs --disable-glusterfs --disable-rbd \
  --disable-curl --disable-libssh --disable-opengl --disable-virglrenderer \
  --disable-sdl --disable-gtk --disable-vnc --disable-curses \
  --disable-usb-redir --disable-smartcard --disable-libusb \
  --disable-capstone --disable-tpm --disable-numa \
  --enable-kvm --enable-seccomp
```

- `--disable-tcg` убирает JIT-транслятор; гости всё равно идут через KVM.
- SPICE оставить только если нужен (`--enable-spice`), без GL, без агента.
- Если SPICE не нужен — `--disable-spice` и `-display none` + собственный канал
  вывода (как GuiVM в Qubes).
- `--enable-seccomp` обязателен: на нём строится `-sandbox`.

**Цена:** минимальный QEMU может не поддержать экзотического гостя; тестировать
каждый профиль (Linux, Windows, Alma).

---

## 5. Слой 2: минимальная модель устройств

Каждое эмулируемое устройство — потенциальная уязвимость. Пример запуска для
AppVM/браузера:

```sh
qemu-system-x86_64 \
  -machine q35,accel=kvm,kernel_irqchip=split,vmport=off,smm=off \
  -cpu host,-pmu,-svm,-vmx \
  -nodefaults -no-user-config -no-reboot \
  -global ICH9-LPC.disable_s3=1 -global ICH9-LPC.disable_s4=1 \
  -device virtio-blk-pci,disable-legacy=on,drive=disk0 \
  -drive if=none,id=disk0,file=appvm.qcow2,format=qcow2,cache=none,io=native \
  -netdev tap,id=n0,ifname=tap0,script=no,downscript=no \
  -device virtio-net-pci,netdev=n0,disable-legacy=on \
  -device virtio-gpu-pci,disable-legacy=on \
  -spice unix=on,addr=/run/qemu/appvm.spice,disable-ticketing=on,gl=off,playback-compression=off \
  -sandbox on,obsolete=deny,elevateprivileges=deny,spawn=deny,resourcecontrol=deny \
  -serial none -monitor none -parallel none
```

| Устройство/подсистема | Почему убрать | Чем заменить |
|---|---|---|
| USB (xhci/ehci) | Большая поверхность, проброс в хост | `sys-usb` VM + VFIO |
| Audio (HDA) | Эмуляция звука | `sys-audio` VM или не нужно |
| 9p / virtiofs | Общие папки = доступ к ФС хоста | qrexec / file-copy |
| Guest agent | Канал host↔guest | qrexec |
| vhost-net | Бэкенд в ядре хоста | userspace virtio |
| `-netdev user` (slirp) | Сетевой стек в QEMU | tap / VFIO / netns |
| VNC / SPICE-GL | Лишние протоколы и GL | SPICE unix без GL |
| Balloon / rng / serial / parallel | Лишние устройства | Удалить |
| IDE / SCSI / NVMe emulation | Лишние контроллеры | virtio-blk |
| TPM (swtpm) | Отдельный процесс и канал | Только если реально нужен |
| SeaBIOS / UEFI | Прошивка — поверхность | Прямой `-kernel` для Linux |
| SMM | Отдельный режим CPU | `smm=off`, если не нужен Secure Boot |

### microVM

Для одноразовых Linux-задач (браузер, PDF, USB-просмотр) лучше microVM:

```sh
-M microvm,x-option-roms=off,pit=off,pic=off,rtc=on,pcie=off
```

Нет PCI, ACPI, SMM, BIOS — только virtio-mmio. Требует прямого запуска ядра
(`-kernel`), не все ISO подойдут; для Linux AppVM это приемлемо.

---

## 6. Слой 3: containment

### 6.1 libvirt / SELinux sVirt

`/etc/libvirt/qemu.conf`:

```ini
security_driver = "selinux"
security_default_confined = 1
security_require_confined = 1
user = "qemu"
group = "qemu"
dynamic_ownership = 1
remember_owner = 0
seccomp_sandbox = 1
clear_emulator_capabilities = 1
max_processes = 20
max_files = 1024
```

XML домена:

```xml
<seclabel type='dynamic' model='selinux' relabel='yes'/>
```

Это даёт `svirt_t:s0:cX,cY` и MCS-изоляцию между VM. **Работает только при
SELinux enforcing**; в permissive это декорация.

### 6.2 Системная обвязка QEMU

Если запускать QEMU напрямую (без libvirt), максимально закрытый unit:

```ini
[Service]
User=qemu
Group=qemu
NoNewPrivileges=yes
CapabilityBoundingSet=
AmbientCapabilities=
DevicePolicy=closed
DeviceAllow=/dev/kvm rw
DeviceAllow=/dev/net/tun rw
DeviceAllow=/dev/vfio/vfio rw
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateMounts=yes
ReadWritePaths=/var/lib/libvirt/images /run/qemu
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectKernelLogs=yes
ProtectControlGroups=yes
ProtectClock=yes
ProtectHostname=yes
RestrictNamespaces=yes
RestrictRealtime=yes
RestrictSUIDSGID=yes
LockPersonality=yes
SystemCallArchitectures=native
SystemCallFilter=@system-service ~@mount ~@module ~@raw-io ~@reboot ~@swap ~@obsolete ~@cpu-emulation ~@debug
SystemCallErrorNumber=EPERM
RestrictAddressFamilies=AF_UNIX
IPAddressDeny=any
MemoryMax=8G
TasksMax=64
LimitNOFILE=4096
LimitMEMLOCK=infinity
```

Важные оговорки:

- `PrivateDevices=yes` **не подходит**: `/dev/kvm` не попадёт в приватный `/dev`.
  Использовать `DevicePolicy=closed` + `DeviceAllow`.
- `MemoryDenyWriteExecute=yes` может сломать QEMU — проверить; с `--disable-tcg` часто
  проходит.
- `RestrictAddressFamilies=AF_UNIX` — только если у QEMU нет user-mode сети; для tap
  обычно достаточно, но проверить.
- `IPAddressDeny=any` — если QEMU не должен сам ходить в сеть (сеть через tap/прокси).
- `LimitMEMLOCK=infinity` нужен для VFIO/SEV.
- `SystemCallFilter` — отправная точка; набор нужно подбирать под конкретные устройства
  и проверять `strace`/`ausearch`.

### 6.3 Capabilities

QEMU не должен иметь `CAP_SYS_ADMIN`, `CAP_NET_ADMIN`, `CAP_SYS_MODULE`,
`CAP_SYS_RAWIO`. Для tap — fd от libvirt/openvswitch; для VFIO — доступ к `/dev/vfio/*`
без `CAP_SYS_RAWIO`. `qemu-bridge-helper` (setuid) лучше не использовать.

### 6.4 Namespaces и cgroup

- Каждая VM — в своём network namespace с veth к firewall-мосту.
- Mount namespace — только образы и `/run/qemu`.
- PID namespace — QEMU не видит процессы хоста.
- cgroup v2: `MemoryMax`, `TasksMax`, `LimitNOFILE`, `CPUQuota`.
- User namespace с KVM возможен, но сложен; начинать с mount/net/pid.

---

## 7. Слой 4: KVM и хост

```sh
# /etc/modprobe.d/kvm-hardening.conf
options kvm_amd nested=0 avic=0 enable_pmu=0 vls=0
options kvm_intel nested=0 enable_apicv=0 enable_pmu=0 enable_ipiv=0
options kvm nx_huge_pages=force
```

- `nested=0` — уже есть в cmdline для AMD.
- `avic=0` / `enable_apicv=0` — меньше поверхности APICv, ценой производительности.
- `enable_pmu=0` — не отдавать PMU гостям.
- `nx_huge_pages=force` — митигация iTLB multi-hit.
- `kvm-intel.vmentry_l1d_flush=always` — для L1TF.
- `iommu=strict`, `amd_iommu=force_isolation`, `iommu.passthrough=0` — уже есть;
  `pcie_acs_override` не использовать без крайней необходимости.

В QEMU дополнительно `-cpu host,-pmu,-svm,-vmx`, чтобы гость не видел PMU и
вложенную виртуализацию.

VFIO — только при необходимости:

```sh
-device vfio-pci,host=0000:03:00.0,x-no-mmap=on
```

`x-no-mmap=on` снижает риск mmap BAR, но может снизить производительность и сломать
некоторые устройства.

---

## 8. Альтернативные VMM

Если цель — именно уменьшить риск QEMU, логичнее заменить его на меньший VMM:

| VMM | Плюсы | Минусы |
|---|---|---|
| **Cloud Hypervisor** (Rust) | минимальные устройства, virtio-pci, VFIO, прямой boot, memory-safe | нет SPICE/богатого GUI, меньше готовых сценариев |
| **crosvm** (Rust) | sandbox, virtio, Wayland-GUI, используется в ChromeOS | Linux-гости, специфичный tooling |
| **Firecracker** | очень маленький, seccomp, microVM | нет PCI/GPU, только headless |
| **QEMU microvm** | уже есть, знакомый tooling | всё ещё C, но устройств почти нет |

Практичный гибрид для hardarch:

- браузер/PDF — QEMU microvm или crosvm;
- служебные Linux-VM — Cloud Hypervisor;
- Windows/Alma с UEFI — QEMU q35 с минимальными устройствами.

---

## 9. Что это даёт и чего не даёт

**Даёт:**

- резкое сокращение поверхности эмуляции (устройства, legacy, slirp, USB, audio, 9p);
- containment при RCE в QEMU: seccomp + caps drop + sVirt + cgroup + netns;
- меньший риск «QEMU-эксплойт → root на хосте»;
- лучшую тестируемость и управляемость.

**Не даёт:**

- KVM-ядро хоста остаётся в TCB — баг в KVM/ядре остаётся побегом;
- QEMU без stubdomain всё равно в dom0 — в Xen QEMU живёт в отдельном домене;
- side channels (Spectre/L1TF/cache) не решаются;
- DMA-риски VFIO остаются (IOMMU strict обязателен);
- Qubes-уровень не достигается.

Оценка после «максимума QEMU»: **6–7/10**, при условии SELinux enforcing и
починенного libvirt. Для containment именно QEMU-RCE — до **8/10** (seccomp + caps +
sVirt + no shared FS). До Qubes (9/10) — только Xen.

---

## 10. Путь к Qubes-уровню

### 10.1 Почему текущая схема принципиально слабее

| Компонент | Сейчас | Qubes | Следствие |
|---|---|---|---|
| Гипервизор | Linux + KVM (Type-2) | Xen (Type-1) | В KVM хост-ядро — и гипервизор, и драйверный домен |
| Браузер | podman-контейнер | AppVM / DisposableVM | Контейнер делит ядро с хостом |
| Сеть | NetworkManager + sing-box + dnscrypt на хосте | sys-net + sys-firewall | Хост парсит пакеты и USB-модем |
| USB | хост | sys-usb | Любое USB-устройство атакует хост-ядро |
| GUI | Xorg/XFCE на хосте | GuiVM | Xephyr всё равно на host X |
| QEMU | процесс в dom0 | stubdomain | Эксплойт QEMU в Qubes остаётся в stubdomain |
| dom0 | полноценный десктоп с сетью | минимальный, без сети/USB | Компромисс хоста = всё |
| Обмен | общие папки/буфер | qrexec с политикой | Нет управляемого IPC-барьера |

### 10.2 Обязательный минимум

1. **Xen Type-1**, а не KVM.
2. **Минимальный offline dom0**: без сети, USB, браузера, лишних пакетов.
3. **Stubdomains для QEMU**.
4. **Driver domains**: `sys-net`, `sys-usb`, `sys-audio`, `sys-gui`.
5. **Собственное ядро у каждой VM**; никаких контейнеров для недоверенного кода.
6. **qrexec-политика**: clipboard/file copy/split-GPG/split-SSH только по явным
   правилам.
7. **GuiVM**: окна и ввод изолированы, без общего X.
8. **Шаблоны и DisposableVM**: минимальные шаблоны, одноразовые браузер/PDF/USB.
9. **UEFI + Secure Boot + TPM measured boot + anti-evil-maid**.
10. **Железо**: AMD-Vi/IOMMU + ACS, раздельные USB-контроллеры, TPM 2.0, 32 GB RAM.

### 10.3 Три пути

| Путь | Что даёт | Срок | Оценка |
|---|---|---|---|
| **A. Взять Qubes OS** + Arch/hardened-шаблоны | настоящий Qubes-уровень | дни–недели | 9/10 |
| **B. Свой Xen-дистрибутив** на компонентах Qubes | Qubes-уровень, но свой | 6–12+ мес. | 9/10 |
| **C. KVM «Qubes-lite»** | компартментализация, одно ядро | 1–3 мес. | 6–7/10 |

Путь A: Qubes OS на целевой ноутбук, минимальные Arch-шаблоны с linux-hardened/LKRG,
sys-net/sys-usb/sys-firewall, проброс USB-модема, qrexec-политика, DisposableVM для
браузера, AEM/TPM, detached LUKS. Минусы: dom0 Fedora, кастомное ядро/LKRG не в dom0,
производительность и HCL-риски.

Путь B: Xen + libxl, dom0 на Arch (SELinux enforcing, LKRG, минимум пакетов),
портирование qrexec/qubesdb/gui-daemon/stubdomains, PVH-шаблоны, salt, обновления.
Это фактически форк Qubes; для одного проекта почти наверняка неоправданно.

Путь C: убрать браузер из контейнера в VM, сделать sys-usb/sys-net как KVM-гостей с
VFIO, оставить на хосте только KVM/libvirt/минимальный GUI-прокси, изолировать GUI,
добавить qrexec-подобный брокер, шаблоны и disposable. Это даст 6–7/10, не 9/10:
KVM-хост-ядро и QEMU в хосте остаются.

### 10.4 Пошаговый план (если строить своё, Xen)

| Фаза | Содержание | Оценка |
|---|---|---|
| 0 | SELinux enforcing, libvirt, Tetragon, podman, ro `/usr`/`/boot`, чистая сборка | 1–2 недели |
| 1 | KVM-компартментализация: браузер в VM, sys-usb/sys-net, хост без сети/USB, GUI-прокси | 1–2 месяца |
| 2 | Xen + libxl, dom0 minimal, stubdomains, driver domains, qrexec/GuiVM/qubesdb | 3–6 месяцев |
| 3 | UEFI/Secure Boot/TPM/AEM, IOMMU/ACS-валидация, HCL, USB-модем | 1–2 месяца |
| 4 | Шаблоны, disposable, salt, backup, политика qrexec, аудит | постоянно |

### 10.5 Критерии приёмки Qubes-уровня

1. Из AppVM нельзя прочитать память/диски dom0 и других VM.
2. AppVM без netvm не имеет сети; компромисс sys-net не даёт трафик других VM.
3. Вредоносная USB-флешка в sys-usb не влияет на dom0.
4. Эксплойт браузера убивает только DisposableVM.
5. AppVM не может кейлоггить чужие окна.
6. Clipboard/file copy — только через qrexec-подтверждение.
7. Изменения в DisposableVM исчезают после закрытия.
8. Подмена `/boot` детектируется TPM/AEM.
9. dom0 не имеет сети и USB по конструкции.

---

## 11. Приоритетный бэклог

### P0 — без этого остальное не имеет смысла

1. SELinux enforcing: разобрать AVC, починить NetworkManager/LightDM/dnscrypt
   (см. `TESTPLAN.md`, дефект P1-3).
2. libvirt: создать `/run/libvirt` (P1-2).
3. Tetragon: `/var/log/tetragon` через tmpfiles (P1-1).
4. podman: починить storage после переноса rootfs (P1-6).
5. ro `/usr` и `/boot` на раннем boot (P1-4).
6. Сборочный конвейер: `podman`/`fuse-overlayfs` в `tools/containers.sh`,
   `make rootfs` зависит от `make config-pkg` (P0-2, P2-1).

### P1 — «максимум QEMU»

7. Минимальная сборка QEMU или microvm-вариант.
8. `security_require_confined=1`, sVirt/MCS, qemu user, caps drop.
9. `-sandbox`, systemd-hardening, cgroup limits, netns.
10. KVM-параметры (`nested=0`, `avic=0`, `enable_pmu=0`, `nx_huge_pages=force`).
11. Убрать из XML USB/audio/agent/9p/vhost/balloon/rng; SPICE unix без GL.
12. Браузер — в отдельную VM, не в контейнер.

### P2 — архитектура

13. Решение: Qubes OS / форк Xen / KVM-lite.
14. Verified boot: UEFI + Secure Boot + TPM + AEM.
15. Шаблоны, DisposableVM, qrexec-политика, split-GPG/split-SSH.
16. ISO, установщик, LUKS-разметка, тест установки в QEMU (Legacy + UEFI).
17. HCL-валидация: IOMMU/ACS, USB-контроллеры, TPM, графика.

---

## 12. Чеклист проверки

Для каждого домена после внедрения:

```sh
# процесс QEMU
pid=$(pgrep -f 'qemu-system-x86_64.*appvm' | head -1)

# seccomp: 2 = фильтр активен
grep -E 'Seccomp|NoNewPrivs|CapEff' /proc/$pid/status

# SELinux-контекст: ожидается svirt_t:s0:cX,cY
cat /proc/$pid/attr/current

# никаких лишних устройств
virsh dumpxml appvm | grep -E 'usb|audio|filesystem|channel|redirdev|smartcard|tpm'

# попытки побега из гостя: modprobe/kexec/mount/reboot не должны влиять на хост
# AVC только ожидаемые
ausearch -m AVC,USER_AVC -ts recent

# QEMU не должен иметь capabilities
capsh --print 2>/dev/null | grep Current
```

Критерии:

- `Seccomp: 2`, `NoNewPrivs: 1`, `CapEff: 0000000000000000`;
- `/proc/$pid/attr/current` = `svirt_t:s0:cX,cY`;
- в XML нет USB/audio/filesystem/agent;
- `ausearch` не показывает новых AVC после типовых действий;
- гость не может открыть файлы хоста вне своего образа;
- RCE-симуляция в QEMU (например, через тестовый virtio-баг) не даёт root на хосте.

---

## 13. Риски и ограничения

- **QEMU остаётся C-кодом.** Даже минимальная сборка содержит virtio, block, net,
  display; это поверхность.
- **KVM-ядро не изолировано.** Баг в KVM/ядре — побег независимо от QEMU.
- **Нет stubdomain.** В отличие от Xen, QEMU в KVM живёт в хосте.
- **Side channels** (Spectre, L1TF, cache) не решаются конфигурацией QEMU.
- **VFIO/DMA** требуют строгого IOMMU; `x-no-mmap=on` может ломать устройства.
- **Совместимость.** Минимальный QEMU/microvm может не поддержать Windows/Alma/ISO;
  тестировать каждый профиль.
- **Производительность.** `avic=0`, `enable_pmu=0`, `x-no-mmap=on`, seccomp и
  отсутствие vhost снижают скорость; для браузера/десктопа это может быть заметно.
- **Сопровождение.** Свой минимальный QEMU и патчи libvirt — дополнительная
  нагрузка; при обновлениях проверять, что флаги и устройства не разъехались.
- **Главный остаточный риск** — не QEMU, а загрузочная целостность: открытый `/boot`,
  Legacy BIOS, отсутствие verified boot. Без этого даже идеальный VMM не спасает от
  evil maid.

---

## 14. Ссылки

- [`TESTPLAN.md`](TESTPLAN.md) — план тестов, матрица прогонов, дефекты.
- [`THREAT-MODEL.md`](THREAT-MODEL.md) — модель угроз и принятые компромиссы.
- `overlay/rootfs/usr/lib/systemd/system/` — текущие unit-файлы VM/libvirt.
- `overlay/rootfs/usr/lib/hardarch/` — nft-load, sys-rw, nft-guard.
- `pkgbuilds/libvirt-selinux/` — сборка libvirt.
- `pkgbuilds/tetragon-bin/` — Tetragon.
- `test/` — тестовые образы и probe-скрипты.

Внешние ориентиры (для изучения, не копирования):

- Qubes OS: архитектура Xen + dom0 + qrexec + GuiVM + DisposableVM.
- Xen Project: stubdomains, driver domains, PVH.
- Cloud Hypervisor, crosvm, Firecracker — microVM-VMM на Rust.
- QEMU: `-sandbox`, seccomp, `-M microvm`, `virtio-*`.
