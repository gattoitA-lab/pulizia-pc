# Compila PuliziaPC.exe (app con finestra) con il compilatore .NET Framework 4 di Windows.
# Crea anche PuliziaPC.ps1 e i pacchetti .zip. Non serve installare niente.

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $csc)) { $csc = "C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe" }
if (-not (Test-Path $csc)) { throw "csc.exe non trovato: installa .NET Framework 4." }

$out = Join-Path $root "scarica"
New-Item -ItemType Directory -Force -Path $out | Out-Null

# Icona del programma: la crea tools\make-icon.ps1 se manca.
$ico = Join-Path $root "tools\icona.ico"
if (-not (Test-Path $ico)) { & (Join-Path $root "tools\make-icon.ps1") }

# /target:winexe = applicazione con finestra, senza console nera.
& $csc /nologo /target:winexe /platform:anycpu /optimize+ /codepage:65001 `
    /r:System.Management.dll /r:System.Windows.Forms.dll /r:System.Drawing.dll `
    "/win32icon:$ico" `
    "/out:$out\PuliziaPC.exe" `
    "$root\src\Program.cs"

if ($LASTEXITCODE -ne 0) { throw "Compilazione fallita (exit $LASTEXITCODE)." }

$hash = (Get-FileHash "$out\PuliziaPC.exe" -Algorithm SHA256).Hash.ToLower()
$size = (Get-Item "$out\PuliziaPC.exe").Length
"PuliziaPC.exe" | Out-File -Encoding utf8 "$out\SHA256.txt"
"sha256: $hash" | Out-File -Append -Encoding utf8 "$out\SHA256.txt"
"byte: $size"   | Out-File -Append -Encoding utf8 "$out\SHA256.txt"
Copy-Item "$root\src\Program.cs" "$out\PuliziaPC-sorgente.cs" -Force

# Istruzioni per chi scarica. Testo ASCII: PowerShell 5.1 legge i .ps1 in ANSI.
$leggimi = @(
    "Pulizia PC",
    "",
    "E' un'applicazione con finestra: si apre con un doppio clic su PuliziaPC.exe.",
    "",
    "Windows puo' dire che il file e' pericoloso perche' non ha una firma digitale.",
    "Non e' un virus: e' l'assenza della firma. Due modi per aprirlo:",
    "",
    "1) Clic destro su PuliziaPC.exe, poi Proprieta, in basso spunta Sblocca, poi OK.",
    "2) Se appare la schermata blu: Altre info, poi Esegui comunque.",
    "",
    "Impronta SHA-256 (deve essere uguale a quella del sito):",
    $hash,
    "",
    "Il codice sorgente e' in PuliziaPC-sorgente.cs: puoi leggerlo tutto.",
    "Per compilartelo da solo usa build.ps1 nella cartella del codice."
)
[System.IO.File]::WriteAllText((Join-Path $out "LEGGIMI.txt"), ($leggimi -join "`r`n"), (New-Object System.Text.UTF8Encoding($false)))

# Pacchetto .zip con il programma
$zipExe = Join-Path $out "PuliziaPC.zip"
if (Test-Path $zipExe) { Remove-Item $zipExe -Force }
Compress-Archive -Path "$out\PuliziaPC.exe", "$out\SHA256.txt", "$out\LEGGIMI.txt" -DestinationPath $zipExe -Force

# Pacchetto con il solo codice, per compilare in locale senza avvisi
$zipSrc = Join-Path $out "PuliziaPC-sorgente.zip"
if (Test-Path $zipSrc) { Remove-Item $zipSrc -Force }
$tmp = Join-Path $env:TEMP ("pulizia-src-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path (Join-Path $tmp "src") -Force | Out-Null
Copy-Item "$root\build.ps1" $tmp -Force
Copy-Item "$root\src\Program.cs" (Join-Path $tmp "src") -Force
Compress-Archive -Path (Join-Path $tmp "*") -DestinationPath $zipSrc -Force
Remove-Item $tmp -Recurse -Force

# Crea PuliziaPC.ps1: un solo file di testo che compila il programma sul PC dell'utente.
# Chrome non blocca i file di testo, quindi questa e' la strada che funziona sempre.
$tpl = Join-Path $root "tools\PuliziaPC.template.ps1"
if (Test-Path $tpl) {
    $modello = [System.IO.File]::ReadAllText($tpl, [System.Text.Encoding]::UTF8)
    $cs = [System.IO.File]::ReadAllText("$root\src\Program.cs", [System.Text.Encoding]::UTF8)
    $icoB64 = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($ico))
    $ps1 = $modello.Replace("@@CODICE@@", $cs).Replace("@@ICONA@@", $icoB64)
    # Con BOM: PowerShell 5.1 legge i .ps1 senza BOM come ANSI e rompe gli accenti.
    [System.IO.File]::WriteAllText((Join-Path $root "PuliziaPC.ps1"), $ps1, (New-Object System.Text.UTF8Encoding($true)))
    Copy-Item (Join-Path $root "PuliziaPC.ps1") (Join-Path $out "PuliziaPC.ps1") -Force
    Write-Host "PuliziaPC.ps1 creato"
}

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
