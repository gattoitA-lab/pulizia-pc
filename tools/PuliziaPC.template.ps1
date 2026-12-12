# ============================================================
#  PULIZIA PC  -  NON SI APRE CON UN DOPPIO CLIC
#
#  Se hai fatto doppio clic e vedi questo testo nel Blocco
#  note, e' normale: Windows non esegue i file .ps1 cosi'.
#
#  Questo file serve UNA VOLTA SOLA: crea il programma.
#  Dopo, il programma si apre con un doppio clic, come ogni
#  altra applicazione, e non serve piu' il prompt.
#
#  COME SI USA (30 secondi, una volta sola):
#   1. Tieni questo file in una cartella (va bene il Desktop).
#   2. Apri il Prompt dei comandi in quella cartella: scrivi
#      cmd nella barra del percorso, poi premi Invio.
#   3. Copia questa riga, incollala nel Prompt, premi Invio:
#
#      powershell -ExecutionPolicy Bypass -File PuliziaPC.ps1
#
#   4. Dopo pochi secondi hai PuliziaPC.exe nella stessa
#      cartella. Da quel momento: doppio clic su PuliziaPC.exe
#      e si apre la finestra del programma.
#
#  Da qui in giu' c'e' il codice. Non serve leggerlo.
# ============================================================

$ErrorActionPreference = "Stop"

$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $csc)) { $csc = "C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe" }
if (-not (Test-Path $csc)) {
    Write-Host "Compilatore non trovato. Serve .NET Framework 4, presente su Windows 10 e 11."
    Read-Host "Premi Invio per chiudere"
    exit 1
}

$qui = Split-Path -Parent $MyInvocation.MyCommand.Path
$lavoro = Join-Path $env:TEMP ("pulizia-pc-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $lavoro -Force | Out-Null
$sorgente = Join-Path $lavoro "Program.cs"

$codice = @'
@@CODICE@@
'@

[System.IO.File]::WriteAllText($sorgente, $codice, (New-Object System.Text.UTF8Encoding($false)))

# Icona del programma, dentro questo stesso file.
$icona = Join-Path $lavoro "icona.ico"
[System.IO.File]::WriteAllBytes($icona, [Convert]::FromBase64String(@'
@@ICONA@@
'@))

$exe = Join-Path $qui "PuliziaPC.exe"
Write-Host ""
Write-Host "Compilo il programma..."
& $csc /nologo /target:winexe /platform:anycpu /optimize+ /codepage:65001 /r:System.Management.dll /r:System.Windows.Forms.dll /r:System.Drawing.dll "/win32icon:$icona" "/out:$exe" $sorgente
if ($LASTEXITCODE -ne 0) {
    Write-Host "Compilazione non riuscita."
    Read-Host "Premi Invio per chiudere"
    exit 1
}
Remove-Item $lavoro -Recurse -Force -ErrorAction SilentlyContinue

Write-Host ""
Write-Host "Fatto: $exe"
Write-Host ("Impronta SHA-256: " + (Get-FileHash $exe -Algorithm SHA256).Hash.ToLower())
Write-Host ""
Write-Host "Il programma non ha una firma digitale: se Windows mostra un avviso,"
Write-Host "scegli Altre info, poi Esegui comunque."
Write-Host ""
Write-Host "Da adesso in poi: doppio clic su PuliziaPC.exe e si apre la finestra."
Write-Host ""
$r = Read-Host "Apro il programma adesso? (s/n)"
if ($r -eq "s" -or $r -eq "si" -or $r -eq "sì" -or $r -eq "") { Start-Process $exe }
