# windows/sync-ai-templates.ps1 - Copy AI tool templates for the CLIs the user selected
# Usage: sync-ai-templates.ps1 -Tools claude,codex,opencode,gemini

param(
    [Parameter(Mandatory = $true)]
    [string[]]$Tools
)

$ErrorActionPreference = "Stop"

$dotfilesDir = Split-Path $PSScriptRoot -Parent
$targets = @{
    claude   = @{ Name = "Claude";   Dir = (Join-Path $HOME ".claude") }
    opencode = @{ Name = "OpenCode"; Dir = (Join-Path $HOME ".config/opencode") }
    codex    = @{ Name = "Codex";    Dir = (Join-Path $HOME ".codex") }
    gemini   = @{ Name = "Gemini";   Dir = (Join-Path $HOME ".gemini") }
}

function Sync-AiToolTemplates {
    param(
        [string]$Name,
        [string]$SourceDir,
        [string]$TargetDir
    )

    if (!(Test-Path $SourceDir)) { return }
    if (!(Test-Path $TargetDir)) { New-Item -ItemType Directory $TargetDir -Force | Out-Null }

    $backupDir = Join-Path $HOME ".builtby.win/temp/backups"
    $timestamp = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    Write-Host "Copying $Name templates to $TargetDir..." -ForegroundColor Yellow
    Get-ChildItem -Path $SourceDir -Recurse -File | ForEach-Object {
        $relPath = $_.FullName.Substring($SourceDir.Length).TrimStart('\', '/')
        $destPath = Join-Path $TargetDir $relPath
        $destParent = Split-Path $destPath
        if (!(Test-Path $destParent)) { New-Item -ItemType Directory $destParent -Force | Out-Null }
        if (Test-Path $destPath) {
            if (!(Test-Path $backupDir)) { New-Item -ItemType Directory $backupDir -Force | Out-Null }
            $safeName = ($relPath -replace '[\\/]', '__')
            Copy-Item -Path $destPath -Destination (Join-Path $backupDir "${Name}__${safeName}.dotfiles-backup.${timestamp}") -Force
        }
        Copy-Item -Path $_.FullName -Destination $destPath -Force
    }
}

# -File passes "a,b" as one string; accept both forms.
foreach ($tool in ($Tools | ForEach-Object { $_ -split ',' } | Where-Object { $_ })) {
    $target = $targets[$tool.Trim().ToLower()]
    if (!$target) { continue }
    Sync-AiToolTemplates $target.Name (Join-Path $dotfilesDir "ai/tool-settings/$($tool.Trim().ToLower())") $target.Dir
}
