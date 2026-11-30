# Kopfgrafik für Google Play (1024 x 500): Wortmarke + Satz links, rechts ein
# Tablet mit dem Frame-Bild aus der Vorführung (out/demo/04.png).
param([string]$lang = "de")
Add-Type -AssemblyName System.Drawing
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$tag = @{ de = "Familienfotos teilen.`nAuf jedem Tablet als Bilderrahmen."; en = "Share family photos.`nOn any tablet as a photo frame." }[$lang]
$W = 1024; $H = 500
$bmp = New-Object System.Drawing.Bitmap $W, $H
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.TextRenderingHint = 'AntiAliasGridFit'
$rect = New-Object System.Drawing.Rectangle 0, 0, $W, $H
$grad = New-Object System.Drawing.Drawing2D.LinearGradientBrush $rect, ([System.Drawing.ColorTranslator]::FromHtml("#1A1210")), ([System.Drawing.ColorTranslator]::FromHtml("#5A2A22")), 20
$g.FillRectangle($grad, $rect)
$coral = [System.Drawing.ColorTranslator]::FromHtml("#FF6F5E")
# Wordmark "Smile" with a coral m.
$font = New-Object System.Drawing.Font("Inter", 104, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
$fmt = [System.Drawing.StringFormat]::GenericTypographic
$x = 56; $y = 120
foreach ($part in @(@("S", [System.Drawing.Color]::White), @("m", $coral), @("ile", [System.Drawing.Color]::White))) {
  $g.DrawString($part[0], $font, (New-Object System.Drawing.SolidBrush $part[1]), $x, $y, $fmt)
  $x += $g.MeasureString($part[0], $font, 1000, $fmt).Width
}
$small = New-Object System.Drawing.Font("Inter", 24, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
$g.DrawString($tag, $small, (New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(235, 255, 255, 255))), 60, 268)
# Tablet: dark bezel, screen = the Frame picture.
$tw = 470; $th = 294; $tx = $W - $tw - 40; $ty = [int](($H - $th) / 2)
function RR([float]$x, [float]$y, [float]$w, [float]$h, [float]$r) {
  $p = New-Object System.Drawing.Drawing2D.GraphicsPath
  $p.AddArc($x, $y, 2 * $r, 2 * $r, 180, 90); $p.AddArc($x + $w - 2 * $r, $y, 2 * $r, 2 * $r, 270, 90)
  $p.AddArc($x + $w - 2 * $r, $y + $h - 2 * $r, 2 * $r, 2 * $r, 0, 90); $p.AddArc($x, $y + $h - 2 * $r, 2 * $r, 2 * $r, 90, 90)
  $p.CloseFigure(); return $p
}
$g.FillPath((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(90, 0, 0, 0))), (RR ($tx + 6) ($ty + 10) $tw $th 26))
$g.FillPath((New-Object System.Drawing.SolidBrush ([System.Drawing.ColorTranslator]::FromHtml("#0B0909"))), (RR $tx $ty $tw $th 26))
$b = 14
$im = [System.Drawing.Image]::FromFile((Join-Path $here "..\out\demo\04.png"))
$screen = RR ($tx + $b) ($ty + $b) ($tw - 2 * $b) ($th - 2 * $b) 12
$g.SetClip($screen); $g.DrawImage($im, ($tx + $b), ($ty + $b), ($tw - 2 * $b), ($th - 2 * $b)); $g.ResetClip()
$im.Dispose()
New-Item -ItemType Directory -Force (Join-Path $here "store\$lang") | Out-Null
$bmp.Save((Join-Path $here "store\$lang\kopfgrafik.png"), [System.Drawing.Imaging.ImageFormat]::Png)
