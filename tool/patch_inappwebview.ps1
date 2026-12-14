# flutter_inappwebview_android chiede ancora `proguard-android.txt`, che le
# versioni recenti del plugin Gradle per Android RIFIUTANO (contiene
# `-dontoptimize`). L'errore scatta mentre si valuta il plugin, quindi non si
# puo' correggere dal nostro build.gradle: va toccato il file del pacchetto.
#
# Da rilanciare se un giorno `flutter pub cache repair` rimette il file
# originale. Non fa niente se la correzione c'e' gia'.

$ErrorActionPreference = 'Stop'
$cache = "$env:LOCALAPPDATA\Pub\Cache\hosted\pub.dev"
$trovati = Get-ChildItem $cache -Directory -Filter 'flutter_inappwebview_android-*'
if (-not $trovati) { Write-Host 'pacchetto non presente: niente da fare'; exit 0 }

foreach ($p in $trovati) {
  $f = Join-Path $p.FullName 'android\build.gradle'
  if (-not (Test-Path $f)) { continue }
  $testo = Get-Content $f -Raw
  if ($testo -notmatch "proguard-android\.txt") {
    Write-Host "$($p.Name): gia' corretto"
    continue
  }
  $testo = $testo -replace "proguard-android\.txt", 'proguard-android-optimize.txt'
  # UTF-8 SENZA BOM: con il BOM Gradle non riesce nemmeno a leggere il file
  # ("Unexpected character" alla riga 1).
  [System.IO.File]::WriteAllText($f, $testo, (New-Object System.Text.UTF8Encoding $false))
  Write-Host "$($p.Name): corretto"
}
