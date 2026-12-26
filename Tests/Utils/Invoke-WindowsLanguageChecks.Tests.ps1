Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

BeforeAll {
    $script:repoRoot = (Resolve-Path (Join-Path -Path $PSScriptRoot -ChildPath "../..")).Path
    . (Join-Path -Path $script:repoRoot -ChildPath "Scripts/Utils/Quality/Invoke-WindowsLanguageChecks.ps1") -NoInvokeMain
    . (Join-Path -Path $PSScriptRoot -ChildPath "../../Scripts/Utils/Common/CompatibilityHelpers.ps1")
}

Describe "Test-OutputLooksLikeUnsupportedAhkSwitch" {
    It "classifies unsupported-switch output: <Case>" -TestCases @(
        @{
            Case     = "unknown switch wording"
            Output   = @("Error: Unknown switch: /validate")
            Expected = $true
        },
        @{
            Case     = "invalid parameter wording"
            Output   = @("Invalid command line parameter '/iLib'")
            Expected = $true
        },
        @{
            Case     = "runtime syntax error wording"
            Output   = @("Error: Missing '}'", "Line Text: MsgBox('x'")
            Expected = $false
        },
        @{
            Case     = "invalid argument text without switch name"
            Output   = @("Error: invalid argument near line 5")
            Expected = $false
        },
        @{
            Case     = "empty output"
            Output   = @()
            Expected = $false
        }
    ) {
        param(
            [string]$Case,
            [string[]]$Output,
            [bool]$Expected
        )

        $null = $Case
        (Test-OutputLooksLikeUnsupportedAhkSwitch -Output $Output) | Should -Be $Expected
    }
}

Describe "Test-IsAutoHotkeyV1Script" {
    It "detects v1 syntax markers correctly: <Case>" -TestCases @(
        @{
            Case     = "#NoEnv directive"
            Content  = "#NoEnv`nSendMode Input"
            Expected = $true
        },
        @{
            Case     = "#Persistent directive"
            Content  = "#Persistent`nSetTimer, Label, 100"
            Expected = $true
        },
        @{
            Case     = "comma-syntax SetTimer"
            Content  = "SetTimer, WatchWindows, 1000"
            Expected = $true
        },
        @{
            Case     = "variable-percent SetWorkingDir"
            Content  = "SetWorkingDir %A_ScriptDir%"
            Expected = $true
        },
        @{
            Case     = "comma-syntax CoordMode"
            Content  = "CoordMode, Mouse, Screen"
            Expected = $true
        },
        @{
            Case     = "comma-syntax WinGet"
            Content  = "WinGet, activeWin, ID, A"
            Expected = $true
        },
        @{
            Case     = "comma-syntax WinGetTitle"
            Content  = "WinGetTitle, winTitle, ahk_id %hwnd%"
            Expected = $true
        },
        @{
            Case     = "comma-syntax MouseMove"
            Content  = "MouseMove, %x%, %y%, 0"
            Expected = $true
        },
        @{
            Case     = "VarSetCapacity call"
            Content  = "VarSetCapacity(rect, 16, 0)"
            Expected = $true
        },
        @{
            Case     = "IfWinExist command"
            Content  = "IfWinExist, ahk_exe Discord.exe"
            Expected = $true
        },
        @{
            Case     = "MsgBox comma command"
            Content  = "MsgBox, ok"
            Expected = $true
        },
        @{
            Case     = "WinMinimize comma command"
            Content  = "WinMinimize, ahk_id %activeWin%"
            Expected = $true
        },
        @{
            Case     = "clean v2 script with Requires"
            Content  = "#Requires AutoHotkey v2.0`nSetWorkingDir(A_ScriptDir)"
            Expected = $false
        },
        @{
            Case     = "clean v2 SetTimer function call"
            Content  = "SetTimer(MyFunc, 100)"
            Expected = $false
        },
        @{
            Case     = "empty script"
            Content  = ""
            Expected = $false
        }
    ) {
        param(
            [string]$Case,
            [string]$Content,
            [bool]$Expected
        )

        $null = $Case
        (Test-IsAutoHotkeyV1Script -Content $Content) | Should -Be $Expected
    }
}

Describe "Test-AutoHotkeyRequiresV2Directive" {
    It "classifies #Requires placement and version: <Case>" -TestCases @(
        @{
            Case              = "v2 at first line"
            Content           = "#Requires AutoHotkey v2`nMsgBox('ok')"
            ExpectedIsValid   = $true
            ExpectedErrorCode = ""
        },
        @{
            Case              = "BOM comments and blank lines before v2.0"
            Content           = "$([char]0xfeff); comment`n`n#Requires AutoHotkey v2.0`nMsgBox('ok')"
            ExpectedIsValid   = $true
            ExpectedErrorCode = ""
        },
        @{
            Case              = "missing directive"
            Content           = "MsgBox('ok')"
            ExpectedIsValid   = $false
            ExpectedErrorCode = "E_AHK_REQUIRES_V2_MISSING"
        },
        @{
            Case              = "v1 directive"
            Content           = "#Requires AutoHotkey v1.1`nMsgBox, ok"
            ExpectedIsValid   = $false
            ExpectedErrorCode = "E_AHK_REQUIRES_V2_MISSING"
        },
        @{
            Case              = "v2 directive after code"
            Content           = "MsgBox('ok')`n#Requires AutoHotkey v2.0"
            ExpectedIsValid   = $false
            ExpectedErrorCode = "E_AHK_REQUIRES_V2_NOT_TOP_LEVEL"
        }
    ) {
        param(
            [string]$Case,
            [string]$Content,
            [bool]$ExpectedIsValid,
            [string]$ExpectedErrorCode
        )

        $null = $Case
        $result = Test-AutoHotkeyRequiresV2Directive -Content $Content

        $result.IsValid | Should -Be $ExpectedIsValid
        $result.ErrorCode | Should -Be $ExpectedErrorCode
    }
}

Describe "AutoCenterFocus startup" {
    It "uses screen coordinates for the mouse without an unsupported window target" {
        $path = Join-Path -Path $script:repoRoot -ChildPath "Scripts/AutoHotKey/AutoCenterFocus.ahk"
        $source = [System.IO.File]::ReadAllText($path)
        # /Validate parses calls but does not check their arguments at startup.
        $source | Should -Match '(?m)^\s*CoordMode\b\s*\(?\s*["'']Mouse["'']\s*,\s*["'']Screen["'']'
        $source | Should -Not -Match '(?m)^\s*CoordMode\b\s*\(?\s*["'']Win(?:dow)?["'']'
    }
}

Describe "Convert-CapturedTextToLines" {
    It "normalizes captured text consistently: <Case>" -TestCases @(
        @{
            Case     = "empty text"
            Text     = ""
            Expected = @()
        },
        @{
            Case     = "single line with trailing newline"
            Text     = "ok`n"
            Expected = @("ok")
        },
        @{
            Case     = "multiline CRLF with trailing newline"
            Text     = "line1`r`nline2`r`n"
            Expected = @("line1", "line2")
        },
        @{
            Case     = "single line without newline"
            Text     = "no-newline"
            Expected = @("no-newline")
        }
    ) {
        param(
            [string]$Case,
            [string]$Text,
            [string[]]$Expected
        )

        $null = $Case
        $result = @(Convert-CapturedTextToLines -Text $Text)
        ($result -join "`n") | Should -Be ($Expected -join "`n")
    }
}

Describe "Invoke-AutoHotkeyCommand" {
    It "captures exit code and output deterministically: <Case>" -TestCases @(
        @{
            Case               = "stdout and zero exit"
            Executable         = "pwsh"
            Arguments          = @("-NoLogo", "-NoProfile", "-Command", "Write-Output 'ok-stdout'")
            ExpectedExitCode   = 0
            ExpectedOutputLike = "ok-stdout"
        },
        @{
            Case               = "stderr and nonzero exit"
            Executable         = "pwsh"
            Arguments          = @("-NoLogo", "-NoProfile", "-Command", "Write-Error 'problem-stderr'; exit 7")
            ExpectedExitCode   = 7
            ExpectedOutputLike = "problem-stderr"
        },
        @{
            Case               = "stdout without trailing newline"
            Executable         = "pwsh"
            Arguments          = @("-NoLogo", "-NoProfile", "-Command", "[Console]::Out.Write('ok-no-newline')")
            ExpectedExitCode   = 0
            ExpectedOutputLike = "ok-no-newline"
        },
        @{
            Case               = "large stderr stream remains deterministic"
            Executable         = "pwsh"
            Arguments          = @("-NoLogo", "-NoProfile", "-Command", '1..400 | ForEach-Object { [Console]::Error.WriteLine("problem-stderr-$_") }; exit 9')
            ExpectedExitCode   = 9
            ExpectedOutputLike = "problem-stderr-200"
        }
    ) {
        param(
            [string]$Case,
            [string]$Executable,
            [string[]]$Arguments,
            [int]$ExpectedExitCode,
            [string]$ExpectedOutputLike
        )

        $null = $Case
        $expectedExitCode = $ExpectedExitCode
        $result = Invoke-AutoHotkeyCommand -Executable $Executable -Arguments $Arguments

        # Emit diagnostic context through Write-Verbose and force verbose preference in this block
        # so CI logs include enough detail to diagnose capture regressions without re-running.
        $diagnostics = if ($null -ne $result.Diagnostics) {
            $result.Diagnostics | ConvertTo-Json -Compress -Depth 4
        }
        else {
            "(none)"
        }
        $outputLineCount = @($result.Output).Count
        $outputPreview = if ($outputLineCount -gt 6) {
            (@($result.Output[0..2]) + @("... ($outputLineCount total lines) ...") + @($result.Output[($outputLineCount - 2)..($outputLineCount - 1)])) -join "`n"
        }
        else {
            $result.Output -join "`n"
        }
        $originalVerbosePreference = $VerbosePreference
        try {
            $VerbosePreference = "Continue"
            Write-Verbose "[Invoke-AutoHotkeyCommand diag] Case='$Case' ExitCode=$($result.ExitCode) ExpectedExitCode=$expectedExitCode OutputLines=$outputLineCount IsWindows=$(Test-IsWindowsPlatform) diagnostics=$diagnostics"
            Write-Verbose "[Invoke-AutoHotkeyCommand diag] OutputPreview:`n$outputPreview"
        }
        finally {
            $VerbosePreference = $originalVerbosePreference
        }

        $result.ExitCode | Should -Be $expectedExitCode -Because "Case='$Case' expected exit code $expectedExitCode but got $($result.ExitCode). diagnostics=$diagnostics"
        $outputText = ($result.Output -join " ")

        $outputText | Should -Match ([regex]::Escape($ExpectedOutputLike)) -Because "Case='$Case' should capture expected text. diagnostics=$diagnostics"

        $result.Diagnostics | Should -Not -BeNullOrEmpty -Because "capture diagnostics should always be present"
        $result.Diagnostics.CaptureMode | Should -Be "dotnet-process"
    }

    It "returns structured error output when the specified executable does not exist" {
        $result = Invoke-AutoHotkeyCommand -Executable "no-such-exe-$(New-Guid)" -Arguments @("--version")
        $result.ExitCode | Should -Be -1
        ($result.Output -join " ") | Should -Match 'E_AHK_PROCESS_EXECUTION_FAILED'
    }
}

Describe "Invoke-AutoHotkeyValidationCommand" {
    It "probes validation modes and returns expected status: <Case>" -TestCases @(
        @{
            Case              = "validate succeeds immediately"
            CommandResults    = @(
                [PSCustomObject]@{ ExitCode = 0; Output = @("ok") }
            )
            ExpectedStatus    = "ok"
            ExpectedMode      = "/validate"
            ExpectedCallCount = 1
        },
        @{
            Case              = "validate unsupported then iLib succeeds"
            CommandResults    = @(
                [PSCustomObject]@{ ExitCode = 2; Output = @("Unknown switch /validate") },
                [PSCustomObject]@{ ExitCode = 0; Output = @("ok") }
            )
            ExpectedStatus    = "ok"
            ExpectedMode      = "/iLib"
            ExpectedCallCount = 2
        },
        @{
            Case              = "both validation modes unsupported"
            CommandResults    = @(
                [PSCustomObject]@{ ExitCode = 2; Output = @("Unknown switch /validate") },
                [PSCustomObject]@{ ExitCode = 2; Output = @("Invalid command line option /iLib") }
            )
            ExpectedStatus    = "unsupported"
            ExpectedMode      = ""
            ExpectedCallCount = 2
        },
        @{
            Case              = "validate reports real script failure"
            CommandResults    = @(
                [PSCustomObject]@{ ExitCode = 1; Output = @("Error: Missing close-quote") }
            )
            ExpectedStatus    = "validation-failed"
            ExpectedMode      = "/validate"
            ExpectedCallCount = 1
        },
        @{
            # Regression: AHK v2 returns exit=-1 with no output when processing a v1 script.
            # This is ambiguous — must fall through to /iLib rather than reporting validation-failed.
            Case              = "validate returns exit=-1 with no output falls through to iLib success"
            CommandResults    = @(
                [PSCustomObject]@{ ExitCode = -1; Output = @() },
                [PSCustomObject]@{ ExitCode = 0; Output = @() }
            )
            ExpectedStatus    = "ok"
            ExpectedMode      = "/iLib"
            ExpectedCallCount = 2
        },
        @{
            # Both modes return exit=-1 with no output: should be "unsupported", not "validation-failed".
            Case              = "both modes return exit=-1 with no output yields unsupported"
            CommandResults    = @(
                [PSCustomObject]@{ ExitCode = -1; Output = @() },
                [PSCustomObject]@{ ExitCode = -1; Output = @() }
            )
            ExpectedStatus    = "unsupported"
            ExpectedMode      = ""
            ExpectedCallCount = 2
        },
        @{
            # Non-standard exit code but with actual diagnostic output → real failure.
            Case              = "non-standard exit code with error output is validation-failed"
            CommandResults    = @(
                [PSCustomObject]@{ ExitCode = 3; Output = @("Error at line 5: unexpected token") }
            )
            ExpectedStatus    = "validation-failed"
            ExpectedMode      = "/validate"
            ExpectedCallCount = 1
        },
        @{
            # Whitespace-only output is treated as no output — ambiguous, falls through.
            Case              = "whitespace-only output falls through to iLib"
            CommandResults    = @(
                [PSCustomObject]@{ ExitCode = 2; Output = @("   ", "") },
                [PSCustomObject]@{ ExitCode = 0; Output = @() }
            )
            ExpectedStatus    = "ok"
            ExpectedMode      = "/iLib"
            ExpectedCallCount = 2
        }
    ) {
        param(
            [string]$Case,
            [object[]]$CommandResults,
            [string]$ExpectedStatus,
            [string]$ExpectedMode,
            [int]$ExpectedCallCount
        )

        $null = $Case
        $script:commandCallIndex = 0

        Mock -CommandName Invoke-AutoHotkeyCommand -MockWith {
            if ($script:commandCallIndex -ge $CommandResults.Count) {
                throw "Test setup error: received more command invocations than configured."
            }

            $current = $CommandResults[$script:commandCallIndex]
            $script:commandCallIndex += 1
            return [PSCustomObject]@{
                ExitCode    = [int]$current.ExitCode
                Output      = @($current.Output)
                Diagnostics = [PSCustomObject]@{
                    CaptureMode         = "test-mock"
                    Executable          = "mock"
                    ArgumentCount       = 0
                    StdOutLineCount     = @($current.Output).Count
                    StdErrLineCount     = 0
                    TimeoutMilliseconds = 0
                    StdOutCaptureExists = $false
                    StdErrCaptureExists = $false
                }
            }
        }

        $result = Invoke-AutoHotkeyValidationCommand -Executable "AutoHotkey64.exe" -ScriptPath "C:\repo\test.ahk"

        $result.Status | Should -Be $ExpectedStatus
        $result.Mode | Should -Be $ExpectedMode
        @($result.Attempts).Count | Should -Be $ExpectedCallCount
        Should -Invoke Invoke-AutoHotkeyCommand -Times $ExpectedCallCount -Exactly
    }
}

Describe "Diagnostic helpers" {
    It "renders attempt diagnostics with mode and exit code" {
        $attempts = @(
            [PSCustomObject]@{
                Mode     = "/validate"
                ExitCode = 3
                Output   = @("Unknown switch /validate")
            },
            [PSCustomObject]@{
                Mode     = "/iLib"
                ExitCode = 1
                Output   = @("Error: Missing close-brace")
            }
        )

        $diagnostics = Get-AutoHotkeyAttemptDiagnostics -Attempts $attempts
        $diagnostics | Should -Match "/validate: exit=3"
        $diagnostics | Should -Match "/iLib: exit=1"
        $diagnostics | Should -Match "Unknown switch /validate"
    }

    It "truncates long output previews" {
        $veryLong = @("x" * 400)
        $preview = Get-OutputPreview -Output $veryLong -MaxLength 40 -CollapseWhitespace

        $preview.Length | Should -BeGreaterThan 40
        $preview | Should -Match "\.\.\.$"
    }

    It "classifies no-output attempt collections correctly: <Case>" -TestCases @(
        @{
            Case     = "all attempts empty"
            Attempts = @(
                [PSCustomObject]@{ Mode = "/validate"; ExitCode = -1; Output = @() },
                [PSCustomObject]@{ Mode = "/iLib"; ExitCode = -1; Output = @("   ", "") }
            )
            Expected = $true
        },
        @{
            Case     = "one attempt has output"
            Attempts = @(
                [PSCustomObject]@{ Mode = "/validate"; ExitCode = -1; Output = @() },
                [PSCustomObject]@{ Mode = "/iLib"; ExitCode = 2; Output = @("Unknown switch /iLib") }
            )
            Expected = $false
        },
        @{
            Case     = "empty attempt list"
            Attempts = @()
            Expected = $false
        }
    ) {
        param(
            [string]$Case,
            [object[]]$Attempts,
            [bool]$Expected
        )

        $null = $Case
        (Test-AutoHotkeyAttemptsProducedNoOutput -Attempts $Attempts) | Should -Be $Expected
    }
}

Describe "Test-AutoHotkeyScripts control flow" {
    It "fails missing #Requires static violations before runtime discovery" {
        $repoRoot = (Join-Path -Path $TestDrive -ChildPath "repo-static-missing-requires")
        $scriptsRoot = Join-Path -Path $repoRoot -ChildPath "Scripts/AutoHotKey"
        New-Item -Path $scriptsRoot -ItemType Directory -Force | Out-Null

        $fileA = Join-Path -Path $scriptsRoot -ChildPath "a.ahk"
        Set-Content -Path $fileA -Value "MsgBox('ok')" -NoNewline

        Mock -CommandName Get-AutoHotkeyExecutablePath -MockWith { throw "runtime discovery should not run when static validation fails" }

        {
            Test-AutoHotkeyScripts -RepoRoot $repoRoot -RequestedTargetFilePaths @($fileA)
        } | Should -Throw "*E_AHK_REQUIRES_V2_MISSING*"

        Should -Invoke Get-AutoHotkeyExecutablePath -Times 0 -Exactly
    }

    It "fails v1 syntax static violations before runtime discovery" {
        $repoRoot = (Join-Path -Path $TestDrive -ChildPath "repo-static-v1")
        $scriptsRoot = Join-Path -Path $repoRoot -ChildPath "Scripts/AutoHotKey"
        New-Item -Path $scriptsRoot -ItemType Directory -Force | Out-Null

        $fileA = Join-Path -Path $scriptsRoot -ChildPath "a.ahk"
        Set-Content -Path $fileA -Value "#Requires AutoHotkey v2.0`n#Persistent" -NoNewline

        Mock -CommandName Get-AutoHotkeyExecutablePath -MockWith { throw "runtime discovery should not run when static validation fails" }

        {
            Test-AutoHotkeyScripts -RepoRoot $repoRoot -RequestedTargetFilePaths @($fileA)
        } | Should -Throw "*E_AHK_V1_SYNTAX_DETECTED*"

        Should -Invoke Get-AutoHotkeyExecutablePath -Times 0 -Exactly
    }

    It "auto-fixes missing #Requires when content has no v1 markers" {
        $repoRoot = (Join-Path -Path $TestDrive -ChildPath "repo-static-fix-requires")
        $scriptsRoot = Join-Path -Path $repoRoot -ChildPath "Scripts/AutoHotKey"
        New-Item -Path $scriptsRoot -ItemType Directory -Force | Out-Null

        $fileA = Join-Path -Path $scriptsRoot -ChildPath "a.ahk"
        Set-Content -Path $fileA -Value "MsgBox('ok')" -NoNewline

        Mock -CommandName Get-AutoHotkeyExecutablePath -MockWith { $null }

        {
            Test-AutoHotkeyScripts -RepoRoot $repoRoot -RequestedTargetFilePaths @($fileA) -Fix
        } | Should -Not -Throw

        $updatedContent = Get-Content -Path $fileA -Raw
        $updatedContent | Should -Match '^#Requires\s+AutoHotkey\s+v2\.0\b'
        Should -Invoke Get-AutoHotkeyExecutablePath -Times 1 -Exactly
    }

    It "auto-repairs managed Config/.config snapshot drift from same-named v2 source" {
        $repoRoot = (Join-Path -Path $TestDrive -ChildPath "repo-static-fix-snapshot")
        $configRoot = Join-Path -Path $repoRoot -ChildPath "Config/.config"
        $sourceRoot = Join-Path -Path $repoRoot -ChildPath "Scripts/AutoHotKey"
        New-Item -Path $configRoot -ItemType Directory -Force | Out-Null
        New-Item -Path $sourceRoot -ItemType Directory -Force | Out-Null

        $configFile = Join-Path -Path $configRoot -ChildPath "window-control.ahk"
        $sourceFile = Join-Path -Path $sourceRoot -ChildPath "window-control.ahk"
        $sourceContent = "#Requires AutoHotkey v2.0`nMsgBox('ok')"
        Set-Content -Path $configFile -Value "WinGet, activeWin, ID, A" -NoNewline
        Set-Content -Path $sourceFile -Value $sourceContent -NoNewline

        Mock -CommandName Get-AutoHotkeyExecutablePath -MockWith { $null }

        {
            Test-AutoHotkeyScripts -RepoRoot $repoRoot -RequestedTargetFilePaths @($configFile) -Fix
        } | Should -Not -Throw

        (Get-Content -Path $configFile -Raw) | Should -Be $sourceContent
        Should -Invoke Get-AutoHotkeyExecutablePath -Times 1 -Exactly
    }

    It "runs a follow-up static pass so source repairs unblock dependent config snapshot repair" {
        $repoRoot = (Join-Path -Path $TestDrive -ChildPath "repo-static-fix-two-pass")
        $configRoot = Join-Path -Path $repoRoot -ChildPath "Config/.config"
        $sourceRoot = Join-Path -Path $repoRoot -ChildPath "Scripts/AutoHotKey"
        New-Item -Path $configRoot -ItemType Directory -Force | Out-Null
        New-Item -Path $sourceRoot -ItemType Directory -Force | Out-Null

        $configFile = Join-Path -Path $configRoot -ChildPath "window-control.ahk"
        $sourceFile = Join-Path -Path $sourceRoot -ChildPath "window-control.ahk"

        # Source starts as v2-compatible content without #Requires so it is fixable.
        Set-Content -Path $sourceFile -Value "MsgBox('ok')" -NoNewline
        # Config starts as legacy v1 drift and should be refreshed from source after source is repaired.
        Set-Content -Path $configFile -Value "WinGet, activeWin, ID, A" -NoNewline

        Mock -CommandName Get-AutoHotkeyExecutablePath -MockWith { $null }

        {
            Test-AutoHotkeyScripts -RepoRoot $repoRoot -RequestedTargetFilePaths @($configFile, $sourceFile) -Fix
        } | Should -Not -Throw

        $updatedSourceContent = Get-Content -Path $sourceFile -Raw
        $updatedConfigContent = Get-Content -Path $configFile -Raw

        $updatedSourceContent | Should -Match '^#Requires\s+AutoHotkey\s+v2\.0\b'
        $updatedConfigContent | Should -Be $updatedSourceContent
        Should -Invoke Get-AutoHotkeyExecutablePath -Times 1 -Exactly
    }

    It "skips runtime probing in static-only mode after static checks pass" {
        $repoRoot = (Join-Path -Path $TestDrive -ChildPath "repo-static-only")
        $scriptsRoot = Join-Path -Path $repoRoot -ChildPath "Scripts/AutoHotKey"
        New-Item -Path $scriptsRoot -ItemType Directory -Force | Out-Null

        $fileA = Join-Path -Path $scriptsRoot -ChildPath "a.ahk"
        Set-Content -Path $fileA -Value "#Requires AutoHotkey v2.0`nMsgBox('ok')" -NoNewline

        Mock -CommandName Get-AutoHotkeyExecutablePath -MockWith { throw "runtime probing should be skipped in static-only mode" }

        {
            Test-AutoHotkeyScripts -RepoRoot $repoRoot -RequestedTargetFilePaths @($fileA) -StaticOnly
        } | Should -Not -Throw

        Should -Invoke Get-AutoHotkeyExecutablePath -Times 0 -Exactly
    }

    It "preserves collected validation failures when a later file reports unsupported mode" {
        $repoRoot = (Join-Path -Path $TestDrive -ChildPath "repo")
        $scriptsRoot = Join-Path -Path $repoRoot -ChildPath "Scripts/AutoHotKey"
        New-Item -Path $scriptsRoot -ItemType Directory -Force | Out-Null

        $fileA = Join-Path -Path $scriptsRoot -ChildPath "a.ahk"
        $fileB = Join-Path -Path $scriptsRoot -ChildPath "b.ahk"
        Set-Content -Path $fileA -Value "#Requires AutoHotkey v2" -NoNewline
        Set-Content -Path $fileB -Value "#Requires AutoHotkey v2" -NoNewline

        $callIndex = 0
        Mock -CommandName Get-AutoHotkeyExecutablePath -MockWith { "AutoHotkey64.exe" }
        Mock -CommandName Invoke-AutoHotkeyValidationCommand -MockWith {
            $callIndex += 1
            if ($callIndex -eq 1) {
                return [PSCustomObject]@{
                    Status   = "validation-failed"
                    Mode     = "/validate"
                    Attempts = @([PSCustomObject]@{ Mode = "/validate"; ExitCode = 1; Output = @("syntax error") })
                }
            }

            return [PSCustomObject]@{
                Status   = "unsupported"
                Mode     = ""
                Attempts = @([PSCustomObject]@{ Mode = "/validate"; ExitCode = 2; Output = @("Unknown switch /validate") })
            }
        }

        {
            Test-AutoHotkeyScripts -RepoRoot $repoRoot -RequestedTargetFilePaths @($fileA, $fileB)
        } | Should -Throw "*E_AHK_VALIDATION_FAILED*"

        Should -Invoke Invoke-AutoHotkeyValidationCommand -Times 2 -Exactly
    }

    It "fails immediately with E_AHK_VALIDATE_UNAVAILABLE in required mode" {
        $repoRoot = (Join-Path -Path $TestDrive -ChildPath "repo-required")
        $scriptsRoot = Join-Path -Path $repoRoot -ChildPath "Scripts/AutoHotKey"
        New-Item -Path $scriptsRoot -ItemType Directory -Force | Out-Null

        $fileA = Join-Path -Path $scriptsRoot -ChildPath "a.ahk"
        Set-Content -Path $fileA -Value "#Requires AutoHotkey v2" -NoNewline

        Mock -CommandName Get-AutoHotkeyExecutablePath -MockWith { "AutoHotkey64.exe" }
        Mock -CommandName Invoke-AutoHotkeyValidationCommand -MockWith {
            return [PSCustomObject]@{
                Status   = "unsupported"
                Mode     = ""
                Attempts = @([PSCustomObject]@{ Mode = "/validate"; ExitCode = 2; Output = @("Unknown switch /validate") })
            }
        }

        {
            Test-AutoHotkeyScripts -RepoRoot $repoRoot -RequestedTargetFilePaths @($fileA) -RequireAutoHotkey
        } | Should -Throw "*E_AHK_VALIDATE_UNAVAILABLE*"

        Should -Invoke Invoke-AutoHotkeyValidationCommand -Times 1 -Exactly
    }

    It "adds explicit runtime/capture hint when all validation probes return no output in required mode" {
        $repoRoot = (Join-Path -Path $TestDrive -ChildPath "repo-required-no-output")
        $scriptsRoot = Join-Path -Path $repoRoot -ChildPath "Scripts/AutoHotKey"
        New-Item -Path $scriptsRoot -ItemType Directory -Force | Out-Null

        $fileA = Join-Path -Path $scriptsRoot -ChildPath "a.ahk"
        Set-Content -Path $fileA -Value "#Requires AutoHotkey v2" -NoNewline

        Mock -CommandName Get-AutoHotkeyExecutablePath -MockWith { "AutoHotkey64.exe" }
        Mock -CommandName Invoke-AutoHotkeyValidationCommand -MockWith {
            return [PSCustomObject]@{
                Status   = "unsupported"
                Mode     = ""
                Attempts = @(
                    [PSCustomObject]@{ Mode = "/validate"; ExitCode = -1; Output = @() },
                    [PSCustomObject]@{ Mode = "/iLib"; ExitCode = -1; Output = @("  ") }
                )
            }
        }

        {
            Test-AutoHotkeyScripts -RepoRoot $repoRoot -RequestedTargetFilePaths @($fileA) -RequireAutoHotkey
        } | Should -Throw "*Hint: all probe attempts returned no output*"

        Should -Invoke Invoke-AutoHotkeyValidationCommand -Times 1 -Exactly
    }

    It "does not fall back to full-repo AHK discovery when targeted scope is requested but resolves zero files" {
        $repoRoot = (Join-Path -Path $TestDrive -ChildPath "repo-targeted-empty-ahk")
        New-Item -Path (Join-Path -Path $repoRoot -ChildPath "Scripts/AutoHotKey") -ItemType Directory -Force | Out-Null

        Mock -CommandName Get-ChildItem -MockWith { throw "full-repo fallback should not run in targeted mode" }
        Mock -CommandName Get-AutoHotkeyExecutablePath -MockWith { throw "runtime discovery should be skipped when no files are selected" }

        {
            Test-AutoHotkeyScripts -RepoRoot $repoRoot -RequestedTargetFilePaths @() -UseTargetedScope
        } | Should -Not -Throw

        Should -Invoke Get-ChildItem -Times 0 -Exactly
        Should -Invoke Get-AutoHotkeyExecutablePath -Times 0 -Exactly
    }
}

Describe "Test-BatchScriptsStaticSmoke" {
    It "handles single-line batch files correctly: <Case>" -TestCases @(
        @{
            Case         = "clean single-line batch file passes"
            Content      = "echo hello"
            ExpectThrow  = $false
            ErrorPattern = ""
        },
        @{
            Case         = "single-line trailing whitespace fails"
            Content      = "echo hello   "
            ExpectThrow  = $true
            ErrorPattern = "*trailing whitespace*"
        },
        @{
            Case         = "single-line unbalanced parenthesis fails"
            Content      = "set X=(unclosed"
            ExpectThrow  = $true
            ErrorPattern = "*unbalanced parentheses at end-of-file*"
        },
        @{
            Case         = "single-line merge marker fails"
            Content      = "<<<<<<< HEAD"
            ExpectThrow  = $true
            ErrorPattern = "*unresolved merge marker*"
        }
    ) {
        param(
            [string]$Case,
            [string]$Content,
            [bool]$ExpectThrow,
            [string]$ErrorPattern
        )

        $null = $Case
        $repoRoot = Join-Path -Path $TestDrive -ChildPath ([System.Guid]::NewGuid().ToString())
        $scriptsRoot = Join-Path -Path $repoRoot -ChildPath "Scripts"
        New-Item -Path $scriptsRoot -ItemType Directory -Force | Out-Null

        $batchFilePath = Join-Path -Path $scriptsRoot -ChildPath "sample.bat"
        Set-Content -Path $batchFilePath -Value $Content -NoNewline

        if ($ExpectThrow) {
            {
                Test-BatchScriptsStaticSmoke -RepoRoot $repoRoot -RequestedTargetFilePaths @($batchFilePath)
            } | Should -Throw $ErrorPattern
        }
        else {
            {
                Test-BatchScriptsStaticSmoke -RepoRoot $repoRoot -RequestedTargetFilePaths @($batchFilePath)
            } | Should -Not -Throw
        }
    }

    It "does not fall back to full-repo batch discovery when targeted scope is requested but resolves zero files" {
        $repoRoot = Join-Path -Path $TestDrive -ChildPath ([System.Guid]::NewGuid().ToString())
        New-Item -Path (Join-Path -Path $repoRoot -ChildPath "Scripts") -ItemType Directory -Force | Out-Null

        Mock -CommandName Get-ChildItem -MockWith { throw "full-repo fallback should not run in targeted mode" }

        {
            Test-BatchScriptsStaticSmoke -RepoRoot $repoRoot -RequestedTargetFilePaths @() -UseTargetedScope
        } | Should -Not -Throw

        Should -Invoke Get-ChildItem -Times 0 -Exactly
    }
}

Describe "Resolve-RequestedTargetFilePaths" {
    It "returns a stable array for a single targeted file" {
        $repoRoot = Join-Path -Path $TestDrive -ChildPath ([System.Guid]::NewGuid().ToString())
        $scriptsRoot = Join-Path -Path $repoRoot -ChildPath "Scripts/AutoHotKey"
        New-Item -Path $scriptsRoot -ItemType Directory -Force | Out-Null

        $singleFile = Join-Path -Path $scriptsRoot -ChildPath "single.ahk"
        Set-Content -Path $singleFile -Value "#Requires AutoHotkey v2" -NoNewline

        $resolved = Resolve-RequestedTargetFilePaths -RepoRoot $repoRoot -TargetFiles "Scripts/AutoHotKey/single.ahk"

        @($resolved).Count | Should -Be 1
        $resolved.Count | Should -Be 1
        $resolved[0] | Should -Be ((Resolve-Path -Path $singleFile).Path)
    }

    It "deduplicates valid targets and ignores unsupported extensions" {
        $repoRoot = Join-Path -Path $TestDrive -ChildPath ([System.Guid]::NewGuid().ToString())
        $scriptsRoot = Join-Path -Path $repoRoot -ChildPath "Scripts"
        New-Item -Path $scriptsRoot -ItemType Directory -Force | Out-Null

        $ahkFile = Join-Path -Path $scriptsRoot -ChildPath "a.ahk"
        $batchFile = Join-Path -Path $scriptsRoot -ChildPath "b.bat"
        $textFile = Join-Path -Path $scriptsRoot -ChildPath "ignore.txt"
        Set-Content -Path $ahkFile -Value "#Requires AutoHotkey v2" -NoNewline
        Set-Content -Path $batchFile -Value "@echo off" -NoNewline
        Set-Content -Path $textFile -Value "ignore" -NoNewline

        $targetFiles = "Scripts/a.ahk;Scripts/a.ahk;Scripts/b.bat;Scripts/ignore.txt"
        $resolved = Resolve-RequestedTargetFilePaths -RepoRoot $repoRoot -TargetFiles $targetFiles

        $resolved.Count | Should -Be 2
        $resolved | Should -Contain ((Resolve-Path -Path $ahkFile).Path)
        $resolved | Should -Contain ((Resolve-Path -Path $batchFile).Path)
    }
}

Describe "Invoke-Main targeted mode behavior" {
    It "keeps targeted mode when TargetFiles input resolves to zero files and emits diagnostics" {
        Mock -CommandName Resolve-RequestedTargetFilePaths -MockWith { return , @() }
        Mock -CommandName Test-AutoHotkeyScripts
        Mock -CommandName Test-BatchScriptsStaticSmoke
        Mock -CommandName Write-Verbose
        Mock -CommandName Write-Host

        Invoke-Main -TargetFiles "Scripts/does-not-exist.ahk"

        Should -Invoke Test-AutoHotkeyScripts -Times 1 -Exactly -ParameterFilter {
            $UseTargetedScope -and $RequestedTargetFilePaths.Count -eq 0
        }
        Should -Invoke Test-BatchScriptsStaticSmoke -Times 1 -Exactly -ParameterFilter {
            $UseTargetedScope -and $RequestedTargetFilePaths.Count -eq 0
        }
        Should -Invoke Write-Verbose -Times 1 -ParameterFilter {
            $Message -like "Windows language checks: targeted mode requested via TargetFiles input."
        }
        Should -Invoke Write-Verbose -Times 1 -ParameterFilter {
            $Message -like "Windows language checks: targeted mode resolved zero existing .ahk/.bat files; skipping targeted checks without full-repo fallback."
        }
    }

    It "forwards StaticOnly to AutoHotkey checks" {
        Mock -CommandName Resolve-RequestedTargetFilePaths -MockWith { return , @("/tmp/example.ahk") }
        Mock -CommandName Test-AutoHotkeyScripts
        Mock -CommandName Test-BatchScriptsStaticSmoke
        Mock -CommandName Write-Host

        Invoke-Main -TargetFiles "Scripts/AutoHotKey/example.ahk" -StaticOnly

        Should -Invoke Test-AutoHotkeyScripts -Times 1 -Exactly -ParameterFilter {
            $StaticOnly -and $UseTargetedScope -and $RequestedTargetFilePaths.Count -eq 1
        }
    }
}
