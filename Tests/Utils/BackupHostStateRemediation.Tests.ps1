Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

BeforeAll {
    $script:repoRoot = (Resolve-Path -LiteralPath (Join-Path -Path $PSScriptRoot -ChildPath "../..")).Path
    $script:runbookPath = Join-Path -Path $script:repoRoot -ChildPath "docs/operator-runbooks/backup-host-state.md"
    $script:profileRepairPath = Join-Path -Path $script:repoRoot -ChildPath "Scripts/Powershell/Repair-PowerShellProfilePortability.ps1"
    $script:komorebiRepairPath = Join-Path -Path $script:repoRoot -ChildPath "Scripts/Komorebi/Repair-KomorebiBackupSource.ps1"
    $script:tempRoot = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ("wallstop-backup-remediation-tests-" + [guid]::NewGuid().ToString("N"))
    [System.IO.Directory]::CreateDirectory($script:tempRoot) | Out-Null

    . (Join-Path -Path $script:repoRoot -ChildPath "Scripts/Utils/Common/CompatibilityHelpers.ps1")
    $script:pwshExecutable = Resolve-PowerShellExecutablePath

    function Invoke-RemediationScriptBounded {
        # Runs a remediation script in an isolated child pwsh with a bounded wait, avoiding both
        # the Start-Process exit-code population race, its unbounded -Wait hang risk, and the
        # -ArgumentList spaced-path mangling hazard (arguments go through
        # Set-PortableProcessArguments on a ProcessStartInfo instead).
        param(
            [Parameter(Mandatory = $true)]
            [string[]]$ArgumentList,

            [Parameter(Mandatory = $false)]
            [int]$TimeoutSeconds = 60
        )

        $processStartInfo = New-Object System.Diagnostics.ProcessStartInfo
        $processStartInfo.FileName = $script:pwshExecutable
        $processStartInfo.UseShellExecute = $false
        Set-PortableProcessArguments -StartInfo $processStartInfo -ArgumentList $ArgumentList

        $childProcess = [System.Diagnostics.Process]::Start($processStartInfo)
        $didExit = $childProcess.WaitForExit($TimeoutSeconds * 1000)
        if (-not $didExit) {
            $childProcess.Kill()
            throw "Remediation script did not exit within ${TimeoutSeconds}s: $($ArgumentList -join ' ')"
        }

        return $childProcess.ExitCode
    }
}

AfterAll {
    if (Test-Path -LiteralPath $script:tempRoot -PathType Container) {
        Remove-Item -LiteralPath $script:tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe "Backup host-state remediation" {
    It "documents explicit, non-bypassing recovery commands" {
        $content = (Get-Content -LiteralPath $script:runbookPath -Raw) -replace "`r", ""

        $content | Should -Match "Repair-PowerShellProfilePortability\.ps1"
        $content | Should -Match "Repair-KomorebiBackupSource\.ps1"
        $content | Should -Match "-Apply"
        $content | Should -Match "timestamped copy"
        $content | Should -Match "must not silently substitute"
        $content | Should -Not -Match "git\s+commit\s+--no-verify"
    }

    It "links both backup failures to the operator runbook and remediation scripts" {
        $powershellBackup = Get-Content -LiteralPath (Join-Path -Path $script:repoRoot -ChildPath "Scripts/Powershell/PowershellBackup.ps1") -Raw
        $komorebiHelpers = Get-Content -LiteralPath (Join-Path -Path $script:repoRoot -ChildPath "Scripts/Komorebi/KomorebiProfileHelpers.ps1") -Raw

        $powershellBackup | Should -Match "https://github\.com/wallstop/wallstop-utils/blob/main/docs/operator-runbooks/backup-host-state\.md"
        $powershellBackup | Should -Match "Repair-PowerShellProfilePortability\.ps1\s+-ProfilePath\s+'\{1\}'\s+-Apply"
        $komorebiHelpers | Should -Match "https://github\.com/wallstop/wallstop-utils/blob/main/docs/operator-runbooks/backup-host-state\.md"
        $komorebiHelpers | Should -Match "Repair-KomorebiBackupSource\.ps1\s+-ProfileName"
    }

    It "parses remediation scripts without errors" {
        foreach ($path in @($script:profileRepairPath, $script:komorebiRepairPath)) {
            $tokens = $null
            $parseErrors = $null
            [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$parseErrors) | Out-Null
            $parseErrors.Count | Should -Be 0 -Because $path
        }
    }

    It "replaces a drifted host profile from the validated repository source and preserves a timestamped backup" {
        . (Join-Path -Path $script:repoRoot -ChildPath "Scripts/Utils/Common/PSReadLineProfilePortabilityHelpers.ps1")

        $destination = Join-Path -Path $script:tempRoot -ChildPath "self-heal/Documents/PowerShell/Microsoft.PowerShell_profile.ps1"
        $driftedContent = "Set-PSReadLineOption -PredictionSource History`nSet-PSReadLineOption -PredictionViewStyle InlineView`n"
        $destinationDirectory = [System.IO.Path]::GetDirectoryName($destination)
        [void][System.IO.Directory]::CreateDirectory($destinationDirectory)
        [System.IO.File]::WriteAllText($destination, $driftedContent, [System.Text.UTF8Encoding]::new($false))

        $repositorySource = Join-Path -Path $script:repoRoot -ChildPath "Config/Powershell/CurrentUserCurrentHost_Microsoft.PowerShell_profile.ps1"
        $repairResult = Restore-PowerShellProfileFromValidatedSource -ProfilePath $destination -RepositoryProfilePath $repositorySource

        $repairResult.Repaired | Should -BeTrue
        @(Get-PSReadLineProfilePortabilityViolation -Path $destination) | Should -HaveCount 0

        $backupFiles = @(Get-ChildItem -LiteralPath $destinationDirectory -Filter "*.pre-portability-repair-*.bak" -File)
        $backupFiles.Count | Should -Be 1
        $repairResult.BackupPath | Should -Be $backupFiles[0].FullName
        (Get-Content -LiteralPath $backupFiles[0].FullName -Raw) | Should -Be $driftedContent
    }

    It "fails closed when the repository repair source is itself non-portable" {
        . (Join-Path -Path $script:repoRoot -ChildPath "Scripts/Utils/Common/PSReadLineProfilePortabilityHelpers.ps1")

        $destination = Join-Path -Path $script:tempRoot -ChildPath "bad-source/profile.ps1"
        $originalDestinationContent = "# untouched destination`n"
        [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($destination))
        [System.IO.File]::WriteAllText($destination, $originalDestinationContent, [System.Text.UTF8Encoding]::new($false))
        $nonPortableSource = Join-Path -Path $script:tempRoot -ChildPath "bad-source/non-portable-repo-profile.ps1"
        [System.IO.File]::WriteAllText($nonPortableSource, "Set-PSReadLineOption -PredictionSource History`n", [System.Text.UTF8Encoding]::new($false))

        { Restore-PowerShellProfileFromValidatedSource -ProfilePath $destination -RepositoryProfilePath $nonPortableSource } |
            Should -Throw "E_PSREADLINE_PROFILE_REPAIR_SOURCE_NOT_PORTABLE*"
        (Get-Content -LiteralPath $destination -Raw) | Should -Be $originalDestinationContent
    }

    It "declines to repair a profile from itself instead of looping on an unfixable target" {
        . (Join-Path -Path $script:repoRoot -ChildPath "Scripts/Utils/Common/PSReadLineProfilePortabilityHelpers.ps1")

        $repositorySource = Join-Path -Path $script:repoRoot -ChildPath "Config/Powershell/CurrentUserCurrentHost_Microsoft.PowerShell_profile.ps1"
        $sourceContent = Get-Content -LiteralPath $repositorySource -Raw

        $repairResult = Restore-PowerShellProfileFromValidatedSource -ProfilePath $repositorySource -RepositoryProfilePath $repositorySource

        $repairResult.Repaired | Should -BeFalse
        (Get-Content -LiteralPath $repositorySource -Raw) | Should -Be $sourceContent
    }

    It "repairs a selected profile only when explicitly applied and preserves the old file" {
        $destination = Join-Path -Path $script:tempRoot -ChildPath "PowerShell/Microsoft.PowerShell_profile.ps1"
        $destinationDirectory = [System.IO.Path]::GetDirectoryName($destination)
        [System.IO.Directory]::CreateDirectory($destinationDirectory) | Out-Null
        [System.IO.File]::WriteAllText($destination, "# old profile`n", [System.Text.UTF8Encoding]::new($false))

        $repairExitCode = Invoke-RemediationScriptBounded -ArgumentList @(
            "-NoLogo", "-NoProfile", "-File", $script:profileRepairPath,
            "-ProfilePath", $destination, "-Apply"
        )
        $repairExitCode | Should -Be 0
        Test-Path -LiteralPath $destination -PathType Leaf | Should -BeTrue
        @(Get-ChildItem -LiteralPath $destinationDirectory -Filter "*.pre-portability-repair-*.bak" -File) | Should -HaveCount 1
        # The validated repository profile is intentionally EditMode-only
        # (PSReadLine 2.3+ already defaults to HistoryAndPlugin prediction);
        # the repair source must still be capability-guarded.
        (Get-Content -LiteralPath $destination -Raw) | Should -Match "Parameters\.ContainsKey\('EditMode'\)"
    }

    It "repairs a selected Komorebi source into an explicit destination" {
        $destination = Join-Path -Path $script:tempRoot -ChildPath "komorebi-user"
        [System.IO.Directory]::CreateDirectory($destination) | Out-Null

        $komorebiExitCode = Invoke-RemediationScriptBounded -ArgumentList @(
            "-NoLogo", "-NoProfile", "-File", $script:komorebiRepairPath,
            "-ProfileName", "default", "-UserProfileRoot", $destination, "-Apply"
        )
        $komorebiExitCode | Should -Be 0
        foreach ($fileName in @("applications.json", "komorebi.bar.json", "komorebi.json")) {
            Test-Path -LiteralPath (Join-Path -Path $destination -ChildPath $fileName) -PathType Leaf | Should -BeTrue
        }
    }
}


Describe "Managed AutoHotkey profile" {
    BeforeAll {
        . (Join-Path -Path $script:repoRoot -ChildPath "Scripts/AutoHotKey/AutoHotkeyProfile.ps1")
        $script:ahkSnapshot = Join-Path -Path $script:repoRoot -ChildPath "Config/.config"
    }

    BeforeEach {
        $sandbox = Join-Path -Path $script:tempRoot -ChildPath ([guid]::NewGuid().ToString("N"))
        $config = Join-Path -Path $sandbox -ChildPath "home [test]/.config"
        $previous = Join-Path -Path $sandbox -ChildPath "previous"
        $startup = Join-Path -Path $sandbox -ChildPath "Startup Folder"
        [void][System.IO.Directory]::CreateDirectory($startup)
        [void][System.IO.Directory]::CreateDirectory($config)
        $focus = Join-Path -Path $config -ChildPath "komorebi-focus.ahk"
        $control = Join-Path -Path $config -ChildPath "window-control.ahk"
    }

    It "keeps both snapshots identical to the v2 sources and excludes optional hotkeys" {
        $managed = @(Get-ManagedAutoHotkeyScripts -SnapshotDirectory $script:ahkSnapshot)
        $managed.Count | Should -Be 2
        $managed.FileName | Should -Contain "komorebi-focus.ahk"
        $managed.FileName | Should -Contain "window-control.ahk"
        $restore = Get-Content -LiteralPath (Join-Path -Path $script:repoRoot -ChildPath "Scripts/Restore.ps1") -Raw
        $restore | Should -Match 'Config/ConfigRestore\.ps1[\s\S]*AutoHotKey/AutoHotkeyRestore\.ps1["\s;]+SupportedPlatforms\s*=\s*@\("Windows"\)'
    }

    It "preserves local edits once, leaves unrelated hotkeys alone, and restores from a clean profile" {
        $other = Join-Path -Path $config -ChildPath "personal.ahk"
        [System.IO.File]::WriteAllText($other, "custom")
        [System.IO.File]::WriteAllText($control, "old copy")
        1..2 | ForEach-Object {
            Restore-AutoHotkeyFiles -SnapshotDirectory $script:ahkSnapshot -ConfigDirectory $config -BackupRoot $previous
        }
        @(Get-ManagedAutoHotkeyScripts -SnapshotDirectory $config).Count | Should -Be 2
        [System.IO.File]::ReadAllText($other) | Should -BeExactly "custom"
        $kept = @(Get-ChildItem -LiteralPath $previous -Recurse -File)
        $kept.Count | Should -Be 1
        [System.IO.File]::ReadAllText($kept[0].FullName) | Should -BeExactly "old copy"
    }

    It "rejects a missing or edited second snapshot before replacing the first local file" {
        [System.IO.File]::WriteAllText($control, "leave this alone")
        $candidate = Join-Path -Path $sandbox -ChildPath "snapshot"
        [void][System.IO.Directory]::CreateDirectory($candidate)
        Copy-Item -LiteralPath (Join-Path -Path $script:ahkSnapshot -ChildPath "window-control.ahk") -Destination $candidate
        foreach ($state in @("missing", "edited")) {
            if ($state -eq "edited") {
                $bytes = [System.IO.File]::ReadAllBytes((Join-Path -Path $script:ahkSnapshot -ChildPath "komorebi-focus.ahk"))
                $bytes[0] = 32
                [System.IO.File]::WriteAllBytes((Join-Path -Path $candidate -ChildPath "komorebi-focus.ahk"), $bytes)
            }
            { Restore-AutoHotkeyFiles -SnapshotDirectory $candidate -ConfigDirectory $config -BackupRoot $previous } |
                Should -Throw "*E_AHK_PROFILE_MISMATCH*"
            [System.IO.File]::ReadAllText($control) | Should -BeExactly "leave this alone"
            Test-Path -LiteralPath $focus | Should -BeFalse
        }
    }

    It "restores general config and handles sign-in files for Windows=<WindowsProfile>" -TestCases @(
        @{ WindowsProfile = $true }, @{ WindowsProfile = $false }
    ) {
        param($WindowsProfile)
        if ($WindowsProfile -and -not (Test-IsWindowsPlatform)) { Set-ItResult -Skipped -Because "Windows host backup"; return }
        $fixture = Join-Path -Path $sandbox -ChildPath "fixture"
        $paths = @(
            "Scripts/Config/ConfigBackup.ps1", "Scripts/Config/ConfigRestore.ps1",
            "Scripts/Utils/Common/CompatibilityHelpers.ps1", "Scripts/AutoHotKey/AutoHotkeyProfile.ps1"
        )
        if ($WindowsProfile) {
            $paths += @("Scripts/AutoHotKey/window-control.ahk", "Scripts/AutoHotKey/komorebi-focus.ahk")
        }
        foreach ($relativePath in $paths) {
            $destination = Join-Path -Path $fixture -ChildPath $relativePath
            [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($destination))
            Copy-Item -LiteralPath (Join-Path -Path $script:repoRoot -ChildPath $relativePath) -Destination $destination
        }
        [System.IO.File]::WriteAllText($control, "legacy")
        [System.IO.File]::WriteAllText((Join-Path -Path $config -ChildPath "whkdrc"), "alt + left : komorebic focus left")
        $driver = Join-Path -Path $sandbox -ChildPath "isolated.ps1"
        $driverText = @'
param([string]$ProfileRoot, [string]$ConfigScript)
$ErrorActionPreference = "Stop"
Set-Variable -Name HOME -Value $ProfileRoot -Force -Scope Script
if ($HOME -ne $ProfileRoot) { throw "Test profile unavailable" }
$env:LOCALAPPDATA = Join-Path -Path $ProfileRoot -ChildPath "Local"
& (Join-Path -Path $PSScriptRoot -ChildPath "fixture/Scripts/Config/$ConfigScript")
if (-not $?) { exit 1 }
'@
        [System.IO.File]::WriteAllText($driver, $driverText, [System.Text.UTF8Encoding]::new($false))
        $profileRoot = Split-Path -Path $config -Parent
        $arguments = @("-NoLogo", "-NoProfile", "-File", $driver, $profileRoot)
        $snapshot = Join-Path -Path $fixture -ChildPath "Config/.config"
        if (-not $WindowsProfile) {
            $compatibility = Join-Path -Path $fixture -ChildPath "Scripts/Utils/Common/CompatibilityHelpers.ps1"
            [System.IO.File]::WriteAllText($compatibility, 'function Test-IsWindowsPlatform { return $false }')
            [void][System.IO.Directory]::CreateDirectory($snapshot)
            [System.IO.File]::WriteAllText((Join-Path -Path $snapshot -ChildPath "whkdrc"), "restored")
            [System.IO.File]::WriteAllText((Join-Path -Path $snapshot -ChildPath "window-control.ahk"), "Windows only")
            (Invoke-RemediationScriptBounded -ArgumentList ($arguments + "ConfigRestore.ps1")) | Should -Be 0
            [System.IO.File]::ReadAllText($control) | Should -BeExactly "legacy"
            [System.IO.File]::ReadAllText((Join-Path -Path $config -ChildPath "whkdrc")) | Should -BeExactly "restored"
            return
        }
        (Invoke-RemediationScriptBounded -ArgumentList ($arguments + "ConfigBackup.ps1")) | Should -Be 0
        [System.IO.File]::ReadAllText($control) | Should -BeExactly "legacy"
        Test-Path -LiteralPath $focus | Should -BeFalse
        @(Get-ManagedAutoHotkeyScripts -SnapshotDirectory $snapshot).Count | Should -Be 2
        (Invoke-RemediationScriptBounded -ArgumentList ($arguments + "ConfigRestore.ps1")) | Should -Be 0
        @(Get-ManagedAutoHotkeyScripts -SnapshotDirectory $config).Count | Should -Be 2
        [System.IO.File]::ReadAllText((Join-Path -Path $config -ChildPath "whkdrc")) | Should -BeExactly "alt + left : komorebic focus left"
    }

    It "creates the sign-in links once and honors an existing window control task" {
        if (-not (Test-IsWindowsPlatform)) { Set-ItResult -Skipped -Because "Uses Windows shortcuts"; return }
        Restore-AutoHotkeyFiles -SnapshotDirectory $script:ahkSnapshot -ConfigDirectory $config -BackupRoot $previous
        $shell = New-AutoHotkeyShortcutShell
        foreach ($hasTask in @($true, $false)) {
            $folder = Join-Path -Path $startup -ChildPath "Task-$hasTask"
            [void][System.IO.Directory]::CreateDirectory($folder)
            $script:fakeTask = $null
            if ($hasTask) {
                $fakeProgram = Join-Path -Path $folder -ChildPath "AutoHotkey64.exe"
                [System.IO.File]::WriteAllText($fakeProgram, "test fixture")
                $script:fakeTask = [pscustomobject]@{
                    State = "Ready"
                    Principal = @{ UserId = [Environment]::UserName; LogonType = "Interactive" }
                    Triggers = @(@{ Enabled = $true; UserId = $null; CimClass = @{ CimClassName = "MSFT_TaskLogonTrigger" } })
                    Actions = @([pscustomobject]@{ Execute = $fakeProgram; Arguments = ('"{0}"' -f $control) })
                }
            }
            Mock Get-AutoHotkeyLogonTask { $script:fakeTask }
            Mock Test-AutoHotkeyV2Executable { [System.IO.Path]::GetFileName($Path) -eq "AutoHotkey64.exe" }
            foreach ($round in 1..2) {
                Install-AutoHotkeyStartup -ConfigDirectory $config -StartupDirectory $folder -Executable $script:pwshExecutable
            }
            $links = @(Get-ChildItem -LiteralPath $folder -File -Filter "*.lnk")
            $links.Count | Should -Be (2 - [int]$hasTask)
            $link = $shell.CreateShortcut((Join-Path -Path $folder -ChildPath "Komorebi Focus.lnk"))
            $link.TargetPath | Should -Be $script:pwshExecutable
            $link.Arguments | Should -Be ('/ErrorStdOut "{0}"' -f $focus)
            $link.WorkingDirectory | Should -Be $config
            if ($hasTask) {
                $script:fakeTask.State = "Disabled"
                { Install-AutoHotkeyStartup -ConfigDirectory $config -StartupDirectory $folder -Executable $script:pwshExecutable } |
                    Should -Throw "*E_AHK_TASK_CONFLICT*"
                $script:fakeTask.State = "Ready"
                $script:fakeTask.Principal.UserId = "other-user"
                { Install-AutoHotkeyStartup -ConfigDirectory $config -StartupDirectory $folder -Executable $script:pwshExecutable } |
                    Should -Throw "*E_AHK_TASK_CONFLICT*"
                $script:fakeTask.Principal.UserId = [Environment]::UserName
                $script:fakeTask.Triggers[0].UserId = "other-user"
                { Install-AutoHotkeyStartup -ConfigDirectory $config -StartupDirectory $folder -Executable $script:pwshExecutable } |
                    Should -Throw "*E_AHK_TASK_CONFLICT*"
                $script:fakeTask.Triggers[0].UserId = [Environment]::UserName
                $script:fakeTask.Actions[0].Execute = Join-Path -Path $folder -ChildPath "AutoHotkey.exe"
                { Install-AutoHotkeyStartup -ConfigDirectory $config -StartupDirectory $folder -Executable $script:pwshExecutable } |
                    Should -Throw "*E_AHK_TASK_CONFLICT*"
                $script:fakeTask.Actions[0].Execute = $fakeProgram
                $script:fakeTask.Actions[0].Arguments = Join-Path -Path $previous -ChildPath "window-control.ahk"
                { Install-AutoHotkeyStartup -ConfigDirectory $config -StartupDirectory $folder -Executable $script:pwshExecutable } |
                    Should -Throw "*E_AHK_TASK_CONFLICT*"
                [void][System.IO.Directory]::CreateDirectory($previous)
                [System.IO.File]::WriteAllText($script:fakeTask.Actions[0].Arguments, "#Requires AutoHotkey v2.0")
                { Install-AutoHotkeyStartup -ConfigDirectory $config -StartupDirectory $folder -Executable $script:pwshExecutable } |
                    Should -Throw "*E_AHK_TASK_CONFLICT*"
                Copy-Item -LiteralPath $control -Destination $previous -Force
                Install-AutoHotkeyStartup -ConfigDirectory $config -StartupDirectory $folder -Executable $script:pwshExecutable
                @(Get-ChildItem -LiteralPath $folder -File -Filter "*.lnk").Count | Should -Be 1
            }
        }
    }

    It "preserves conflicting shortcuts without leaving another launcher behind" {
        if (-not (Test-IsWindowsPlatform)) { Set-ItResult -Skipped -Because "Uses Windows shortcuts"; return }
        Restore-AutoHotkeyFiles -SnapshotDirectory $script:ahkSnapshot -ConfigDirectory $config -BackupRoot $previous
        Mock Test-AutoHotkeyLogonTask { $false }
        $path = Join-Path -Path $startup -ChildPath "Komorebi Focus.lnk"
        $link = (New-AutoHotkeyShortcutShell).CreateShortcut($path)
        $link.TargetPath = $script:pwshExecutable
        $link.Arguments = "-NoLogo"
        $link.Save()
        $original = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($path))
        { Install-AutoHotkeyStartup -ConfigDirectory $config -StartupDirectory $startup -Executable $script:pwshExecutable } |
            Should -Throw "*E_AHK_SHORTCUT_CONFLICT*"
        [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($path)) | Should -BeExactly $original
        @(Get-ChildItem -LiteralPath $startup -File).Count | Should -Be 1
    }
}
