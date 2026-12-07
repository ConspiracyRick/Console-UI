Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# --- DUALSENSE (WINMM) + XINPUT CONTROLLER + WINDOW FOCUS HELPERS ---
Add-Type @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public class SteamPopupHelper {
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

    [DllImport("user32.dll")]
    public static extern bool IsWindowVisible(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

    public static void HideSteamPopups(uint[] steamPids) {
        HashSet<uint> pidSet = new HashSet<uint>(steamPids);
        EnumWindows((hWnd, lParam) => {
            if (!IsWindowVisible(hWnd)) return true;
            uint pid;
            GetWindowThreadProcessId(hWnd, out pid);
            if (pidSet.Contains(pid)) {
                ShowWindow(hWnd, 0); // SW_HIDE
            }
            return true;
        }, IntPtr.Zero);
    }
}

public class ControllerInput {
    [StructLayout(LayoutKind.Sequential)]
    public struct XINPUT_GAMEPAD {
        public ushort wButtons;
        public byte bLeftTrigger;
        public byte bRightTrigger;
        public short sThumbLX;
        public short sThumbLY;
        public short sThumbRX;
        public short sThumbRY;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct XINPUT_STATE {
        public uint dwPacketNumber;
        public XINPUT_GAMEPAD Gamepad;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct JOYINFOEX {
        public uint dwSize;
        public uint dwFlags;
        public uint dwXpos;
        public uint dwYpos;
        public uint dwZpos;
        public uint dwRpos;
        public uint dwUpos;
        public uint dwVpos;
        public uint dwButtons;
        public uint dwButtonNumber;
        public uint dwPOV;
        public uint dwReserved1;
        public uint dwReserved2;
    }

    [DllImport("xinput1_4.dll", EntryPoint = "XInputGetState")]
    public static extern uint GetState14(uint dwUserIndex, ref XINPUT_STATE pState);

    [DllImport("winmm.dll", EntryPoint = "joyGetPosEx")]
    public static extern uint JoyGetPosEx(uint uJoyID, ref JOYINFOEX pji);

    // Undocumented XInputGetStateEx (ordinal 100) exposes the Guide button (0x0400)
    [DllImport("xinput1_4.dll", EntryPoint = "#100")]
    public static extern uint GetStateEx(uint dwUserIndex, ref XINPUT_STATE pState);

    // PS button: winmm button 13 (0x1000) on DualSense/DS4, or XInput Guide
    public static bool PollGuide() {
        JOYINFOEX joy = new JOYINFOEX();
        joy.dwSize = (uint)Marshal.SizeOf(typeof(JOYINFOEX));
        joy.dwFlags = 0x000000FF;
        if (JoyGetPosEx(0, ref joy) == 0) {
            if ((joy.dwButtons & 0x1000) != 0) return true;
        }
        try {
            XINPUT_STATE xs = new XINPUT_STATE();
            if (GetStateEx(0, ref xs) == 0 && (xs.Gamepad.wButtons & 0x0400) != 0) return true;
        } catch {}
        return false;
    }

    // Circle (winmm button 3) or B (XInput)
    public static bool PollBack() {
        JOYINFOEX joy = new JOYINFOEX();
        joy.dwSize = (uint)Marshal.SizeOf(typeof(JOYINFOEX));
        joy.dwFlags = 0x000000FF;
        if (JoyGetPosEx(0, ref joy) == 0) {
            if ((joy.dwButtons & 0x0004) != 0) return true;
        }
        try {
            XINPUT_STATE xs = new XINPUT_STATE();
            if (GetState14(0, ref xs) == 0 && (xs.Gamepad.wButtons & 0x2000) != 0) return true;
        } catch {}
        return false;
    }

    // 0=None, 1=Left, 2=Right, 3=Up, 4=Down, 5=Confirm(X/A), 6=PrevTab(L1/LB), 7=NextTab(R1/RB)
    public static int PollAction() {
        JOYINFOEX joy = new JOYINFOEX();
        joy.dwSize = (uint)Marshal.SizeOf(typeof(JOYINFOEX));
        joy.dwFlags = 0x000000FF;
        if (JoyGetPosEx(0, ref joy) == 0) {
            if (joy.dwPOV != 65535) {
                if (joy.dwPOV >= 31500 || joy.dwPOV <= 4500) return 3;
                if (joy.dwPOV > 4500 && joy.dwPOV < 13500) return 2;
                if (joy.dwPOV >= 13500 && joy.dwPOV <= 22500) return 4;
                if (joy.dwPOV > 22500 && joy.dwPOV < 31500) return 1;
            }
            if (joy.dwXpos < 14000) return 1;
            if (joy.dwXpos > 51500) return 2;
            if (joy.dwYpos < 14000) return 3;
            if (joy.dwYpos > 51500) return 4;

            if ((joy.dwButtons & 0x0002) != 0 || (joy.dwButtons & 0x0001) != 0) return 5;
            if ((joy.dwButtons & 0x0010) != 0) return 6;
            if ((joy.dwButtons & 0x0020) != 0) return 7;
        }

        XINPUT_STATE xstate = new XINPUT_STATE();
        try {
            if (GetState14(0, ref xstate) == 0) {
                var p = xstate.Gamepad;
                if ((p.wButtons & 0x0004) != 0 || p.sThumbLX < -16000) return 1;
                if ((p.wButtons & 0x0008) != 0 || p.sThumbLX > 16000) return 2;
                if ((p.wButtons & 0x0001) != 0 || p.sThumbLY > 16000) return 3;
                if ((p.wButtons & 0x0002) != 0 || p.sThumbLY < -16000) return 4;
                if ((p.wButtons & 0x1000) != 0) return 5;
                if ((p.wButtons & 0x0100) != 0) return 6;
                if ((p.wButtons & 0x0200) != 0) return 7;
            }
        } catch {}

        return 0;
    }
}

public class WindowHelper {
    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
}

public class GameFocusHelper {
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

    [DllImport("user32.dll")]
    public static extern bool IsWindowVisible(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr hWnd, uint uCmd);
    [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr hWnd, int nIndex);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);
    [DllImport("user32.dll")] public static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);
    [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();

    public static uint GetForegroundPid() {
        IntPtr fg = GetForegroundWindow();
        if (fg == IntPtr.Zero) return 0;
        uint p;
        GetWindowThreadProcessId(fg, out p);
        return p;
    }

    // Largest visible, unowned, non-toolwindow top-level window for the PID
    public static IntPtr GetBestWindowForPid(uint pid) {
        IntPtr best = IntPtr.Zero;
        long bestArea = 0;
        EnumWindows((hWnd, lParam) => {
            if (!IsWindowVisible(hWnd)) return true;
            uint winPid;
            GetWindowThreadProcessId(hWnd, out winPid);
            if (winPid != pid) return true;
            if (GetWindow(hWnd, 4) != IntPtr.Zero) return true;              // GW_OWNER
            if ((GetWindowLong(hWnd, -20) & 0x80) != 0) return true;         // WS_EX_TOOLWINDOW
            RECT r;
            if (!GetWindowRect(hWnd, out r)) return true;
            long area = (long)(r.Right - r.Left) * (long)(r.Bottom - r.Top);
            if (area > 40000 && area > bestArea) { bestArea = area; best = hWnd; }
            return true;
        }, IntPtr.Zero);
        return best;
    }

    public static void ForceForeground(IntPtr hWnd) {
        if (hWnd == IntPtr.Zero) return;
        if (IsIconic(hWnd)) ShowWindow(hWnd, 9); // SW_RESTORE

        uint dummy;
        IntPtr fg = GetForegroundWindow();
        uint fgThread = (fg != IntPtr.Zero) ? GetWindowThreadProcessId(fg, out dummy) : 0u;
        uint targetThread = GetWindowThreadProcessId(hWnd, out dummy);
        uint thisThread = GetCurrentThreadId();

        // Tap ALT to release the foreground lock
        keybd_event(0x12, 0, 0, UIntPtr.Zero);
        keybd_event(0x12, 0, 2, UIntPtr.Zero);

        bool a1 = false, a2 = false;
        if (fgThread != 0 && fgThread != thisThread) a1 = AttachThreadInput(thisThread, fgThread, true);
        if (targetThread != thisThread && targetThread != fgThread) a2 = AttachThreadInput(thisThread, targetThread, true);

        BringWindowToTop(hWnd);
        ShowWindow(hWnd, 5); // SW_SHOW
        SetForegroundWindow(hWnd);

        if (a1) AttachThreadInput(thisThread, fgThread, false);
        if (a2) AttachThreadInput(thisThread, targetThread, false);
    }

    private static readonly IntPtr HWND_BOTTOM = new IntPtr(1);
    private const uint SWP_NOMOVE = 0x0002;
    private const uint SWP_NOSIZE = 0x0001;
    private const uint SWP_NOACTIVATE = 0x0010;

    public static void SendToBackground(IntPtr hWnd) {
        if (hWnd != IntPtr.Zero) {
            SetWindowPos(hWnd, HWND_BOTTOM, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
            ShowWindow(hWnd, 0); // SW_HIDE
        }
    }

    public static IntPtr GetVisibleWindowForPid(uint pid) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((hWnd, lParam) => {
            if (!IsWindowVisible(hWnd)) return true;
            uint winPid;
            GetWindowThreadProcessId(hWnd, out winPid);
            if (winPid == pid) {
                found = hWnd;
                return false;
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }
}
"@

function Hide-SteamWindows {
    $steamPids = @(Get-Process -Name "steam", "steamwebhelper" -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id)
    if ($steamPids.Count -gt 0) {
        [SteamPopupHelper]::HideSteamPopups([uint32[]]$steamPids)
    }
}

$BaseDir      = "C:\ConsoleUI"
$BadgesDir    = "$BaseDir\badges"
$GamesJson    = "$BaseDir\games.json"
$LaunchLog    = "$BaseDir\launch.log"
$KillExplorer = $true

$BloatProcesses = @(
    "OneDrive", "Teams", "ms-teams", "Widgets", "WidgetService", "GameBarFTWE"
)

if ($KillExplorer) {
    Get-Process -Name "explorer" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
}

if (Test-Path $GamesJson) {
    $AllGames = Get-Content $GamesJson -Raw -Encoding UTF8 | ConvertFrom-Json
} else {
    $AllGames = @([PSCustomObject]@{ title = "Add games to C:\ConsoleUI\games.json"; platform = "PS5"; cover = ""; exe = ""; args = "" })
}
if ($AllGames -isnot [System.Array]) { $AllGames = @($AllGames) }

$Tabs = @("Your Collection", "PS5", "PS4", "PS3", "PS2", "PS1", "PC")
$script:CurrentTabIndex = 0
$script:FilteredGames   = @($AllGames)
$script:SelectedIndex   = 0
$script:FocusOnExit     = $false
$script:GameInSession   = $false
$script:Tiles           = @()
$script:TabLabels       = @()
$script:ColumnsPerRow   = 5

# Pause menu state
$script:GuideWasDown = $false
$script:MenuIndex    = 0
$script:MenuResult   = $null
$script:MenuLabels   = @()

function Load-ImageNoLock([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path) -or (-not (Test-Path $Path))) { return $null }
    try {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
        if ($null -eq $bytes -or $bytes.Length -lt 8) { return $null }
        $ms = New-Object System.IO.MemoryStream(,$bytes)
        return [System.Drawing.Image]::FromStream($ms, $true, $true)
    } catch {
        return $null
    }
}

function Get-PlatformBadgeImage([string]$Platform) {
    if ([string]::IsNullOrWhiteSpace($Platform)) { return $null }
    $platUpper = $Platform.Trim().ToUpper()
    if ($platUpper -eq "PSONE" -or $platUpper -eq "PS ONE") { $platUpper = "PS1" }

    foreach ($ext in @(".png", ".jpg", ".jpeg", ".bmp")) {
        $candidate = Join-Path $BadgesDir ($platUpper + $ext)
        if (Test-Path $candidate) {
            $img = Load-ImageNoLock $candidate
            if ($null -ne $img) { return $img }
        }
    }
    return $null
}

function Ensure-SteamSilent {
    if (-not (Get-Process -Name "steam" -ErrorAction SilentlyContinue)) {
        $steamReg = Get-ItemProperty -Path "HKLM:\SOFTWARE\WOW6432Node\Valve\Steam" -ErrorAction SilentlyContinue
        if (-not $steamReg -or [string]::IsNullOrWhiteSpace($steamReg.InstallPath)) {
            $steamReg = Get-ItemProperty -Path "HKCU:\SOFTWARE\Valve\Steam" -ErrorAction SilentlyContinue
        }
        $steamRoot = if ($steamReg.PSObject.Properties["InstallPath"]) { $steamReg.InstallPath } elseif ($steamReg.PSObject.Properties["SteamPath"]) { $steamReg.SteamPath } else { $null }
        if (-not [string]::IsNullOrWhiteSpace($steamRoot)) {
            $steamPath = Join-Path $steamRoot "steam.exe"
            if (Test-Path $steamPath) {
                Start-Process -FilePath $steamPath -ArgumentList "-silent" -WindowStyle Hidden
                for ($i = 0; $i -lt 20; $i++) {
                    Start-Sleep -Milliseconds 500
                    Hide-SteamWindows
                    if (Get-Process -Name "steam" -ErrorAction SilentlyContinue) {
                        Start-Sleep -Seconds 2
                        Hide-SteamWindows
                        break
                    }
                }
            }
        }
    } else {
        Hide-SteamWindows
    }
}

$form = New-Object System.Windows.Forms.Form
$form.Text = "PS5 Game Library"
$form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
$form.WindowState = [System.Windows.Forms.FormWindowState]::Maximized
$form.BackColor = [System.Drawing.Color]::FromArgb(8, 10, 18)
$form.TopMost = $true
$form.KeyPreview = $true

# Top Header Bar
$headerTitle = New-Object System.Windows.Forms.Label
$headerTitle.Text = "Game Library"
$headerTitle.ForeColor = [System.Drawing.Color]::White
$headerTitle.Font = New-Object System.Drawing.Font("Segoe UI", 24, [System.Drawing.FontStyle]::Bold)
$headerTitle.AutoSize = $true
$headerTitle.Location = New-Object System.Drawing.Point(55, 26)
$form.Controls.Add($headerTitle)

$clockLabel = New-Object System.Windows.Forms.Label
$clockLabel.Text = (Get-Date -Format "h:mm tt")
$clockLabel.ForeColor = [System.Drawing.Color]::FromArgb(215, 220, 235)
$clockLabel.Font = New-Object System.Drawing.Font("Segoe UI", 15, [System.Drawing.FontStyle]::Regular)
$clockLabel.AutoSize = $true
$form.Controls.Add($clockLabel)

$desktopBtn = New-Object System.Windows.Forms.Button
$desktopBtn.Text = "Exit"
$desktopBtn.Size = New-Object System.Drawing.Size(88, 38)
$desktopBtn.BackColor = [System.Drawing.Color]::FromArgb(24, 28, 44)
$desktopBtn.ForeColor = [System.Drawing.Color]::FromArgb(205, 215, 235)
$desktopBtn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$desktopBtn.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(70, 82, 115)
$desktopBtn.FlatAppearance.BorderSize = 1
$desktopBtn.Font = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Bold)
$desktopBtn.Add_MouseEnter({
    $script:FocusOnExit = $true
    Update-GridSelection
})
$desktopBtn.Add_MouseLeave({
    $script:FocusOnExit = $false
    Update-GridSelection
})
$desktopBtn.Add_Click({
    if (-not (Get-Process -Name "explorer" -ErrorAction SilentlyContinue)) {
        Start-Process "explorer.exe"
    }
    $form.Close()
})
$form.Controls.Add($desktopBtn)

# Filter Tabs Row
$tabPanel = New-Object System.Windows.Forms.FlowLayoutPanel
$tabPanel.Location = New-Object System.Drawing.Point(55, 78)
$tabPanel.Size = New-Object System.Drawing.Size(1200, 42)
$tabPanel.BackColor = [System.Drawing.Color]::Transparent
$tabPanel.WrapContents = $false
$form.Controls.Add($tabPanel)

# Square Edge-to-Edge Tile Grid
$gridPanel = New-Object System.Windows.Forms.FlowLayoutPanel
$gridPanel.Location = New-Object System.Drawing.Point(55, 130)
$gridPanel.BackColor = [System.Drawing.Color]::Transparent
$gridPanel.WrapContents = $true
$gridPanel.AutoScroll = $true
$form.Controls.Add($gridPanel)

function Get-SteamRootPath {
    $reg = Get-ItemProperty -Path "HKLM:\SOFTWARE\WOW6432Node\Valve\Steam" -ErrorAction SilentlyContinue
    if (-not $reg -or [string]::IsNullOrWhiteSpace($reg.InstallPath)) {
        $reg = Get-ItemProperty -Path "HKCU:\SOFTWARE\Valve\Steam" -ErrorAction SilentlyContinue
    }
    if ($reg -and $reg.PSObject.Properties["InstallPath"] -and -not [string]::IsNullOrWhiteSpace($reg.InstallPath)) {
        return $reg.InstallPath
    }
    if ($reg -and $reg.PSObject.Properties["SteamPath"] -and -not [string]::IsNullOrWhiteSpace($reg.SteamPath)) {
        return $reg.SteamPath
    }
    return $null
}

function Get-SteamLibraryFolders([string]$SteamRoot) {
    $folders = @()
    if ([string]::IsNullOrWhiteSpace($SteamRoot)) { return $folders }
    $defaultApps = Join-Path $SteamRoot "steamapps"
    if (Test-Path $defaultApps) { $folders += $defaultApps }

    $vdfPath = Join-Path $defaultApps "libraryfolders.vdf"
    if (Test-Path $vdfPath) {
        $lines = Get-Content $vdfPath -ErrorAction SilentlyContinue
        foreach ($line in $lines) {
            if ($line -match '^\s*"path"\s+"(.+?)"\s*$') {
                $p = ($matches[1] -replace '\\\\', '\')
                $appsDir = Join-Path $p "steamapps"
                if ((Test-Path $appsDir) -and ($folders -notcontains $appsDir)) {
                    $folders += $appsDir
                }
            }
        }
    }
    return $folders
}

function Get-SteamInstallDir([string]$AppId) {
    if ([string]::IsNullOrWhiteSpace($AppId)) { return $null }
    $steamRoot = Get-SteamRootPath
    foreach ($lib in (Get-SteamLibraryFolders $steamRoot)) {
        $manifest = Join-Path $lib ("appmanifest_{0}.acf" -f $AppId)
        if (Test-Path $manifest) {
            $raw = Get-Content $manifest -Raw -ErrorAction SilentlyContinue
            if ($raw -match '"installdir"\s+"([^"]+)"') {
                return (Join-Path (Join-Path $lib "common") $matches[1])
            }
        }
    }
    return $null
}

function Get-GameInstallState($Game) {
    if ($null -eq $Game -or [string]::IsNullOrWhiteSpace($Game.exe)) {
        return [PSCustomObject]@{ Installed = $false; StatusText = "Not Installed" }
    }

    if ($Game.exe -match "^steam://(?:rungameid|launch)/(\d+)") {
        $appId = $matches[1]
        $steamRoot = Get-SteamRootPath
        $libs = Get-SteamLibraryFolders $steamRoot

        foreach ($lib in $libs) {
            $manifest = Join-Path $lib ("appmanifest_{0}.acf" -f $appId)
            if (Test-Path $manifest) {
                $raw = Get-Content $manifest -Raw -ErrorAction SilentlyContinue
                $stateFlags = 0
                if ($raw -match '"StateFlags"\s+"(\d+)"') {
                    $stateFlags = [int]$matches[1]
                }
                # 4 = StateFullyInstalled; flags with 2/1024 typically indicate queued/downloading/updating
                if (($stateFlags -band 4) -eq 4 -and (($stateFlags -band 1026) -eq 0)) {
                    return [PSCustomObject]@{ Installed = $true; StatusText = "Installed" }
                } elseif (($stateFlags -band 1024) -ne 0) {
                    return [PSCustomObject]@{ Installed = $false; StatusText = "Update Required" }
                } else {
                    return [PSCustomObject]@{ Installed = $false; StatusText = "Downloading..." }
                }
            }
        }
        return [PSCustomObject]@{ Installed = $false; StatusText = "Not Installed" }
    }

    if (Test-Path $Game.exe) {
        return [PSCustomObject]@{ Installed = $true; StatusText = "Installed" }
    }

    return [PSCustomObject]@{ Installed = $false; StatusText = "Not Installed" }
}

function Layout-ShellHeader {
    $w = [Math]::Max(640, $form.ClientSize.Width)
    $h = [Math]::Max(480, $form.ClientSize.Height)
    $marginX = [Math]::Max(24, [int][Math]::Round($w * 0.028))
    $topY = [Math]::Max(18, [int][Math]::Round($h * 0.024))

    $headerTitle.Location = New-Object System.Drawing.Point($marginX, $topY)
    $desktopBtn.Location = New-Object System.Drawing.Point(($w - $marginX - $desktopBtn.Width), ($topY + 2))

    $clockX = $desktopBtn.Location.X - $clockLabel.Width - 20
    $clockY = $desktopBtn.Location.Y + [int][Math]::Round(($desktopBtn.Height - $clockLabel.Height) / 2)
    $clockLabel.Location = New-Object System.Drawing.Point([Math]::Max($headerTitle.Right + 20, $clockX), [Math]::Max(0, $clockY))

    $tabY = $headerTitle.Bottom + 12
    $tabPanel.Location = New-Object System.Drawing.Point($marginX, $tabY)
    $tabPanel.Size = New-Object System.Drawing.Size(($w - ($marginX * 2)), 44)

    $gridY = $tabPanel.Bottom + 12
    $gridPanel.Location = New-Object System.Drawing.Point($marginX, $gridY)
    $gridPanel.Size = New-Object System.Drawing.Size(($w - ($marginX * 2)), [Math]::Max(180, ($h - $gridY - $topY)))
}

function Get-ActiveGameWindow([string]$ProcessNameWithoutExt) {
    if ([string]::IsNullOrWhiteSpace($ProcessNameWithoutExt)) { return $null }

    $procs = Get-Process -Name $ProcessNameWithoutExt -ErrorAction SilentlyContinue
    foreach ($p in $procs) {
        $hwnd = [GameFocusHelper]::GetBestWindowForPid([uint32]$p.Id)
        if ($hwnd -ne [IntPtr]::Zero) {
            return [PSCustomObject]@{
                Process = $p
                Hwnd    = $hwnd
            }
        }
    }
    return $null
}

function Focus-GameWindow([IntPtr]$Hwnd) {
    if ($Hwnd -ne [IntPtr]::Zero) {
        [GameFocusHelper]::ForceForeground($Hwnd)
    }
}

# Process name to watch: explicit "processName" in games.json wins; otherwise derive it
function Get-GameTargetName($Game) {
    $procProp = $Game.PSObject.Properties["processName"]
    if ($procProp -and -not [string]::IsNullOrWhiteSpace([string]$procProp.Value)) {
        return [System.IO.Path]::GetFileNameWithoutExtension([string]$procProp.Value)
    }
    if ($Game.exe -notmatch "^steam://") {
        # Wrapper launchers (Sandboxie Start.exe etc.): first quoted .exe in args is the real program
        if (-not [string]::IsNullOrWhiteSpace([string]$Game.args) -and ([string]$Game.args) -match '"([^"]+\.exe)"') {
            return [System.IO.Path]::GetFileNameWithoutExtension($matches[1])
        }
        $exeName = [System.IO.Path]::GetFileNameWithoutExtension([string]$Game.exe)
        if ($exeName -ine "Start") { return $exeName }
    }
    return $null
}

# Working directory for the launched program: optional "workingDir" in games.json,
# otherwise the folder of the real emulator exe
function Get-GameWorkingDir($Game) {
    $wdProp = $Game.PSObject.Properties["workingDir"]
    if ($wdProp -and -not [string]::IsNullOrWhiteSpace([string]$wdProp.Value)) {
        return [string]$wdProp.Value
    }
    $real = [string]$Game.exe
    if (([System.IO.Path]::GetFileNameWithoutExtension($real) -ieq "Start") -and ([string]$Game.args -match '"([^"]+\.exe)"')) {
        $real = $matches[1]
    }
    $dir = $null
    try { $dir = [System.IO.Path]::GetDirectoryName($real) } catch {}
    if (-not [string]::IsNullOrWhiteSpace($dir) -and (Test-Path $dir)) { return $dir }
    return $null
}

function Test-IsElevated {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        return ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Write-LaunchLog([string]$Message) {
    try {
        $line = "{0}  {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Message
        Add-Content -Path $LaunchLog -Value $line -Encoding UTF8
    } catch {}
}

function Get-GameProcessesByDir([string]$Dir) {
    $result = @()
    if ([string]::IsNullOrWhiteSpace($Dir)) { return $result }
    $prefix = $Dir.TrimEnd('\') + '\'
    foreach ($p in (Get-Process -ErrorAction SilentlyContinue)) {
        $path = $null
        try { $path = $p.Path } catch {}
        if (-not [string]::IsNullOrWhiteSpace($path) -and $path.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
            $result += $p
        }
    }
    return $result
}

# $Target = object with .Name (process name, optional) and .Dir (install folder, optional)
function Find-GameWindow($Target) {
    if ($null -eq $Target) { return $null }
    if (-not [string]::IsNullOrWhiteSpace($Target.Name)) {
        $w = Get-ActiveGameWindow -ProcessNameWithoutExt $Target.Name
        if ($null -ne $w) { return $w }
    }
    foreach ($p in (Get-GameProcessesByDir $Target.Dir)) {
        $hwnd = [GameFocusHelper]::GetBestWindowForPid([uint32]$p.Id)
        if ($hwnd -ne [IntPtr]::Zero) {
            return [PSCustomObject]@{ Process = $p; Hwnd = $hwnd }
        }
    }
    return $null
}

function Test-GameRunning($Target) {
    if ($null -eq $Target) { return $false }
    if (-not [string]::IsNullOrWhiteSpace($Target.Name)) {
        if (@(Get-Process -Name $Target.Name -ErrorAction SilentlyContinue).Count -gt 0) { return $true }
    }
    if (@(Get-GameProcessesByDir $Target.Dir).Count -gt 0) { return $true }
    return $false
}

# ---------------- PS BUTTON PAUSE MENU ----------------

function Test-GuidePressed {
    $down = [ControllerInput]::PollGuide()
    $pressed = $down -and (-not $script:GuideWasDown)
    $script:GuideWasDown = $down
    return $pressed
}

function Update-PauseMenuSelection {
    for ($i = 0; $i -lt $script:MenuLabels.Count; $i++) {
        $lbl = $script:MenuLabels[$i]
        if ($i -eq $script:MenuIndex) {
            $lbl.BackColor = [System.Drawing.Color]::White
            $lbl.ForeColor = [System.Drawing.Color]::FromArgb(10, 12, 18)
        } else {
            $lbl.BackColor = [System.Drawing.Color]::FromArgb(32, 40, 64)
            $lbl.ForeColor = [System.Drawing.Color]::FromArgb(205, 215, 235)
        }
    }
}

# Returns "resume" or "exit"
function Show-PauseMenu([string]$GameTitle) {
    $script:MenuIndex  = 0
    $script:MenuResult = $null
    $script:MenuLabels = @()
    $itemText = @("Resume Game", "Exit Game")

    $menu = New-Object System.Windows.Forms.Form
    $menu.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
    $menu.StartPosition   = [System.Windows.Forms.FormStartPosition]::Manual
    $menu.ShowInTaskbar   = $false
    $menu.TopMost         = $true
    $menu.KeyPreview      = $true
    $menu.BackColor       = [System.Drawing.Color]::FromArgb(20, 24, 38)
    $menu.Size            = New-Object System.Drawing.Size(480, 240)
    $scr = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $menu.Location = New-Object System.Drawing.Point(($scr.X + [int](($scr.Width - 480) / 2)), ($scr.Y + [int](($scr.Height - 240) / 2)))

    $titleLbl = New-Object System.Windows.Forms.Label
    $titleLbl.Text = $GameTitle
    $titleLbl.ForeColor = [System.Drawing.Color]::White
    $titleLbl.Font = New-Object System.Drawing.Font("Segoe UI", 16, [System.Drawing.FontStyle]::Bold)
    $titleLbl.AutoSize = $false
    $titleLbl.AutoEllipsis = $true
    $titleLbl.Size = New-Object System.Drawing.Size(424, 36)
    $titleLbl.Location = New-Object System.Drawing.Point(28, 22)
    $menu.Controls.Add($titleLbl)

    for ($i = 0; $i -lt $itemText.Count; $i++) {
        $lbl = New-Object System.Windows.Forms.Label
        $lbl.Text = $itemText[$i]
        $lbl.Tag = $i
        $lbl.AutoSize = $false
        $lbl.Size = New-Object System.Drawing.Size(424, 56)
        $lbl.Location = New-Object System.Drawing.Point(28, (82 + ($i * 64)))
        $lbl.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
        $lbl.Padding = New-Object System.Windows.Forms.Padding(18, 0, 0, 0)
        $lbl.Font = New-Object System.Drawing.Font("Segoe UI", 15, [System.Drawing.FontStyle]::Bold)
        $lbl.Add_Click({
            param($s, $e)
            $script:MenuIndex = [int]$s.Tag
            $script:MenuResult = if ($script:MenuIndex -eq 1) { "exit" } else { "resume" }
        })
        $lbl.Add_MouseEnter({
            param($s, $e)
            $script:MenuIndex = [int]$s.Tag
            Update-PauseMenuSelection
        })
        $menu.Controls.Add($lbl)
        $script:MenuLabels += $lbl
    }
    Update-PauseMenuSelection

    $menu.Add_KeyDown({
        param($s, $e)
        switch ($e.KeyCode) {
            ([System.Windows.Forms.Keys]::Up)     { $script:MenuIndex = 0; Update-PauseMenuSelection }
            ([System.Windows.Forms.Keys]::Down)   { $script:MenuIndex = 1; Update-PauseMenuSelection }
            ([System.Windows.Forms.Keys]::Enter)  { $script:MenuResult = if ($script:MenuIndex -eq 1) { "exit" } else { "resume" } }
            ([System.Windows.Forms.Keys]::Escape) { $script:MenuResult = "resume" }
        }
    })

    $menu.Show()
    [GameFocusHelper]::ForceForeground($menu.Handle)
    $menu.Activate()

    # The press that opened the menu may still be held; don't let it close the menu instantly
    $guideDown = $true
    $lastNav = [DateTime]::MinValue
    while ($null -eq $script:MenuResult -and (-not $menu.IsDisposed) -and $menu.Visible) {
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 30

        $g = [ControllerInput]::PollGuide()
        if ($g -and (-not $guideDown)) { $script:MenuResult = "resume" }
        $guideDown = $g

        if (([DateTime]::Now - $lastNav).TotalMilliseconds -gt 190) {
            $act = [ControllerInput]::PollAction()
            if ($act -eq 3) {
                $lastNav = [DateTime]::Now
                $script:MenuIndex = [Math]::Max(0, $script:MenuIndex - 1)
                Update-PauseMenuSelection
            } elseif ($act -eq 4) {
                $lastNav = [DateTime]::Now
                $script:MenuIndex = [Math]::Min(1, $script:MenuIndex + 1)
                Update-PauseMenuSelection
            } elseif ($act -eq 5) {
                $lastNav = [DateTime]::Now
                $script:MenuResult = if ($script:MenuIndex -eq 1) { "exit" } else { "resume" }
            } elseif ([ControllerInput]::PollBack()) {
                $script:MenuResult = "resume"
            }
        }
    }

    $result = $script:MenuResult
    if (-not $menu.IsDisposed) { $menu.Close(); $menu.Dispose() }
    return $result
}

function Stop-GameProcesses($Target, $LaunchedProc) {
    $procs = @()
    if ($null -ne $Target) {
        if (-not [string]::IsNullOrWhiteSpace($Target.Name)) {
            $procs += @(Get-Process -Name $Target.Name -ErrorAction SilentlyContinue)
        }
        if (-not [string]::IsNullOrWhiteSpace($Target.Dir)) {
            $procs += @(Get-GameProcessesByDir $Target.Dir)
        }
    }
    if ($null -ne $LaunchedProc) {
        try { if (-not $LaunchedProc.HasExited) { $procs += $LaunchedProc } } catch {}
    }

    # Ask nicely first, then force-kill whatever is left after 3 seconds
    foreach ($p in $procs) { try { [void]$p.CloseMainWindow() } catch {} }
    $deadline = [DateTime]::Now.AddSeconds(3)
    while ([DateTime]::Now -lt $deadline) {
        $alive = @($procs | Where-Object { try { -not $_.HasExited } catch { $false } })
        if ($alive.Count -eq 0) { break }
        Start-Sleep -Milliseconds 200
    }
    foreach ($p in $procs) { try { if (-not $p.HasExited) { $p.Kill() } } catch {} }
}

# Replaces a 1-second sleep: waits ~1s in 50 ms steps so the PS button feels instant.
# Returns $true when the player chose "Exit Game" (game processes already stopped).
function Wait-WithPauseMenu([string]$Title, $Target, $LaunchedProc) {
    if (-not $script:GameInSession) { return $false }

    $gameAlive = (Test-GameRunning $Target) -or ($null -ne $LaunchedProc -and (-not $LaunchedProc.HasExited))
    if (-not $gameAlive) { return $false }

    for ($k = 0; $k -lt 20; $k++) {
        Start-Sleep -Milliseconds 50
        if (Test-GuidePressed) {
            $choice = Show-PauseMenu $Title
            $script:GuideWasDown = [ControllerInput]::PollGuide()
            if ($choice -eq "exit") {
                Stop-GameProcesses $Target $LaunchedProc
                return $true
            }
            $w = Find-GameWindow $Target
            if ($null -ne $w) { Focus-GameWindow -Hwnd $w.Hwnd }
        }
    }
    return $false
}

# ------------------------------------------------------

function Hide-ShellToBackground {
    $form.TopMost = $false
    [GameFocusHelper]::SendToBackground($form.Handle)
    if ($form.Visible) {
        $form.Hide()
    }
}

function Restore-ShellToForeground {
    if ($KillExplorer) {
        Get-Process -Name "explorer" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }
    $form.Show()
    $form.WindowState = [System.Windows.Forms.FormWindowState]::Maximized
    $form.TopMost = $true
    $form.Activate()
    Build-LibraryGrid
}

function Launch-SelectedGame {
    if ($script:FilteredGames.Count -eq 0) { return }
    $game = $script:FilteredGames[$script:SelectedIndex]
    if ([string]::IsNullOrWhiteSpace($game.exe)) { return }

    $targetName = Get-GameTargetName $game
    $workDir = Get-GameWorkingDir $game
    $installState = Get-GameInstallState $game

    Write-LaunchLog ("LAUNCH '{0}' | exe={1} | args={2} | workDir={3} | user={4} | profile={5} | docs={6} | elevated={7} | shellCwd={8}" -f $game.title, $game.exe, $game.args, $workDir, [Environment]::UserName, $env:USERPROFILE, [Environment]::GetFolderPath("MyDocuments"), (Test-IsElevated), (Get-Location).Path)

    try {
        if ($game.exe -match "^steam://") {
            $appId = $null
            if ($game.exe -match "^steam://(?:rungameid|launch)/(\d+)") { $appId = $matches[1] }

            Ensure-SteamSilent
            Hide-SteamWindows
            Start-Process -FilePath $game.exe

            if (-not $installState.Installed) {
                # Game wasn't installed yet: keep list visible while Steam begins download/install
                for ($d = 0; $d -lt 12; $d++) {
                    Hide-SteamWindows
                    Start-Sleep -Milliseconds 500
                    $check = Get-GameInstallState $game
                    if ($check.Installed) { break }
                }
                Build-LibraryGrid
                return
            }

            $installDir = Get-SteamInstallDir $appId
            $target = $null
            if ($targetName -or $installDir) {
                $target = [PSCustomObject]@{ Name = $targetName; Dir = $installDir }
            }

            if ($null -ne $target) {
                $gameWin = $null
                $waitedMs = 0
                $maxWaitMs = 45000

                while ($waitedMs -lt $maxWaitMs) {
                    Hide-SteamWindows
                    $gameWin = Find-GameWindow $target
                    if ($null -ne $gameWin) { break }
                    Start-Sleep -Milliseconds 250
                    $waitedMs += 250
                }

                if ($null -eq $gameWin -and -not (Test-GameRunning $target)) { return }

                $script:GameInSession = $true
                if ($null -ne $gameWin) { Focus-GameWindow -Hwnd $gameWin.Hwnd }
                Hide-ShellToBackground

                if ($null -ne $gameWin) {
                    Start-Sleep -Milliseconds 300
                    Focus-GameWindow -Hwnd $gameWin.Hwnd
                }

                $missingTicks = 0

                while ($true) {
                    if (Wait-WithPauseMenu $game.title $target $null) { break }
                    Hide-SteamWindows
                    Hide-ShellToBackground

                    $currentWin = Find-GameWindow $target
                    if ($null -ne $currentWin) {
                        $missingTicks = 0
                        if ([GameFocusHelper]::GetForegroundPid() -eq [uint32]$PID) {
                            Focus-GameWindow -Hwnd $currentWin.Hwnd
                        }
                        continue
                    }

                    if (Test-GameRunning $target) {
                        $missingTicks = 0
                        continue
                    }

                    $missingTicks++
                    # Require 5 consecutive seconds with no matching process/window before assuming the game exited
                    if ($missingTicks -ge 5) {
                        break
                    }
                }
            } else {
                # Last resort: no processName and no install folder found
                for ($s = 0; $s -lt 10; $s++) {
                    Hide-SteamWindows
                    Start-Sleep -Milliseconds 500
                }
                $script:GameInSession = $true
                Hide-ShellToBackground
                Start-Sleep -Seconds 2
            }
        } else {
            if (-not $installState.Installed) {
                Build-LibraryGrid
                return
            }

            $startParams = @{ FilePath = $game.exe; PassThru = $true }
            if (-not [string]::IsNullOrWhiteSpace($game.args)) { $startParams["ArgumentList"] = $game.args }
            if (-not [string]::IsNullOrWhiteSpace($workDir)) { $startParams["WorkingDirectory"] = $workDir }
            $launchedProc = Start-Process @startParams

            if ($null -eq $launchedProc) { return }

            if (-not [string]::IsNullOrWhiteSpace($targetName)) {
                $target = [PSCustomObject]@{ Name = $targetName; Dir = $null }

                # Wait for the game/emulator window to appear (shell stays up meanwhile)
                $gameWin = $null
                $waitedMs = 0
                while ($waitedMs -lt 45000) {
                    $gameWin = Find-GameWindow $target
                    if ($null -ne $gameWin) { break }
                    if ($launchedProc.HasExited -and -not (Test-GameRunning $target)) { break }
                    Start-Sleep -Milliseconds 250
                    $waitedMs += 250
                }

                $script:GameInSession = $true
                if ($null -ne $gameWin) { Focus-GameWindow -Hwnd $gameWin.Hwnd }
                Hide-ShellToBackground

                if ($null -ne $gameWin) {
                    Start-Sleep -Milliseconds 300
                    Focus-GameWindow -Hwnd $gameWin.Hwnd
                }

                $missingTicks = 0
                while ($true) {
                    if (Wait-WithPauseMenu $game.title $target $launchedProc) { break }
                    Hide-ShellToBackground

                    $currentWin = Find-GameWindow $target
                    if ($null -ne $currentWin) {
                        if ([GameFocusHelper]::GetForegroundPid() -eq [uint32]$PID) {
                            Focus-GameWindow -Hwnd $currentWin.Hwnd
                        }
                    }

                    if ((-not $launchedProc.HasExited) -or (Test-GameRunning $target)) {
                        $missingTicks = 0
                        continue
                    }

                    $missingTicks++
                    if ($missingTicks -ge 3) { break }
                }
            } else {
                $script:GameInSession = $true
                Hide-ShellToBackground
                while (-not $launchedProc.HasExited) {
                    if (Wait-WithPauseMenu $game.title $null $launchedProc) { break }
                }
            }
        }
    } catch {
        Write-LaunchLog ("ERROR launching '{0}': {1}" -f $game.title, $_.Exception.Message)
    }
    finally {
        $script:GameInSession = $false
    }

    Restore-ShellToForeground
}

function Update-GridSelection {
    if ($script:FocusOnExit) {
        $desktopBtn.BackColor = [System.Drawing.Color]::White
        $desktopBtn.ForeColor = [System.Drawing.Color]::FromArgb(10, 12, 18)
        $desktopBtn.FlatAppearance.BorderColor = [System.Drawing.Color]::White
        $desktopBtn.FlatAppearance.BorderSize = 2
    } else {
        $desktopBtn.BackColor = [System.Drawing.Color]::FromArgb(24, 28, 44)
        $desktopBtn.ForeColor = [System.Drawing.Color]::FromArgb(205, 215, 235)
        $desktopBtn.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(70, 82, 115)
        $desktopBtn.FlatAppearance.BorderSize = 1
    }

    for ($i = 0; $i -lt $script:Tiles.Count; $i++) {
        $tObj = $script:Tiles[$i]
        $isSel = (-not $script:FocusOnExit) -and ($i -eq $script:SelectedIndex)
        if ($isSel) {
            $tObj.Ring.BackColor = [System.Drawing.Color]::White
            $tObj.BadgeBar.Visible = $true
            $gridPanel.ScrollControlIntoView($tObj.Slot)
        } else {
            $tObj.Ring.BackColor = [System.Drawing.Color]::Transparent
            $tObj.BadgeBar.Visible = $false
        }
    }
}

function Build-LibraryGrid {
    Layout-ShellHeader
    $gridPanel.SuspendLayout()
    $gridPanel.Controls.Clear()
    $script:Tiles = @()

    $activeTab = $Tabs[$script:CurrentTabIndex]
    for ($t = 0; $t -lt $script:TabLabels.Count; $t++) {
        if ($t -eq $script:CurrentTabIndex) {
            $script:TabLabels[$t].ForeColor = [System.Drawing.Color]::White
            $script:TabLabels[$t].BackColor = [System.Drawing.Color]::FromArgb(32, 40, 64)
        } else {
            $script:TabLabels[$t].ForeColor = [System.Drawing.Color]::FromArgb(140, 150, 175)
            $script:TabLabels[$t].BackColor = [System.Drawing.Color]::Transparent
        }
    }

    if ($activeTab -eq "Your Collection") {
        $script:FilteredGames = @($AllGames)
    } else {
        $script:FilteredGames = @($AllGames | Where-Object { $_.platform -ieq $activeTab })
    }

    $script:SelectedIndex = 0
    $script:FocusOnExit = $false

    $usableWidth = [Math]::Max(360, ($gridPanel.ClientSize.Width - 24))

    if ($usableWidth -lt 760) {
        $script:ColumnsPerRow = 3
    } elseif ($usableWidth -lt 1150) {
        $script:ColumnsPerRow = 4
    } elseif ($usableWidth -gt 2100) {
        $script:ColumnsPerRow = 6
    } else {
        $script:ColumnsPerRow = 5
    }

    $gap = [Math]::Max(10, [int][Math]::Round($usableWidth * 0.008))
    $ringThickness = 4
    $tileSize = [Math]::Max(150, [Math]::Floor(($usableWidth - ($gap * ($script:ColumnsPerRow - 1))) / $script:ColumnsPerRow))
    $artSize = $tileSize - ($ringThickness * 2)

    $badgeW = [Math]::Max(64, [Math]::Min(104, [int][Math]::Round($artSize * 0.28)))
    $badgeH = [Math]::Max(24, [int][Math]::Round($badgeW * 0.36))
    $titleH = 30
    $badgeX = 8
    $badgeY = 18
    $barHeightWithBadge = $badgeY + $badgeH + 6 + $titleH + 6
    $barHeightNoBadge = $titleH + 14

    for ($i = 0; $i -lt $script:FilteredGames.Count; $i++) {
        $idx = $i
        $g = $script:FilteredGames[$i]

        $slot = New-Object System.Windows.Forms.Panel
        $slot.Size = New-Object System.Drawing.Size($tileSize, $tileSize)
        $slot.Margin = New-Object System.Windows.Forms.Padding(0, 0, $gap, $gap)
        $slot.BackColor = [System.Drawing.Color]::FromArgb(20, 24, 38)

        $ring = New-Object System.Windows.Forms.Panel
        $ring.Size = New-Object System.Drawing.Size($tileSize, $tileSize)
        $ring.Location = New-Object System.Drawing.Point(0, 0)
        $ring.Padding = New-Object System.Windows.Forms.Padding($ringThickness)
        $ring.BackColor = [System.Drawing.Color]::Transparent

        $pic = New-Object System.Windows.Forms.PictureBox
        $pic.Size = New-Object System.Drawing.Size($artSize, $artSize)
        $pic.Dock = [System.Windows.Forms.DockStyle]::Fill
        $pic.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::StretchImage
        $pic.BackColor = [System.Drawing.Color]::FromArgb(14, 17, 28)

        $coverImg = Load-ImageNoLock $g.cover
        if ($null -ne $coverImg) {
            $pic.Image = $coverImg
        } else {
            $fallback = New-Object System.Windows.Forms.Label
            $fallback.Text = $g.title
            $fallback.ForeColor = [System.Drawing.Color]::White
            $fallback.Font = New-Object System.Drawing.Font("Segoe UI", 14, [System.Drawing.FontStyle]::Bold)
            $fallback.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
            $fallback.Dock = [System.Windows.Forms.DockStyle]::Fill
            $fallback.Add_MouseEnter({ $script:FocusOnExit = $false; $script:SelectedIndex = $idx; Update-GridSelection }.GetNewClosure())
            $fallback.Add_Click({ $script:FocusOnExit = $false; $script:SelectedIndex = $idx; Update-GridSelection }.GetNewClosure())
            $fallback.Add_DoubleClick({ $script:FocusOnExit = $false; $script:SelectedIndex = $idx; Update-GridSelection; Launch-SelectedGame }.GetNewClosure())
            $pic.Controls.Add($fallback)
        }

        $badgeImg = Get-PlatformBadgeImage $g.platform
        $barHeight = if ($null -ne $badgeImg) { $barHeightWithBadge } else { $barHeightNoBadge }

        $badgeBar = New-Object System.Windows.Forms.Panel
        $badgeBar.Size = New-Object System.Drawing.Size($artSize, $barHeight)
        $badgeBar.Location = New-Object System.Drawing.Point(0, ($artSize - $barHeight))
        $badgeBar.BackColor = [System.Drawing.Color]::FromArgb(150, 0, 0, 0)
        $badgeBar.Visible = $false

        $gameTitleLbl = New-Object System.Windows.Forms.Label
        $gameTitleLbl.Text = $g.title
        $gameTitleLbl.ForeColor = [System.Drawing.Color]::White
        $gameTitleLbl.BackColor = [System.Drawing.Color]::FromArgb(0, 0, 0, 0)
        $gameTitleLbl.Font = New-Object System.Drawing.Font("Segoe UI", 14, [System.Drawing.FontStyle]::Bold)
        $gameTitleLbl.AutoEllipsis = $true
        $gameTitleLbl.Size = New-Object System.Drawing.Size(($artSize - 16), $titleH)

        if ($null -ne $badgeImg) {
            $scaleFit = [Math]::Min(($badgeW / $badgeImg.Width), ($badgeH / $badgeImg.Height))
            $fitW = [Math]::Max(1, [int][Math]::Round($badgeImg.Width * $scaleFit))
            $fitH = [Math]::Max(1, [int][Math]::Round($badgeImg.Height * $scaleFit))
            $badgeImgBox = New-Object System.Windows.Forms.PictureBox
            $badgeImgBox.Size = New-Object System.Drawing.Size($fitW, $fitH)
            $badgeImgBox.Location = New-Object System.Drawing.Point($badgeX, $badgeY)
            $badgeImgBox.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
            $badgeImgBox.BackColor = [System.Drawing.Color]::Transparent
            $badgeImgBox.Image = $badgeImg

            $gameTitleLbl.Location = New-Object System.Drawing.Point(8, ($barHeight - $titleH - 4))
            $badgeBar.Controls.Add($badgeImgBox)
        } else {
            $gameTitleLbl.Location = New-Object System.Drawing.Point(8, ($barHeight - $titleH - 4))
        }

        $badgeBar.Controls.Add($gameTitleLbl)

        $pic.Add_MouseEnter({ $script:FocusOnExit = $false; $script:SelectedIndex = $idx; Update-GridSelection }.GetNewClosure())
        $badgeBar.Add_MouseEnter({ $script:FocusOnExit = $false; $script:SelectedIndex = $idx; Update-GridSelection }.GetNewClosure())

        $pic.Add_Click({ $script:FocusOnExit = $false; $script:SelectedIndex = $idx; Update-GridSelection }.GetNewClosure())
        $pic.Add_DoubleClick({ $script:FocusOnExit = $false; $script:SelectedIndex = $idx; Update-GridSelection; Launch-SelectedGame }.GetNewClosure())
        $badgeBar.Add_Click({ $script:FocusOnExit = $false; $script:SelectedIndex = $idx; Update-GridSelection; Launch-SelectedGame }.GetNewClosure())

        $pic.Controls.Add($badgeBar)
        $ring.Controls.Add($pic)
        $slot.Controls.Add($ring)
        $gridPanel.Controls.Add($slot)

        $script:Tiles += [PSCustomObject]@{
            Slot     = $slot
            Ring     = $ring
            BadgeBar = $badgeBar
        }
    }

    $gridPanel.ResumeLayout()
    Update-GridSelection
}

for ($t = 0; $t -lt $Tabs.Count; $t++) {
    $tabIdx = $t
    $tabLbl = New-Object System.Windows.Forms.Label
    $tabLbl.Text = "  $($Tabs[$t])  "
    $tabLbl.Font = New-Object System.Drawing.Font("Segoe UI", 12.5, [System.Drawing.FontStyle]::Bold)
    $tabLbl.ForeColor = [System.Drawing.Color]::FromArgb(140, 150, 175)
    $tabLbl.AutoSize = $true
    $tabLbl.Padding = New-Object System.Windows.Forms.Padding(10, 6, 10, 6)
    $tabLbl.Margin = New-Object System.Windows.Forms.Padding(0, 0, 10, 0)
    $tabLbl.Add_Click({
        $script:CurrentTabIndex = $tabIdx
        Build-LibraryGrid
    }.GetNewClosure())
    $tabPanel.Controls.Add($tabLbl)
    $script:TabLabels += $tabLbl
}

$form.Add_Shown({
    if (-not $script:GameInSession) {
        Build-LibraryGrid
    }
})

$form.Add_Resize({
    if ($form.IsHandleCreated -and (-not $script:GameInSession)) {
        Build-LibraryGrid
    }
})

$form.Add_Activated({
    if ($script:GameInSession) {
        Hide-ShellToBackground
    }
})

function Apply-Action([int]$Action) {
    if ($script:GameInSession) { return }
    $total = $script:FilteredGames.Count
    switch ($Action) {
        6 {
            $script:FocusOnExit = $false
            $script:CurrentTabIndex = ($script:CurrentTabIndex - 1 + $Tabs.Count) % $Tabs.Count
            Build-LibraryGrid
        }
        7 {
            $script:FocusOnExit = $false
            $script:CurrentTabIndex = ($script:CurrentTabIndex + 1) % $Tabs.Count
            Build-LibraryGrid
        }
        1 { # Left
            if ($script:FocusOnExit) {
                $script:FocusOnExit = $false
                Update-GridSelection
            } elseif ($total -gt 0) {
                $script:SelectedIndex = ($script:SelectedIndex - 1 + $total) % $total
                Update-GridSelection
            }
        }
        2 { # Right
            if ($script:FocusOnExit) {
                $script:FocusOnExit = $false
                Update-GridSelection
            } elseif ($total -gt 0) {
                $script:SelectedIndex = ($script:SelectedIndex + 1) % $total
                Update-GridSelection
            }
        }
        4 { # Down
            if ($script:FocusOnExit) {
                $script:FocusOnExit = $false
                Update-GridSelection
            } elseif ($total -gt 0) {
                $next = $script:SelectedIndex + $script:ColumnsPerRow
                if ($next -lt $total) { $script:SelectedIndex = $next; Update-GridSelection }
            }
        }
        3 { # Up
            if (-not $script:FocusOnExit) {
                if ($total -eq 0 -or $script:SelectedIndex -lt $script:ColumnsPerRow) {
                    $script:FocusOnExit = $true
                    Update-GridSelection
                } else {
                    $prev = $script:SelectedIndex - $script:ColumnsPerRow
                    if ($prev -ge 0) { $script:SelectedIndex = $prev; Update-GridSelection }
                }
            }
        }
        5 { # Confirm
            if ($script:FocusOnExit) {
                $desktopBtn.PerformClick()
            } else {
                Launch-SelectedGame
            }
        }
    }
}

$form.Add_KeyDown({
    param($s, $e)
    if ($script:GameInSession) { return }
    switch ($e.KeyCode) {
        ([System.Windows.Forms.Keys]::Q)     { Apply-Action 6 }
        ([System.Windows.Forms.Keys]::E)     { Apply-Action 7 }
        ([System.Windows.Forms.Keys]::Left)  { Apply-Action 1 }
        ([System.Windows.Forms.Keys]::Right) { Apply-Action 2 }
        ([System.Windows.Forms.Keys]::Up)    { Apply-Action 3 }
        ([System.Windows.Forms.Keys]::Down)  { Apply-Action 4 }
        ([System.Windows.Forms.Keys]::Enter) { Apply-Action 5 }
    }
})

$script:LastInputTime = [DateTime]::MinValue
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 80
$timer.Add_Tick({
    if ($script:GameInSession) {
        Hide-ShellToBackground
        return
    }

    $prevClockWidth = $clockLabel.Width
    $clockLabel.Text = (Get-Date -Format "h:mm tt")
    if ($clockLabel.Width -ne $prevClockWidth) {
        Layout-ShellHeader
    }

    if ($KillExplorer -and $form.Visible) {
        if (Get-Process -Name "explorer" -ErrorAction SilentlyContinue) {
            Get-Process -Name "explorer" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        }
    }

    if ($form.Visible -and ([DateTime]::Now - $script:LastInputTime).TotalMilliseconds -gt 190) {
        $act = [ControllerInput]::PollAction()
        if ($act -ne 0) {
            $script:LastInputTime = [DateTime]::Now
            Apply-Action $act
        }
    }
})
$timer.Start()

[System.Windows.Forms.Application]::Run($form)