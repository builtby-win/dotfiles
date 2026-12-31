# windows/bin/bb.ps1 - PATH-safe Windows dotfiles helper

param(
    [string]$Command = "help",
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Rest
)

$ErrorActionPreference = "Stop"

function Get-DotfilesDir {
    if ($env:DOTFILES_DIR -and (Test-Path $env:DOTFILES_DIR)) {
        return $env:DOTFILES_DIR
    }

    $pathFile = Join-Path $HOME ".config/dotfiles/path"
    if (Test-Path $pathFile) {
        $path = (Get-Content $pathFile -Raw).Trim()
        if (Test-Path $path) { return $path }
    }

    $defaultPath = Join-Path $HOME "dotfiles"
    if (Test-Path $defaultPath) { return $defaultPath }

    return $null
}

function Invoke-DesktopAction {
    param([string]$Action = "status")

    if (!$dotfilesDir) { Write-Host "Dotfiles directory not found." -ForegroundColor Red; exit 1 }
    powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dotfilesDir "windows/desktop-autostart.ps1") -Action $Action
}

function Refresh-PathFromRegistry {
    $env:Path = [System.Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path", "User")
}

function Initialize-NodeSession {
    Refresh-PathFromRegistry
    if (Get-Command fnm -ErrorAction SilentlyContinue) {
        fnm env --use-on-cd | Out-String | Invoke-Expression
    }
}

function Get-PnpmCommand {
    $pnpm = Get-Command pnpm -ErrorAction SilentlyContinue
    if ($pnpm) { return $pnpm }

    Initialize-NodeSession
    $pnpm = Get-Command pnpm -ErrorAction SilentlyContinue
    if ($pnpm) { return $pnpm }

    if (Get-Command npm -ErrorAction SilentlyContinue) {
        npm install -g pnpm
        Initialize-NodeSession
    }

    return Get-Command pnpm -ErrorAction SilentlyContinue
}

$dotfilesDir = Get-DotfilesDir

switch ($Command) {
    "help" {
        Write-Host "bb - dotfiles helper"
        Write-Host ""
        Write-Host "Usage: bb <command>"
        Write-Host ""
        Write-Host "Commands:"
        Write-Host "  bb update           Pull updates and reapply Windows setup"
        Write-Host "  bb setup            Run the interactive Windows setup"
        Write-Host "  bb setup revert     Restore files from setup backups"
        Write-Host "  bb doctor           Check dotfiles health, tools, and startup cache"
        Write-Host "  bb bench            Measure PowerShell startup latency"
        Write-Host "  bb status           Show Windows setup status"
        Write-Host "  bb desktop <action> Manage macOS keys (AHK v2), Vicinae, QuickLook"
        Write-Host "                      (start | stop | restart | status | install | uninstall)"
        Write-Host "  bb polish           Apply Windows OS and terminal polish"
        Write-Host "  bb help             Show this help"
    }
    "doctor" {
        $issues = 0
        Write-Host "bb doctor"
        Write-Host "========="
        if ($dotfilesDir -and (Test-Path $dotfilesDir)) {
            Write-Host "[ok]   dotfiles dir: $dotfilesDir" -ForegroundColor Green
        } else {
            Write-Host "[fail] dotfiles dir not found (re-run bootstrap.ps1)" -ForegroundColor Red
            $issues++
        }
        Write-Host "[ok]   PowerShell: $($PSVersionTable.PSVersion)" -ForegroundColor Green
        $coreTools = @("git", "pwsh", "starship", "zoxide", "fzf", "rg", "bat", "eza", "fnm", "node", "pnpm", "gsudo", "psmux")
        $missingTools = @()
        foreach ($tool in $coreTools) {
            if (!(Get-Command $tool -ErrorAction SilentlyContinue)) { $missingTools += $tool }
        }
        if ($missingTools.Count -eq 0) {
            Write-Host "[ok]   core tools on PATH: $($coreTools -join ' ')" -ForegroundColor Green
        } else {
            Write-Host "[warn] missing tools: $($missingTools -join ' ')" -ForegroundColor Yellow
            $issues++
        }
        $cacheDir = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA "dotfiles\cache" } else { Join-Path $HOME ".cache\dotfiles" }
        if (Test-Path $cacheDir) {
            Write-Host "[ok]   startup cache: $cacheDir" -ForegroundColor Green
        } else {
            Write-Host "[warn] startup cache missing: $cacheDir (open a new shell)" -ForegroundColor Yellow
        }
        if ($issues -gt 0) { exit 1 }
    }
    "bench" {
        $shellCmd = if (Get-Command pwsh -ErrorAction SilentlyContinue) { "pwsh" } else { "powershell" }
        Write-Host "Benchmarking $shellCmd startup (3 runs vs -NoProfile)..."
        $swBase = [Diagnostics.Stopwatch]::StartNew()
        & $shellCmd -NoProfile -Command "exit" *> $null
        $swBase.Stop()
        $baseMs = $swBase.ElapsedMilliseconds
        Write-Host "  baseline (-NoProfile): ${baseMs}ms"
        $samples = @()
        foreach ($i in 1..3) {
            $sw = [Diagnostics.Stopwatch]::StartNew()
            & $shellCmd -Command "exit" *> $null
            $sw.Stop()
            $ms = $sw.ElapsedMilliseconds
            $samples += $ms
            Write-Host "  run ${i}: ${ms}ms"
        }
        $sorted = $samples | Sort-Object
        $median = $sorted[1]
        $overhead = $median - $baseMs
        Write-Host "  median: ${median}ms (profile overhead: ~${overhead}ms)"
    }
    "update" {
        if (!$dotfilesDir) { Write-Host "Dotfiles directory not found." -ForegroundColor Red; exit 1 }
        . (Join-Path $dotfilesDir "windows/update.ps1")
    }
    "setup" {
        if (!$dotfilesDir) { Write-Host "Dotfiles directory not found." -ForegroundColor Red; exit 1 }
        Push-Location $dotfilesDir
        try {
            $pnpm = Get-PnpmCommand
            if (!$pnpm) { Write-Host "pnpm not found. Run: bb update" -ForegroundColor Red; exit 1 }
            & $pnpm.Source exec tsx setup-windows.ts @Rest
        } finally { Pop-Location }
    }
    "status" {
        Initialize-NodeSession
        Write-Host "Dotfiles: $dotfilesDir"
        Write-Host "PowerShell: $($PSVersionTable.PSVersion)"
        foreach ($cmd in @("git", "gh", "pwsh", "pnpm", "starship", "zoxide", "fzf", "rg", "bat", "eza", "tmux", "psmux", "vicinae")) {
            $found = Get-Command $cmd -ErrorAction SilentlyContinue
            if ($found) { Write-Host "OK: $cmd -> $($found.Source)" -ForegroundColor Green }
            else { Write-Host "MISS: $cmd" -ForegroundColor Yellow }
        }
        $ahkPath = @("C:\Program Files\AutoHotkey\v2\AutoHotkey64_UIA.exe", "C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
        if ($ahkPath) { Write-Host "OK: ahk -> $ahkPath" -ForegroundColor Green }
        else { Write-Host "MISS: ahk" -ForegroundColor Yellow }
        Write-Host ""
        Invoke-DesktopAction "status"
    }
    "desktop" {
        $action = if ($Rest -and $Rest.Count -gt 0) { $Rest[0] } else { "status" }
        Invoke-DesktopAction $action
    }
    "polish" {
        if (!$dotfilesDir) { Write-Host "Dotfiles directory not found." -ForegroundColor Red; exit 1 }
        powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dotfilesDir "windows/polish.ps1") @Rest
    }
    default {
        Write-Host "Unknown bb command: $Command" -ForegroundColor Red
        exit 1
    }
}
