Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$baseDirectory = (Resolve-Path -LiteralPath (Join-Path -Path $PSScriptRoot -ChildPath "..") -ErrorAction Stop).Path
$baseDirectory = (Resolve-Path -LiteralPath (Join-Path -Path $baseDirectory -ChildPath "..") -ErrorAction Stop).Path
. (Join-Path -Path $baseDirectory -ChildPath "Scripts/Utils/Common/CompatibilityHelpers.ps1")

Push-Location -LiteralPath $baseDirectory
try {
    $configDir = Join-Path -Path $HOME -ChildPath ".config"
    $backupDir = Join-Path -Path (Join-Path -Path $baseDirectory -ChildPath "Config") -ChildPath ".config"

    if (-not (Test-Path -LiteralPath $backupDir -PathType Container)) {
        Write-Error "E_CONFIG_RESTORE_BACKUP_MISSING: Backup directory not found at '$backupDir'."
        exit 1
    }

    if (-not (Test-Path -LiteralPath $configDir -PathType Container)) {
        Write-Host ".config directory not found, creating it at: $configDir"
        [System.IO.Directory]::CreateDirectory($configDir) | Out-Null
    }

    $backupItems = @(Get-ChildItem -LiteralPath $backupDir -Force -ErrorAction Stop)
    if ($backupItems.Count -eq 0) {
        Write-Error "E_CONFIG_RESTORE_EMPTY_BACKUP: Backup directory is empty: $backupDir"
        exit 1
    }

    Write-Verbose (
        "Config restore diagnostics: backupDir='{0}', configDir='{1}', backupItems={2}" -f
        $backupDir,
        $configDir,
        $backupItems.Count
    )

    # Direct .config restores must preserve local edits too. Register sign-in separately.
    . (Join-Path -Path $baseDirectory -ChildPath "Scripts/AutoHotKey/AutoHotkeyProfile.ps1")
    $managedNames = @(Get-AutoHotkeySignInEntries | ForEach-Object { $_.FileName })
    if (Test-IsWindowsPlatform) {
        $rollbackRoot = Join-Path -Path $env:LOCALAPPDATA -ChildPath "wallstop-utils/backups/AutoHotKey"
        Restore-AutoHotkeyFiles -SnapshotDirectory $backupDir -ConfigDirectory $configDir -BackupRoot $rollbackRoot
    }

    try {
        foreach ($backupItem in $backupItems) {
            if ($backupItem.Name -in $managedNames) { continue }
            Copy-Item -LiteralPath $backupItem.FullName -Destination $configDir -Recurse -Force
        }
        Write-Host ".config directory restored from backup successfully." -ForegroundColor Green
    }
    catch {
        Write-Error ("E_CONFIG_RESTORE_COPY_FAILED: Failed to restore .config from '{0}' to '{1}': {2}" -f $backupDir, $configDir, $_.Exception.Message)
        exit 1
    }
}
finally {
    Pop-Location
}
