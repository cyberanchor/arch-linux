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
- Allow-list (`.shstk-allow`) не нужен ни для одного из пакетов: все ELF самих пакетов помечены.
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
