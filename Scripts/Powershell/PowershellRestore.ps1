Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$compatibilityHelpersPath = Join-Path -Path $PSScriptRoot -ChildPath '../Utils/Common/CompatibilityHelpers.ps1'
if (-not (Test-Path -LiteralPath $compatibilityHelpersPath -PathType Leaf)) {
    throw "E_CONFIG_ERROR: Compatibility helper file not found at '$compatibilityHelpersPath' (PSScriptRoot='$PSScriptRoot')."
}

. $compatibilityHelpersPath

$baseDirectory = (Resolve-Path -LiteralPath (Join-Path -Path $PSScriptRoot -ChildPath "..") -ErrorAction Stop).Path
$baseDirectory = (Resolve-Path -LiteralPath (Join-Path -Path $baseDirectory -ChildPath "..") -ErrorAction Stop).Path
Push-Location -LiteralPath $baseDirectory

try {
    $settingsDir = Join-Path -Path $baseDirectory -ChildPath 'Config'
    $settingsDir = Join-Path -Path $settingsDir -ChildPath 'Powershell'
    if (-not (Test-Path -LiteralPath $settingsDir -PathType Container)) {
        Write-Error "E_POWERSHELL_RESTORE_SOURCE_MISSING: PowerShell settings backup folder not found at '$settingsDir'."
        exit 1
    }

    $profileLeafName = 'Microsoft.PowerShell_profile.ps1'
    $candidateBackups = @(
        Get-ChildItem -LiteralPath $settingsDir -Filter "*$profileLeafName" -File -ErrorAction SilentlyContinue |
            Sort-Object Name -CaseSensitive
    )

    # The CurrentUserAllHosts profile (profile.ps1 leaf) is backed up under
    # its own name (CurrentUserAllHosts_profile.ps1) and must restore from
    # that backup. The Microsoft leaf filter above cannot see it, so without
    # this discovery the AllHosts target silently received the full
    # CurrentUserCurrentHost profile and every shell paid for the same
    # interactive setup twice (AllHosts load + CurrentHost load).
    $allHostsLeafName = 'profile.ps1'
    $allHostsCandidateBackups = @(
        Get-ChildItem -LiteralPath $settingsDir -Filter "*$allHostsLeafName" -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -ieq $allHostsLeafName -or $_.Name -ieq "CurrentUserAllHosts_$allHostsLeafName" } |
            Sort-Object Name -CaseSensitive
    )

    if ($candidateBackups.Count -eq 0 -and $allHostsCandidateBackups.Count -eq 0) {
        Write-Error "E_POWERSHELL_RESTORE_SOURCE_MISSING: PowerShell settings backup not found in '$settingsDir'."
        exit 1
    }

    $prefixedBackups = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($candidate in @($candidateBackups) + @($allHostsCandidateBackups)) {
        # Unprefixed canonical snapshots are not profile-specific backups; without
        # this skip the canonical Microsoft leaf would register a spurious
        # 'Microsoft.PowerShell' key (profileName='Microsoft.PowerShell').
        if ($candidate.Name -ieq $profileLeafName -or $candidate.Name -ieq $allHostsLeafName) {
            continue
        }
        if ($candidate.Name -match '^(?<profileName>[^_]+)_(?<leafName>.+)$' -and ($Matches['leafName'] -ieq $profileLeafName -or $Matches['leafName'] -ieq $allHostsLeafName)) {
            if (-not $prefixedBackups.ContainsKey($Matches['profileName'])) {
                $prefixedBackups[$Matches['profileName']] = $candidate.FullName
            }
        }
    }

    $canonicalBackup = @($candidateBackups | Where-Object { $_.Name -ieq $profileLeafName } | Select-Object -First 1)
    $allHostsCanonicalBackup = @($allHostsCandidateBackups | Where-Object { $_.Name -ieq $allHostsLeafName } | Select-Object -First 1)
    if ($candidateBackups.Count -gt 0) {
        $fallbackBackupPath = $candidateBackups[0].FullName
    }
    else {
        $fallbackBackupPath = $allHostsCandidateBackups[0].FullName
    }
    if (-not (Test-Path -LiteralPath $fallbackBackupPath -PathType Leaf)) {
        Write-Error "E_POWERSHELL_RESTORE_FALLBACK_SOURCE_INVALID: Computed fallback source does not exist at '$fallbackBackupPath'."
        exit 1
    }

    Write-Verbose (
        "PowerShell restore source diagnostics: settingsDir='{0}'; candidateCount={1}; candidates='{2}'; hasCanonical={3}; allHostsCandidates='{4}'" -f
        $settingsDir,
        $candidateBackups.Count,
        (($candidateBackups | ForEach-Object { $_.Name }) -join ', '),
        ($canonicalBackup.Count -gt 0),
        (($allHostsCandidateBackups | ForEach-Object { $_.Name }) -join ', ')
    )

    function Get-PreferredBackupForProfileName {
        param(
            [string]$profileName,
            [string[]]$fallbackProfileNames,
            [System.Collections.Generic.Dictionary[string, string]]$profileBackups,
            [System.IO.FileInfo[]]$canonicalSource,
            [string]$defaultBackup
        )

        if ($profileBackups.ContainsKey($profileName)) {
            return $profileBackups[$profileName]
        }

        # Empty arrays bind as $null to the typed array parameters; iterating
        # or dereferencing them under Set-StrictMode would throw instead of
        # falling through to the next source.
        if ($null -ne $fallbackProfileNames) {
            foreach ($fallbackName in $fallbackProfileNames) {
                if ($profileBackups.ContainsKey($fallbackName)) {
                    return $profileBackups[$fallbackName]
                }
            }
        }

        if ($null -ne $canonicalSource -and $canonicalSource.Count -gt 0) {
            return $canonicalSource[0].FullName
        }

        Write-Verbose ("PowerShell restore fallback diagnostics: targetProfile='{0}'; selectedFallback='{1}'; reason=no_profile_specific_or_canonical_match" -f $profileName, (Split-Path -Path $defaultBackup -Leaf))
        return $defaultBackup
    }

    $targetPathComparer = if (Test-IsWindowsPlatform) {
        [System.StringComparer]::OrdinalIgnoreCase
    }
    else {
        [System.StringComparer]::Ordinal
    }

    $profileTargets = New-Object System.Collections.Generic.List[object]
    $seenTargetPaths = New-Object System.Collections.Generic.HashSet[string]($targetPathComparer)

    $currentUserCurrentHostPath = [string]$PROFILE.CurrentUserCurrentHost
    if (-not [string]::IsNullOrWhiteSpace($currentUserCurrentHostPath) -and $seenTargetPaths.Add($currentUserCurrentHostPath)) {
        [void]$profileTargets.Add([pscustomobject]@{
                Name         = 'CurrentUserCurrentHost'
                Path         = $currentUserCurrentHostPath
                # Never fall back to CurrentUserAllHosts: that backup is the
                # minimal session-independent profile and would leave this
                # slot without PSReadLine/pshazz/WT setup. The canonical
                # Microsoft snapshot (checked after named fallbacks) is the
                # correct cross-source fallback here.
                FallbackList = @('WindowsPowerShellFallback')
            })
    }

    $currentUserAllHostsPath = [string]$PROFILE.CurrentUserAllHosts
    if (-not [string]::IsNullOrWhiteSpace($currentUserAllHostsPath) -and $seenTargetPaths.Add($currentUserAllHostsPath)) {
        [void]$profileTargets.Add([pscustomobject]@{
                Name         = 'CurrentUserAllHosts'
                Path         = $currentUserAllHostsPath
                # Empty on purpose: selection is own prefixed backup, then
                # the AllHosts canonical snapshot, then the legacy default.
                # Any named fallback here would be consulted BEFORE the
                # canonical snapshot and could shadow it.
                FallbackList = @()
            })
    }

    if (Test-IsWindowsPlatform) {
        $documentsPath = Join-Path -Path $HOME -ChildPath 'Documents'
        $windowsPowerShellLegacyPath = Join-Path -Path $documentsPath -ChildPath 'WindowsPowerShell'
        $windowsPowerShellLegacyPath = Join-Path -Path $windowsPowerShellLegacyPath -ChildPath $profileLeafName

        if ($seenTargetPaths.Add($windowsPowerShellLegacyPath)) {
            [void]$profileTargets.Add([pscustomobject]@{
                    Name         = 'WindowsPowerShellFallback'
                    Path         = $windowsPowerShellLegacyPath
                    # Same cross-leaf rule as CurrentUserCurrentHost: the
                    # minimal AllHosts backup must never fill a CurrentHost slot.
                    FallbackList = @('CurrentUserCurrentHost')
                })
        }
    }

    if ($profileTargets.Count -eq 0) {
        Write-Error 'E_POWERSHELL_RESTORE_NO_TARGET_PROFILES: No destination profile paths were discovered from $PROFILE for this platform.'
        exit 1
    }

    $timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $backupFolder = Join-Path -Path $HOME -ChildPath 'PowerShell_Settings_Backup'
    if (-not (Test-Path -LiteralPath $backupFolder -PathType Container)) {
        [System.IO.Directory]::CreateDirectory($backupFolder) | Out-Null
    }

    $profilesRestored = 0
    foreach ($target in $profileTargets) {
        # The AllHosts target's canonical fallback is the AllHosts snapshot
        # (profile.ps1), not the CurrentHost canonical
        # Microsoft.PowerShell_profile.ps1; the CurrentHost profile already
        # owns interactive setup and copying it here would run it twice
        # (the once-per-session profile guard bounds that legacy path).
        # Its own prefixed backup (CurrentUserAllHosts_profile.ps1) is
        # preferred over every fallback, so the minimal AllHosts profile
        # from backup is what lands in the AllHosts slot. Note the
        # unprefixed profile.ps1 snapshot is a legacy full-profile copy
        # (byte-identical to the 5.1 fallback); it is only consulted when
        # no prefixed AllHosts backup exists.
        $targetCanonicalSource = if ($target.Name -eq 'CurrentUserAllHosts') { $allHostsCanonicalBackup } else { $canonicalBackup }
        $sourcePath = Get-PreferredBackupForProfileName -profileName $target.Name -fallbackProfileNames $target.FallbackList -profileBackups $prefixedBackups -canonicalSource $targetCanonicalSource -defaultBackup $fallbackBackupPath

        Write-Verbose ("PowerShell restore target diagnostics: targetProfile='{0}'; destinationPath='{1}'; sourcePath='{2}'" -f $target.Name, $target.Path, $sourcePath)

        if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
            Write-Error "E_POWERSHELL_RESTORE_SELECTED_SOURCE_MISSING: Selected backup source for '$($target.Name)' does not exist at '$sourcePath'."
            exit 1
        }

        $targetDirectory = Split-Path -Path $target.Path -Parent
        if (-not [string]::IsNullOrWhiteSpace($targetDirectory) -and -not (Test-Path -LiteralPath $targetDirectory -PathType Container)) {
            Write-Host "PowerShell profile directory not found at $targetDirectory, creating..."
            [System.IO.Directory]::CreateDirectory($targetDirectory) | Out-Null
        }

        if (Test-Path -LiteralPath $target.Path -PathType Leaf) {
            $existingBackupName = "{0}_{1}_{2}" -f $target.Name, $timestamp, $profileLeafName
            $existingBackupPath = Join-Path -Path $backupFolder -ChildPath $existingBackupName
            Copy-Item -LiteralPath $target.Path -Destination $existingBackupPath -Force
            Write-Host "Current PowerShell profile ($($target.Name)) backed up to $existingBackupPath"
        }
        else {
            Write-Warning "W_POWERSHELL_RESTORE_NO_EXISTING_TARGET_PROFILE($($target.Name)): No existing profile found at '$($target.Path)'; skipping safety backup."
        }

        Copy-Item -LiteralPath $sourcePath -Destination $target.Path -Force
        $profilesRestored++
    }

    Write-Host ("PowerShell settings restored successfully for {0} profile target(s) from '{1}'." -f $profilesRestored, $settingsDir)
}
finally {
    Pop-Location
}
