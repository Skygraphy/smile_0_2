param([string]$dir, [string]$out)
Add-Type -AssemblyName System.Drawing
$files = Get-ChildItem $dir -Filter *.jpg | Sort-Object Name
$cw = 300; $chh = 220; $cols = 6
$rows = [Math]::Ceiling($files.Count / $cols)
$bmp = New-Object System.Drawing.Bitmap ($cw * $cols), ($chh * $rows)
$g = [System.Drawing.Graphics]::FromImage($bmp); $g.Clear([System.Drawing.Color]::White)
$font = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Bold)
$k = 0
foreach ($f in $files) {
  $x = ($k % $cols) * $cw; $y = [Math]::Floor($k / $cols) * $chh
  try { $im = [System.Drawing.Image]::FromFile($f.FullName)
    $s = [Math]::Min(($cw - 6) / $im.Width, ($chh - 26) / $im.Height)
    $g.DrawImage($im, ($x + 3), ($y + 22), [int]($im.Width * $s), [int]($im.Height * $s))
    $lbl = "$($f.BaseName) $($im.Width)x$($im.Height)"; $im.Dispose() } catch { $lbl = "$($f.BaseName) KAPUTT" }
  $g.DrawString($lbl, $font, [System.Drawing.Brushes]::Black, ($x + 3), ($y + 2))
  $k++
}
$bmp.Save($out, [System.Drawing.Imaging.ImageFormat]::Png)
