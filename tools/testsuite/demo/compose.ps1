# Store-Bilder aus den Vorführ-Screenshots (out/demo, out/demof):
# Überschrift oben, darunter der Screenshot mit runden Ecken.
#   powershell -File compose.ps1 -lang de
param([string]$lang = "de")
Add-Type -AssemblyName System.Drawing
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$out = Join-Path $here "store\$lang"
New-Item -ItemType Directory -Force $out | Out-Null
$caps = Get-Content (Join-Path $here "captions.json") -Raw -Encoding UTF8 | ConvertFrom-Json
$bg = [System.Drawing.ColorTranslator]::FromHtml("#17110F")
$edge = [System.Drawing.ColorTranslator]::FromHtml("#3A2E2A")
$coral = [System.Drawing.ColorTranslator]::FromHtml("#FF6F5E")

function RoundRect([float]$x, [float]$y, [float]$w, [float]$h, [float]$r) {
  $p = New-Object System.Drawing.Drawing2D.GraphicsPath
  $p.AddArc($x, $y, 2 * $r, 2 * $r, 180, 90); $p.AddArc($x + $w - 2 * $r, $y, 2 * $r, 2 * $r, 270, 90)
  $p.AddArc($x + $w - 2 * $r, $y + $h - 2 * $r, 2 * $r, 2 * $r, 0, 90); $p.AddArc($x, $y + $h - 2 * $r, 2 * $r, 2 * $r, 90, 90)
  $p.CloseFigure(); return $p
}

function Compose($src, $dst, $text, [int]$W, [int]$H, [int]$fontPx, [int]$top, [int]$shotTop, [int]$shotH, [int]$radius) {
  $bmp = New-Object System.Drawing.Bitmap $W, $H
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.TextRenderingHint = 'AntiAliasGridFit'
  $g.Clear($bg)
  # Headline, centred, up to two lines.
  $font = New-Object System.Drawing.Font("Inter", $fontPx, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
  $fmt = New-Object System.Drawing.StringFormat; $fmt.Alignment = 'Center'; $fmt.LineAlignment = 'Center'
  $g.DrawString($text, $font, [System.Drawing.Brushes]::White, (New-Object System.Drawing.RectangleF 60, $top, ($W - 120), ($shotTop - $top - 30)), $fmt)
  # Small coral bar under the headline.
  $g.FillRectangle((New-Object System.Drawing.SolidBrush $coral), [int]($W / 2 - 40), ($shotTop - 34), 80, 8)
  $im = [System.Drawing.Image]::FromFile($src)
  $s = $shotH / $im.Height; $sw = [int]($im.Width * $s); $x = [int](($W - $sw) / 2)
  $path = RoundRect $x $shotTop $sw $shotH $radius
  $g.SetClip($path); $g.DrawImage($im, $x, $shotTop, $sw, $shotH); $g.ResetClip()
  $g.DrawPath((New-Object System.Drawing.Pen $edge, 4), $path)
  $im.Dispose()
  $bmp.Save($dst, [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $bmp.Dispose()
}

$demo = Join-Path $here "..\out\demo"
$i = 1
foreach ($c in $caps.phone) {
  Compose (Join-Path $demo $c.file) (Join-Path $out ("handy_{0}.png" -f $i)) $c.$lang 1080 1920 62 70 390 1480 44
  $i++
}
$i = 1
foreach ($c in $caps.tablet) {
  Compose (Join-Path $demo $c.file) (Join-Path $out ("tablet_{0}.png" -f $i)) $c.$lang 1920 1080 58 30 190 850 28
  $i++
}
