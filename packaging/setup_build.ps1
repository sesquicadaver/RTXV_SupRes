# Готує машину збірки Windows 11 x64. Ставить усі автоматично доступні залежності
# продуктової збірки (MSVC, CMake, CUDA 12.x, FFmpeg LGPL, Qt 6, Python/aqt, Inno, Git, winget).
# Не ставить: драйвер дисплея NVIDIA (runtime nvcuda.dll), CUDA 13.
# RTX Video SDK — з -SdkZipPath / -SdkRoot / $env:RTX_VIDEO_SDK_ROOT (кабінет NVIDIA, без публічного URL).
param(
  [switch]$Plan,
  [string]$FfmpegRoot = "",
  [string]$QtPrefix = "",
  [string]$SdkRoot = "",
  [string]$SdkZipPath = ""
)

$ErrorActionPreference = "Stop"
$script:BuildCache = Join-Path $env:LOCALAPPDATA "rtx-vsr-build"
$script:CacheDir = Join-Path $script:BuildCache "cache"

function Stop-Setup([int]$Code, [string]$Message) {
  [Console]::Error.WriteLine($Message)
  exit $Code
}

function Note([string]$Message) {
  Write-Host $Message
}

function Test-Administrator {
  $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
  $principal = New-Object Security.Principal.WindowsPrincipal($identity)
  return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Require-Administrator([string]$Reason) {
  if (-not (Test-Administrator)) {
    Stop-Setup 1 "$Reason Запустіть цей самий скрипт у вже встановленому PowerShell від адміністратора."
  }
}

function Refresh-Path {
  $machine = [Environment]::GetEnvironmentVariable("Path", "Machine")
  $user = [Environment]::GetEnvironmentVariable("Path", "User")
  $env:Path = "$machine;$user"
}

function Find-CommandPath([string]$Name, [string]$Fallback) {
  $command = Get-Command $Name -ErrorAction SilentlyContinue
  if ($command -and $command.Source) {
    return $command.Source
  }
  if ($Fallback -and (Test-Path $Fallback)) {
    return $Fallback
  }
  return $null
}

function Ensure-CacheDir {
  New-Item -ItemType Directory -Force -Path $script:CacheDir | Out-Null
}

function Install-WingetPackage([string]$Id, [string]$Override) {
  if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
    Stop-Setup 1 "немає winget після Ensure-Winget."
  }
  $arguments = @(
    "install", "-e", "--id", $Id,
    "--accept-package-agreements", "--accept-source-agreements", "--disable-interactivity"
  )
  if ($Override) {
    $arguments += @("--override", $Override)
  }
  & winget @arguments
  # winget: 0 = ok; -1978335189 = already installed; інші коди — перевіряємо наявність нижче в Ensure-*.
  Refresh-Path
}

function Assert-AuthenticodeVendor([string]$Path, [string]$PublisherMatch) {
  $signature = Get-AuthenticodeSignature -FilePath $Path
  if ($signature.Status -ne "Valid") {
    Stop-Setup 1 "немає чинного підпису: $Path"
  }
  $subject = [string]$signature.SignerCertificate.Subject
  if ($subject -notmatch $PublisherMatch) {
    Stop-Setup 1 "підпис не від очікуваного видавця ($PublisherMatch): $Path"
  }
}

function Assert-Sha256([string]$Path, [string]$Expected) {
  $actual = (Get-FileHash -Algorithm SHA256 -Path $Path).Hash.ToLowerInvariant()
  if ($actual -ne $Expected.ToLowerInvariant()) {
    Stop-Setup 1 "SHA-256 не збігся для $Path (очікувалось $Expected, отримано $actual)"
  }
}

# Розпаковує zip лише якщо жоден запис не виходить за Dest через .. чи префікс-колізію.
function Expand-ArchiveSafe([string]$Zip, [string]$Dest) {
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $destFull = [IO.Path]::GetFullPath($Dest)
  if (-not (Test-Path -LiteralPath $destFull)) {
    New-Item -ItemType Directory -Force -Path $destFull | Out-Null
    $destFull = [IO.Path]::GetFullPath($Dest)
  }
  # Trailing separator: інакше C:\foo збігається з префіксом C:\foobar.
  if (-not $destFull.EndsWith([IO.Path]::DirectorySeparatorChar) -and
      -not $destFull.EndsWith([IO.Path]::AltDirectorySeparatorChar)) {
    $destFull += [IO.Path]::DirectorySeparatorChar
  }
  $archive = [IO.Compression.ZipFile]::OpenRead($Zip)
  try {
    foreach ($entry in $archive.Entries) {
      if ([string]::IsNullOrEmpty($entry.FullName)) { continue }
      $target = [IO.Path]::GetFullPath((Join-Path $destFull $entry.FullName))
      if (-not $target.StartsWith($destFull, [StringComparison]::OrdinalIgnoreCase)) {
        Stop-Setup 1 "zip-slip у архіві: $($entry.FullName)"
      }
      if ($entry.FullName.EndsWith("/") -or $entry.FullName.EndsWith("\")) {
        New-Item -ItemType Directory -Force -Path $target | Out-Null
        continue
      }
      $parent = Split-Path -Parent $target
      if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Force -Path $parent | Out-Null
      }
      [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target, $true)
    }
  } finally {
    $archive.Dispose()
  }
}

function Assert-Windows11x64 {
  if (-not [Environment]::Is64BitOperatingSystem) {
    Stop-Setup 1 "потрібна 64-бітна Windows."
  }
  $current = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion"
  $build = 0
  if ($current.CurrentBuild) {
    $build = [int]$current.CurrentBuild
  }
  if ($build -lt 22000) {
    Stop-Setup 1 "потрібна Windows 11 (збірка 22000 або новіша)."
  }
}

function Ensure-Curl {
  $curl = Find-CommandPath "curl.exe" (Join-Path $env:SystemRoot "System32\curl.exe")
  if ($curl) {
    Note "вже є: curl ($curl)"
    return $curl
  }
  if ($Plan) {
    Note "немає: curl.exe (System32)"
    return $null
  }
  Stop-Setup 1 "немає curl.exe. Увімкніть компонент Windows «curl» або поставте оновлення Windows 11."
}

function Ensure-Winget {
  Refresh-Path
  $winget = Get-Command winget -ErrorAction SilentlyContinue
  if ($winget) {
    Note "вже є: winget ($($winget.Source))"
    return
  }
  if ($Plan) {
    Note "немає: winget (App Installer)"
    return
  }
  Require-Administrator "немає winget."
  Ensure-CacheDir
  Ensure-Curl | Out-Null
  Note "ставлю App Installer (winget)"
  # Офіційний alias Microsoft на актуальний msixbundle Desktop App Installer.
  $bundle = Join-Path $script:CacheDir "Microsoft.DesktopAppInstaller.msixbundle"
  & curl.exe -L --fail --retry 3 -o $bundle "https://aka.ms/getwinget"
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path $bundle) -or (Get-Item $bundle).Length -lt 100000) {
    Stop-Setup 1 "не вдалося завантажити App Installer з https://aka.ms/getwinget. Поставте «App Installer» з Microsoft Store і повторіть."
  }
  try {
    Add-AppxPackage -Path $bundle -ErrorAction Stop
  } catch {
    Stop-Setup 1 "Add-AppxPackage для winget не вдався: $_. Поставте App Installer з Microsoft Store."
  }
  Refresh-Path
  if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
    Stop-Setup 1 "winget після встановлення не в PATH. Відкрийте нове вікно PowerShell і запустіть скрипт ще раз."
  }
}

function Ensure-Git {
  $git = Find-CommandPath "git" (Join-Path $env:ProgramFiles "Git\cmd\git.exe")
  if ($git) {
    Note "вже є: Git ($git)"
    return $git
  }
  if ($Plan) {
    Note "немає: Git"
    return $null
  }
  Note "ставлю Git"
  Install-WingetPackage "Git.Git" $null
  $git = Find-CommandPath "git" (Join-Path $env:ProgramFiles "Git\cmd\git.exe")
  if (-not $git) {
    Stop-Setup 1 "Git після встановлення не знайдено. Відкрийте нове вікно PowerShell і запустіть скрипт ще раз."
  }
  return $git
}

function Get-Vs2022Path {
  $vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
  if (-not (Test-Path $vswhere)) {
    return $null
  }
  $path = & $vswhere -products * -version "[17.0,18.0)" -property installationPath
  if (-not $path) {
    return $null
  }
  return ($path | Select-Object -First 1).ToString().Trim()
}

function Test-VcTools([string]$InstallPath) {
  if (-not $InstallPath) {
    return $false
  }
  $msvc = Join-Path $InstallPath "VC\Tools\MSVC"
  if (-not (Test-Path $msvc)) {
    return $false
  }
  $tool = Get-ChildItem $msvc -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
  return $null -ne $tool
}

function Test-WindowsSdk {
  $kits = Join-Path ${env:ProgramFiles(x86)} "Windows Kits\10\Include"
  if (-not (Test-Path $kits)) {
    return $false
  }
  $hit = Get-ChildItem $kits -Directory -ErrorAction SilentlyContinue |
    Where-Object { Test-Path (Join-Path $_.FullName "um\windows.h") } |
    Select-Object -First 1
  return $null -ne $hit
}

function Ensure-Msvc {
  $installed = Get-Vs2022Path
  $haveTools = Test-VcTools $installed
  $haveSdk = Test-WindowsSdk
  if ($haveTools -and $haveSdk) {
    Note "вже є: MSVC 2022 ($installed) і Windows 10/11 SDK"
    return
  }
  if ($Plan) {
    if (-not $haveTools) { Note "немає: MSVC 2022 з інструментами C++" }
    if (-not $haveSdk) { Note "немає: Windows 10/11 SDK" }
    return
  }
  Require-Administrator "немає повного toolchain MSVC/Windows SDK."
  # VCTools + рекомендовані (SDK) + MSBuild для генератора «Visual Studio 17 2022».
  $override = "--quiet --wait --norestart --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"
  if ($installed) {
    Note "додаю інструменти C++ / SDK до вже встановленого Visual Studio 2022"
    $setup = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\setup.exe"
    if (-not (Test-Path $setup)) {
      Stop-Setup 1 "немає Visual Studio Installer."
    }
    $proc = Start-Process -FilePath $setup -ArgumentList "modify --installPath `"$installed`" --quiet --wait --norestart --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended" -Wait -PassThru
    if ($proc.ExitCode -ne 0 -and $proc.ExitCode -ne 3010) {
      Stop-Setup 1 "Visual Studio Installer завершився з кодом $($proc.ExitCode)."
    }
    if ($proc.ExitCode -eq 3010) {
      Stop-Setup 3010 "інструменти C++/SDK додано. Після перезапуску Windows запустіть скрипт ще раз."
    }
  } else {
    Note "ставлю Visual Studio 2022 Build Tools (VCTools + Windows SDK)"
    Install-WingetPackage "Microsoft.VisualStudio.2022.BuildTools" $override
  }
  if (-not (Test-VcTools (Get-Vs2022Path))) {
    Stop-Setup 1 "MSVC 2022 після встановлення не знайдено. Відкрийте нове вікно PowerShell і запустіть скрипт ще раз."
  }
  if (-not (Test-WindowsSdk)) {
    Stop-Setup 1 "Windows SDK після встановлення не знайдено. Відкрийте Visual Studio Installer і додайте «Windows 11 SDK»."
  }
}

function Ensure-Cmake {
  $cmake = Find-CommandPath "cmake" (Join-Path $env:ProgramFiles "CMake\bin\cmake.exe")
  if ($cmake) {
    Note "вже є: CMake ($cmake)"
    return $cmake
  }
  if ($Plan) {
    Note "немає: CMake"
    return $null
  }
  Note "ставлю CMake"
  Install-WingetPackage "Kitware.CMake" $null
  $cmake = Find-CommandPath "cmake" (Join-Path $env:ProgramFiles "CMake\bin\cmake.exe")
  if (-not $cmake) {
    Stop-Setup 1 "CMake після встановлення не знайдено. Відкрийте нове вікно PowerShell і запустіть скрипт ще раз."
  }
  return $cmake
}

function Find-Cuda12Root {
  $base = "C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA"
  if (-not (Test-Path $base)) {
    return $null
  }
  $dirs = Get-ChildItem $base -Directory -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -like "v12.*" } |
    Sort-Object Name -Descending
  foreach ($dir in $dirs) {
    $nvcc = Join-Path $dir.FullName "bin\nvcc.exe"
    $cudart = Get-ChildItem (Join-Path $dir.FullName "bin") -Filter "cudart64_*.dll" -ErrorAction SilentlyContinue |
      Select-Object -First 1
    if ((Test-Path $nvcc) -and $cudart) {
      return $dir.FullName
    }
  }
  return $null
}

function Ensure-Cuda12 {
  $root = Find-Cuda12Root
  if ($root) {
    Note "вже є: CUDA Toolkit 12.x ($root)"
    return $root
  }
  if ($Plan) {
    Note "немає: CUDA Toolkit 12.6 (без драйвера дисплея)"
    return $null
  }
  Require-Administrator "немає CUDA Toolkit 12.x."
  Ensure-CacheDir
  Ensure-Curl | Out-Null
  $exe = Join-Path $script:CacheDir "cuda_12.6.3_windows_network.exe"
  $url = "https://developer.download.nvidia.com/compute/cuda/12.6.3/network_installers/cuda_12.6.3_windows_network.exe"
  if (-not (Test-Path $exe) -or (Get-Item $exe).Length -lt 1000000) {
    Note "завантажую CUDA Toolkit 12.6.3"
    & curl.exe -L --fail --retry 3 -o $exe $url
    if ($LASTEXITCODE -ne 0) {
      Stop-Setup 1 "не вдалося завантажити CUDA Toolkit 12.6.3."
    }
  }
  # Мережевий інсталятор NVIDIA змінює розмір між дзеркалами; довіра — Authenticode видавця.
  Assert-AuthenticodeVendor $exe "NVIDIA"
  # Компіляція + runtime + VS integration. Display.Driver не входить.
  $packages = @(
    "nvcc_12.6",
    "cudart_12.6",
    "nvrtc_12.6",
    "nvrtc_dev_12.6",
    "visual_studio_integration_12.6",
    "thrust_12.6",
    "cudadevrt_12.6",
    "cupti_12.6",
    "documentation_12.6"
  )
  Note "ставлю CUDA Toolkit 12.6 без драйвера дисплея"
  $argumentLine = "-s -n " + ($packages -join " ")
  $proc = Start-Process -FilePath $exe -ArgumentList $argumentLine -Wait -PassThru
  if ($proc.ExitCode -eq 3010) {
    Stop-Setup 3010 "CUDA Toolkit 12.6 поставлено. Драйвер дисплея не змінювався. Після перезапуску Windows запустіть скрипт ще раз."
  }
  if ($proc.ExitCode -ne 0) {
    Stop-Setup 1 "інсталятор CUDA завершився з кодом $($proc.ExitCode)."
  }
  $root = Find-Cuda12Root
  if (-not $root) {
    Stop-Setup 1 "CUDA Toolkit 12.6 після встановлення не знайдено."
  }
  return $root
}

function Test-FfmpegTree([string]$Root) {
  if (-not $Root -or -not (Test-Path $Root)) {
    return $false
  }
  $header = Join-Path $Root "include\libavformat\avformat.h"
  $libDir = Join-Path $Root "lib"
  $binDir = Join-Path $Root "bin"
  if (-not (Test-Path $header) -or -not (Test-Path $libDir) -or -not (Test-Path $binDir)) {
    return $false
  }
  $lib = Get-ChildItem $libDir -Filter "avformat*" -ErrorAction SilentlyContinue | Select-Object -First 1
  $dll = Get-ChildItem $binDir -Filter "avformat*.dll" -ErrorAction SilentlyContinue | Select-Object -First 1
  return ($null -ne $lib) -and ($null -ne $dll)
}

function Ensure-Ffmpeg {
  if (Test-FfmpegTree $FfmpegRoot) {
    Note "вже є: FFmpeg ($FfmpegRoot)"
    return $FfmpegRoot
  }
  if (Test-FfmpegTree $env:FFMPEG_ROOT) {
    Note "вже є: FFmpeg ($env:FFMPEG_ROOT)"
    return $env:FFMPEG_ROOT
  }
  $dest = Join-Path $script:BuildCache "ffmpeg"
  if (Test-Path $dest) {
    $existing = Get-ChildItem $dest -Recurse -Filter "avformat.h" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($existing) {
      $root = $existing.Directory.Parent.Parent.FullName
      if (Test-FfmpegTree $root) {
        Note "вже є: FFmpeg ($root)"
        return $root
      }
    }
  }
  if ($Plan) {
    Note "немає: FFmpeg LGPL (include, lib, bin)"
    return $null
  }
  Ensure-Curl | Out-Null
  Note "завантажую FFmpeg LGPL (лише win64-lgpl-shared-7.1)"
  $pinned = Join-Path $PSScriptRoot "ffmpeg-lgpl.sha256"
  New-Item -ItemType Directory -Force -Path $dest | Out-Null
  $zip = Join-Path $dest "ffmpeg-lgpl.zip"
  $url = $null
  $releaseJson = (& curl.exe -fsSL -H "Accept: application/vnd.github+json" "https://api.github.com/repos/BtbN/FFmpeg-Builds/releases?per_page=40") -join "`n"
  if ($LASTEXITCODE -ne 0 -or -not $releaseJson) {
    Stop-Setup 1 "не вдалося знайти збірку FFmpeg LGPL."
  }
  foreach ($release in ($releaseJson | ConvertFrom-Json)) {
    foreach ($asset in $release.assets) {
      if ($asset.name -like "ffmpeg-n7.1.*-win64-lgpl-shared-7.1.zip") {
        $url = $asset.browser_download_url
        break
      }
    }
    if ($url) { break }
  }
  if (-not $url) {
    Stop-Setup 1 "немає архіву win64-lgpl-shared-7.1."
  }
  & curl.exe -L --fail --retry 3 -o $zip $url
  if ($LASTEXITCODE -ne 0) {
    Stop-Setup 1 "не вдалося завантажити FFmpeg."
  }
  if (Test-Path -LiteralPath $pinned) {
    $expected = (Get-Content -LiteralPath $pinned -Raw).Trim().ToLowerInvariant()
    if ($expected -match '^[0-9a-f]{64}$') {
      Assert-Sha256 $zip $expected
    }
  } else {
    Note "немає packaging/ffmpeg-lgpl.sha256 — після довіреної загрузки збережіть SHA-256 у цей файл"
  }
  Expand-ArchiveSafe -Zip $zip -Dest $dest
  Remove-Item $zip -Force
  $header = Get-ChildItem $dest -Recurse -Filter "avformat.h" -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $header) {
    Stop-Setup 1 "у архіві FFmpeg немає заголовків."
  }
  $root = $header.Directory.Parent.Parent.FullName
  if (-not (Test-FfmpegTree $root)) {
    Stop-Setup 1 "у архіві FFmpeg немає бібліотек імпорту або DLL у bin."
  }
  return $root
}

function Find-QtPrefix([string]$Preferred) {
  $roots = @()
  if ($Preferred) {
    $roots += $Preferred
  }
  if ($env:CMAKE_PREFIX_PATH) {
    $roots += $env:CMAKE_PREFIX_PATH.Split(";")
  }
  $roots += (Join-Path $script:BuildCache "Qt")
  $roots += "C:\Qt"
  $roots += (Join-Path $env:ProgramFiles "Qt")
  foreach ($root in $roots) {
    if (-not $root -or -not (Test-Path $root)) {
      continue
    }
    $hit = Get-ChildItem -Path $root -Filter "Qt6WidgetsConfig.cmake" -Recurse -ErrorAction SilentlyContinue |
      Select-Object -First 1
    if ($hit) {
      return $hit.Directory.Parent.Parent.Parent.FullName
    }
  }
  return $null
}

function Find-SdkHeader([string]$Root) {
  if (-not $Root -or -not (Test-Path $Root)) {
    return $null
  }
  $relative = @(
    "samples\RTX_Video_API\rtx_video_api.h",
    "samples\rtx_video_api\rtx_video_api.h",
    "include\rtx_video_api.h"
  )
  foreach ($rel in $relative) {
    $full = Join-Path $Root $rel
    if (Test-Path $full) {
      return $full
    }
  }
  return $null
}

function Test-SdkTree([string]$Root) {
  if (-not (Find-SdkHeader $Root)) {
    return $false
  }
  $ngx = Join-Path $Root "include\nvsdk_ngx_defs.h"
  if (-not (Test-Path $ngx)) {
    return $false
  }
  $lib = Get-ChildItem $Root -Recurse -Filter "nvsdk_ngx_d.lib" -ErrorAction SilentlyContinue | Select-Object -First 1
  return $null -ne $lib
}

function Resolve-SdkRootCandidate {
  if ($SdkRoot) { return $SdkRoot }
  if ($env:RTX_VIDEO_SDK_ROOT) { return $env:RTX_VIDEO_SDK_ROOT }
  $default = Join-Path $script:BuildCache "rtx-video-sdk"
  if (Test-Path $default) { return $default }
  return "C:\RTX"
}

function Ensure-Sdk {
  $candidate = Resolve-SdkRootCandidate
  if (Test-SdkTree $candidate) {
    Note "вже є: RTX Video SDK ($candidate)"
    return $candidate
  }
  if ($SdkZipPath) {
    if ($Plan) {
      Note "буде розпаковано SDK з $SdkZipPath"
      return $null
    }
    if (-not (Test-Path -LiteralPath $SdkZipPath)) {
      Stop-Setup 1 "немає архіву SDK: $SdkZipPath"
    }
    $dest = if ($SdkRoot) { $SdkRoot } else { Join-Path $script:BuildCache "rtx-video-sdk" }
    Note "розпаковую RTX Video SDK у $dest"
    if (Test-Path $dest) {
      Remove-Item -Recurse -Force $dest
    }
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    Expand-ArchiveSafe -Zip $SdkZipPath -Dest $dest
    # Деякі zip містять один верхній каталог.
    if (-not (Test-SdkTree $dest)) {
      $nested = Get-ChildItem $dest -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($nested -and (Test-SdkTree $nested.FullName)) {
        $dest = $nested.FullName
      }
    }
    if (-not (Test-SdkTree $dest)) {
      Stop-Setup 1 "після розпаковки SDK немає include\nvsdk_ngx_defs.h, samples\RTX_Video_API і nvsdk_ngx_d.lib."
    }
    $ngxDll = Get-ChildItem $dest -Recurse -Filter "nvngx_vsr.dll" -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $ngxDll) {
      Note "попередження: nvngx_vsr.dll не знайдено в SDK (потрібна для stage/install)."
    }
    Note "RTX Video SDK: $dest"
    return $dest
  }
  if ($Plan) {
    Note "вручну: RTX Video SDK з https://developer.nvidia.com/rtx-video-sdk (або -SdkZipPath) і RTX_VIDEO_SDK_ROOT"
    return $null
  }
  return $null
}

function Find-Iscc {
  $command = Find-CommandPath "ISCC" $null
  if ($command) {
    return $command
  }
  $candidates = @(
    (Join-Path $env:ProgramFiles "Inno Setup 6\ISCC.exe"),
    (Join-Path ${env:ProgramFiles(x86)} "Inno Setup 6\ISCC.exe"),
    (Join-Path $env:ProgramFiles "Inno Setup 7\ISCC.exe"),
    (Join-Path ${env:ProgramFiles(x86)} "Inno Setup 7\ISCC.exe"),
    (Join-Path $env:LOCALAPPDATA "Programs\Inno Setup 6\ISCC.exe"),
    (Join-Path $env:LOCALAPPDATA "Programs\Inno Setup 7\ISCC.exe")
  )
  foreach ($candidate in $candidates) {
    if (Test-Path $candidate) {
      return $candidate
    }
  }
  return $null
}

function Test-RealExecutable([string]$Path) {
  if (-not $Path) {
    return $false
  }
  return $Path -notlike "*\WindowsApps\*"
}

function Get-PythonArgs {
  $py = Get-Command py -ErrorAction SilentlyContinue
  if ($py -and (Test-RealExecutable $py.Source)) {
    return @("py", "-3")
  }
  $python = Get-Command python -ErrorAction SilentlyContinue
  if ($python -and (Test-RealExecutable $python.Source)) {
    return @("python")
  }
  return $null
}

function Invoke-Python([string[]]$Arguments) {
  $launcher = Get-PythonArgs
  if (-not $launcher) {
    Stop-Setup 1 "немає Python 3."
  }
  $executable = $launcher[0]
  $prefix = @()
  if ($launcher.Length -gt 1) {
    $prefix = $launcher[1..($launcher.Length - 1)]
  }
  & $executable @prefix @Arguments
  return $LASTEXITCODE
}

function Ensure-Python {
  if (Get-PythonArgs) {
    Note "вже є: Python"
    return
  }
  if ($Plan) {
    Note "немає: Python 3 (для aqtinstall / Qt)"
    return
  }
  Note "ставлю Python 3.12"
  Install-WingetPackage "Python.Python.3.12" $null
  Refresh-Path
  if (-not (Get-PythonArgs)) {
    Stop-Setup 1 "Python 3 після встановлення не знайдено."
  }
}

function Ensure-Qt {
  $prefix = Find-QtPrefix $QtPrefix
  $deploy = $null
  if ($prefix) {
    $deploy = Join-Path $prefix "bin\windeployqt.exe"
  }
  if ($prefix -and (Test-Path $deploy) -and (Test-Path (Join-Path $prefix "plugins\platforms\qwindows.dll"))) {
    Note "вже є: Qt 6 ($prefix)"
    return $prefix
  }
  if ($Plan) {
    if ($prefix) {
      Note "вже є: Qt 6 ($prefix); перевірити windeployqt / qwindows.dll"
    } else {
      Note "немає: Qt 6 Widgets для MSVC 2022"
    }
    return $prefix
  }
  Ensure-Python
  if ((Invoke-Python @("-c", "import aqt")) -ne 0) {
    Note "ставлю aqtinstall"
    if ((Invoke-Python @("-m", "pip", "install", "--user", "--disable-pip-version-check", "aqtinstall")) -ne 0) {
      Stop-Setup 1 "aqtinstall не встановився."
    }
  }
  $dest = Join-Path $script:BuildCache "Qt"
  New-Item -ItemType Directory -Force -Path $dest | Out-Null
  Note "ставлю Qt 6.8 для MSVC 2022 (qtbase + qttools)"
  if ((Invoke-Python @("-m", "aqt", "install-qt", "windows", "desktop", "6.8.3", "win64_msvc2022_64", "--outputdir", $dest, "--archives", "qtbase", "qttools")) -ne 0) {
    Stop-Setup 1 "Qt 6 не встановився."
  }
  $prefix = Find-QtPrefix $dest
  if (-not $prefix -or -not (Test-Path (Join-Path $prefix "bin\windeployqt.exe"))) {
    Stop-Setup 1 "Qt 6 після встановлення не знайдено (windeployqt)."
  }
  if (-not (Test-Path (Join-Path $prefix "plugins\platforms\qwindows.dll"))) {
    Stop-Setup 1 "у Qt немає plugins\platforms\qwindows.dll (потрібен для stage/setup)."
  }
  return $prefix
}

function Ensure-Inno {
  $iscc = Find-Iscc
  if ($iscc) {
    Note "вже є: Inno Setup ($iscc)"
    return $iscc
  }
  if ($Plan) {
    Note "немає: Inno Setup"
    return $null
  }
  Note "ставлю Inno Setup"
  Install-WingetPackage "JRSoftware.InnoSetup" $null
  $iscc = Find-Iscc
  if (-not $iscc) {
    Stop-Setup 1 "Inno Setup після встановлення не знайдено."
  }
  return $iscc
}

function Write-BuildEnv(
  [string]$Ffmpeg,
  [string]$Cuda,
  [string]$Qt,
  [string]$Cmake,
  [string]$Iscc,
  [string]$Sdk
) {
  New-Item -ItemType Directory -Force -Path $script:BuildCache | Out-Null
  $path = Join-Path $script:BuildCache "build-env.ps1"
  $qtBin = ""
  $cudaBin = ""
  $cmakeBin = ""
  $isccDir = ""
  $ffmpegBin = ""
  if ($Qt) { $qtBin = Join-Path $Qt "bin" }
  if ($Cuda) { $cudaBin = Join-Path $Cuda "bin" }
  if ($Cmake) { $cmakeBin = Split-Path -Parent $Cmake }
  if ($Iscc) { $isccDir = Split-Path -Parent $Iscc }
  if ($Ffmpeg) { $ffmpegBin = Join-Path $Ffmpeg "bin" }
  $sdkLine = if ($Sdk) { "`$env:RTX_VIDEO_SDK_ROOT = '$Sdk'" } else { "# `$env:RTX_VIDEO_SDK_ROOT = 'C:\RTX'  # задайте після розпаковки SDK" }
  @(
    "# Згенеровано packaging/setup_build.ps1. Підключення в цьому вікні PowerShell:",
    "# . `"$path`"",
    "`$env:FFMPEG_ROOT = '$Ffmpeg'",
    "`$env:CUDA_PATH = '$Cuda'",
    "`$env:CUDA_PATH_V12_6 = '$Cuda'",
    "`$env:CudaToolkitDir = '$Cuda'",
    $sdkLine,
    "`$env:CMAKE_PREFIX_PATH = '$Qt'",
    "`$env:Path = '$qtBin;$cudaBin;$cmakeBin;$isccDir;$ffmpegBin;' + `$env:Path"
  ) | Set-Content -Path $path -Encoding UTF8
  Note "середовище збірки: $path"
  return $path
}

# --- main ---
Assert-Windows11x64
Ensure-Curl | Out-Null
if (-not $Plan) {
  Ensure-Winget
}
Ensure-Git | Out-Null
Ensure-Msvc
$cmake = Ensure-Cmake
$cuda = Ensure-Cuda12
$ffmpeg = Ensure-Ffmpeg
$qt = Ensure-Qt
$iscc = Ensure-Inno
$sdk = Ensure-Sdk

if (-not $Plan) {
  $envPath = Write-BuildEnv $ffmpeg $cuda $qt $cmake $iscc $sdk
  Note "підключіть середовище: . `"$envPath`""
}

if ($sdk -and (Test-SdkTree $sdk)) {
  Note "готово: усі залежності збірки знайдено (включно з RTX Video SDK)."
  Note "драйвер NVIDIA цей скрипт не ставить (потрібен лише для runtime nvcuda.dll)."
  exit 0
}

if ($Plan) {
  Note "план завершено. Драйвер NVIDIA і RTX Video SDK (без -SdkZipPath) — вручну."
  exit 0
}

Stop-Setup 2 @"
інструменти збірки встановлено, але немає повного RTX Video SDK.
1) Завантажте SDK з https://developer.nvidia.com/rtx-video-sdk
2) Або: powershell -File .\packaging\setup_build.ps1 -SdkZipPath C:\path\sdk.zip [-SdkRoot C:\RTX]
3) Або розпакуйте вручну так, щоб були include\nvsdk_ngx_defs.h, samples\RTX_Video_API\, nvsdk_ngx_d.lib, і задайте RTX_VIDEO_SDK_ROOT.
Драйвер NVIDIA скрипт не ставить.
"@
