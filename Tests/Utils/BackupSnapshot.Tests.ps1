Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

BeforeAll {
    $script:root = (Resolve-Path -LiteralPath (Join-Path -Path $PSScriptRoot -ChildPath "../..")).Path
    . (Join-Path -Path $script:root -ChildPath "Scripts/Utils/Common/CompatibilityHelpers.ps1")
    $script:gitCommand = Get-Command -Name "git" -ErrorAction SilentlyContinue
    if (-not $script:gitCommand) { throw "E_TEST_GIT_NOT_AVAILABLE: git is required for the backup integration tests." }

    function Invoke-FixtureGit {
        param([string]$Directory, [string[]]$Arguments)
        $ErrorActionPreference = "Continue"
        $errorPath = Join-Path -Path $TestDrive -ChildPath "git-stderr.txt"
        $output = @(& $script:gitCommand.Source -C $Directory @Arguments 2>$errorPath)
        if ($LASTEXITCODE -ne 0) {
            $details = Get-Content -LiteralPath $errorPath -Raw
            throw "Fixture git $($Arguments -join ' ') failed. $details"
        }
        return $output
    }

    function Invoke-FixtureBackup {
        param([string]$ScriptPath, [string]$Scenario)
        $start = New-Object System.Diagnostics.ProcessStartInfo
        $start.FileName = (Get-Process -Id $PID).Path
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        Set-PortableProcessEnvironmentVariable -StartInfo $start -Name "BACKUP_FIXTURE_SCENARIO" -Value $Scenario
        $arguments = @("-NoLogo", "-NoProfile", "-NonInteractive", "-File", $ScriptPath)
        if ($Scenario -ne "Partial") { $arguments += "-Unattended" }
        Set-PortableProcessArguments -StartInfo $start -ArgumentList $arguments
        $child = [System.Diagnostics.Process]::Start($start)
        try {
            $stdout = $child.StandardOutput.ReadToEndAsync()
            $stderr = $child.StandardError.ReadToEndAsync()
            if (-not $child.WaitForExit(90000)) {
                Stop-ProcessTreePortably -Process $child
                throw "E_TEST_TIMEOUT: synthetic backup exceeded 90 seconds."
            }
            if (-not $stdout.Wait(5000) -or -not $stderr.Wait(5000)) { throw "E_TEST_CAPTURE_TIMEOUT: synthetic backup." }
            return [pscustomobject]@{ ExitCode = $child.ExitCode; Output = $stdout.Result + $stderr.Result }
        }
        finally {
            $child.Dispose()
        }
    }
}

Describe "Local backup snapshots" {
    BeforeEach {
        $savedGitEnvironment = @{}
        foreach ($name in @("GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_COMMON_DIR", "WALLSTOP_BACKUP_UNATTENDED")) {
            $savedGitEnvironment[$name] = [Environment]::GetEnvironmentVariable($name)
            Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
        }
        $sandbox = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString("N"))
        $source = Join-Path -Path $sandbox -ChildPath "source with spaces"
        $remote = Join-Path -Path $sandbox -ChildPath "remote.git"
        [void][System.IO.Directory]::CreateDirectory($source)
        Invoke-FixtureGit $source @("init", "-q", "-b", "main") | Out-Null
        Invoke-FixtureGit $source @("config", "user.name", "Backup Test")
        Invoke-FixtureGit $source @("config", "user.email", "backup@example.invalid")
        Invoke-FixtureGit $source @("config", "commit.gpgSign", "false")
        Invoke-FixtureGit $source @("config", "core.autocrlf", "false")
        foreach ($relative in @(
                ".gitignore", "Scripts/Backup.ps1", "Scripts/Utils/Common/DiagnosticsHelpers.ps1",
                "Scripts/Utils/Common/CompatibilityHelpers.ps1", "Scripts/Utils/Common/BackupSecretHygieneHelpers.ps1",
                "Scripts/Utils/Common/CanonicalJsonHelpers.ps1"
            )) {
            $destination = Join-Path -Path $source -ChildPath $relative
            [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($destination))
            Copy-Item -LiteralPath (Join-Path -Path $script:root -ChildPath $relative) -Destination $destination
        }
        # Only the orchestrator and its libraries are real. Every update, restart
        # and application-specific step in this repository is an inert fixture.
        $backup = Join-Path -Path $source -ChildPath "Scripts/Backup.ps1"
        $definitions = [regex]::Matches([System.IO.File]::ReadAllText($backup), 'RelativeScriptPath = "([^"]+)"')
        $definitions.Count | Should -BeGreaterThan 0
        foreach ($definition in $definitions) {
            $step = Join-Path -Path $source -ChildPath ("Scripts/" + $definition.Groups[1].Value)
            [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($step))
            [System.IO.File]::WriteAllText($step, "exit 0")
        }
        $generator = @'
$ErrorActionPreference = "Stop"
$scripts = [System.IO.Path]::GetDirectoryName($PSScriptRoot)
if ((Get-Location).Path -eq $scripts) { throw "A child could lock the temporary checkout." }
$config = Join-Path -Path $PSScriptRoot -ChildPath "../../Config"
[System.IO.File]::WriteAllText((Join-Path -Path $config -ChildPath "captured.txt"), "managed")
foreach ($relative in @(".config/ludo/install_id", ".config/ludo/telemetry-queue.jsonl", ".config/opencode/cli.json.bak-123", ".config/opencode/cli.json.workaround-123")) {
    $file = Join-Path -Path $config -ChildPath $relative
    [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($file))
    [System.IO.File]::WriteAllText($file, "local only")
}
if ($env:BACKUP_FIXTURE_SCENARIO -eq "Guard") {
    [System.IO.File]::WriteAllText((Join-Path -Path $config -ChildPath ".config/blocked.ahk"), "blocked")
}
if ($env:BACKUP_FIXTURE_SCENARIO -eq "Partial") { throw "synthetic failure" }
'@
        [System.IO.File]::WriteAllText((Join-Path -Path $source -ChildPath "Scripts/Config/ConfigBackup.ps1"), $generator)
        $profileStep = @'
param([switch]$PreserveHostProfile)
if ($env:BACKUP_FIXTURE_SCENARIO -eq "Sync") { Write-Host "Preserve profile = $PreserveHostProfile" }
'@
        [System.IO.File]::WriteAllText((Join-Path -Path $source -ChildPath "Scripts/Powershell/PowershellBackup.ps1"), $profileStep)
        foreach ($path in @("PowerToys/PowerToysBackup.ps1", "WinGet/WinGetUpdate.ps1")) {
            $failure = 'if ($env:BACKUP_FIXTURE_SCENARIO -eq "Sync") { throw "synthetic failure" }'
            [System.IO.File]::WriteAllText((Join-Path -Path $source -ChildPath "Scripts/$path"), $failure)
        }
        $publish = @'
param([string]$SnapshotRoot, [string]$BaseCommit, [string[]]$SuccessfulSteps, [switch]$Publish)
if (-not $Publish -or $BaseCommit -notmatch '^[a-f0-9]{40}$' -or
    -not (Test-Path -LiteralPath (Join-Path -Path $SnapshotRoot -ChildPath "Config/captured.txt"))) { throw "Bad handoff" }
Write-Host "Exported = $($SuccessfulSteps -join ',')"
throw "E_FIXTURE_SYNC_FAILURE"
'@
        [System.IO.File]::WriteAllText((Join-Path -Path $source -ChildPath "Scripts/Sync-PortableSettings.ps1"), $publish)
        $checker = Join-Path -Path $source -ChildPath "Scripts/Utils/Quality/Invoke-WindowsLanguageChecks.ps1"
        [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($checker))
        [System.IO.File]::WriteAllText($checker, "exit 1")
        $config = Join-Path -Path $source -ChildPath "Config"
        [void][System.IO.Directory]::CreateDirectory($config)
        [System.IO.File]::WriteAllText((Join-Path -Path $config -ChildPath "existing.txt"), "original")
        Invoke-FixtureGit $source @("add", "--", ".gitignore", "Scripts", "Config")
        Invoke-FixtureGit $source @("commit", "-q", "-m", "fixture")
        $script:base = Invoke-FixtureGit $source @("rev-parse", "HEAD")
        Invoke-FixtureGit $source @("clone", "--bare", "--quiet", $source, $remote)
        Invoke-FixtureGit $source @("remote", "add", "origin", $remote)
        Invoke-FixtureGit $remote @("config", "user.name", "Remote Test")
        Invoke-FixtureGit $remote @("config", "user.email", "remote@example.invalid")
    }

    AfterEach {
        foreach ($name in $savedGitEnvironment.Keys) {
            if ($null -ne $savedGitEnvironment[$name]) {
                [Environment]::SetEnvironmentVariable($name, $savedGitEnvironment[$name])
            }
        }
    }

    It "hands off only successful exports after a durable local snapshot, preserving the host and reporting sync failure" {
        if (-not (Test-IsWindowsPlatform)) { return }
        Invoke-FixtureGit $source @("config", "--local", "wallstop.portableSync", "example/settings")
        $result = Invoke-FixtureBackup -ScriptPath $backup -Scenario "Sync"
        $result.ExitCode | Should -Be 1 -Because $result.Output
        $result.Output | Should -Match "Preserve profile = True"
        $result.Output | Should -Match 'Saved local snapshot refs/wallstop/backups/[\s\S]*Exported = ConfigBackup,WindowsTerminalBackup,ScoopBackup\s'
        $result.Output | Should -Match "E_FIXTURE_SYNC_FAILURE"
        @(Invoke-FixtureGit $source @("for-each-ref", "refs/wallstop/backups")).Count | Should -Be 1
        @(Invoke-FixtureGit $remote @("for-each-ref", "refs/wallstop/backups")).Count | Should -Be 0
        (Invoke-FixtureGit $remote @("rev-parse", "main")) | Should -Be $base
        (Invoke-FixtureGit $source @("rev-parse", "HEAD")) | Should -Be $base
    }

    It "preflights the new upstream scripts before running the first generator" {
        Invoke-FixtureGit $source @("switch", "-q", "-c", "upstream")
        $lateStep = "Scripts/Powershell/PowershellBackup.ps1"
        Remove-Item -LiteralPath (Join-Path -Path $source -ChildPath $lateStep)
        Invoke-FixtureGit $source @("add", "-u", "--", $lateStep)
        Invoke-FixtureGit $source @("commit", "-q", "-m", "remove a late step")
        Invoke-FixtureGit $source @("switch", "-q", "main")
        Invoke-FixtureGit $remote @("fetch", "--quiet", $source, "refs/heads/upstream")
        Invoke-FixtureGit $remote @("update-ref", "refs/heads/main", "FETCH_HEAD", $base)
        $result = Invoke-FixtureBackup -ScriptPath $backup -Scenario "Missing"
        $result.ExitCode | Should -Be 1
        $result.Output | Should -Match "E_BACKUP_PRE_FLIGHT_STEP_SCRIPT_MISSING"
        $result.Output | Should -Not -Match "Starting: ConfigBackup"
        @(Invoke-FixtureGit $source @("for-each-ref", "refs/wallstop/backups")).Count | Should -Be 0
    }

    It "saves only reviewed paths locally and leaves main at the upstream commit for <Scenario>" -TestCases @(
        @{ Scenario = "Success"; Code = 0 },
        @{ Scenario = "Partial"; Code = 1 },
        @{ Scenario = "Guard"; Code = 1 }
    ) {
        param($Scenario, $Code)
        if ($Scenario -eq "Success") {
            # Fast-forward through a new upstream commit while managed edits are present.
            $tree = Invoke-FixtureGit $remote @("rev-parse", "HEAD^{tree}")
            $upstream = Invoke-FixtureGit $remote @("commit-tree", $tree, "-p", $base, "-m", "upstream")
            Invoke-FixtureGit $remote @("update-ref", "refs/heads/main", $upstream, $base)
            $base = $upstream
        }
        $existing = Join-Path -Path $config -ChildPath "existing.txt"
        $extra = Join-Path -Path $config -ChildPath "untracked.txt"
        [System.IO.File]::WriteAllText($extra, "keep")
        [System.IO.File]::WriteAllText($existing, "staged")
        Invoke-FixtureGit $source @("add", "--", "Config/existing.txt")
        [System.IO.File]::WriteAllText($existing, "working copy")
        $result = Invoke-FixtureBackup -ScriptPath $backup -Scenario $Scenario
        $result.ExitCode | Should -Be $Code -Because $result.Output
        $result.Output | Should -Match "Saved local snapshot refs/wallstop/backups/"
        if ($Scenario -eq "Success") {
            $result.Output | Should -Match "Restored local edits. Retained stash"
        }
        (Invoke-FixtureGit $source @("rev-parse", "HEAD")) | Should -Be $base
        (Invoke-FixtureGit $remote @("rev-parse", "main")) | Should -Be $base
        (Invoke-FixtureGit $source @("show", ":Config/existing.txt")) | Should -Be "staged"
        [System.IO.File]::ReadAllText($existing) | Should -BeExactly "working copy"
        [System.IO.File]::ReadAllText($extra) | Should -BeExactly "keep"
        Test-Path -LiteralPath (Join-Path -Path $config -ChildPath "captured.txt") | Should -BeFalse
        @(Invoke-FixtureGit $remote @("for-each-ref", "refs/wallstop/backups")).Count | Should -Be 0
        $refs = @(Invoke-FixtureGit $source @("for-each-ref", "--format=%(refname)", "refs/wallstop/backups"))
        $refs.Count | Should -Be 1
        $paths = @(Invoke-FixtureGit $source @("diff", "--name-only", $base, $refs[0]))
        if ($Scenario -eq "Guard") {
            $paths.Count | Should -Be 1
            $paths[0] | Should -Be "Config/backup-step-failures.json"
            $result.Output | Should -Match "W_BACKUP_WORKTREE_RETAINED"
            $retained = @(Get-ChildItem -LiteralPath (Join-Path -Path $source -ChildPath ".tools") -Directory -Filter "backup-*")
            $retained.Count | Should -Be 1
            Test-Path -LiteralPath (Join-Path -Path $retained[0].FullName -ChildPath "Config/.config/blocked.ahk") | Should -BeTrue
        }
        else {
            $paths | Should -Contain "Config/captured.txt"
            $paths.Count | Should -Be (1 + [int]($Scenario -eq "Partial"))
            @(Invoke-FixtureGit $source @("worktree", "list", "--porcelain") | Where-Object { $_ -like "worktree *" }).Count | Should -Be 1
        }
        if ($Scenario -ne "Success") {
            $artifact = Invoke-FixtureGit $source @("show", "$($refs[0]):Config/backup-step-failures.json")
            ($artifact -join " ") | Should -Match "synthetic failure|E_BACKUP_SNAPSHOT_REFRESH_FAILED"
        }
    }
}
