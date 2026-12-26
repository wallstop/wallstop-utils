Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# Only these reviewed scripts belong in the sign-in profile. Other .ahk files remain opt-in.
function Get-AutoHotkeySignInEntries {
    @{ FileName = "window-control.ahk"; ShortcutName = "Window Control.lnk"; TaskName = "Start Window Control" }
    @{ FileName = "komorebi-focus.ahk"; ShortcutName = "Komorebi Focus.lnk"; TaskName = "" }
}

function Get-ManagedAutoHotkeyScripts {
    [CmdletBinding()]
    param(
        [string]$SourceDirectory = $PSScriptRoot,
        [string]$SnapshotDirectory
    )

    foreach ($entry in Get-AutoHotkeySignInEntries) {
        $source = Join-Path -Path $SourceDirectory -ChildPath $entry.FileName
        if (-not (Test-Path -LiteralPath $source -PathType Leaf) -or
            [System.IO.File]::ReadAllText($source) -notmatch '\A(?:\s*;[^\n]*\n)*\s*#Requires\s+AutoHotkey\s+v2\b') {
            throw "E_AHK_PROFILE_SOURCE: Missing or invalid AutoHotkey v2 source '$source'."
        }
        $entry.Source = $source
        if ($SnapshotDirectory -and -not (Test-AutoHotkeyLocalCopy -Entry $entry -Directory $SnapshotDirectory)) {
            $snapshot = Join-Path -Path $SnapshotDirectory -ChildPath $entry.FileName
            throw "E_AHK_PROFILE_MISMATCH: '$snapshot' must match '$source' before restoring sign-in scripts."
        }
        [pscustomobject]$entry
    }
}

function Test-AutoHotkeyLocalCopy {
    param(
        [Parameter(Mandatory = $true)]$Entry,
        [Parameter(Mandatory = $true)][string]$Directory
    )

    $target = Join-Path -Path $Directory -ChildPath $Entry.FileName
    if (-not (Test-Path -LiteralPath $target)) { return $false }
    $item = Get-Item -LiteralPath $target -Force
    if ($item.PSIsContainer -or ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
        throw "E_AHK_PROFILE_PATH: Expected an ordinary script file at '$target'."
    }
    if ($item.Length -ne (Get-Item -LiteralPath $Entry.Source).Length) { return $false }
    return [System.Collections.StructuralComparisons]::StructuralEqualityComparer.Equals(
        [System.IO.File]::ReadAllBytes($target), [System.IO.File]::ReadAllBytes($Entry.Source)
    )
}

function Restore-AutoHotkeyFiles {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$SnapshotDirectory,
        [Parameter(Mandatory = $true)][string]$ConfigDirectory,
        [Parameter(Mandatory = $true)][string]$BackupRoot
    )

    $entries = @(Get-ManagedAutoHotkeyScripts -SnapshotDirectory $SnapshotDirectory)
    $previous = Join-Path -Path $BackupRoot -ChildPath ([guid]::NewGuid().ToString("N"))
    # Preserve edits outside .config before installing either file. Repeat restores are no-ops.
    $copies = @(
        foreach ($entry in $entries) {
            if (Test-AutoHotkeyLocalCopy -Entry $entry -Directory $ConfigDirectory) { continue }
            $target = Join-Path -Path $ConfigDirectory -ChildPath $entry.FileName
            if (Test-Path -LiteralPath $target -PathType Leaf) {
                [void][System.IO.Directory]::CreateDirectory($previous)
                Copy-Item -LiteralPath $target -Destination $previous -ErrorAction Stop
                Write-Host "Saved previous $($entry.FileName) in '$previous'."
            }
            $entry
        }
    )
    [void][System.IO.Directory]::CreateDirectory($ConfigDirectory)
    foreach ($entry in $copies) {
        Copy-Item -LiteralPath $entry.Source -Destination $ConfigDirectory -Force -ErrorAction Stop
    }
}

function Test-AutoHotkeyV2Executable {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    $version = (Get-Item -LiteralPath $Path).VersionInfo
    return $version.FileMajorPart -eq 2 -and $version.ProductName -eq "AutoHotkey"
}

function Resolve-AutoHotkeyV2Executable {
    [CmdletBinding()]
    param()

    . (Join-Path -Path $PSScriptRoot -ChildPath "../Utils/Common/ScoopInstallRootHelpers.ps1")
    $directories = @(
        foreach ($root in @(Get-ScoopInstallCandidateRoots)) {
            Join-Path -Path $root -ChildPath "apps/autohotkey/current/v2"
        }
        foreach ($root in @($env:ProgramFiles, $env:LOCALAPPDATA)) {
            if ($root) { Join-Path -Path $root -ChildPath "AutoHotkey/v2" }
        }
    )
    foreach ($directory in $directories) {
        foreach ($name in @("AutoHotkey64.exe", "AutoHotkey32.exe")) {
            $candidate = Join-Path -Path $directory -ChildPath $name
            if (Test-AutoHotkeyV2Executable -Path $candidate) {
                return $candidate
            }
        }
    }
    throw "E_AHK_V2_MISSING: Install AutoHotkey v2 (scoop install autohotkey) and rerun AutoHotkeyRestore.ps1."
}

function Get-AutoHotkeyLogonTask {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseCompatibleCommands', '',
        Justification = 'Get-ScheduledTask is used only on Windows to avoid duplicate logon launchers.')]
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Name)

    if (-not (Test-IsWindowsPlatform)) { return }
    Get-ScheduledTask -TaskPath "\" -ErrorAction Stop | Where-Object { $_.TaskName -eq $Name }
}

function Test-AutoHotkeyLogonTask {
    param([Parameter(Mandatory = $true)]$Entry)

    if (-not $Entry.TaskName) { return $false }
    # A previous setup may already launch Window Control from a repository checkout.
    $task = Get-AutoHotkeyLogonTask -Name $Entry.TaskName
    if ($null -eq $task) { return $false }
    $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    try {
        $accountNames = @([Environment]::UserName, $identity.Name, $identity.User.Value)
    }
    finally {
        $identity.Dispose()
    }
    $logon = @($task.Triggers | Where-Object {
            $_.Enabled -and $_.CimClass.CimClassName -eq "MSFT_TaskLogonTrigger" -and
            (-not $_.UserId -or $_.UserId -in $accountNames)
        })
    if ($task.State -ne "Disabled" -and $logon.Count -gt 0 -and
        $task.Principal.UserId -in $accountNames -and $task.Principal.LogonType -eq "Interactive") {
        foreach ($action in $task.Actions) {
            if ($action.PSObject.Properties.Name -notcontains "Execute") { continue }
            $program = ([string]$action.Execute).Trim('"')
            $scriptPath = ([string]$action.Arguments).Trim().Trim('"')
            if ([System.IO.Path]::GetFileName($program) -match '^AutoHotkey(?:32|64)?\.exe$' -and
                (Test-AutoHotkeyV2Executable -Path $program) -and
                [System.IO.Path]::GetFileName($scriptPath) -eq $Entry.FileName -and
                [System.IO.Path]::IsPathRooted($scriptPath) -and
                (Test-AutoHotkeyLocalCopy -Entry $Entry -Directory ([System.IO.Path]::GetDirectoryName($scriptPath)))) {
                return $true
            }
        }
    }
    throw "E_AHK_TASK_CONFLICT: Verify the account, logon trigger, v2 runtime and script contents of '$($Entry.TaskName)' before restoring."
}

function New-AutoHotkeyShortcutShell {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseCompatibleCommands', '',
        Justification = 'New-Object -ComObject is only available on Windows. The platform guard runs first.')]
    [CmdletBinding()]
    param()

    if (-not (Test-IsWindowsPlatform)) { throw "E_AHK_STARTUP_PLATFORM: Shortcuts require Windows." }
    return New-Object -ComObject WScript.Shell
}

function Install-AutoHotkeyStartup {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ConfigDirectory,
        [Parameter(Mandatory = $true)][string]$StartupDirectory,
        [Parameter(Mandatory = $true)][string]$Executable
    )

    $entries = @(Get-ManagedAutoHotkeyScripts -SnapshotDirectory $ConfigDirectory)
    if (-not (Test-Path -LiteralPath $StartupDirectory -PathType Container)) {
        throw "E_AHK_STARTUP_FOLDER: No Windows Startup folder at '$StartupDirectory'."
    }
    $shell = New-AutoHotkeyShortcutShell
    $pending = @(
        foreach ($entry in $entries) {
            $path = Join-Path -Path $StartupDirectory -ChildPath $entry.ShortcutName
            if (Test-AutoHotkeyLogonTask -Entry $entry) {
                if (Test-Path -LiteralPath $path) {
                    throw "E_AHK_TASK_CONFLICT: Found both '$path' and '$($entry.TaskName)'. Keep one launcher."
                }
                continue
            }
            $scriptPath = Join-Path -Path $ConfigDirectory -ChildPath $entry.FileName
            $arguments = '/ErrorStdOut "{0}"' -f $scriptPath
            $shortcut = $shell.CreateShortcut($path)
            if (Test-Path -LiteralPath $path) {
                if ($shortcut.TargetPath -ne $Executable -or $shortcut.Arguments -ne $arguments) {
                    throw "E_AHK_SHORTCUT_CONFLICT: Existing shortcut '$path' has a different target or arguments. Inspect it before retrying."
                }
                continue
            }
            $shortcut.TargetPath = $Executable
            $shortcut.WorkingDirectory = $ConfigDirectory
            $shortcut.Arguments = $arguments
            $shortcut.Description = "Start $($entry.FileName) at sign-in."
            $shortcut
        }
    )
    foreach ($shortcut in $pending) {
        $shortcut.Save()
    }
}
