Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

BeforeAll {
    $script:repoRoot = (Resolve-Path (Join-Path -Path $PSScriptRoot -ChildPath "../..")).Path
    $script:settingsPath = Join-Path -Path $script:repoRoot -ChildPath "Config/WindowsTerminal/settings.json"
    $script:settings = [System.IO.File]::ReadAllText($script:settingsPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
}

Describe "Windows Terminal split-pane directory inheritance" {
    It "parses the committed settings and resolves the default profile" {
        $script:settings.defaultProfile | Should -Not -BeNullOrEmpty
        $defaultProfiles = @($script:settings.profiles.list | Where-Object { $_.guid -eq $script:settings.defaultProfile })
        $defaultProfiles.Count | Should -Be 1
    }

    It "duplicates the current pane (profile and OSC 9;9 working directory) for every splitPane action" {
        # Some actions use a bare string command ("find", "paste") with no .action member.
        $splitActions = @($script:settings.actions | Where-Object { $_.command -isnot [string] -and $_.command.action -eq "splitPane" })
        $splitActions.Count | Should -BeGreaterThan 0
        foreach ($action in $splitActions) {
            $action.command.splitMode | Should -Be "duplicate" -Because "split action '$($action.id)' must open the new pane in the split-from pane's reported working directory instead of the profile startingDirectory."
        }
    }

    It "binds ctrl+shift+plus/minus to duplicate splits (right/down)" {
        $actionById = @{}
        foreach ($action in @($script:settings.actions)) {
            $actionById[$action.id] = $action
        }

        foreach ($case in @(
                @{ Keys = "ctrl+shift+plus"; Direction = "right" },
                @{ Keys = "ctrl+shift+minus"; Direction = "down" }
            )) {
            $binding = @($script:settings.keybindings | Where-Object { $_.keys -eq $case.Keys }) | Select-Object -First 1
            $binding | Should -Not -BeNullOrEmpty -Because "key chord '$($case.Keys)' must stay bound."
            $action = $actionById[$binding.id]
            $action | Should -Not -BeNullOrEmpty -Because "key chord '$($case.Keys)' must resolve to a user splitPane action."
            $action.command.action | Should -Be "splitPane"
            $action.command.split | Should -Be $case.Direction
            $action.command.splitMode | Should -Be "duplicate" -Because "key chord '$($case.Keys)' splits must inherit the split-from working directory."
        }
    }
}
