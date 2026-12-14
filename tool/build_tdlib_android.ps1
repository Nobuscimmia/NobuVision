# Compila libtdjson.so (TDLib) per Android dai SORGENTI UFFICIALI.
#
# Va lanciato DOPO build_tdlib_windows.ps1: riusa vcpkg e i sorgenti gia'
# scaricati, e soprattutto la build per Windows, che genera i sorgenti TL
# necessari alla compilazione incrociata (target prepare_cross_compiling).
#
# API 24: e' gia' il minimo che richiede Flutter, e sotto il 23 mancano
# simboli (stdin, stderr, __memchr_chk) che l'OpenSSL di vcpkg pretende — con
# android-21 il link fallisce dopo aver compilato tutto.
#
# ABI: arm64-v8a (praticamente tutti i telefoni e i box TV recenti) e
# armeabi-v7a (box TV e chiavette piu' vecchie). Niente x86_64: serve solo
# all'emulatore e raddoppierebbe i tempi.
#
# Risultato: NobuVision\android\app\src\main\jniLibs\<abi>\libtdjson.so,
# che Gradle impacchetta nell'APK da solo.

$ErrorActionPreference = 'Stop'
$radice = 'C:\Users\andre\Downloads\claude\NobuVision'
$lavoro = 'C:\Users\andre\tdlib-build'
$vcpkg  = "$lavoro\vcpkg"
$td     = "$lavoro\td"
$ndk    = "$env:LOCALAPPDATA\Android\Sdk\ndk\28.2.13676358"
$ninja  = "$env:LOCALAPPDATA\Android\Sdk\cmake\3.22.1\bin\ninja.exe"
$env:ANDROID_NDK_HOME = $ndk

# tripletta vcpkg -> ABI Android
$abi = [ordered]@{
  'arm64-android'     = 'arm64-v8a'
  'arm-neon-android'  = 'armeabi-v7a'
}

Write-Host "=== 1/4 OpenSSL per Android (vcpkg) ==="
foreach ($t in $abi.Keys) {
  Write-Host "--- openssl:$t"
  & "$vcpkg\vcpkg.exe" install "openssl:$t"
  if ($LASTEXITCODE -ne 0) { throw "openssl:$t fallita" }
}

Write-Host "=== 2/4 sorgenti generati dalla build host ==="
# TDLib genera codice con strumenti che devono girare sulla macchina di
# sviluppo: senza questo passaggio la compilazione incrociata non parte.
Push-Location "$td\build"
cmake --build . --target prepare_cross_compiling --config Release
Pop-Location

foreach ($t in $abi.Keys) {
  $a = $abi[$t]
  Write-Host "=== 3/4 tdjson per $a ==="
  $build = "$td\build-$a"
  New-Item -ItemType Directory -Force $build | Out-Null
  $ossl = "$vcpkg\installed\$t"
  Push-Location $build
  cmake -G Ninja `
    -DCMAKE_MAKE_PROGRAM="$ninja" `
    -DCMAKE_TOOLCHAIN_FILE="$ndk\build\cmake\android.toolchain.cmake" `
    -DANDROID_ABI="$a" `
    -DANDROID_PLATFORM=android-24 `
    -DCMAKE_BUILD_TYPE=Release `
    -DTD_ENABLE_LTO=OFF `
    -DOPENSSL_ROOT_DIR="$ossl" `
    -DOPENSSL_INCLUDE_DIR="$ossl\include" `
    -DOPENSSL_CRYPTO_LIBRARY="$ossl\lib\libcrypto.a" `
    -DOPENSSL_SSL_LIBRARY="$ossl\lib\libssl.a" `
    ..
  if ($LASTEXITCODE -ne 0) { Pop-Location; throw "configurazione $a fallita" }
  cmake --build . --target tdjson
  if ($LASTEXITCODE -ne 0) { Pop-Location; throw "compilazione $a fallita" }
  Pop-Location

  Write-Host "=== 4/4 copia $a in NobuVision ==="
  $dest = "$radice\android\app\src\main\jniLibs\$a"
  New-Item -ItemType Directory -Force $dest | Out-Null
  Copy-Item "$build\libtdjson.so" "$dest\libtdjson.so" -Force
  # L'NDK compila con i simboli di debug anche in Release: senza strip la
  # libreria pesa mezzo giga e l'APK diventa ingestibile (515 MB -> 37 MB).
  $strip = "$ndk\toolchains\llvm\prebuilt\windows-x86_64\bin\llvm-strip.exe"
  & $strip --strip-unneeded "$dest\libtdjson.so"
}

Get-ChildItem "$radice\android\app\src\main\jniLibs" -Recurse -Filter *.so |
  Select-Object FullName, @{n='MB';e={[math]::Round($_.Length/1MB,1)}}
Write-Host "FATTO: libtdjson.so pronte per $($abi.Values -join ', ')"
