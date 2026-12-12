# Profiles for Windows PowerShell 5.1 (CurrentUserCurrentHost fallback) and
# the AllHosts profile.ps1 snapshot; kept byte-identical.
#
# Fast path: the interactive-only setup below (PSReadLine configuration and
# the pshazz prompt) runs only in a real interactive console - never for
# redirected or non-interactive hosts (scripts, CI, agent shells), where it
# only adds startup latency - and at most once per session, even if this
# content is also present in another host's profile. Every capability probe
# is required for Windows PowerShell 5.1 compatibility: stock 5.1 ships an
# older PSReadLine without -PredictionSource/-PredictionViewStyle, and the
# console may not support virtual-terminal rendering at all.
$wallstopInteractiveHost = [Environment]::UserInteractive -and -not [Console]::IsOutputRedirected -and -not [Console]::IsInputRedirected
# Test-Path probe (not a bare global read) so re-sourcing stays safe when the
# session preset Set-StrictMode, where reading an unset variable throws.
$wallstopSetupAlreadyLoaded = Test-Path -Path variable:global:__WallstopInteractiveProfileLoaded
if ($wallstopInteractiveHost -and -not $wallstopSetupAlreadyLoaded) {

    # The console host normally loads PSReadLine itself for interactive
    # sessions; only import it explicitly when that has not happened yet.
    if (-not (Get-Module -Name PSReadLine -ErrorAction SilentlyContinue)) {
        Import-Module PSReadLine -ErrorAction SilentlyContinue
    }

    # -PredictionSource/-PredictionViewStyle require PSReadLine 2.2+, which is absent from
    # stock Windows PowerShell 5.1. Probe capability before invoking so old PSReadLine no-ops.
    $setPSReadLineOption = Get-Command Set-PSReadLineOption -ErrorAction SilentlyContinue
    $supportsVirtualTerminal = $false
    try { $supportsVirtualTerminal = [bool]$Host.UI.SupportsVirtualTerminal } catch { $supportsVirtualTerminal = $false }
    $canConfigurePSReadLinePrediction = [Environment]::UserInteractive -and -not [Console]::IsOutputRedirected -and $supportsVirtualTerminal
    if ($canConfigurePSReadLinePrediction -and $setPSReadLineOption -and $setPSReadLineOption.Parameters.ContainsKey('PredictionSource')) {
        Set-PSReadLineOption -PredictionSource HistoryAndPlugin -ErrorAction SilentlyContinue
    }
    if ($canConfigurePSReadLinePrediction -and $setPSReadLineOption -and $setPSReadLineOption.Parameters.ContainsKey('PredictionViewStyle')) {
        Set-PSReadLineOption -PredictionViewStyle InlineView -ErrorAction SilentlyContinue
    }
    if ($setPSReadLineOption -and $setPSReadLineOption.Parameters.ContainsKey('EditMode')) {
        Set-PSReadLineOption -EditMode Windows -ErrorAction SilentlyContinue
    }

    $setPSReadLineKeyHandler = Get-Command Set-PSReadLineKeyHandler -ErrorAction SilentlyContinue
    if ($setPSReadLineKeyHandler) {
        Set-PSReadLineKeyHandler -Key Tab -Function Complete -ErrorAction SilentlyContinue
    }

    # Bare `pshazz init` applies the theme configured in the pshazz config
    # (Config/.config/pshazz/config.json) in every host; probe with
    # SilentlyContinue so a host without pshazz pays no exception cost.
    $pshazzCommand = Get-Command pshazz -ErrorAction SilentlyContinue
    if ($null -ne $pshazzCommand) {
        try { pshazz init } catch { }
    }

    # Mark setup as done only after it ran; a failed attempt stays retryable
    # by re-sourcing the profile instead of being latched for the session.
    $global:__WallstopInteractiveProfileLoaded = $true
}
# >>> wt-cwd-split (report CWD to Windows Terminal via OSC 9;9; enables duplicate tab/pane dir inheritance) >>>
if ($env:WT_SESSION) {
    # re-run resilient: if something re-executed this profile and replaced the prompt
    # (e.g. a prompt tool re-initialising), re-capture and re-wrap; skip if already ours.
    $isOurs = ((Test-Path -Path variable:global:__WT_CWD_SPLIT_WRAPPER_SB) -and $function:prompt -eq $global:__WT_CWD_SPLIT_WRAPPER_SB)
    if (-not $isOurs) {
        $global:__WT_CWD_SPLIT_ORIGINAL_PROMPT = $function:prompt
        function global:prompt {
            $osc99 = ''
            $loc = $executionContext.SessionState.Path.CurrentLocation
            if ($loc.Provider.Name -eq 'FileSystem') {
                # unquoted path: WT's explicit-direction duplicate-pane path does not
                # strip quotes (quoted paths silently fall back to startingDirectory)
                $osc99 = [string][char]27 + ']9;9;' + $loc.ProviderPath + [char]27 + '\'
            }
            $orig = $global:__WT_CWD_SPLIT_ORIGINAL_PROMPT
            if ($null -ne $orig) { $osc99 + (& $orig) }
            else { $osc99 + "PS $loc$('>' * ($nestedPromptLevel + 1)) " }
        }
        $global:__WT_CWD_SPLIT_WRAPPER_SB = $function:prompt
    }
}
# <<< wt-cwd-split <<<
