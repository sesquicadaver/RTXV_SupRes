#!/bin/sh
# Запуск зібраних PE з ctest на Linux. На Windows не використовується.
ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
export WINEPREFIX="${WINEPREFIX:-$HOME/.wine-rtxv}"
export WINEDEBUG="${WINEDEBUG:--all}"
FF="$ROOT/third_party/ffmpeg-n7.1.5-12-g1fdbca85aa-win64-lgpl-shared-7.1"
export PATH="$FF/bin:$ROOT/build:/usr/lib/gcc/x86_64-w64-mingw32/13-posix:/usr/x86_64-w64-mingw32/lib:/usr/bin:/bin"
exec /usr/lib/wine/wine64 "$@"
