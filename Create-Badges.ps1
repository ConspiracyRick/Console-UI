Add-Type -AssemblyName System.Drawing

$BadgesDir = "C:\ConsoleUI\badges"
New-Item -ItemType Directory -Path $BadgesDir -Force | Out-Null

function New-RoundedRectPath([System.Drawing.RectangleF]$Rect, [float]$Radius) {
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = [Math]::Max(2.0, [float]($Radius * 2))
    $path.AddArc($Rect.X, $Rect.Y, $d, $d, 180, 90)
    $path.AddArc($Rect.Right - $d, $Rect.Y, $d, $d, 270, 90)
    $path.AddArc($Rect.Right - $d, $Rect.Bottom - $d, $d, $d, 0, 90)
    $path.AddArc($Rect.X, $Rect.Bottom - $d, $d, $d, 90, 90)
    $path.CloseFigure()
    return $path
}

function Export-PlatformBadge {
    param(
        [string]$FileName,
        [string]$Text,
        [bool]$LightPill = $false
    )

    $scale = 4
    $finalH = 25
    $h = $finalH * $scale

    # Slightly tighter left/right margin with slightly smaller Regular text
    $padX = 16 * $scale

    $pxHeight = if ($Text.Length -ge 6) { 12 * $scale } else { 12 * $scale }
    $font = New-Object System.Drawing.Font("Segoe UI", [float]$pxHeight, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)

    $sf = New-Object System.Drawing.StringFormat
    $sf.Alignment = [System.Drawing.StringAlignment]::Center
    $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
    $sf.FormatFlags = [System.Drawing.StringFormatFlags]::NoWrap

    $measureBmp = New-Object System.Drawing.Bitmap(64, 64)
    $measureG = [System.Drawing.Graphics]::FromImage($measureBmp)
    $measured = $measureG.MeasureString($Text, $font, 4000, $sf)
    $measureG.Dispose()
    $measureBmp.Dispose()

    $measuredW = if ($measured.Width -gt 0) { [double]$measured.Width } else { [double]($Text.Length * 18 * $scale) }
    $w = [Math]::Max(46, [int][Math]::Ceiling($measuredW + ($padX * 2)))
    $finalW = [Math]::Max(24, [int][Math]::Round($w / [double]$scale))

    $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
    $g.Clear([System.Drawing.Color]::Transparent)

    $rect = New-Object System.Drawing.RectangleF(4, 4, ($w - 8), ($h - 8))
    $path = New-RoundedRectPath $rect 18

    if ($LightPill) {
        $bgBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(245, 240, 243, 248))
        $borderPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(255, 255, 255, 255), 3)
        $fgBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 16, 19, 28))
    } else {
        $bgBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(235, 14, 16, 24))
        $borderPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(140, 210, 218, 235), 2.5)
        $fgBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 255, 255, 255))
    }

    $g.FillPath($bgBrush, $path)
    $g.DrawPath($borderPen, $path)
    $g.DrawString($Text, $font, $fgBrush, $rect, $sf)

    $finalBmp = New-Object System.Drawing.Bitmap($finalW, $finalH, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $fg = [System.Drawing.Graphics]::FromImage($finalBmp)
    $fg.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $fg.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $fg.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $fg.Clear([System.Drawing.Color]::Transparent)
    $fg.DrawImage($bmp, 0, 0, $finalW, $finalH)

    $outPath = Join-Path $BadgesDir $FileName
    $finalBmp.Save($outPath, [System.Drawing.Imaging.ImageFormat]::Png)

    $fg.Dispose(); $finalBmp.Dispose()
    $g.Dispose(); $bmp.Dispose()
    $path.Dispose(); $bgBrush.Dispose(); $borderPen.Dispose(); $fgBrush.Dispose(); $font.Dispose(); $sf.Dispose()
}

Export-PlatformBadge -FileName "PS5.png"    -Text "PS5"     -LightPill $true
Export-PlatformBadge -FileName "PS4.png"    -Text "PS4"     -LightPill $false
Export-PlatformBadge -FileName "PS3.png"    -Text "PS3"     -LightPill $false
Export-PlatformBadge -FileName "PSVITA.png" -Text "PS VITA" -LightPill $false
Export-PlatformBadge -FileName "PS2.png"    -Text "PS2"     -LightPill $false
Export-PlatformBadge -FileName "PS1.png"    -Text "PS1"     -LightPill $false
Export-PlatformBadge -FileName "PC.png"     -Text "PC"      -LightPill $false