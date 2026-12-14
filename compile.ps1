$ErrorActionPreference = "Stop"

$CppFile = Join-Path $PSScriptRoot "ConsoleUI.cpp"
if (-not (Test-Path $CppFile)) {
    $CppFile = ".\ConsoleUI.cpp"
}
$OutDir  = "C:\ConsoleUI"
$OutExe  = Join-Path $OutDir "ConsoleUI.exe"

if (-not (Test-Path $OutDir)) {
    New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
}

# Try MSVC cl.exe first (load vcvars64.bat if needed)
$clCmd = Get-Command "cl.exe" -ErrorAction SilentlyContinue
if (-not $clCmd) {
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (Test-Path $vswhere) {
        $vsInstall = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null | Select-Object -First 1
        if ($vsInstall) {
            $vcvars = Join-Path $vsInstall "VC\Auxiliary\Build\vcvars64.bat"
            if (Test-Path $vcvars) {
                $envDump = cmd.exe /c "`"$vcvars`" >nul && set"
                foreach ($line in $envDump) {
                    if ($line -match "^([^=]+)=(.*)$") {
                        [System.Environment]::SetEnvironmentVariable($matches[1], $matches[2], "Process")
                    }
                }
                $clCmd = Get-Command "cl.exe" -ErrorAction SilentlyContinue
            }
        }
    }
}

if ($clCmd) {
    Write-Host "Compiling with MSVC (cl.exe)..." -ForegroundColor Cyan
    $objFile = Join-Path $env:TEMP "ConsoleUI.obj"
    & cl.exe /nologo /std:c++17 /O2 /EHsc /Fo"$objFile" "$CppFile" /link /OUT:"$OutExe" user32.lib gdi32.lib gdiplus.lib ole32.lib winmm.lib xinput.lib shell32.lib
    if (Test-Path $objFile) { Remove-Item $objFile -Force -ErrorAction SilentlyContinue }
    if ($LASTEXITCODE -ne 0) { throw "MSVC compilation failed with exit code $LASTEXITCODE." }
} elseif (Get-Command "g++.exe" -ErrorAction SilentlyContinue) {
    Write-Host "Compiling with MinGW-w64 (g++.exe)..." -ForegroundColor Cyan
    & g++.exe -std=c++17 -O2 -mwindows "$CppFile" -o "$OutExe" -lgdiplus -lole32 -lwinmm -lxinput -lshell32 -lgdi32 -luser32
    if ($LASTEXITCODE -ne 0) { throw "g++ compilation failed with exit code $LASTEXITCODE." }
} else {
    throw "Neither MSVC (cl.exe) nor MinGW-w64 (g++.exe) was found in PATH or Visual Studio installation."
}

Write-Host "Built successfully: $OutExe" -ForegroundColor Green
pause