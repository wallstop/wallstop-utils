[CmdletBinding()]
param(
    [switch]$FilesOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

. (Join-Path -Path $PSScriptRoot -ChildPath "../Utils/Common/CompatibilityHelpers.ps1")
if (-not (Test-IsWindowsPlatform)) {
    Write-Verbose "AutoHotkey sign-in scripts only apply to Windows."
    return
}
. (Join-Path -Path $PSScriptRoot -ChildPath "AutoHotkeyProfile.ps1")

$baseDirectory = (Resolve-Path -LiteralPath (Join-Path -Path $PSScriptRoot -ChildPath "..")).Path
$baseDirectory = (Resolve-Path -LiteralPath (Join-Path -Path $baseDirectory -ChildPath "..")).Path
$snapshot = Join-Path -Path $baseDirectory -ChildPath "Config/.config"
$config = Join-Path -Path $HOME -ChildPath ".config"
$rollbackRoot = Join-Path -Path $env:LOCALAPPDATA -ChildPath "wallstop-utils/backups/AutoHotKey"
Restore-AutoHotkeyFiles -SnapshotDirectory $snapshot -ConfigDirectory $config -BackupRoot $rollbackRoot

if (-not $FilesOnly) {
    $runtime = Resolve-AutoHotkeyV2Executable
    $startup = [Environment]::GetFolderPath([Environment+SpecialFolder]::Startup)
    Install-AutoHotkeyStartup -ConfigDirectory $config -StartupDirectory $startup -Executable $runtime
}
Write-Host "Restored the managed AutoHotkey v2 profile."
