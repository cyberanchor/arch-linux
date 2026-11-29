# Shadow stack (SHSTK) в пользовательском пространстве

## Как glibc решает, включать ли shadow stack

glibc 2.44 (Arch, `--enable-cet`) включает пользовательский shadow stack для процесса только если
исполняемый файл И каждая библиотека из `DT_NEEDED` (включая загрузчик) несут свойство
`GNU_PROPERTY_X86_FEATURE_1_SHSTK` в `.note.gnu.property`. Достаточно одного немаркированного
объекта, и shadow stack для процесса молча выключается (защита пропадает).

Хуже: если процесс уже работает с shadow stack, а потом делает `dlopen()` немаркированного
объекта, вызов ЗАВЕРШАЕТСЯ ОШИБКОЙ (`rebuild shared object with SHSTK support enabled`).
Так ломаются плагины и модули: например `libfreeblpriv3.so` (NSS) загружается из `libsoftokn3.so`,
GStreamer/Mesa/Xorg грузят плагины и драйверы. Поэтому немаркированные плагины в наборе
недопустимы, их либо маркируют, либо убирают.

Ядро: `CONFIG_X86_USER_SHADOW_STACK=y`. Нужен CPU с CET (Zen 3 и новее, Intel 11-го поколения и новее).

## Что маркируется автоматически, что нет

GCC/Clang для C/C++ при `-fcf-protection` (в флагах Arch по умолчанию) ставят метку сами.
Немаркированный вывод даёт:

- ассемблерные объекты без `.note.gnu.property`;
- Rust (стандартная библиотека собрана без cf-protection);
- Fortran без `-fcf-protection`;
- зависимости вроде libunwind и LLVM.

Принудительная метка на этапе линковки: `-Wl,-z,shstk`. Это корректно только для кода с обычными
`call`/`ret` (листовые SIMD/крипто-функции, обычный Rust). Код, переключающий стеки
(корутины, `stacker`/`corosensei`, setjmp-подобный asm), так помечать нельзя.
Размотка стека через libgcc_s shadow stack поддерживает.

## Какие пакеты патчатся (`world/patches/<pkgbase>.sh`)

| пакет | причина | решение |
|---|---|---|
| zstd | `huf_decompress_amd64.S` без метки | `LDFLAGS+=-Wl,-z,shstk` (asm: обычные push/pop/call/ret) |
| gnutls | cryptogams AES-NI/GHASH/SHA asm | `-Wl,-z,shstk`, аппаратное ускорение остаётся |
| b3sum (libblake3) | SIMD asm + Rust-бинарник | `-Wl,-z,shstk` для cmake и cargo |
| glycin, librsvg | Rust | `RUSTFLAGS+=-C link-arg=-Wl,-z,shstk`; в Cargo.lock нет crate-ов со сменой стека |
| nss | asm в freebl (intel-gcm, mpi, sha) | `LDFLAGS` (gyp/ninja его учитывает) |
| xorg-server | libunwind не маркирован | `-D libunwind=false`, зависимость убрана |
| mesa | libLLVM/libclang не маркированы | только пакет `mesa`, без LLVM: radeonsi (ACO) + softpipe, VA-API сохранён; Vulkan, rusticl, прочие драйверы не собираются |
| gstreamer | libunwind/libdw; Rust (gst-ptp-helper) | `libunwind=disabled`, `libdw=disabled`, `RUSTFLAGS` |
| lapack | Fortran без cf-protection | `-fcf-protection` в `CMAKE_Fortran_FLAGS` для обеих сборок |
| aom, svt-av1, libvpx | SIMD asm (yasm/nasm) без `.note.gnu.property`, у проектов нет опции CET | `LDFLAGS+=-Wl,-z,shstk` (листовые функции, call/ret) |
| libdv | `.S` файлы только с `.note.GNU-stack` | `LDFLAGS+=-Wl,-z,shstk` |
| libimagequant, rav1e, aardvark-dns, netavark, zram-generator, arch-audit | Rust | `RUSTFLAGS+=-C link-arg=-Wl,-z,shstk` в build() И package() (`cargo install`/`make install` пересобирают); в Cargo.lock нет stacker/psm/corosensei/context/generator/may |
| criu | `plugins/*/Makefile` задают свой `PLUGIN_CFLAGS`, CFLAGS игнорируются | `-fcf-protection=full` в `PLUGIN_CFLAGS` (компилятор ставит метку сам) |
| libxdp | тестовые программы `usr/share/xdp-tools/tests/libxdp/*` (статическая линковка) | не поставляются |
| pinentry | `CXXFLAGS="-std=c++17" ./configure` затирает все флаги makepkg | `CXXFLAGS="$CXXFLAGS -std=c++17"` |
| mkinitcpio-busybox | `!buildflags` и asm SHA1/SHA256 (`*_HWACCEL`) без метки | `-fcf-protection=full` в CFLAGS busybox, `*_HWACCEL` выключены |
| bpf (linux-tools) | ядерная система сборки игнорирует CFLAGS, bpftool линкует libLLVM | `EXTRA_CFLAGS=-fcf-protection=full`, `SKIP_LLVM=1` (libbfd вместо libLLVM); собирается только пакет bpf |
| syslinux | `!buildflags`: хост-утилиты без cf-protection | `-fcf-protection=full` в Makefile-ах linux/extlinux/mtools/utils; загрузочные модули (BIOS/EFI) не процессы Linux: `usr/lib/syslinux/*` в allow-list; без efi32 (нет multilib) |
| grub | в `build()` стоит `unset CFLAGS` (нужно для TARGET), и `HOST_CFLAGS` пустой: 25 хост-утилит (`grub-install`, `grub-mkimage`, `grub-editenv`, `grub-probe`, ...) без метки | `./configure HOST_CFLAGS=-fcf-protection=full` плюс отдельный `make -C grub-core/lib/gnulib CFLAGS=-fcf-protection=full` (встроенный gnulib берёт только `CFLAGS`, а один неразмеченный объект в `libgnu.a` снимает метку со всего бинарника; `CFLAGS` в configure нельзя - попадает в 32-битную TARGET-сборку) (`world/patches/grub.sh`); `usr/lib/grub/i386-pc/kernel.img` (BIOS-образ, TARGET_CFLAGS, не процесс Linux) в `grub.shstk-allow` |
| python-protobuf (pkgbase protobuf) | `_message.cpython-314*.so` (upb) собирает Bazel (`//python/dist:binary_wheel`) своим тулчейном, CFLAGS/LDFLAGS makepkg он не видит | `bazel_options+=(--copt=-fcf-protection=full)` (`world/patches/protobuf.sh`; Bazel линкует ld.gold, он переносит метки IBT/SHSTK из объектов, `-z shstk` не нужен и gold его не знает) |
| strace, gperftools | линкуются с libunwind (см. ниже) | `--with-libdw` (elfutils) / `--disable-libunwind` (frame pointers) |

### Проверка IBT и `.shstk-allow`

`world/build-one.sh` требует у каждого ELF И IBT, И SHSTK. Принудительная метка `-z shstk` ставит только SHSTK: IBT
остаётся только если все входные объекты его несут, а asm без `endbr64` и Rust (std) его не имеют. Linux не
применяет IBT в пользовательском пространстве, а для glibc решает только SHSTK, поэтому такие файлы перечислены в
`world/patches/<pkgbase>.shstk-allow` (aom, svt-av1, libvpx, libdv, libimagequant, rav1e, aardvark-dns, netavark,
zram-generator, arch-audit, gmp, dav1d), а наличие SHSTK проверяется вручную `readelf -n`. Внимание: ранее добавленные
патчи zstd/gnutls/b3sum/glycin/librsvg/nss используют тот же `-z shstk` и по этой же причине могут показать IBT-only
расхождение; тогда нужен такой же `.shstk-allow` (или ослабление проверки до одного SHSTK).

После сборки каждый ELF проверяется `readelf -n` на SHSTK. Исключения перечислены в
`world/patches/<pkgbase>.shstk-allow` (по одному glob на строку, путь внутри пакета).

Последствие для mesa: нет Vulkan (RADV), нет OpenCL, нет llvmpipe. Только iGPU AMD через radeonsi и
программный softpipe (медленный).

## Что остаётся без метки

- Go-бинарники (podman, tetragon и т.п.): Go не умеет ставить метку, shadow stack для этих процессов
  не включится. Это не поломка: процесс просто работает без защиты.
- Плагины GStreamer, которые линкуются с немаркированными внешними библиотеками (сами плагины
  помечены): dv (libdv), vpx (libvpx), openh264, x265, aom, svtav1, svthevcenc, onnx
  (onnxruntime), wpe2 (WPEWebKit), qmlgl (Qt5). Если процесс уже работает с shadow stack, `dlopen`
  такого плагина завершится ошибкой, и gst-plugin-scanner просто не зарегистрирует плагин
  (без падения приложения). Если приложение загрузит такой плагин до включения защиты,
  shadow stack для него не включится.
- libheif тянет libx265/libaom/libopenh264: загрузчик HEIF в glycin работает без shadow stack.
- libunwind (nongnu 1.8.3): поддержки shadow stack нет (в исходниках нет `incssp`/`rdssp`), а `unw_resume`,
  `setcontext` и `libunwind-setjmp` передают управление без парного `ret`, то есть ломают shadow stack. Помечать
  принудительно нельзя. Чистый обход стека (`unw_step`) безопасен, но сама библиотека остаётся немаркированной, и любой
  процесс, у которого она в DT_NEEDED, теряет shadow stack. Потребители в мире: strace, gperftools (оба исправлены:
  libdw / frame pointers), sysprof (GUI-профайлер, в образ не входит; `libsysprof-capture` libunwind не использует),
  xorg-server и gstreamer (убран раньше). Никто в образе libunwind линковать не должен.
- `usr/bin/captree` (libcap) - Go: `libcap.shstk-allow`. Go-бинарники tetragon, podman, quadlet, rootlessport - см. выше.
- gmp и dav1d: SHSTK есть (gmp: `-z shstk` из PKGBUILD, dav1d: нота в x86inc.asm), нет только IBT: `.shstk-allow`.
- lib32-* (multilib, ELFCLASS32; glibc даёт 280 таких объектов, libtool - lib32-libltdl): пользовательский shadow stack Linux
  есть только у 64-bit. `tools/shstk-closure.py` пропускает ELF32, `tools/repo-assemble.py` не кладёт `lib32-*` из `world/out`
  в репозиторий (образам они не нужны); `libtool.shstk-allow` покрывает `usr/lib32/libltdl.so*`, пока проверка в build-one.sh не
  пропускает ELF32.
- Всё, что собрано не нами и не входит в список выше.

## Проверка в рантайме

Сервер сборки не имеет CET, поэтому проверить работу можно только на ноутбуке (Ryzen 5000, Zen 3):

    grep -m1 -o user_shstk /proc/cpuinfo
    cat /proc/<pid>/status | grep -i shstk      # x86_Thread_features: shstk wrss

Признаки проблемы: ошибки `rebuild shared object with SHSTK support enabled` в stderr/journal,
падение на `dlopen` (NetworkManager, GTK-приложения, Xorg-модули, GStreamer-плагины), `SIGSEGV`
с `#CP` (control protection) в `dmesg`.

## Аварийный выход

Параметр командной строки ядра `clearcpuid=user_shstk` отключает пользовательский shadow stack
целиком (glibc увидит, что он недоступен, и работает как раньше). Добавляется в загрузчике на один
запуск без пересборки. Постоянно: в конфиг загрузчика.

## Пакеты, добавленные в world для live ISO

dialog, gptfdisk, squashfs-tools, syslinux, bpf (pkgbase linux-tools, остальные подпакеты не собираются: `world/patches/linux-tools.sh`)
дописаны в `/srv/hardarch/world/bases.txt` (версии снимка; резервная копия `bases.txt.pre-shstk2`), PKGBUILD-репозитории получены
`tools/world-fetch.sh`, зависимости докачаны `tools/world-snap-download.sh`. Live ISO берёт SELinux-варианты из нашего репозитория
(`installer/iso-packages.txt`: pam, pambase, coreutils, findutils, iproute2, psmisc, shadow, util-linux, systemd, dbus, dbus-broker,
systemd-libs, systemd-sysvcompat, util-linux-libs), оригиналов Arch в замыкании live больше нет.
Заметка про dialog: `invisible-mirror.net` отдаёт ботам HTML-страницу "One moment, please..." вместо tgz (7 КБ, попадает в srcdest и
не проходит sha512); исходник подкладывается в srcdest побайтно идентичным (sha512 из PKGBUILD совпал) с invisible-island.net.
