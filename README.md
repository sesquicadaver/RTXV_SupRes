# RTX VSR

Ліцензія: freeware from sesquicadaver. https://github.com/sesquicadaver/RTXV_SupRes

Один застосунок Windows 11 x64: **FFmpeg/NVDEC → RTX Video SDK → NVENC → транспорт**. Вікно і конвеєр — це `rtx-vsr.exe`. Окремого проксі немає. Файл зібрано як віконну програму: подвійний клік відкриває лише вікно налаштувань і не створює консоль.

Без аргументів відкривається вікно: профіль, джерело, вихід, GPU, згорнутий бенчмарк. Команди `doctor`, `run`, `capabilities`, `install-check` лишаються в тому самому файлі для вікна і для вже відкритого PowerShell; окремого консольного вікна вони не відкривають. Користувачу ставиться один інсталятор `packaging\output\rtx-vsr-setup.exe`.

Вхід і вихід обираються незалежно. Програма показує лише ті протоколи й ролі, які є в поточній збірці FFmpeg. `doctor` підтверджує ефект VSR лише після створення ефекту SDK на GPU NVIDIA. Без GPU або без `nvngx_vsr.dll` він завершується кодом 3.

Відповідність вимог і тестів: [docs/SPEC_MATRIX.md](docs/SPEC_MATRIX.md). Відкриті обмеження: [TODO_FIXME.md](TODO_FIXME.md).

## Збірка

Лише Windows 11 x64, PowerShell, генератор `Visual Studio 17 2022`. Каталог `build` створюється цією командою. Чужий `build` (з іншого комп'ютера чи іншої платформи) перед цим видаляється.

`packaging\setup_build.ps1` ставить **усі автоматично доступні** залежності збірки: winget (якщо треба), Git, MSVC 2022 Build Tools + Windows SDK, CMake, CUDA Toolkit **12.6** (без драйвера дисплея), FFmpeg LGPL shared, Python + aqtinstall + Qt 6.8 MSVC2022, Inno Setup. Драйвер NVIDIA і CUDA 13 **не** ставить.

RTX Video SDK з кабінету NVIDIA публічного URL не має. Варіанти: `-SdkZipPath` (локальний zip), `-SdkRoot` / `$env:RTX_VIDEO_SDK_ROOT` на вже розпакований корінь з `include\nvsdk_ngx_defs.h`, `samples\RTX_Video_API\`, `nvsdk_ngx_d.lib` (і бажано `nvngx_vsr.dll`).

```powershell
Set-Location C:\RTXV_SupRes
# від адміністратора, якщо треба ставити MSVC/CUDA/winget:
powershell -NoProfile -ExecutionPolicy Bypass -File .\packaging\setup_build.ps1
# якщо SDK уже завантажено як zip:
powershell -NoProfile -ExecutionPolicy Bypass -File .\packaging\setup_build.ps1 -SdkZipPath C:\Downloads\rtx_video_sdk.zip -SdkRoot C:\RTX
# лише список відсутнього:
powershell -NoProfile -ExecutionPolicy Bypass -File .\packaging\setup_build.ps1 -Plan
```

Повторний запуск нічого не перевстановлює, якщо інструменти вже є. Код 0 — інструменти і повне дерево SDK знайдені. Код 2 — toolchain є, SDK ще ні. Після успіху підключіть `%LOCALAPPDATA%\rtx-vsr-build\build-env.ps1` (там же `FFMPEG_ROOT`, CUDA, Qt, `RTX_VIDEO_SDK_ROOT`, PATH з `ffmpeg\bin`).

Далі в тому самому вікні. Шляхи FFmpeg, CUDA і Qt мають збігатися з тим, що щойно знайшов або поставив `setup_build.ps1`. Після успішного проходу їх можна взяти з `%LOCALAPPDATA%\rtx-vsr-build\build-env.ps1`.

```powershell
$cuda = "C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA\v12.6"
$env:CUDA_PATH = $cuda
$env:CUDA_PATH_V12_6 = $cuda
$env:CudaToolkitDir = $cuda
$env:RTX_VIDEO_SDK_ROOT = "C:\RTX"
$env:FFMPEG_ROOT = "$env:LOCALAPPDATA\rtx-vsr-build\ffmpeg\ffmpeg-n7.1.5-12-g1fdbca85aa-win64-lgpl-shared-7.1"
$env:CMAKE_PREFIX_PATH = "$env:LOCALAPPDATA\rtx-vsr-build\Qt\6.8.3\msvc2022_64"
$env:Path = "C:\Program Files\CMake\bin;$cuda\bin;$env:FFMPEG_ROOT\bin;$env:CMAKE_PREFIX_PATH\bin;" + $env:Path
if (Test-Path .\build) { Remove-Item -Recurse -Force .\build }
cmake -S . -B build -G "Visual Studio 17 2022" -A x64 -T "cuda=$cuda" "-DCMAKE_CUDA_ARCHITECTURES=75;86;89" -DRTX_PRODUCT_BUILD=ON
cmake --build build --config Release
ctest --test-dir build -C Release --output-on-failure
powershell -NoProfile -ExecutionPolicy Bypass -File .\packaging\build_setup.ps1
```

`-T "cuda=..."` обов'язковий: без нього MSBuild шукає каталог CUDA як порожній рядок. Список архітектур у PowerShell береться в лапки, інакше `;` розриває команду. `CMAKE_CUDA_RUNTIME_LIBRARY` у `CMakeLists.txt` стоїть `Shared`: лінкер бере `cudart64_12.dll`, не `cudart_static.lib`. `nvcuda.dll` підвантажується відкладено і в пакет не входить — її дає вже встановлений драйвер NVIDIA.

`RTX_PRODUCT_BUILD=ON` вимагає MSVC, Qt 6 Widgets, справжній SDK, `nvsdk_ngx_d.lib` і явний список архітектур. `RTX_CI_COMPILE_CHECK` разом із ним заборонений.

Результат:

| Файл | Що це |
|---|---|
| `build\Release\rtx-vsr.exe` | віконна програма до пакування; іконка — `RTXV_SupRes-icon\rtx-vsr.ico`. У цьому ж каталозі після збірки лежать `Qt6Widgets.dll`, `platforms\qwindows.dll`, `avformat-61.dll`, `avcodec-61.dll`, `avutil-59.dll` |
| `packaging\output\rtx-vsr-setup.exe` | інсталятор для користувача; та сама іконка на файлі setup і на ярликах |

У репозиторії лежить знімок крос-збірки Windows x64 компілятором MinGW: `third_party/ffmpeg-n7.1.5-12-g1fdbca85aa-win64-lgpl-shared-7.1` (і zip тієї самої збірки BtbN), `packaging/mingw-linux/` (`mingw-w64-toolchain.cmake`, `wine-run.sh`) і каталог `build/` з `rtx-vsr-precheck.exe`, тестами, DLL FFmpeg та runtime MinGW. `wine-run.sh` запускає ці `.exe` через Wine на Linux. `rtx-vsr.exe` у знімку немає: для вікна потрібні MSVC, Qt 6, CUDA 12.6 і RTX Video SDK.

`install-check.h264` лежить у `packaging\` і копіюється в пакет як вхідний ролик. Збірка його не кодує. Інсталятор не запускає `doctor` і `install-check`: відсутній GPU чи драйвер не скасовує встановлення. Попередження про це з'являється у вікні після запуску `rtx-vsr.exe`.

Інсталятор перед копіюванням читає, чого немає в каталозі програми: `Qt6Widgets.dll`, `platforms\qwindows.dll`, `avformat-61.dll`, `avcodec-61.dll`, `avutil-59.dll`, `nvngx_vsr.dll`, а також VC++ Runtime, якщо системна збірка x64 відсутня або старіша. Якщо список непорожній, питає підтвердження і ставить ці файли з пакета. `platforms\qwindows.dll` береться з `plugins\platforms` зібраного Qt і входить у `rtx-vsr-setup.exe`. Інсталятор копіює його в `{app}\platforms` і з мережі не завантажує. Без цього файлу в комплекті пакет не збирається. Драйвер NVIDIA не пропонує і не завантажує. `vc_redist.x64.exe` береться зі встановленої Visual Studio 2022. `rtx-vsr-precheck.exe` ярлика не має: це внутрішній крок інсталятора. `ISCC.exe` шукається в `%LOCALAPPDATA%\Programs\Inno Setup 6` і в Program Files.

Перевірка вікна без дисплея: `build\Release\rtx-vsr.exe --self-check` при `QT_QPA_PLATFORM=offscreen`. `ctest` сам додає в `PATH` каталоги FFmpeg, CUDA і Qt.

## Поведінка

Масштаб 2 або 3. Якість 1..4, за замовчуванням `auto` зі стартом на 2. Адаптація дивиться на повний час кадру. До відкриття виходу масштаб 3 падає до 2, якщо проба кадрів стабільно перевищує бюджет (як адаптація якості: два повільні) або вихідна роздільність не вміщається в ліміт NVENC. Далі роздільність не змінюється.

Між декодером і VSR один слот. Якщо `rtx_video_api_cuda_evaluate` падає, потік не обривається: кадр масштабується на GPU до вже відкритого розміру, `vsr_state` стає `bypass`.

NVENC без B-кадрів, `rc-lookahead=0`, `delay=0`, `zerolatency`. Колір береться з метаданих кадру. Аудіо копіюється без перекодування, якщо муксер виходу приймає кодек. Елементарний RTP і сирий H.264/H.265 аудіо не несуть.

Події стану й метрики — рядки JSON на stdout. Журнал FFmpeg — на stderr. Зупинка: рядок `stop` на stdin. `doctor --json` друкує `ok`, `effect`, `blockers`, `gpus` з `uuid` і `vram_bytes`. Профіль зберігає UUID GPU. `--gpu N` під час запуску скидає UUID і бере індекс.

Сеанс приймає лише адресу і порт. Ім'я користувача, пароль і параметри `passphrase`, `password`, `secret`, `token` відхиляються. Протоколи з обов'язковим обліковим записом (`ftp`, `sftp`, `smb`, `icecast`) у каталог не входять.

| Роль | Порт |
|---|---|
| `client` | порт віддаленого джерела або отримувача |
| `listener` | локальна адреса й порт прийому |
| `server` | локальна адреса й порт, де слухає вихід |
| `rendezvous` | режим SRT, якщо він є в FFmpeg |

`rtp` без payload — MPEG-TS over RTP (муксер `rtp_mpegts`, демуксер `rtp`). `--output-payload h264|hevc|es` пише SDP. HTTP-сервер — `http` + `server`. Адреса HLS для споживача — `http://хост:порт/index.m3u8`.

```bat
rtx-vsr.exe run ^
  --input-protocol udp --input-role listener --input-local-port 5600 ^
  --output-protocol http --output-role server --output-local-host 127.0.0.1 --output-local-port 8080
```

```bat
rtx-vsr.exe run ^
  --input-protocol rtsp --input-role client --input-url rtsp://192.168.1.20:554/live ^
  --output-protocol srt --output-role listener --output-local-port 9000
```

Бенчмарк у вікні згорнутий. Валідний рядок — код виходу 0, `"ok":true` і хоча б один кадр після прогріву. Адреса споживача HLS у таблиці — HTTP-плейлист, не `hls://`.
