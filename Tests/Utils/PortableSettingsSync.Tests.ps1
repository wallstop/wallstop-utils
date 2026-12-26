Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

BeforeAll {
    $script:repoRoot = (Resolve-Path -LiteralPath (Join-Path -Path $PSScriptRoot -ChildPath "../..")).Path
    . (Join-Path -Path $script:repoRoot -ChildPath "Scripts/Sync-PortableSettings.ps1") -NoInvokeMain
    $script:initialGitEnvironment = @{}
    foreach ($key in @("GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_COMMON_DIR")) {
        $script:initialGitEnvironment[$key] = [Environment]::GetEnvironmentVariable($key)
    }

    function Restore-TestGitEnvironment {
        param([hashtable]$Saved)
        # PowerShell can coerce an absent value to an empty string. On .NET 9+
        # Git sees GIT_DIR="" as an explicit invalid path in later test files.
        foreach ($key in $Saved.Keys) {
            if ($null -eq $Saved[$key]) { Remove-Item -LiteralPath "Env:$key" -ErrorAction SilentlyContinue }
            else { [Environment]::SetEnvironmentVariable($key, $Saved[$key]) }
        }
    }

    function Write-TestSetting {
        param([string]$Root, [string]$RelativePath, [string]$Text)
        $path = Join-Path -Path $Root -ChildPath $RelativePath
        [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($path))
        [System.IO.File]::WriteAllText($path, $Text, [System.Text.UTF8Encoding]::new($false))
    }

    function New-TestSettingsPull {
        param([string]$Branch, [string]$Commit)
        $repo = @{ full_name = "example/settings" }
        return [pscustomobject]@{
            number           = 12
            base             = @{ ref = "main"; repo = $repo }
            head             = @{ ref = $Branch; sha = $Commit; repo = $repo }
            user             = @{ login = "example" }
            state            = "open"
            draft            = $false
            auto_merge       = $null
            mergeable_state  = "blocked"
            merged           = $false
            merge_commit_sha = $null
        }
    }
}

AfterAll {
    foreach ($key in $script:initialGitEnvironment.Keys) {
        $actual = [Environment]::GetEnvironmentVariable($key)
        if ($null -eq $script:initialGitEnvironment[$key]) {
            ($null -eq $actual) | Should -BeTrue -Because "$key must remain absent for subsequent Git tests."
        }
        else { $actual | Should -BeExactly $script:initialGitEnvironment[$key] }
    }
}

Describe "Portable settings selection" {
    BeforeEach {
        $script:public = Join-Path -Path $TestDrive -ChildPath "public"
        $script:private = Join-Path -Path $TestDrive -ChildPath "private"
        $script:manifest = "Config/scoopfile.json"
        $script:buckets = '"buckets":[{"Name":"main","Source":"https://github.com/ScoopInstaller/Main"}]'
    }

    It "exports only typed public package records, without timestamps or raw metadata, then converges" {
        $baseline = '{"apps":[{"Name":"one","Source":"main","Version":"1.0","Updated":"old","Info":""},{"Name":"broken","Info":"Install failed"}],' + $buckets + '}'
        $hostExport = '{"apps":[{"Name":"one","Source":"main","Version":"1.1","Info":"","Updated":"local-only","secret":"local-only"},{"Name":"broken","Info":"Install failed"},{"Name":"two","Source":"main","Version":"2.0","Info":"Held package","comment":"local-only"},{"Name":"local-only","Source":"main","Version":"3.0","Info":""},{"Name":"from-url","Source":"https://local-only","Version":"3.0","Info":""}],' + $buckets + '}'
        Write-TestSetting $public $manifest $baseline
        Write-TestSetting $private $manifest $hostExport
        Write-TestSetting $private "buckets/main/bucket/local-only.json" "{}"
        Mock Get-PublicScoopManifestNames { "two" }

        @(Write-PortableSettings $public $private @("ScoopBackup") -Preview) | Should -Be @($manifest)
        $target = Join-Path -Path $public -ChildPath $manifest
        [System.IO.File]::ReadAllText($target) | Should -BeExactly $baseline
        @(Write-PortableSettings $public $private @("ScoopBackup")) | Should -Be @($manifest)
        $data = Read-PortableJson $target
        $data.apps.Name | Should -Be @("broken", "one", "two")
        $data.apps[1].Version | Should -BeExactly "1.1"
        $data.apps[2].Info | Should -Be "Held package"
        [System.IO.File]::ReadAllText($target) | Should -Not -Match 'local-only|Updated|comment|secret|from-url'
        @(Write-PortableSettings $public $private @("ScoopBackup")).Count | Should -Be 0
    }

    It "retains the original timestamp text for unchanged public records" {
        if (-not (Get-Command -Name ConvertFrom-Json).Parameters.ContainsKey("DateKind")) { return }
        $time = "2026-07-15T20:30:30.0420000-07:00"
        $baseline = '{"apps":[{"Name":"one","Source":"main","Version":"1.0","Updated":"' + $time + '","Info":""},{"Name":"two","Source":"main","Version":"2.0","Info":""}],' + $buckets + '}'
        Write-TestSetting $public $manifest $baseline
        Write-TestSetting $private $manifest $baseline.Replace("2.0", "2.1").Replace($time, "private")
        @(Write-PortableSettings $public $private @("ScoopBackup")) | Should -Be @($manifest)
        $updated = Read-PortableJson (Join-Path -Path $public -ChildPath $manifest)
        $updated.apps[0].Updated | Should -BeExactly $time
        $updated.apps[1].Version | Should -BeExactly "2.1"
    }

    It "checks the anonymous bucket index without disclosing local names" {
        Mock Invoke-RestMethod {
            return @{ truncated = $false; tree = @(
                    @{ path = "bucket/public.json"; type = "blob" },
                    @{ path = "other/local-only.json"; type = "blob" }
                ) }
        }
        @(Get-PublicScoopManifestNames "https://github.com/ScoopInstaller/Main") | Should -Be @("public")
        Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
            $Uri -eq "https://api.github.com/repos/ScoopInstaller/Main/git/trees/HEAD?recursive=1"
        }
    }

    It "does not export a changed bucket, foreign version text, or a failed generator" {
        $source = '{"apps":[{"Name":"one","Source":"main","Version":"1","Info":""}],' + $buckets + '}'
        Write-TestSetting $public $manifest $source
        foreach ($variant in @($source.Replace('"1"', '"2"').Replace("ScoopInstaller", "other"), $source.Replace('"1"', '"2-private"'))) {
            Write-TestSetting $private $manifest $variant
            @(Write-PortableSettings $public $private @("ScoopBackup")).Count | Should -Be 0
        }
        Write-TestSetting $private $manifest $source.Replace('"1"', '"2"')
        @(Write-PortableSettings $public $private @("ConfigBackup")).Count | Should -Be 0
        Write-TestSetting $private $manifest ('{"apps":[],' + $buckets + '}')
        { Write-PortableSettings $public $private @("ScoopBackup") } | Should -Throw "*E_SYNC_PROJECTION*"
    }

    It "preserves approved commands and skips private files even on successful exports" {
        $path = "Config/.config/whkdrc"
        Write-TestSetting $public $path "alt + left : komorebic focus left # public"
        Write-TestSetting $private $path "ctrl + a : komorebic focus left # private"
        foreach ($name in @("Config/.config/opencode/service.json", "Config/backup-step-failures.json",
                "Config/Powershell/profile.ps1", "Config/.config/window-control.ahk", "Config/PowerToys/settings-telemetry.json")) {
            Write-TestSetting $public $name "public"
            Write-TestSetting $private $name "private"
        }
        $steps = @("ConfigBackup", "PowershellBackup", "PowerToysBackup")
        @(Write-PortableSettings $public $private $steps) | Should -Be @($path)
        $target = Join-Path -Path $public -ChildPath $path
        [System.IO.File]::ReadAllText($target) | Should -BeExactly "ctrl + a : komorebic focus left # public"
        Write-TestSetting $private $path "alt + x : komorebic focus left; unknown"
        @(Write-PortableSettings $public $private $steps).Count | Should -Be 0
    }

    It "keeps the reviewed whkd line endings and final newline for a one-line change" {
        $crlf = [string][char]13 + [char]10
        $original = ".shell powershell" + $crlf + "alt + left : komorebic focus left" + $crlf + "# note" + [char]10
        $updated = Get-PortableWhkdConfig -Public $original -Snapshot "ctrl + f24 : komorebic focus left"
        $updated | Should -BeExactly $original.Replace("alt + left", "ctrl + f24")
    }

    It "does not collapse two bindings into one shortcut" {
        $path = "Config/.config/whkdrc"
        Write-TestSetting $public $path ("alt + s : komorebic stop" + [char]10 + "alt + x : reserved")
        Write-TestSetting $private $path "alt + x : komorebic stop"
        { Write-PortableSettings $public $private @("ConfigBackup") } | Should -Throw "*E_SYNC_PROJECTION*"
    }

    It "syncs selected preferences while keeping split behavior and local text private" {
        $terminal = "Config/WindowsTerminal/settings.json"
        $module = "Config/PowerToys/AlwaysOnTop/settings.json"
        Write-TestSetting $public $terminal '{"copyOnSelect":false,"actions":[{"splitMode":"duplicate"}]}'
        Write-TestSetting $private $terminal '{"copyOnSelect":true,"actions":[{"commandline":"private"}]}'
        Write-TestSetting $public $module '{"properties":{"size":{"value":3},"text":{"value":"public"},"nested":{"value":{"alt":true}}}}'
        Write-TestSetting $private $module '{"properties":{"size":{"value":7},"text":{"value":"private"},"nested":{"value":{"alt":false}}}}'
        $selected = @(Write-PortableSettings $public $private @("WindowsTerminalBackup", "PowerToysBackup"))
        $selected | Should -Be @($terminal, $module)
        $term = Read-PortableJson (Join-Path -Path $public -ChildPath $terminal)
        $term.copyOnSelect | Should -BeTrue
        $term.actions[0].splitMode | Should -Be "duplicate"
        $result = Read-PortableJson (Join-Path -Path $public -ChildPath $module)
        $result.properties.size.value | Should -Be 7
        $result.properties.text.value | Should -Be "public"
        $result.properties.nested.value.alt | Should -BeTrue
    }
}

Describe "Automatic settings PR safeguards" {
    BeforeEach {
        $script:ctx = @{ Root = $TestDrive; Repository = "example/settings"; Login = "example" }
        $script:sha = "b" * 40
        $script:branch = "sync/portable-111111111111-2222222222222222"
        $script:fakePull = New-TestSettingsPull $script:branch $script:sha
    }

    It "refuses to publish using a redirected Git index" {
        $saved = $env:GIT_INDEX_FILE
        try {
            $env:GIT_INDEX_FILE = "some-other-index"
            { Invoke-PortableSync $ctx $TestDrive @("ScoopBackup") } | Should -Throw "*E_SYNC_GIT_ENV*"
        }
        finally { Restore-TestGitEnvironment @{ GIT_INDEX_FILE = $saved } }
    }

    It "requires exactly one fetch and push destination" {
        Mock Invoke-PortableGit {
            if ("--push" -in $Arguments) { return "https://github.com/other/repo" }
            if ("get-url" -in $Arguments) { return "https://github.com/example/settings.git" }
        }
        Mock Invoke-PortableGh { throw "no network" }
        { Assert-PortableSyncDestination $ctx } | Should -Throw "*E_SYNC_DESTINATION*"
        Should -Invoke Invoke-PortableGh -Times 0 -Exactly
    }

    It "rejects a push URL overridden only in the generated branch worktree" {
        $script:worktree = Join-Path -Path $TestDrive -ChildPath "candidate"
        Mock Get-PortableRemoteHead { return "" }
        Mock Assert-PortableSyncSource {}
        Mock Invoke-PortableGit {
            if ($Arguments[0] -eq "rev-parse") { return $script:sha }
            if ($Arguments[0] -eq "symbolic-ref") { return $script:branch }
            if ($Directory -eq $script:worktree -and "--push" -in $Arguments) { return "https://github.com/other/repo" }
            if ("get-url" -in $Arguments) { return "https://github.com/example/settings.git" }
        }
        Mock Invoke-PortableGh { throw "no network" }
        Mock Invoke-PortableTool { throw "no push" }
        { Publish-PortableBranch $ctx $script:worktree $script:branch ("e" * 40) } | Should -Throw "*E_SYNC_DESTINATION*"
        Should -Invoke Invoke-PortableGit -Times 1 -Exactly -ParameterFilter { $Directory -eq $script:worktree -and "--push" -in $Arguments }
        Should -Invoke Invoke-PortableGh -Times 0 -Exactly
        Should -Invoke Invoke-PortableTool -Times 0 -Exactly
    }

    It "refuses publication if required Actions checks disappear" {
        Mock Invoke-PortableGit { if ("get-url" -in $Arguments) { return "git@github.com:example/settings.git" } }
        Mock Invoke-PortableGh {
            if ($Arguments[1] -eq "repos/example/settings") {
                return '{"full_name":"example/settings","default_branch":"main","allow_auto_merge":true,"allow_squash_merge":true,"permissions":{"push":true}}'
            }
            return "Unrelated check"
        }
        { Assert-PortableSyncDestination $ctx } | Should -Throw "*E_SYNC_POLICY*"
    }

    It "rejects an altered, forked or draft PR before requesting auto-merge" {
        Mock Invoke-PortableGh { return (ConvertTo-Json -InputObject $script:fakePull -Depth 10 -Compress) }
        $script:fakePull.head.sha = "a" * 40
        { Get-PortablePull $ctx 12 $script:branch $script:sha } | Should -Throw "*E_SYNC_PULL_CHANGED*"
        $script:fakePull.head.sha = $script:sha
        $script:fakePull.draft = $true
        { Get-PortablePull $ctx 12 $script:branch $script:sha } | Should -Throw "*E_SYNC_PULL_CHANGED*"
        $script:fakePull.draft = $false
        $script:fakePull.head.repo = @{ full_name = "other/settings" }
        { Get-PortablePull $ctx 12 $script:branch $script:sha } | Should -Throw "*E_SYNC_PULL_CHANGED*"
        Should -Invoke Invoke-PortableGh -Times 0 -Exactly -ParameterFilter { "merge" -in $Arguments }
    }

    It "resumes a pending auto-merge without creating another request and bounds its wait" {
        $script:fakePull.auto_merge = @{ merge_method = "squash" }
        Mock Invoke-PortableGh { throw "no network" }
        { Wait-PortablePull $ctx $script:fakePull -TimeoutSeconds 0 -PollSeconds 0 } | Should -Throw "*E_SYNC_PENDING*"
        $script:fakePull.auto_merge.merge_method = "merge"
        { Wait-PortablePull $ctx $script:fakePull -PollSeconds 0 } | Should -Throw "*E_SYNC_MERGE_METHOD*"
        Should -Invoke Invoke-PortableGh -Times 0 -Exactly
    }

    It "only supersedes an exact pending PR and retains the receipt on a changed head" {
        Mock Invoke-PortableGit {
            if ("--get" -in $Arguments) { return "12 $script:branch $script:sha" }
        }
        Mock Invoke-PortableGh {
            if ("api" -in $Arguments) { return (ConvertTo-Json -InputObject $script:fakePull -Depth 10 -Compress) }
        }
        Resolve-PreviousPortablePull $ctx $script:branch
        Should -Invoke Invoke-PortableGh -Times 0 -Exactly -ParameterFilter { "close" -in $Arguments }
        $script:fakePull.head.sha = "e" * 40
        { Resolve-PreviousPortablePull $ctx "" } | Should -Throw "*E_SYNC_PULL_CHANGED*"
        Should -Invoke Invoke-PortableGit -Times 0 -Exactly -ParameterFilter { "--unset" -in $Arguments }
        $script:fakePull.head.sha = $script:sha
        Resolve-PreviousPortablePull $ctx ""
        Should -Invoke Invoke-PortableGh -Times 1 -Exactly -ParameterFilter { "close" -in $Arguments -and "12" -in $Arguments }
        Should -Invoke Invoke-PortableGit -Times 1 -Exactly -ParameterFilter { "--unset" -in $Arguments }
    }

    It "retries the exact failed run only once and never uses an admin bypass" {
        Mock Invoke-PortableGh {
            if ($Arguments[0] -eq "run" -and $Arguments[1] -eq "list") { return "42" }
            if ($Arguments[0] -eq "api") { return (ConvertTo-Json -InputObject $script:fakePull -Depth 10 -Compress) }
        }
        { Wait-PortablePull $ctx $script:fakePull -TimeoutSeconds 10 -PollSeconds 0 } | Should -Throw "*E_SYNC_CI_FAILED*"
        Should -Invoke Invoke-PortableGh -Times 1 -Exactly -ParameterFilter { "rerun" -in $Arguments -and "42" -in $Arguments }
        Should -Invoke Invoke-PortableGh -Times 1 -Exactly -ParameterFilter {
            "merge" -in $Arguments -and "--auto" -in $Arguments -and "--squash" -in $Arguments -and
            "--admin" -notin $Arguments -and "--match-head-commit" -in $Arguments -and $script:sha -in $Arguments
        }
    }
}

Describe "Private export to verified PR with real Git" {
    BeforeAll {
        $script:git = Get-Command -Name "git" -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $script:git) { throw "E_TEST_GIT_NOT_AVAILABLE: git is required." }
        function Invoke-SyncFixtureGit {
            param([string]$Path, [string[]]$Arguments)
            return (Invoke-PortableTool -Program $script:git.Source -Directory $Path -Arguments $Arguments)
        }
    }

    It "rejects filtered content when Git stages different bytes from those scanned" {
        $directory = Join-Path -Path $TestDrive -ChildPath "filtered"
        $path = "Config/.config/whkdrc"
        Write-TestSetting $directory $path ("alt + x : komorebic stop" + [char]13 + [char]10)
        Write-TestSetting $directory ".gitattributes" "* text eol=lf"
        $ctx = @{ Git = $script:git.Source }
        $saved = @{}
        try {
            foreach ($name in @("GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_COMMON_DIR")) {
                $saved[$name] = [Environment]::GetEnvironmentVariable($name)
                Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
            }
            [void](Invoke-SyncFixtureGit $directory @("init", "-q", "-b", "main"))
            [void](Invoke-SyncFixtureGit $directory @("config", "core.safecrlf", "false"))
            { Assert-PortableCandidate $ctx $directory @($path) } | Should -Throw "*E_SYNC_BLOBS*"
        }
        finally {
            Restore-TestGitEnvironment $saved
        }
    }

    It "recovers a lost PR response, verifies a squash merge, fast-forwards and stops on the next identical run" {
        $saved = @{}
        try {
            foreach ($name in @("GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_COMMON_DIR")) {
                $saved[$name] = [Environment]::GetEnvironmentVariable($name)
                Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
            }
            $src = Join-Path -Path $TestDrive -ChildPath "source directory"
            $script:bare = Join-Path -Path $TestDrive -ChildPath "remote.git"
            $export = Join-Path -Path $TestDrive -ChildPath "private"
            Write-TestSetting $src ".gitignore" ".tools/"
            Write-TestSetting $src "Config/.config/whkdrc" "alt + a : komorebic focus left"
            Write-TestSetting $export "Config/.config/whkdrc" "alt + b : komorebic focus left"
            Write-TestSetting $export "Config/backup-step-failures.json" "private diagnostics"
            foreach ($file in @("Utils/Quality/Invoke-GitPushWithUpstream.ps1", "Utils/Common/CompatibilityHelpers.ps1",
                    "Utils/Common/DiagnosticsHelpers.ps1", "Utils/Common/GitHookRegistrationHelpers.ps1")) {
                $contents = [System.IO.File]::ReadAllText((Join-Path -Path $script:repoRoot -ChildPath "Scripts/$file"))
                Write-TestSetting $src "Scripts/$file" $contents
            }
            [void](Invoke-SyncFixtureGit $src @("init", "-q", "-b", "main"))
            foreach ($key in @("user.name=SyncTest", "user.email=sync@example.invalid", "commit.gpgSign=false", "core.autocrlf=false")) {
                [void](Invoke-SyncFixtureGit $src (@("config") + ($key -split "=")))
            }
            foreach ($hook in @("pre-commit", "pre-push")) {
                Write-TestSetting $src ".githooks/$hook" ("#!/bin/sh" + [char]10 + "exit 0" + [char]10)
                [void](Invoke-SyncFixtureGit $src @("add", "--chmod=+x", "--", ".githooks/$hook"))
            }
            [void](Invoke-SyncFixtureGit $src @("add", "--", ".gitignore", "Config", "Scripts"))
            [void](Invoke-SyncFixtureGit $src @("commit", "-q", "-m", "base"))
            $base = Invoke-SyncFixtureGit $src @("rev-parse", "HEAD")
            [void](Invoke-SyncFixtureGit $src @("clone", "-q", "--bare", $src, $script:bare))
            [void](Invoke-SyncFixtureGit $src @("remote", "add", "origin", $script:bare))
            $ctx = @{
                Root       = $src
                Base       = $base
                Repository = "example/settings"
                Login      = "example"
                Git        = $script:git.Source
                PowerShell = (Get-Process -Id $PID).Path
            }

            # Only the GitHub API is simulated. The push wrapper, hooks, private
            # worktree isolation, remote ref verification and FF all use real Git.
            Mock Assert-PortableSyncDestination {}
            Mock Start-Sleep {}
            $script:createdPull = $null
            Mock Invoke-PortableGh {
                if ($Arguments[0] -eq "run") { return "" }
                if ("GET" -in $Arguments) {
                    if ($script:createdPull) { return "12" }
                    return ""
                }
                if ("POST" -in $Arguments) {
                    $ref = (Invoke-SyncFixtureGit $script:bare @("for-each-ref", "--format=%(refname:short)", "refs/heads/sync/"))
                    $tip = Invoke-SyncFixtureGit $script:bare @("rev-parse", $ref)
                    $script:createdPull = New-TestSettingsPull $ref $tip
                    throw "E_TEST_LOST_RESPONSE"
                }
                if ($Arguments[0] -eq "api") { return (ConvertTo-Json -InputObject $script:createdPull -Depth 10 -Compress) }
                if ("merge" -in $Arguments) {
                    $head = $script:createdPull.head.sha
                    $tree = Invoke-SyncFixtureGit $script:bare @("rev-parse", "$head^{tree}")
                    $merge = Invoke-SyncFixtureGit $script:bare @("-c", "user.name=Server", "-c", "user.email=ci@example.invalid",
                        "commit-tree", $tree, "-p", $Context.Base, "-m", "squash")
                    [void](Invoke-SyncFixtureGit $script:bare @("update-ref", "refs/heads/main", $merge, $Context.Base))
                    $script:createdPull.merged = $true
                    $script:createdPull.merge_commit_sha = $merge
                    $script:createdPull.state = "closed"
                    return
                }
                throw "Unexpected gh request"
            }

            { Invoke-PortableSync $ctx $export @("ConfigBackup") } | Should -Throw "*E_TEST_LOST_RESPONSE*"
            (Invoke-SyncFixtureGit $src @("rev-parse", "HEAD")) | Should -Be $base
            (Invoke-SyncFixtureGit $script:bare @("rev-parse", "main")) | Should -Be $base
            Invoke-PortableSync $ctx $export @("ConfigBackup")
            $merged = Invoke-SyncFixtureGit $script:bare @("rev-parse", "main")
            $merged | Should -Not -Be $script:createdPull.head.sha
            $published = $script:createdPull.head.sha
            (Invoke-SyncFixtureGit $src @("show", "-s", "--format=%an|%ae|%cn|%ce", $published)) |
                Should -BeExactly "example|example@users.noreply.github.com|example|example@users.noreply.github.com"
            (Invoke-SyncFixtureGit $src @("rev-parse", "HEAD")) | Should -Be $merged
            (Invoke-SyncFixtureGit $src @("diff", "--name-only", $base, "HEAD")) | Should -BeExactly "Config/.config/whkdrc"
            (Invoke-SyncFixtureGit $src @("status", "--porcelain")) | Should -BeNullOrEmpty
            $ctx.Base = $merged
            # Reconstruct a process exit just after the server merged. A bad
            # merge result must keep the receipt available for the next pass.
            $receipt = "12 $($script:createdPull.head.ref) $published"
            [void](Invoke-SyncFixtureGit $src @("config", "--local", "wallstop.pendingPortableSync", $receipt))
            $script:createdPull.merge_commit_sha = $base
            { Resolve-PreviousPortablePull $ctx "" } | Should -Throw "*E_SYNC_COMMAND*"
            (Invoke-SyncFixtureGit $src @("config", "--local", "--get", "wallstop.pendingPortableSync")) | Should -Be $receipt
            $script:createdPull.merge_commit_sha = $merged
            Invoke-PortableSync $ctx $export @("ConfigBackup")
            (Invoke-PortableGit $ctx $src @("config", "--local", "--get", "wallstop.pendingPortableSync") @(1)) | Should -BeNullOrEmpty
            Should -Invoke Invoke-PortableGh -Times 1 -Exactly -ParameterFilter { "POST" -in $Arguments }
            Should -Invoke Invoke-PortableGh -Times 1 -Exactly -ParameterFilter { "merge" -in $Arguments }
        }
        finally {
            Restore-TestGitEnvironment $saved
        }
    }
}
