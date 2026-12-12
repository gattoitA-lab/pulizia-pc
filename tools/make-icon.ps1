# Crea tools\icona.ico: quadrato scuro arrotondato con una spunta verde.
# Misure 16, 24, 32, 48 come bitmap (le legge anche .NET), 256 come PNG.
# Disegnata con GDI+, senza file esterni.

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

function Nuovo-Disegno {
    param([int]$S)

    $bmp = New-Object System.Drawing.Bitmap($S, $S, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::Transparent)

    $r = [math]::Max(2, $S * 0.24)
    $d = $r * 2
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $path.AddArc(0, 0, $d, $d, 180, 90)
    $path.AddArc($S - $d, 0, $d, $d, 270, 90)
    $path.AddArc($S - $d, $S - $d, $d, $d, 0, 90)
    $path.AddArc(0, $S - $d, $d, $d, 90, 90)
    $path.CloseFigure()

    $p1 = New-Object System.Drawing.PointF(0, 0)
    $p2 = New-Object System.Drawing.PointF($S, $S)
    $bg = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
        $p1, $p2,
        [System.Drawing.Color]::FromArgb(255, 10, 18, 32),
        [System.Drawing.Color]::FromArgb(255, 14, 46, 52))
    $g.FillPath($bg, $path)

    $penBordo = New-Object System.Drawing.Pen(
        [System.Drawing.Color]::FromArgb(95, 69, 224, 160), [math]::Max(1.0, $S * 0.035))
    $g.DrawPath($penBordo, $path)

    $pen = New-Object System.Drawing.Pen(
        [System.Drawing.Color]::FromArgb(255, 69, 224, 160), [math]::Max(1.6, $S * 0.14))
    $pen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $pen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $pen.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round

    $a = New-Object System.Drawing.PointF(($S * 0.25), ($S * 0.53))
    $b = New-Object System.Drawing.PointF(($S * 0.44), ($S * 0.72))
    $c = New-Object System.Drawing.PointF(($S * 0.76), ($S * 0.31))
    $g.DrawLines($pen, [System.Drawing.PointF[]]@($a, $b, $c))

    $g.Dispose()
    $pen.Dispose()
    $penBordo.Dispose()
    $bg.Dispose()
    $path.Dispose()
    return $bmp
}

$misure = @(16, 24, 32, 48, 256)
# ArrayList: mettere un array dentro Add() non lo srotola, cosa che con += succede.
$pezzi = New-Object System.Collections.ArrayList

foreach ($s in $misure) {
    $bmp = Nuovo-Disegno $s
    $lato = $bmp.Width
    $alto = $bmp.Height

    if ($s -le 48) {
        # Formato bitmap 32 bit: intestazione, pixel dal basso, maschera AND vuota.
        $rect = New-Object System.Drawing.Rectangle(0, 0, $lato, $alto)
        $dati = $bmp.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $passo = $dati.Stride
        $pixel = New-Object byte[] ($passo * $alto)
        [System.Runtime.InteropServices.Marshal]::Copy($dati.Scan0, $pixel, 0, $pixel.Length)
        $bmp.UnlockBits($dati)

        $ms = New-Object System.IO.MemoryStream
        $bw = New-Object System.IO.BinaryWriter($ms)
        $bw.Write([uint32]40)
        $bw.Write([int32]$lato)
        $bw.Write([int32]($alto * 2))
        $bw.Write([uint16]1)
        $bw.Write([uint16]32)
        $bw.Write([uint32]0)
        $bw.Write([uint32]($lato * $alto * 4))
        $bw.Write([int32]0)
        $bw.Write([int32]0)
        $bw.Write([uint32]0)
        $bw.Write([uint32]0)
        for ($y = $alto - 1; $y -ge 0; $y--) {
            $bw.Write($pixel, ($y * $passo), ($lato * 4))
        }
        $rigaMaschera = [int]([math]::Floor(($lato + 31) / 32) * 4)
        $maschera = New-Object byte[] ($rigaMaschera * $alto)
        $bw.Write($maschera, 0, $maschera.Length)
        $bw.Flush()
        [void]$pezzi.Add($ms.ToArray())
        $bw.Dispose()
        $ms.Dispose()
    }
    else {
        $ms = New-Object System.IO.MemoryStream
        $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
        [void]$pezzi.Add($ms.ToArray())
        $ms.Dispose()
    }

    $bmp.Dispose()
}

$destinazione = Join-Path $PSScriptRoot "icona.ico"
$fs = [System.IO.File]::Create($destinazione)
$bw = New-Object System.IO.BinaryWriter($fs)

$bw.Write([uint16]0)
$bw.Write([uint16]1)
$bw.Write([uint16]$pezzi.Count)

$offset = 6 + (16 * $pezzi.Count)
for ($i = 0; $i -lt $pezzi.Count; $i++) {
    $s = $misure[$i]
    $pezzo = $pezzi[$i]
    $lato = if ($s -ge 256) { 0 } else { $s }
    $bw.Write([byte]$lato)
    $bw.Write([byte]$lato)
    $bw.Write([byte]0)
    $bw.Write([byte]0)
    $bw.Write([uint16]1)
    $bw.Write([uint16]32)
    $bw.Write([uint32]$pezzo.Length)
    $bw.Write([uint32]$offset)
    $offset += $pezzo.Length
}
foreach ($pezzo in $pezzi) { $bw.Write($pezzo) }

$bw.Flush()
$bw.Dispose()
$fs.Dispose()

$info = Get-Item $destinazione
Write-Host ("icona.ico: {0} byte" -f $info.Length)
for ($i = 0; $i -lt $misure.Count; $i++) {
    Write-Host ("  misura {0,3}: {1,6} byte" -f $misure[$i], $pezzi[$i].Length)
}
