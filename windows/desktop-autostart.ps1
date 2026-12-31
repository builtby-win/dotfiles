# windows/desktop-autostart.ps1 - Manage the Windows macOS/Linux desktop stack
# Components: AutoHotkey v2 (macos-keys.ahk), Vicinae server, QuickLook

param(
    [ValidateSet("start", "stop", "restart", "status", "install", "uninstall")]
    [string]$Action = "status"
)

$ErrorActionPreference = "Stop"

$taskName = "BuiltBy Desktop"

$dotfilesDir = if ($env:DOTFILES_DIR -and (Test-Path $env:DOTFILES_DIR)) {
    $env:DOTFILES_DIR
} elseif (Test-Path (Join-Path $HOME ".config/dotfiles/path")) {
    (Get-Content (Join-Path $HOME ".config/dotfiles/path") -Raw).Trim()
} else {
    Join-Path $HOME "dotfiles"
}

function Find-FirstPath {
    param([string[]]$Candidates)
    foreach ($p in $Candidates) {
        if ($p -and (Test-Path $p)) { return $p }
    }
    return $null
}

$ahkExe = Find-FirstPath @(
    "C:\Program Files\AutoHotkey\v2\AutoHotkey64_UIA.exe",
    "C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe",
    "C:\Program Files\AutoHotkey\v2\AutoHotkey.exe"
)
$ahkScript = Join-Path $dotfilesDir "windows\macos-keys.ahk"
$vicinaeServerExe = Find-FirstPath @(
    "$env:LOCALAPPDATA\Programs\Vicinae\bin\vicinae-server.exe",
    "C:\Program Files\Vicinae\bin\vicinae-server.exe"
)
$quickLookExe = Find-FirstPath @(
    "$env:LOCALAPPDATA\Programs\QuickLook\QuickLook.exe",
    "C:\Program Files\QuickLook\QuickLook.exe"
)

function Start-DesktopStack {
    # 1. Vicinae launcher server
    if ($vicinaeServerExe) {
        if (!(Get-Process -Name "vicinae-server" -ErrorAction SilentlyContinue)) {
            Start-Process -FilePath $vicinaeServerExe -WindowStyle Hidden
            Write-Host "Started: Vicinae server" -ForegroundColor Green
        } else {
            Write-Host "Running: Vicinae server" -ForegroundColor Cyan
        }
    } else {
        Write-Host "WARN: Vicinae server not found" -ForegroundColor Yellow
    }

    # 2. QuickLook (Spacebar preview in Explorer)
    if ($quickLookExe) {
        if (!(Get-Process -Name "QuickLook" -ErrorAction SilentlyContinue)) {
            Start-Process -FilePath $quickLookExe -WindowStyle Hidden
            Write-Host "Started: QuickLook" -ForegroundColor Green
        } else {
            Write-Host "Running: QuickLook" -ForegroundColor Cyan
        }
    }

    # 3. AutoHotkey v2 macOS keys + snapping + workspaces
    if ($ahkExe -and (Test-Path $ahkScript)) {
        Start-Process -FilePath $ahkExe -ArgumentList "`"$ahkScript`""
        Write-Host "Started: macOS Keys ($ahkExe)" -ForegroundColor Green
    } else {
        Write-Host "WARN: AutoHotkey v2 or $ahkScript not found" -ForegroundColor Yellow
    }
}

function Stop-DesktopStack {
    $ahkProcs = Get-CimInstance Win32_Process -Filter "Name LIKE 'AutoHotkey%'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like "*macos-keys.ahk*" }
    foreach ($p in $ahkProcs) {
        Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
        Write-Host "Stopped: macOS Keys (PID $($p.ProcessId))" -ForegroundColor Yellow
    }

    foreach ($name in @("vicinae-server", "QuickLook")) {
        $procs = Get-Process -Name $name -ErrorAction SilentlyContinue
        if ($procs) {
            $procs | Stop-Process -Force -ErrorAction SilentlyContinue
            Write-Host "Stopped: $name" -ForegroundColor Yellow
        }
    }
}

function Show-DesktopStatus {
    $ahkRunning = Get-CimInstance Win32_Process -Filter "Name LIKE 'AutoHotkey%'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like "*macos-keys.ahk*" }
    Write-Host ("macOS Keys (AHK v2): " + $(if ($ahkRunning) { "RUNNING (PID $($ahkRunning.ProcessId -join ','))" } else { "STOPPED" })) -ForegroundColor $(if ($ahkRunning) { "Green" } else { "Yellow" })

    foreach ($item in @(
        @{ Label = "Vicinae server"; Proc = "vicinae-server" },
        @{ Label = "QuickLook"; Proc = "QuickLook" }
    )) {
        $p = Get-Process -Name $item.Proc -ErrorAction SilentlyContinue
        Write-Host ("$($item.Label): " + $(if ($p) { "RUNNING" } else { "STOPPED" })) -ForegroundColor $(if ($p) { "Green" } else { "Yellow" })
    }

    $task = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
    Write-Host ("Autostart task ($taskName): " + $(if ($task) { "INSTALLED ($($task.State))" } else { "NOT INSTALLED" })) -ForegroundColor $(if ($task) { "Green" } else { "Yellow" })
}

switch ($Action) {
    "start" { Start-DesktopStack }
    "stop" { Stop-DesktopStack }
    "restart" {
        Stop-DesktopStack
        Start-Sleep -Milliseconds 400
        Start-DesktopStack
    }
    "status" { Show-DesktopStatus }
    "install" {
        $scriptPath = Join-Path $dotfilesDir "windows\desktop-autostart.ps1"
        $pwsh = Get-Command pwsh -ErrorAction SilentlyContinue
        $powershellExe = if ($pwsh) { $pwsh.Source } else { "powershell.exe" }
        $argument = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$scriptPath`" -Action start"

        $actionSpec = New-ScheduledTaskAction -Execute $powershellExe -Argument $argument
        $trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
        $principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Limited
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew
        $task = New-ScheduledTask -Action $actionSpec -Trigger $trigger -Principal $principal -Settings $settings

        Register-ScheduledTask -TaskName $taskName -InputObject $task -Force | Out-Null
        Write-Host "Installed login autostart task: $taskName" -ForegroundColor Green
        Write-Host "AutoHotkey64_UIA handles elevated terminals cleanly without elevating child apps." -ForegroundColor Cyan
    }
    "uninstall" {
        if (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) {
            Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
            Write-Host "Removed login autostart task: $taskName" -ForegroundColor Green
        } else {
            Write-Host "Autostart task is not installed: $taskName" -ForegroundColor Yellow
        }
    }
}
