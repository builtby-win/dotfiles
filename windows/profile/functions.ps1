# windows/profile/functions.ps1 - Custom PowerShell functions

# 1. Ship it! (Boat art)
function shipit {
    $branch = git rev-parse --abbrev-ref HEAD 2>$null
    Write-Host "       _~"
    Write-Host "    _~ )_)_~"
    Write-Host "    )_))_))_)"
    Write-Host "    _!__!__!_"
    Write-Host "    \______t/"
    Write-Host "  ~~~~~~~~~~~~~"
    if ($branch) {
        git push origin $branch @args
    } else {
        git push @args
    }
}

function SHIPIT {
    $branch = git rev-parse --abbrev-ref HEAD 2>$null
    Write-Host "       _~"
    Write-Host "    _~ )_)_~"
    Write-Host "    )_))_))_)"
    Write-Host "    _!__!__!_"
    Write-Host "    \______t/"
    Write-Host "  ~~~~~~~~~~~~~"
    if ($branch) {
        git push --force-with-lease origin $branch @args
    } else {
        git push --force-with-lease @args
    }
}

# 2. Redo (Sudo last command)
function redo {
    $history = Get-History -Count 1
    if ($history) {
        if (Get-Command gsudo -ErrorAction SilentlyContinue) {
            gsudo powershell -Command $history.CommandLine
        } else {
            Write-Host "gsudo not found. Run 'winget install gerardog.gsudo' first." -ForegroundColor Red
        }
    }
}

# 3. Unix-like helpers
function mkcd {
    param([Parameter(Mandatory = $true)][string]$Path)
    New-Item -ItemType Directory -Force -Path $Path | Out-Null
    Set-Location $Path
}

function extract {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (!(Test-Path $Path)) {
        Write-Host "$Path is not a valid file" -ForegroundColor Red
        return 1
    }

    switch -Regex ($Path) {
        '\.zip$' { Expand-Archive -Path $Path -DestinationPath . -Force; break }
        '\.(tar|tar\.gz|tgz|tar\.bz2|tbz2)$' { tar -xf $Path; break }
        '\.7z$' {
            if (Get-Command 7z -ErrorAction SilentlyContinue) {
                7z x $Path
            } else {
                Write-Host "7z not found. Install 7-Zip first." -ForegroundColor Red
                return 1
            }
            break
        }
        default {
            Write-Host "$Path cannot be extracted by this helper" -ForegroundColor Yellow
            return 1
        }
    }
}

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

function Initialize-NodeSession {
    $env:Path = [System.Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path", "User")
    if (Get-Command fnm -ErrorAction SilentlyContinue) {
        fnm env --use-on-cd | Out-String | Invoke-Expression
    }
}

function Get-PreferredApplicationCommand {
    param([Parameter(Mandatory = $true)][string]$Name)

    # PowerShell prefers a same-named .ps1 shim over .cmd. That breaks Node
    # package-manager shims on machines whose execution policy blocks scripts.
    # Select native/application shims first without weakening that policy.
    Get-Command $Name -CommandType Application -All -ErrorAction SilentlyContinue |
        Sort-Object @{ Expression = {
            switch ([IO.Path]::GetExtension($_.Source).ToLowerInvariant()) {
                ".exe" { 0 }
                ".cmd" { 1 }
                ".bat" { 2 }
                default { 3 }
            }
        } } |
        Select-Object -First 1
}

function Invoke-CliCommand {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string[]]$DefaultArguments = @(),
        [Parameter(ValueFromRemainingArguments = $true)][object[]]$Arguments
    )

    $command = Get-PreferredApplicationCommand $Name
    if (!$command) {
        Initialize-NodeSession
        $command = Get-PreferredApplicationCommand $Name
    }

    if (!$command) {
        Write-Host "$Name not found. Install it first, then restart the shell." -ForegroundColor Red
        return 1
    }

    & $command.Source @DefaultArguments @Arguments
}

function Get-PnpmCommand {
    $pnpm = Get-PreferredApplicationCommand pnpm
    if ($pnpm) { return $pnpm }

    Initialize-NodeSession
    $pnpm = Get-PreferredApplicationCommand pnpm
    if ($pnpm) { return $pnpm }

    if (Get-Command npm -ErrorAction SilentlyContinue) {
        npm install -g pnpm
        Initialize-NodeSession
    }

    return Get-PreferredApplicationCommand pnpm
}

function bbup {
    $dotfilesDir = Get-DotfilesDir
    if (!$dotfilesDir) {
        Write-Host "Dotfiles directory not found. Re-run the bootstrap." -ForegroundColor Red
        return 1
    }

    $updateScript = Join-Path $dotfilesDir "windows/update.ps1"
    . $updateScript
}

function Invoke-BbDoctor {
    $dotfilesDir = Get-DotfilesDir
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
        if (!(Get-Command $tool -ErrorAction SilentlyContinue)) {
            $missingTools += $tool
        }
    }
    if ($missingTools.Count -eq 0) {
        Write-Host "[ok]   core tools on PATH: $($coreTools -join ' ')" -ForegroundColor Green
    } else {
        Write-Host "[warn] missing tools: $($missingTools -join ' ')" -ForegroundColor Yellow
        $issues++
    }

    $docsDir = [Environment]::GetFolderPath("MyDocuments")
    $pwshProfile = Join-Path $docsDir "PowerShell\Microsoft.PowerShell_profile.ps1"
    if (Test-Path $pwshProfile) {
        Write-Host "[ok]   PowerShell 7 profile: $pwshProfile" -ForegroundColor Green
    } else {
        Write-Host "[warn] PowerShell 7 profile missing: $pwshProfile (run: bb update)" -ForegroundColor Yellow
    }

    $cacheDir = if ($env:LOCALAPPDATA) {
        Join-Path $env:LOCALAPPDATA "dotfiles\cache"
    } else {
        Join-Path $HOME ".cache\dotfiles"
    }
    if (Test-Path $cacheDir) {
        Write-Host "[ok]   startup cache: $cacheDir" -ForegroundColor Green
    } else {
        Write-Host "[warn] startup cache missing: $cacheDir (open a new shell)" -ForegroundColor Yellow
    }

    Write-Host ""
    if ($issues -gt 0) {
        Write-Host "Doctor found $issues issue(s) to check." -ForegroundColor Yellow
        $global:LASTEXITCODE = 1
        return
    }
    Write-Host "All core checks passed." -ForegroundColor Green
    $global:LASTEXITCODE = 0
    return
}

function Invoke-BbBench {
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

function bb {
    param(
        [string]$Command = "help",
        [Parameter(ValueFromRemainingArguments = $true)]
        [string[]]$Rest
    )

    $dotfilesDir = Get-DotfilesDir

    switch ($Command) {
        "help" {
            Write-Host "bb - dotfiles helper"
            Write-Host ""
            Write-Host "Usage: bb <command>"
            Write-Host ""
            Write-Host "Commands:"
            Write-Host "  bb update         Pull updates and reapply Windows setup"
            Write-Host "  bb setup          Run the interactive Windows setup"
            Write-Host "  bb setup revert   Restore files from setup backups"
            Write-Host "  bb doctor         Check dotfiles health, tools, and startup cache"
            Write-Host "  bb bench          Measure PowerShell startup latency"
            Write-Host "  bb status         Show Windows setup status"
            Write-Host "  bb help           Show this help"
        }
        "doctor" { Invoke-BbDoctor }
        "bench" { Invoke-BbBench }
        "update" { bbup }
        "setup" {
            if (!$dotfilesDir) { Write-Host "Dotfiles directory not found." -ForegroundColor Red; return 1 }
            Push-Location $dotfilesDir
            try {
                $pnpm = Get-PnpmCommand
                if (!$pnpm) { Write-Host "pnpm not found. Run: bb update" -ForegroundColor Red; return 1 }
                & $pnpm.Source exec tsx setup-windows.ts @Rest
            } finally { Pop-Location }
        }
        "status" {
            Initialize-NodeSession
            Write-Host "Dotfiles: $dotfilesDir"
            Write-Host "PowerShell: $($PSVersionTable.PSVersion)"
            foreach ($cmd in @("git", "pwsh", "pnpm", "starship", "zoxide", "fzf", "rg", "bat", "eza", "tmux", "psmux")) {
                $found = Get-Command $cmd -ErrorAction SilentlyContinue
                if ($found) { Write-Host "OK: $cmd -> $($found.Source)" -ForegroundColor Green }
                else { Write-Host "MISS: $cmd" -ForegroundColor Yellow }
            }
        }
        default { Write-Host "Unknown bb command: $Command" -ForegroundColor Red; bb help; return 1 }
    }
}

# 5. Vibe shortcuts
function vibe { back2vibing @args }
function vb { back2vibing @args }
