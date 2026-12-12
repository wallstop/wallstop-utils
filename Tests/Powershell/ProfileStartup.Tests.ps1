Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

BeforeAll {
    function Resolve-CanonicalTempRoot {
        param([string]$Path)

        $resolvedItem = Get-Item -LiteralPath $Path -ErrorAction Stop
        return $resolvedItem.FullName
    }

    $script:repoRoot = (Resolve-Path (Join-Path -Path $PSScriptRoot -ChildPath "../..")).Path
    $script:profileDir = Join-Path -Path $script:repoRoot -ChildPath "Config/Powershell"
    $script:allHostsProfileName = "CurrentUserAllHosts_profile.ps1"
    $script:profileFiles = @(
        Get-ChildItem -LiteralPath $script:profileDir -Filter "*profile*.ps1" -File | Sort-Object -Property Name
    )
    $script:fullProfileFiles = @($script:profileFiles | Where-Object { $_.Name -ne $script:allHostsProfileName })

    # Resolve through the shared portable helper first: on some hosts
    # (Get-Command pwsh).Source points at a store shim path that is not a
    # runnable leaf, while Resolve-PowerShellExecutablePath returns the
    # real executable (mirrors the profile startup cases in
    # CompatibilityConventions.Tests.ps1).
    $script:pwshPath = $null
    $compatibilityHelpersPath = Join-Path -Path $script:repoRoot -ChildPath "Scripts/Utils/Common/CompatibilityHelpers.ps1"
    if (Test-Path -LiteralPath $compatibilityHelpersPath -PathType Leaf) {
        . $compatibilityHelpersPath
        try { $script:pwshPath = Resolve-PowerShellExecutablePath } catch { $script:pwshPath = $null }
    }
    if ([string]::IsNullOrWhiteSpace($script:pwshPath) -or -not (Test-Path -LiteralPath $script:pwshPath -PathType Leaf)) {
        $script:pwshPath = $null
        foreach ($commandName in @("pwsh", "powershell.exe")) {
            $pwshCommand = Get-Command -Name $commandName -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($null -ne $pwshCommand -and (Test-Path -LiteralPath $pwshCommand.Source -PathType Leaf)) {
                $script:pwshPath = $pwshCommand.Source
                break
            }
        }
    }

    $script:probeRoot = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ("profile-startup-probe-{0}" -f [guid]::NewGuid().ToString('N'))
    [System.IO.Directory]::CreateDirectory($script:probeRoot) | Out-Null
    $script:probeRoot = Resolve-CanonicalTempRoot -Path $script:probeRoot
    $script:probePath = Join-Path -Path $script:probeRoot -ChildPath "probe.ps1"
    $probeContent = @'
param([string]$ProfilePath)
. $ProfilePath
. $ProfilePath
$promptText = prompt
$osc99 = [string][char]27 + ']9;9;'
$oscCount = ([regex]::Matches($promptText, [regex]::Escape($osc99))).Count
"OSC_COUNT=$oscCount"
"CWD_REPORTED=$($promptText.Contains((Get-Location).ProviderPath))"
"PSRL_LOADED=$([bool](Get-Module -Name PSReadLine -ErrorAction SilentlyContinue))"
"SETUP_FLAG=$([bool]$global:__WallstopInteractiveProfileLoaded)"
'@
    [System.IO.File]::WriteAllText($script:probePath, $probeContent, [System.Text.UTF8Encoding]::new($false))
}

AfterAll {
    if (-not [string]::IsNullOrWhiteSpace($script:probeRoot)) {
        Remove-Item -LiteralPath $script:probeRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe "PowerShell profile fast-path structure" {
    It "keeps byte-identical canonical and host-specific profile pairs in sync" {
        $canonical = [System.IO.File]::ReadAllText((Join-Path -Path $script:profileDir -ChildPath "Microsoft.PowerShell_profile.ps1"), [System.Text.Encoding]::UTF8) -replace "`r", ''
        $currentHost = [System.IO.File]::ReadAllText((Join-Path -Path $script:profileDir -ChildPath "CurrentUserCurrentHost_Microsoft.PowerShell_profile.ps1"), [System.Text.Encoding]::UTF8) -replace "`r", ''
        $canonical | Should -Be $currentHost -Because "backup writes the canonical Microsoft.PowerShell_profile.ps1 from the CurrentUserCurrentHost source, so the pair must not drift."

        $fallback = [System.IO.File]::ReadAllText((Join-Path -Path $script:profileDir -ChildPath "WindowsPowerShellFallback_Microsoft.PowerShell_profile.ps1"), [System.Text.Encoding]::UTF8) -replace "`r", ''
        $allHostsSnapshot = [System.IO.File]::ReadAllText((Join-Path -Path $script:profileDir -ChildPath "profile.ps1"), [System.Text.Encoding]::UTF8) -replace "`r", ''
        $fallback | Should -Be $allHostsSnapshot -Because "the 5.1 fallback profile and the profile.ps1 snapshot are maintained as one guarded variant."
    }

    It "keeps the AllHosts profile free of interactive setup so startup pays for it exactly once" {
        $allHostsPath = Join-Path -Path $script:profileDir -ChildPath $script:allHostsProfileName
        $content = [System.IO.File]::ReadAllText($allHostsPath, [System.Text.Encoding]::UTF8) -replace "`r", ''
        $content | Should -Not -Match '\bSet-PSReadLineOption\b' -Because "CurrentUserAllHosts loads before CurrentUserCurrentHost; repeating PSReadLine setup there doubles startup cost."
        $content | Should -Not -Match '\bpshazz\b\s' -Because "pshazz prompt setup belongs to the CurrentUserCurrentHost profile, which runs after it."
        $content | Should -Match 'function\s+go\b' -Because "session-independent definitions (the go launcher) stay in the AllHosts profile."
    }

    It "gates interactive setup on a real console and a once-per-session flag in <Name>" -TestCases @(
        @{ Name = "Microsoft.PowerShell_profile.ps1" },
        @{ Name = "CurrentUserCurrentHost_Microsoft.PowerShell_profile.ps1" },
        @{ Name = "WindowsPowerShellFallback_Microsoft.PowerShell_profile.ps1" },
        @{ Name = "profile.ps1" }
    ) {
        param([string]$Name)

        $path = Join-Path -Path $script:profileDir -ChildPath $Name
        $content = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8) -replace "`r", ''
        $content | Should -Match '\$wallstopInteractiveHost\s*=\s*\[Environment\]::UserInteractive\s+-and\s+-not\s+\[Console\]::IsOutputRedirected\s+-and\s+-not\s+\[Console\]::IsInputRedirected' -Because "$Name must skip interactive setup for redirected/non-interactive hosts (scripts, CI, agent shells)."
        $content | Should -Match "__WallstopInteractiveProfileLoaded" -Because "$Name must run interactive setup at most once per session even when loaded via both profile files."
        $content | Should -Not -Match 'gcm\s+pshazz\s+-ea\s+stop' -Because "$Name must probe pshazz without a throwing command lookup on every startup."
        $content | Should -Match 'Get-Command\s+pshazz\s+-ErrorAction\s+SilentlyContinue' -Because "$Name must probe pshazz with SilentlyContinue."
        $content | Should -Match 'try\s*\{\s*pshazz\s+init\s*\}\s*catch' -Because "$Name must keep pshazz failures non-fatal to profile load."
    }

    It "probes for an already-loaded PSReadLine before importing it in <Name>" -TestCases @(
        @{ Name = "Microsoft.PowerShell_profile.ps1" },
        @{ Name = "CurrentUserCurrentHost_Microsoft.PowerShell_profile.ps1" },
        @{ Name = "WindowsPowerShellFallback_Microsoft.PowerShell_profile.ps1" },
        @{ Name = "profile.ps1" }
    ) {
        param([string]$Name)

        $path = Join-Path -Path $script:profileDir -ChildPath $Name
        $content = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8) -replace "`r", ''
        $moduleProbeIndex = $content.IndexOf("Get-Module -Name PSReadLine", [System.StringComparison]::Ordinal)
        $importIndex = $content.IndexOf("Import-Module PSReadLine", [System.StringComparison]::Ordinal)
        $moduleProbeIndex | Should -BeGreaterThan -1 -Because "$Name must check Get-Module before importing PSReadLine."
        $importIndex | Should -BeGreaterThan $moduleProbeIndex -Because "$Name must only import PSReadLine when the host has not already loaded it."
    }

    It "reports the working directory to Windows Terminal (OSC 9;9) in every full profile: <Name>" -TestCases @(
        @{ Name = "Microsoft.PowerShell_profile.ps1" },
        @{ Name = "CurrentUserCurrentHost_Microsoft.PowerShell_profile.ps1" },
        @{ Name = "WindowsPowerShellFallback_Microsoft.PowerShell_profile.ps1" },
        @{ Name = "profile.ps1" }
    ) {
        param([string]$Name)

        $path = Join-Path -Path $script:profileDir -ChildPath $Name
        $content = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8) -replace "`r", ''
        $content | Should -Match 'wt-cwd-split' -Because "$Name must carry the wt-cwd-split block so duplicate/split panes inherit the working directory."
        $content | Should -Match '\$env:WT_SESSION' -Because "$Name must only wrap the prompt inside Windows Terminal."
        $content | Should -Match "']9;9;'" -Because "$Name must emit the OSC 9;9 sequence Windows Terminal uses as the pane working directory."
        $pshazzIndex = $content.IndexOf("pshazz init", [System.StringComparison]::Ordinal)
        $wtBlockIndex = $content.IndexOf("wt-cwd-split", [System.StringComparison]::Ordinal)
        $wtBlockIndex | Should -BeGreaterThan $pshazzIndex -Because "$Name must wrap the prompt after pshazz init installs it, or the wrapper is lost."
    }
}

Describe "PowerShell profile startup behavior in a redirected host" {
    BeforeEach {
        if ([string]::IsNullOrWhiteSpace($script:pwshPath) -or -not (Test-Path -LiteralPath $script:pwshPath -PathType Leaf)) {
            Set-ItResult -Skipped -Because "No pwsh/powershell executable is available for profile startup validation."
        }
    }

    It "skips PSReadLine setup and stays quiet when output is redirected: <Name>" -TestCases @(
        @{ Name = "Microsoft.PowerShell_profile.ps1" },
        @{ Name = "WindowsPowerShellFallback_Microsoft.PowerShell_profile.ps1" },
        @{ Name = "profile.ps1" }
    ) {
        param([string]$Name)

        $profilePath = Join-Path -Path $script:profileDir -ChildPath $Name
        $output = @(& $script:pwshPath -NoLogo -NoProfile -NonInteractive -File $script:probePath -ProfilePath $profilePath 2>&1)
        $LASTEXITCODE | Should -Be 0
        ($output -join "`n") | Should -Match 'PSRL_LOADED=False' -Because "$Name must not import PSReadLine in a redirected host."
        ($output -join "`n") | Should -Match 'SETUP_FLAG=False' -Because "$Name must not mark interactive setup as run when it was skipped."
    }

    It "emits exactly one OSC 9;9 report per prompt inside Windows Terminal, even when sourced twice: <Name>" -TestCases @(
        @{ Name = "Microsoft.PowerShell_profile.ps1" },
        @{ Name = "WindowsPowerShellFallback_Microsoft.PowerShell_profile.ps1" }
    ) {
        param([string]$Name)

        $profilePath = Join-Path -Path $script:profileDir -ChildPath $Name
        $originalWtSession = $env:WT_SESSION
        try {
            $env:WT_SESSION = "profile-startup-test"
            $output = @(& $script:pwshPath -NoLogo -NoProfile -NonInteractive -File $script:probePath -ProfilePath $profilePath 2>&1)
            $LASTEXITCODE | Should -Be 0
            ($output -join "`n") | Should -Match 'OSC_COUNT=1' -Because "$Name must report the working directory exactly once per prompt (no double-wrap on re-source)."
            ($output -join "`n") | Should -Match 'CWD_REPORTED=True' -Because "$Name must report the current FileSystem path so split panes open there."
        }
        finally {
            $env:WT_SESSION = $originalWtSession
        }
    }

    It "does not report a working directory outside Windows Terminal: <Name>" -TestCases @(
        @{ Name = "Microsoft.PowerShell_profile.ps1" }
    ) {
        param([string]$Name)

        $profilePath = Join-Path -Path $script:profileDir -ChildPath $Name
        $originalWtSession = $env:WT_SESSION
        try {
            $env:WT_SESSION = $null
            $output = @(& $script:pwshPath -NoLogo -NoProfile -NonInteractive -File $script:probePath -ProfilePath $profilePath 2>&1)
            $LASTEXITCODE | Should -Be 0
            ($output -join "`n") | Should -Match 'OSC_COUNT=0' -Because "$Name must not emit terminal escape sequences outside Windows Terminal."
        }
        finally {
            $env:WT_SESSION = $originalWtSession
        }
    }
}

Describe "PowerShell profile restore source selection" {
    It "restores the AllHosts backup into the AllHosts slot and the full profile into CurrentUserCurrentHost" {
        if (Test-IsWindowsPlatform) {
            Set-ItResult -Skipped -Because "Sandboxing HOME only drives pwsh profile paths on Linux/macOS; on Windows the restore targets live under Documents, which this test must not touch."
            return
        }
        if ([string]::IsNullOrWhiteSpace($script:pwshPath) -or -not (Test-Path -LiteralPath $script:pwshPath -PathType Leaf)) {
            Set-ItResult -Skipped -Because "No pwsh/powershell executable is available for profile restore validation."
            return
        }

        $tempHome = Join-Path -Path $script:probeRoot -ChildPath "home"
        [System.IO.Directory]::CreateDirectory($tempHome) | Out-Null
        $restoreScriptPath = Join-Path -Path $script:repoRoot -ChildPath "Scripts/Powershell/PowershellRestore.ps1"
        $originalHome = $env:HOME
        try {
            $env:HOME = $tempHome
            $output = @(& $script:pwshPath -NoLogo -NoProfile -NonInteractive -File $restoreScriptPath 2>&1)
            $LASTEXITCODE | Should -Be 0 -Because "Restore into a sandboxed HOME must succeed. Output: $($output -join '; ')"
        }
        finally {
            $env:HOME = $originalHome
        }

        $powershellConfigDir = Join-Path -Path (Join-Path -Path $tempHome -ChildPath ".config") -ChildPath "powershell"
        $allHostsTargetPath = Join-Path -Path $powershellConfigDir -ChildPath "profile.ps1"
        $currentHostTargetPath = Join-Path -Path $powershellConfigDir -ChildPath "Microsoft.PowerShell_profile.ps1"

        $allHostsContent = [System.IO.File]::ReadAllText($allHostsTargetPath, [System.Text.Encoding]::UTF8) -replace "`r", ''
        $allHostsContent | Should -Match 'function\s+go\b' -Because "The AllHosts slot must receive the AllHosts backup (the go launcher)."
        $allHostsContent | Should -Not -Match '\bSet-PSReadLineOption\b' -Because "The AllHosts slot must not receive the full CurrentHost profile; that duplication ran interactive setup twice per startup."

        $currentHostContent = [System.IO.File]::ReadAllText($currentHostTargetPath, [System.Text.Encoding]::UTF8) -replace "`r", ''
        $currentHostContent | Should -Match 'wt-cwd-split' -Because "The CurrentUserCurrentHost slot must receive the full profile with Windows Terminal working-directory reporting."
    }
}
