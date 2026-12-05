# Матриця відповідності

| Вимога | Модуль | Перевірка |
|---|---|---|
| Лише фактично доступні протоколи й ролі | `src/catalog.cpp` | `tests/test_catalog.cpp`, `capabilities` |
| Окремі порти клієнта, слухача, сервера, RTP/RTCP | `src/endpoint.cpp` | `tests/test_endpoint.cpp` |
| HTTP `listen` і RTMP `rtmp_listen` як AVOption, не query URL | `src/endpoint.cpp`, `src/pipeline.cpp` | `tests/test_endpoint.cpp`, `tests/test_transport.cpp` |
| MPEG-TS over RTP: муксер `rtp_mpegts`, демуксер `rtp`, пакет PT 33 | `src/catalog.cpp`, `src/pipeline.cpp` | `tests/test_catalog.cpp`, `tests/test_rtp_mpegts.cpp` |
| Вхід і вихід незалежні, протоколи можуть відрізнятися | `src/cli.cpp`, `src/pipeline.cpp` | `tests/test_run_without_sdk.cpp` |
| NVDEC → RTX Video SDK → NVENC, кадр лишається на GPU | `src/pipeline.cpp`, `src/gpu/rtx_processor.cu` | збірка з `RTX_VIDEO_SDK_ROOT` (`include/nvsdk_ngx_defs.h`, `nvsdk_ngx_d.lib`) і CUDA 12.x, спільний `cudart`; виконання на GPU NVIDIA |
| Вихідний CUDA-масив із `CUDA_ARRAY3D_SURFACE_LDST` | `src/gpu/rtx_processor.cu` | компіляція `.cu` з CUDA Toolkit; виконання на GPU NVIDIA |
| Перерахунок PTS між time_base, пропуски й розриви | `src/timestamps.cpp` | `tests/test_timestamps.cpp` |
| Перевірка GPU можливостями SDK, не зашитим списком | `src/gpu_probe.cpp`, `probe_rtx_sdk` | `doctor` створює ефект лише коли SDK зібрано; інакше код 3. `nvcuda.dll` відкладено, тож без драйвера немає `0xc0000135` |
| Адаптивна якість за повним часом кадру | `src/adaptive.cpp`, `src/pipeline.cpp` | `tests/test_adaptive.cpp` |
| Масштаб 3 → 2 до відкриття виходу за пробою кадрів (не один cold-start) або лімітом NVENC | `src/pipeline.cpp`, `src/latency.hpp` | `scale_probe_should_reduce`, `nvenc_resolution_ok`; GPU-прогін |
| Перевантаження без росту черги | `src/mailbox.hpp` | `tests/test_mailbox.cpp` |
| Відмова VSR не обриває потік: резервний масштаб того ж розміру | `src/gpu/rtx_processor.cu`, `src/pipeline.cpp` | виконання на GPU; `vsr_state=bypass` |
| Колір з метаданих кадру | `src/color.cpp` | `tests/test_color.cpp` |
| NVENC без B-кадрів і lookahead | `configure_nvenc` у `src/pipeline.cpp` | параметри кодера; виконання на GPU NVIDIA |
| Аудіо копіюється, якщо муксер виходу приймає кодек | `src/audio_copy.cpp`, `src/pipeline.cpp` | `tests/test_audio_copy.cpp` |
| Метрики FPS, пропуски, повний час, стан VSR | `src/metrics.cpp`, цикл у `src/pipeline.cpp` | `tests/test_metrics.cpp` |
| Відмова без SDK замість підміни ефекту | `src/processor_factory.cpp` | `tests/test_run_without_sdk.cpp` |
| Збірка Win32 без POSIX-сокетів | `src/platform.hpp`, `src/hls_server.cpp` | job `windows` у `.github/workflows/ci.yml` |
| Перевірки тестів не залежать від `NDEBUG` | `tests/check.hpp` | `ctest` у Release |
| `AVFrame::duration` лише з libavutil 58 | `src/pipeline.cpp` | компіляція на FFmpeg 4/5 (`pkt_duration`) і 6 |
| Прапори C++ не потрапляють у nvcc; перевірка компіляції `.cu` не видає себе за SDK | `CMakeLists.txt`, `ci/compile_check/`, `.github/workflows/ci.yml` (`Jimver/cuda-toolkit@v0.2.36`, CUDA `12.6.3`) | job `windows-cuda` (`RTX_CI_COMPILE_CHECK`). Окремого job `cuda-compile` немає |
| CUDA-контекст процесора закривається до звільнення `hw_device` | `src/pipeline.cpp` | порядок у `~Session()` |
| Профіль JSON схеми 1, атомарний запис (Win: `MoveFileExW` REPLACE+WRITE_THROUGH + flush); відео з паролем відхиляється | `src/profile.cpp`, `src/pipeline.cpp` | `tests/test_profile.cpp` (round-trip + overwrite) |
| `doctor --json`; події стану й метрики на stdout; `stop` на stdin | `src/report.cpp`, `src/cli.cpp`, `src/pipeline.cpp` | `tests/test_profile.cpp`; `doctor --json` без SDK завершується кодом 3 |
| Обраний GPU є в списку за індексом; перевірка списку окремо від створення SDK | `src/report.cpp`, `src/processor_factory.cpp` | `tests/test_profile.cpp` (`gpu_list_blocker`) |
| Лише адреса і порт: без імені користувача, пароля і протоколів з обов'язковою авторизацією | `src/profile.cpp`, `src/catalog.cpp`, `src/cli.cpp`, `src/gui/window.cpp` | `tests/test_profile.cpp`, `tests/test_catalog.cpp` |
| Елементарний RTP-вхід шукає режим SDP, MPEG-TS — демуксер `rtp` | `src/endpoint.cpp` | `tests/test_profile.cpp` (`rtp_container`) |
| Валідний бенчмарк: код 0, `ok` і хоча б один кадр | `src/latency.hpp`, `src/pipeline.cpp`, `src/gui/window.cpp` | `tests/test_profile.cpp` (`benchmark_run_valid`) |
| Час черги без паузи `--pace`; нуль зразків не входить у бюджет | `src/latency.hpp`, `src/pipeline.cpp` | `tests/test_profile.cpp` |
| HLS для споживача — HTTP плейлиста сервера, не `hls://` і не URL клієнта-джерела | `src/endpoint.cpp` (`build_location_url`, `consumer_address`) | `tests/test_profile.cpp` (server; client → порожньо; legacy `hls://` → http) |
| SDP-вхід має `protocol_whitelist` для вкладених RTP/UDP | `src/endpoint.cpp` | `build_endpoint` для `container=sdp` |
| RTCP: listener/server → `localrtcpport`, client → `rtcpport` | `src/endpoint.cpp` | ключі FFmpeg rtp, не `rtcp_port` як local |
| Адреса споживача RTMP включає `app`/`playpath` | `src/endpoint.cpp`, `src/gui/window.cpp` | `tests/test_profile.cpp`; `update_consumer` копіює поля |
| Кириличні шляхи профілю/ФС через UTF-8 → wide path, не ACP/`toStdString` | `src/path_utf8.hpp`, `src/pipeline.cpp`, `src/endpoint.cpp`, `src/hls_server.cpp`, `src/metrics.cpp`, `src/gui/window.cpp` | `path_from_utf8` / `utf8_from_qstring`; профіль і метрики без `MoveFileExA` |
| Stop у GUI не маскується під «Помилка запуску» | `src/gui/window.cpp`, `src/gui/window.hpp` | `stopping_`; після `request_stop` статус «Зупинено» |
| Stop/Start не вбиває новий QProcess і не стартує поверх старого | `src/gui/window.cpp` | generation `rtx_stop_generation` + `force_stop_process` перед `start` |
| Фінальний drain NVENC не піднімає `running` (interrupt лишається чутливим) | `src/pipeline.cpp` | `drain_encoder(true)` без `running=true` |
| Опис GPU у вікні без повторного doctor/SDK на кожну зміну combo | `src/gui/window.cpp` | `check_selected_gpu` з кешу `doctor_`; повний probe — `reload_gpus` |
| Черга аудіо: ліміт пакетів і вікно PTS | `src/audio_copy.cpp`, `src/pipeline.cpp` | `audio_pts_outside_budget`, `kAudioQueueMaxSeconds` |
| JSON escape зберігає control bytes як `\u00XX` | `src/json_mini.cpp` | `tests/test_profile.cpp` |
| Метрики на диск з flush перед rename | `src/metrics.cpp` | `FlushFileBuffers` / `fsync` |
| Закриття вікна не блокує UI на `waitForFinished` | `src/gui/window.cpp` | `closing_` + `request_stop`; повторний `close()` після finished |
| Delay-load `nvcuda.dll` з failure hook | `src/delay_load_hook.cpp`, `CMakeLists.txt` | `__pfnDliFailureHook2` |
| HLS: потокова віддача, паралельні клієнти, безпечний stop без UAF | `src/hls_server.cpp`, `src/platform.hpp` | chunk 64 KiB; `shared_ptr<HlsState>`; detach клієнтів; `shutdown`→`join` accept→`close`; cap `inflight`=32; `tests/test_hls_server.cpp` |
| Оновлення: backup → успіх DelTree / збій Restore | `packaging/rtx-vsr.iss` | `BackupId`, `RestoreBackup`, `CleanupBackup`, `DeinitializeSetup` |
| `stop` на консольному stdin Windows | `src/platform.hpp` | `WaitForSingleObject` для `FILE_TYPE_CHAR`, `PeekNamedPipe` для pipe |
| Бенчмарк перевіряє `password_access_error` до запису профілю | `src/gui/window.cpp` | `start_benchmark` |
| Час обробки проксі p95/p99 за кадрами, не згладжене середнє | `src/latency.cpp`, `src/pipeline.cpp`, `src/metrics.cpp` | `tests/test_profile.cpp`, `tests/test_metrics.cpp` |
| Один застосунок `rtx-vsr.exe`: вікно і конвеєр, підсистема Windows, без консольного вікна | `src/main.cpp`, `src/gui/window*.cpp`, `CMakeLists.txt` (`WIN32`, `/ENTRY:mainCRTStartup`) | `gui_self_check` (`rtx-vsr --self-check`, `QT_QPA_PLATFORM=offscreen`). Подвійний клік не відкриває консоль |
| GUI не God-object в одному `.cpp`: профіль і бенчмарк окремо | `src/gui/window.cpp`, `window_profile.cpp`, `window_benchmark.cpp`, `window_helpers.*` | збірка `rtx-vsr`; логіка рознесена за TU |
| Користувач обирає лише протокол; поля вводу змінює вікно | `src/gui/window.cpp` | список «Протокол»; `setRowVisible(QWidget*)` лишає поля цього протоколу |
| Іконка робочого столу, ярлика і вікна — `rtx-vsr.ico` (16…256) | `RTXV_SupRes-icon/rtx-vsr.ico`, ресурс exe, `src/gui/icons.qrc`, `packaging/rtx-vsr.iss` | `gui_self_check` перевіряє кадри 16 і 256 у вікні; Провідник читає іконку з `rtx-vsr.exe` |
| Інсталятор бачить відсутні Qt, платформу вікна, FFmpeg, nvngx і VC++ і ставить їх лише після підтвердження | `packaging/rtx-vsr.iss`, `packaging/stage_product.ps1` | `platforms\qwindows.dll` копіюється з Qt `plugins\platforms` у комплект; без нього setup не збирається; у програму лягає в `{app}\platforms` |
| Ті самі DLL лежать поруч із зібраним `rtx-vsr.exe`, включно з платформою вікна Qt | `packaging/runtime_required.txt`, `packaging/deploy_runtime.cmake`, `packaging/stage_product.ps1` | спільний маніфест exact/glob; у каталозі exe є Qt/FFmpeg/`nvngx_vsr`/`cudart64_*`/`platforms\qwindows.dll` |
| Реліз Windows 11 x64: один інсталятор ставить `rtx-vsr.exe` і DLL з пакета; драйвер NVIDIA не входить | `packaging/rtx-vsr.iss`, `packaging/build_setup.ps1`, `src/precheck_rules.cpp` | `tests/test_precheck.cpp`; `packaging\output\rtx-vsr-setup.exe` |
| Встановлення не залежить від GPU і драйвера NVIDIA; попередження лише після запуску | `packaging/rtx-vsr.iss`, `src/precheck_rules.cpp`, `src/gui/window.cpp` | `tests/test_precheck.cpp` (немає адаптера і немає драйвера — `proceed`); вікно пише текст у `gpu_fit_` і `status_` |
| Пакети збірки ставляться лише коли їх ще немає; драйвер NVIDIA не чіпається; SDK через `-SdkZipPath`/`RTX_VIDEO_SDK_ROOT` | `packaging/setup_build.ps1` | Win11: winget/Git/MSVC+SDK/CMake/CUDA12/FFmpeg/Qt/Inno; `-Plan`; zip-slip з trailing `\`; `build-env.ps1` |
| Збірка: VS 2022, `-T cuda=`, архітектури в лапках, `RTX_PRODUCT_BUILD=ON`, потім `build_setup.ps1` | `README.md`, `CMakeLists.txt`, `packaging/build_setup.ps1` | `ctest -C Release`; файл `packaging\output\rtx-vsr-setup.exe` |
