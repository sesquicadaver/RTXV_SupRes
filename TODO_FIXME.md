# TODO / FIXME

- Немає 10-бітного шляху і TrueHDR. Вхід, який NVDEC віддає не як NV12, зупиняє сеанс.
- Після відкриття кодера роздільність не змінюється. Масштаб 3→2 до `avio_open2` за пробою кадрів і лімітом NVENC; бенчмарк — окремий сеанс на комбінацію.
- `--self-check` вікна перевіряє наявність віджетів `start`, `gpu`, `profile`, `benchmark`. Збереження профілю, старт і зупинка сеансу цим режимом не покриті.
- CUDA 13 несумісна з RTX Video SDK 1.1: ламає `NVSDK_NGX_CUDA_Init`. Потрібен CUDA Toolkit 12.x. `setup_build.ps1` ставить CUDA 12.6 і решту toolchain; RTX Video SDK — лише через `-SdkZipPath` / `-SdkRoot` / `RTX_VIDEO_SDK_ROOT` (кабінет NVIDIA). Драйвер дисплея не ставить.
- Job `windows-cuda` ставить CUDA через `Jimver/cuda-toolkit@v0.2.36` (`12.6.3`). Версії `0.2.25`…`0.2.28` на Windows падали на `Path Validation Error` у кеші ще до `nvcc`.
- Hosted GitHub Actions зараз не стартують (`account is locked due to a billing issue`). Pin CUDA і product smoke перевіряються після розблокування білінгу або на VM.
- `packaging/ffmpeg-lgpl.sha256` опційний: після першої довіреної загрузки FFmpeg збережіть туди SHA-256, інакше `setup_build.ps1` лише попереджає.
- Windows CI не ставить Qt; ISCC/GUI smoke — на VM. Рев’ю-черга (HIGH/MEDIUM/LOW + runtime manifest + split GUI) — у коді. God-object `window.cpp` рознесено на `window_profile` / `window_benchmark` / `window_helpers`.
- Hosted CI ігноруємо за домовленістю; product smoke — локально на Windows 11 після `build_setup.ps1`.
- SRT caller не має окремого локального порту, якщо його немає у зібраному FFmpeg. Rendezvous використовує один порт у URL.
- Резервний шлях без VSR — найближчий сусід по NV12, не якісний масштабувальник. Колір при цьому лишається матрицею джерела.
- Візуальне порівняння бенчмарку виконується у програмі-споживачі. Час у таблиці — обробка проксі, без камери, мережі й показу.

## Рев’ю 2026-12-02 (повне код + архітектура)

Синтез смуг: [Code/security review lane](bc-2cb0d810-ee53-5fc6-a0e7-63fd310d6ba4) → REQUEST CHANGES; [Architecture devil-advocate lane](bc-b1f3154e-49bd-5f31-a260-e745d2ae3853) → **BLOCK**. Фінал: **REQUEST CHANGES** / архітектура **BLOCK** (product `rtx-vsr` не збирається після GUI-split; немає замкненого Qt gate).

**План виправлень (APPROVED, consensus):** `.omx/plans/2026-12-02-review-fixes.md` — BLOCK-slice F1+F2+F3.

**BLOCK-slice статус (гілка `fix/review-block-f1-f2-f3`):**
- DONE F1: `window_profile.cpp` → `rtx::gui::read_params_line`.
- DONE F2: `HlsState` + `shared_ptr`, detach без UAF на wrapper, cap 32, `tests/test_hls_server.cpp`; `stop()` без `wait_inflight`.
- DONE F3: `profile.cpp` `atomic_write` = flush + `MoveFileExW(REPLACE_EXISTING|WRITE_THROUGH)` як metrics; overwrite у `test_profile`.
- Win11 gate лишається обов’язковим: `ctest -C Release -R "profile|hls_server"` (hosted CI billing-locked).

### CRITICAL / HIGH — виправити першими

- ~~CRITICAL: `window_profile` typo `read_rtx::gui::params_line`~~ → DONE (F1).
- ~~HIGH: HLS detach/UAF / no inflight cap~~ → DONE (F2; cap=32).
- ~~HIGH: profile `atomic_write` без Win replace/flush~~ → DONE (F3).
- HIGH: GUI round-trip шляхів через `QString::fromStdString` / `toStdString` для частини полів (`window_profile.cpp`) суперечить SPEC «UTF-8 → wide, не ACP».
- ~~HIGH: `setup_build.ps1` Expand-ArchiveSafe без trailing separator~~ → DONE (trailing `\` + `-SdkZipPath` / повний toolchain).
- HIGH: `packaging/rtx-vsr.iss` SignTool закоментований; `components[].sha256` у stage не перевіряється при install (лише VC++/driver).

### MEDIUM

- `src/gpu_probe.cpp`: `LoadLibraryA("nvcuda.dll")` без `LOAD_LIBRARY_SEARCH_SYSTEM32` — ризик DLL plant.
- Неповний/case-sensitive denylist секретів у `password_access_error` / `redact` (`pass`, `Passphrase` тощо).
- HLS без автентифікації при non-loopback bind; temp `rtx-vsr-hls-<pid>` не прибирається.
- God-object `Session` у `pipeline.cpp`; логічний god-object `Window`; dual-path GUI↔CLI (role/codec/RTP heuristics лише в GUI, без спільних тестів).
- Doctor probe на primary CUDA context ≠ FFmpeg `hw_device` у `run` — «effect confirmed» не тотожний pipeline path.
- RTX Video API process-global singleton; тримати QProcess-split; зафіксувати invariant.
- `docs/SPEC_MATRIX.md`: рядок бенчмарка вказує `window.cpp`, логіка в `window_benchmark.cpp`.

### Anti-stub / що тримається

- Без SDK: fail-closed (`create_frame_processor` → nullptr, doctor/run код 3).
- VSR evaluate fail → explicit bypass, не фейковий успіх.
- Каталог відсікає ftp/sftp/smb/icecast; паролі в URL/query відхиляються на CLI/GUI/run.
- HLS path containment через `weakly_canonical` + `lexically_relative`.
- Циклів у `#include` між заголовками немає.
