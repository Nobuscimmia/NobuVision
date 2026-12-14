# Compila tdjson.dll (TDLib) per Windows x64 dai SORGENTI UFFICIALI.
#
# Telegram non pubblica binari precompilati: l'unica via onesta e' compilare
# da github.com/tdlib/td. Serve una volta sola; il risultato finisce in
# NobuVision\windows\tdlib\ e viene installato accanto all'exe dal CMakeLists.
#
# Richiede: git, cmake, Visual Studio 2022/2026 con toolset C++ (gia' presenti).
# Tempo: 30-90 minuti. Spazio: ~8 GB tra vcpkg e build.

$ErrorActionPreference = 'Stop'
$radice = 'C:\Users\andre\Downloads\claude\NobuVision'
$lavoro = 'C:\Users\andre\tdlib-build'
$vcpkg  = "$lavoro\vcpkg"
$td     = "$lavoro\td"

New-Item -ItemType Directory -Force $lavoro | Out-Null

Write-Host "=== 1/5 vcpkg ==="
if (-not (Test-Path "$vcpkg\vcpkg.exe")) {
  if (-not (Test-Path $vcpkg)) {
    git clone --depth 1 https://github.com/microsoft/vcpkg.git $vcpkg
  }
  & "$vcpkg\bootstrap-vcpkg.bat" -disableMetrics
}

Write-Host "=== 2/5 dipendenze (gperf, openssl, zlib) ==="
& "$vcpkg\vcpkg.exe" install gperf:x64-windows openssl:x64-windows zlib:x64-windows

Write-Host "=== 3/5 sorgenti TDLib ==="
if (-not (Test-Path $td)) {
  git clone --depth 1 https://github.com/tdlib/td.git $td
}

Write-Host "=== 4/5 configurazione CMake ==="
$build = "$td\build"
New-Item -ItemType Directory -Force $build | Out-Null
Push-Location $build
cmake -A x64 `
  -DCMAKE_TOOLCHAIN_FILE="$vcpkg\scripts\buildsystems\vcpkg.cmake" `
  -DTD_ENABLE_LTO=OFF `
  ..

Write-Host "=== 5/5 compilazione tdjson (la parte lunga) ==="
cmake --build . --target tdjson --config Release --parallel
Pop-Location

Write-Host "=== copia in NobuVision ==="
$dest = "$radice\windows\tdlib"
New-Item -ItemType Directory -Force $dest | Out-Null
Copy-Item "$build\Release\tdjson.dll" $dest -Force
# tdjson dipende da OpenSSL e zlib di vcpkg: senza queste non si carica.
$bin = "$vcpkg\installed\x64-windows\bin"
foreach ($dll in 'libcrypto-3-x64.dll','libssl-3-x64.dll','z.dll','zlib1.dll') {
  if (Test-Path "$bin\$dll") { Copy-Item "$bin\$dll" $dest -Force }
}
Get-ChildItem $dest | Select-Object Name, @{n='MB';e={[math]::Round($_.Length/1MB,1)}}
Write-Host "FATTO: tdjson.dll pronta in $dest"
