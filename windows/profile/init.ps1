# windows/profile/init.ps1 - Core integrations (cached & lazy for fast startup)

$dotfilesCacheDir = if ($env:LOCALAPPDATA) {
    Join-Path $env:LOCALAPPDATA "dotfiles\cache"
} else {
    Join-Path $HOME ".cache\dotfiles"
}
if (!(Test-Path $dotfilesCacheDir)) {
    New-Item -ItemType Directory -Force -Path $dotfilesCacheDir | Out-Null
}

# 1. Initialize Starship Prompt (cached by binary mtime)
$starshipCmd = Get-Command starship -ErrorAction SilentlyContinue
if ($env:TERM -ne 'dumb' -and $starshipCmd) {
    $starshipCache = Join-Path $dotfilesCacheDir "starship-init.ps1"
    $starshipMtime = (Get-Item $starshipCmd.Source).LastWriteTimeUtc
    if (!(Test-Path $starshipCache) -or $starshipMtime -gt (Get-Item $starshipCache).LastWriteTimeUtc) {
        # starship init powershell --print-full-init caches the full script so startup never spawns starship.exe
        (& $starshipCmd.Source init powershell --print-full-init | Out-String) | Set-Content -Path $starshipCache -Encoding UTF8
    }
    . $starshipCache
}

# 2. Initialize Zoxide (Smarter cd, cached by binary mtime)
$zoxideCmd = Get-Command zoxide -ErrorAction SilentlyContinue
if ($zoxideCmd) {
    $zoxideCache = Join-Path $dotfilesCacheDir "zoxide-init.ps1"
    $zoxideMtime = (Get-Item $zoxideCmd.Source).LastWriteTimeUtc
    if (!(Test-Path $zoxideCache) -or $zoxideMtime -gt (Get-Item $zoxideCache).LastWriteTimeUtc) {
        # zoxide init powershell
        (& $zoxideCmd.Source init powershell | Out-String) | Set-Content -Path $zoxideCache -Encoding UTF8
    }
    . $zoxideCache
}

# 3. Initialize Fnm (Fast Node Manager) — lazy-load via aliases\default so startup stays fast
if ($env:FNM_MULTISHELL_PATH -and (Test-Path $env:FNM_MULTISHELL_PATH)) {
    # fnm already initialized in this shell; do not shadow active multishell path.
} else {
    $fnmDefaultCandidates = @()
    if ($env:FNM_DIR) {
        $fnmDefaultCandidates += (Join-Path $env:FNM_DIR "aliases\default")
    }
    if ($env:APPDATA) {
        $fnmDefaultCandidates += (Join-Path $env:APPDATA "fnm\aliases\default")
    }
    if ($env:LOCALAPPDATA) {
        $fnmDefaultCandidates += (Join-Path $env:LOCALAPPDATA "fnm\aliases\default")
    }
    $fnmDefaultCandidates += (Join-Path $HOME ".fnm\aliases\default")

    $fnmDefaultDir = $fnmDefaultCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($fnmDefaultDir) {
        $pathParts = $env:Path -split ';'
        if ($pathParts -notcontains $fnmDefaultDir) {
            $env:Path = "$fnmDefaultDir;$env:Path"
        }

        function _BuiltbyInitFnm {
            Remove-Item Function:\fnm -ErrorAction SilentlyContinue
            $fnmBin = Get-Command fnm -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($fnmBin) {
                & $fnmBin.Source env --use-on-cd | Out-String | Invoke-Expression
            }
        }

        function fnm {
            _BuiltbyInitFnm
            $fnmBin = Get-Command fnm -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($fnmBin) {
                & $fnmBin.Source @args
            }
        }

        if ((Test-Path ".node-version") -or (Test-Path ".nvmrc")) {
            _BuiltbyInitFnm
        }
    } elseif (Get-Command fnm -ErrorAction SilentlyContinue) {
        # Initialize-NodeSession refreshes PATH before running fnm env --use-on-cd.
        Initialize-NodeSession
    }
}

# 4. PSReadLine & FZF Integration (only check already-loaded module; never scan disk on startup)
if (Get-Module PSReadLine) {
    if (Get-Command fzf -ErrorAction SilentlyContinue) {
        # CTRL-R - Paste the selected command from history into the command line
        Set-PSReadLineKeyHandler -Chord 'Ctrl+r' -ScriptBlock {
            $res = history | Select-Object -ExpandProperty CommandLine | fzf --tac --no-sort --exact
            if ($res) {
                [Microsoft.PowerShell.PSConsoleReadLine]::Insert($res)
            }
        }

        # CTRL-T - Paste the selected file path into the command line
        Set-PSReadLineKeyHandler -Chord 'Ctrl+t' -ScriptBlock {
            $res = fzf
            if ($res) {
                [Microsoft.PowerShell.PSConsoleReadLine]::Insert($res)
            }
        }
    }

    try {
        # History-based prediction (like zsh-autosuggestions)
        if ((Get-Command Set-PSReadLineOption).Parameters.ContainsKey('PredictionSource')) {
            Set-PSReadLineOption -PredictionSource History -ErrorAction Stop
        }
        # Better Tab completion (cycle through results)
        Set-PSReadLineKeyHandler -Chord Tab -Function MenuComplete -ErrorAction Stop
        # Colorize command prediction (dim gray)
        Set-PSReadLineOption -Colors @{ InlinePrediction = "$([char]0x1b)[38;5;238m" } -ErrorAction Stop
    } catch {
        # Some hosts or older PSReadLine versions do not support prediction options.
    }
}
