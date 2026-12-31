# windows/polish.ps1 - macOS/Linux-inspired Windows OS & Terminal polish
# Idempotent and safe to re-run anytime (`bb polish`).

param(
    [switch]$RestartExplorer
)

$ErrorActionPreference = "Stop"

function Set-RegValue {
    param(
        [string]$Path,
        [string]$Name,
        [object]$Value,
        [string]$Type = "DWord"
    )
    try {
        if (!(Test-Path $Path)) {
            New-Item -Path $Path -Force | Out-Null
        }
        New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
    } catch {
        Write-Host "WARN: Could not set $Path\$Name ($($_.Exception.Message))" -ForegroundColor Yellow
    }
}

Write-Host "==> Applying Windows OS polish..." -ForegroundColor Cyan

# 1. File Explorer: show file extensions, hidden files, open to This PC
$advPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
Set-RegValue $advPath "HideFileExt" 0
Set-RegValue $advPath "Hidden" 1
Set-RegValue $advPath "LaunchTo" 1
Set-RegValue $advPath "ShowTaskViewButton" 0

# Disable Widgets via Dsh policy when elevated (TaskbarDa is protected on newer Win11 builds)
$isAdminEarly = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if ($isAdminEarly) {
    Set-RegValue "HKLM:\SOFTWARE\Policies\Microsoft\Dsh" "AllowNewsAndInterests" 0
}

# 2. Classic Windows 11 right-click context menu (remove extra "Show more options" click)
$clsidPath = "HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32"
if (!(Test-Path $clsidPath)) {
    New-Item -Path $clsidPath -Force | Out-Null
}
Set-ItemProperty -Path $clsidPath -Name "(default)" -Value ""

# 3. Disable Start Menu Bing web search & taskbar search box clutter (Vicinae on Cmd+Space)
$searchPolicyPath = "HKCU:\Software\Policies\Microsoft\Windows\Explorer"
Set-RegValue $searchPolicyPath "DisableSearchBoxSuggestions" 1
$searchPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Search"
Set-RegValue $searchPath "BingSearchEnabled" 0
Set-RegValue $searchPath "SearchboxTaskbarMode" 0

# 4. Dark mode (system + apps)
$themePath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"
Set-RegValue $themePath "AppsUseLightTheme" 0
Set-RegValue $themePath "SystemUsesLightTheme" 0

# 5. Snappy keyboard repeat (macOS/Linux feel for Vim & terminals)
$kbdPath = "HKCU:\Control Panel\Keyboard"
Set-RegValue $kbdPath "KeyboardDelay" "0" "String"
Set-RegValue $kbdPath "KeyboardSpeed" "31" "String"

# Apply keyboard repeat immediately for the current session via SystemParametersInfo
try {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class WinSpi {
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, IntPtr pvParam, uint fWinIni);
}
"@ -ErrorAction SilentlyContinue
    # SPI_SETKEYBOARDDELAY = 0x0017 (0 = shortest), SPI_SETKEYBOARDSPEED = 0x000B (31 = fastest)
    [WinSpi]::SystemParametersInfo(0x0017, 0, [IntPtr]::Zero, 3) | Out-Null
    [WinSpi]::SystemParametersInfo(0x000B, 31, [IntPtr]::Zero, 3) | Out-Null
} catch {
    # Registry values will still apply at next login
}

# 6. Disable annoying Sticky/Filter/Toggle Keys shortcut popups
Set-RegValue "HKCU:\Control Panel\Accessibility\StickyKeys" "Flags" "506" "String"
Set-RegValue "HKCU:\Control Panel\Accessibility\Keyboard Response" "Flags" "122" "String"
Set-RegValue "HKCU:\Control Panel\Accessibility\ToggleKeys" "Flags" "58" "String"

# 7. Enable Clipboard History (Hyper+V / Win+V)
Set-RegValue "HKCU:\Software\Microsoft\Clipboard" "EnableClipboardHistory" 1

# 8. Developer Mode & Long Paths (requires admin; skip gracefully if non-admin)
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if ($isAdmin) {
    Set-RegValue "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock" "AllowDevelopmentWithoutDevLicense" 1
    Set-RegValue "HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem" "LongPathsEnabled" 1
} else {
    Write-Host "NOTE: Skipping Developer Mode / LongPaths (run elevated once to apply)." -ForegroundColor Yellow
}

# 9. Windows Terminal: PowerShell 7 default + terminal-safe Ctrl+Shift copy/paste (so Ctrl+C/V stay Unix Ctrl)
$wtSettings = Get-ChildItem -Path "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminal*\LocalState\settings.json" -ErrorAction SilentlyContinue | Select-Object -First 1
if ($wtSettings) {
    Write-Host "==> Configuring Windows Terminal (PowerShell 7 default, Unix Ctrl+C/V, Cmd->Ctrl+Shift copy/paste)..." -ForegroundColor Cyan
    $json = Get-Content $wtSettings.FullName -Raw | ConvertFrom-Json

    # Switch defaultProfile to PowerShell 7 if present
    $pwshProfile = $json.profiles.list | Where-Object { $_.source -eq "Windows.Terminal.PowershellCore" } | Select-Object -First 1
    if ($pwshProfile -and $pwshProfile.guid) {
        $json.defaultProfile = $pwshProfile.guid
    }

    # Ensure clean padding and dark theme feel
    if (-not $json.profiles.defaults) {
        $json.profiles | Add-Member -MemberType NoteProperty -Name "defaults" -Value ([PSCustomObject]@{}) -Force
    }
    $json.profiles.defaults | Add-Member -MemberType NoteProperty -Name "padding" -Value "10, 10, 10, 10" -Force

    # Keep Ctrl+C as SIGINT and Ctrl+V as literal/vim-block; use Ctrl+Shift+C/V for Copy/Paste (triggered by Cmd+C/V)
    $desiredBindings = @(
        [PSCustomObject]@{ id = "Terminal.CopyToClipboard"; keys = "ctrl+shift+c" },
        [PSCustomObject]@{ id = "Terminal.PasteFromClipboard"; keys = "ctrl+shift+v" },
        [PSCustomObject]@{ id = "Terminal.FindText"; keys = "ctrl+shift+f" },
        [PSCustomObject]@{ id = "Terminal.DuplicatePaneAuto"; keys = "alt+shift+d" },
        [PSCustomObject]@{ id = $null; keys = "ctrl+c" },
        [PSCustomObject]@{ id = $null; keys = "ctrl+v" }
    )
    $json.keybindings = $desiredBindings

    $json | ConvertTo-Json -Depth 12 | Set-Content -Path $wtSettings.FullName -Encoding UTF8
    Write-Host "OK: Windows Terminal updated." -ForegroundColor Green
}

if ($RestartExplorer) {
    Write-Host "==> Restarting Explorer to apply taskbar/context-menu changes..." -ForegroundColor Cyan
    Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 500
    if (!(Get-Process -Name explorer -ErrorAction SilentlyContinue)) {
        Start-Process explorer.exe
    }
}

Write-Host "OK: Windows OS polish applied." -ForegroundColor Green
