# Compila PuliziaPC.exe con il compilatore .NET Framework 4 incluso in Windows.
# Non serve installare niente.

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $csc)) { $csc = "C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe" }
if (-not (Test-Path $csc)) { throw "csc.exe non trovato: installa .NET Framework 4." }

$out = Join-Path $root "scarica"
New-Item -ItemType Directory -Force -Path $out | Out-Null

& $csc /nologo /target:exe /platform:anycpu /optimize+ /codepage:65001 `
    /r:System.Management.dll `
    "/out:$out\PuliziaPC.exe" `
    "$root\src\Program.cs"

if ($LASTEXITCODE -ne 0) { throw "Compilazione fallita (exit $LASTEXITCODE)." }

$hash = (Get-FileHash "$out\PuliziaPC.exe" -Algorithm SHA256).Hash.ToLower()
$size = (Get-Item "$out\PuliziaPC.exe").Length
"PuliziaPC.exe" | Out-File -Encoding utf8 "$out\SHA256.txt"
"sha256: $hash" | Out-File -Append -Encoding utf8 "$out\SHA256.txt"
"byte: $size"   | Out-File -Append -Encoding utf8 "$out\SHA256.txt"
Copy-Item "$root\src\Program.cs" "$out\PuliziaPC-sorgente.cs" -Force

# Aggiorna impronta e peso nella pagina, cosi' non restano mai vecchi.
$html = Join-Path $root "index.html"
if (Test-Path $html) {
    $kb = [math]::Ceiling($size / 1KB)
    # Legge e scrive in UTF-8 esplicito: con Get-Content -Raw le lettere accentate si rompono.
    $testo = [System.IO.File]::ReadAllText($html, [System.Text.Encoding]::UTF8)
    # ${1} e non $1: dopo $1 arriva un numero esadecimale, e .NET leggerebbe $13.
    $testo = [regex]::Replace($testo, '(SHA-256: <code>)[0-9a-f]{64}', ('${1}' + $hash))
    $testo = [regex]::Replace($testo, '\d+ KB', ($kb.ToString() + ' KB'))
    [System.IO.File]::WriteAllText($html, $testo, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "index.html aggiornato: $kb KB, impronta $hash"
}

Write-Host "OK  scarica\PuliziaPC.exe  $size byte"
Write-Host "SHA256 $hash"
