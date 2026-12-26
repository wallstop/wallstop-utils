Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# Build changes on top of reviewed files. Never copy a whole host file, a new
# property name, a command, a profile, or an arbitrary string into the public tree.
function Read-PortableJson {
    param([Parameter(Mandatory = $true)][string]$Path)

    # direct-json-ok: ConvertFrom-Json - the shared single-object reader cannot
    # preserve ISO timestamps as strings. Never echo private input in failures.
    $raw = [System.IO.File]::ReadAllText($Path).Trim()
    if (-not $raw.StartsWith("{") -or -not $raw.EndsWith("}")) { throw "E_SYNC_JSON: Expected one settings object." }
    $options = @{}
    if ((Get-Command -Name ConvertFrom-Json).Parameters.ContainsKey("DateKind")) {
        $options.DateKind = "String"
    }
    $parsed = ConvertFrom-Json -InputObject $raw @options
    if ($parsed -isnot [pscustomobject]) { throw "E_SYNC_JSON: Invalid settings object." }
    return $parsed
}

function Get-PortableSettingFile {
    param([string]$Root, [string]$RelativePath)

    $path = $Root
    foreach ($component in $RelativePath.Split('/')) {
        $path = Join-Path -Path $path -ChildPath $component
        if (-not (Test-Path -LiteralPath $path)) { return }
        $item = Get-Item -LiteralPath $path -Force
        if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
            throw "E_SYNC_LINK: Refusing a link in '$RelativePath'."
        }
    }
    if ($item.PSIsContainer -or $item.Length -gt 2MB) {
        throw "E_SYNC_FILE: Expected a small regular file for '$RelativePath'."
    }
    return $path
}

function Get-PublicScoopManifestNames {
    param([string]$Source)

    # List the public bucket anonymously. Do not send an unverified package
    # name to GitHub, or trust locally added manifests as evidence of publication.
    if ($Source -cnotmatch '^https://github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)\z') { return }
    $uri = "https://api.github.com/repos/$($Matches[1])/git/trees/HEAD?recursive=1"
    try {
        $index = Invoke-RestMethod -Uri $uri -Method Get -UseBasicParsing -TimeoutSec 25 -ErrorAction Stop
        if ($index.truncated) { throw "Incomplete public index." }
        foreach ($entry in $index.tree) {
            if ($entry.type -ceq "blob" -and $entry.path -cmatch '^bucket/([A-Za-z0-9][A-Za-z0-9._+-]{0,62})\.json\z') {
                $Matches[1]
            }
        }
    }
    catch {
        Write-Warning "W_SYNC_BUCKET_UNAVAILABLE: Deferring unverified new packages until the next export."
    }
}

function Get-PortableScoopExport {
    param($Public, $Snapshot)

    # Only use a bucket that already has the same public source in the reviewed
    # manifest. Preserve all bucket metadata, private sources and failed installs.
    $sources = @{}
    foreach ($bucket in $Public.buckets) {
        if ($bucket.Source -cmatch '^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+\z' -and
            $bucket.Name -cin @("main", "extras", "java", "sysinternals", "nonportable")) {
            $sources[$bucket.Name] = $bucket.Source
        }
    }
    $active = @{}
    foreach ($bucket in $Snapshot.buckets) {
        if ($bucket.Name -cin $sources.Keys -and $bucket.Source -ceq $sources[$bucket.Name]) {
            $active[$bucket.Name] = $true
        }
    }
    $installed = @{}
    foreach ($app in $Snapshot.apps) {
        if ($app.Name -isnot [string] -or -not $app.Name -or $installed.ContainsKey($app.Name)) {
            throw "E_SYNC_SCOOP_EXPORT: Incomplete or ambiguous app list."
        }
        $installed[$app.Name] = $app
    }
    if ($installed.Count -eq 0) { throw "E_SYNC_SCOOP_EXPORT: Empty app list." }

    $missing = @($Public.apps | Where-Object { -not $installed.ContainsKey($_.Name) })
    if ($missing.Count -gt [Math]::Max(2, [Math]::Floor($Public.apps.Count / 10))) {
        throw "E_SYNC_SCOOP_EXPORT: Too many packages missing from a single export."
    }

    $updated = [System.Collections.Generic.List[object]]::new()
    $known = @{}
    $changed = $false
    foreach ($app in $Public.apps) {
        $known[$app.Name] = $true
        if (-not $app.PSObject.Properties["Source"] -or -not $app.PSObject.Properties["Version"]) {
            $updated.Add($app)
            continue
        }
        if (-not $installed.ContainsKey($app.Name) -and $app.Source -and $active.ContainsKey($app.Source) -and
            $app.Info -cin @("", "Held package")) {
            $changed = $true
            continue
        }
        if ($installed.ContainsKey($app.Name)) {
            $local = $installed[$app.Name]
            if ((Test-PortableScoopApp -App $local -Buckets $active) -and $app.Source -ceq $local.Source -and
                ($app.Version -cne $local.Version -or $app.Info -cne $local.Info)) {
                $app.Version = $local.Version
                $app.Info = $local.Info
                # Installation times belong only in the private snapshot.
                $app.PSObject.Properties.Remove("Updated")
                $changed = $true
            }
        }
        $updated.Add($app)
    }
    $publicNames = @{}
    foreach ($app in $Snapshot.apps) {
        if (-not $known.ContainsKey($app.Name) -and (Test-PortableScoopApp -App $app -Buckets $active)) {
            if (-not $publicNames.ContainsKey($app.Source)) {
                $publicNames[$app.Source] = @(Get-PublicScoopManifestNames -Source $sources[$app.Source])
            }
            if ($app.Name -cnotin $publicNames[$app.Source]) { continue }
            $updated.Add([pscustomobject]@{ Name = $app.Name; Version = $app.Version; Info = $app.Info; Source = $app.Source })
            $changed = $true
        }
    }
    if ($changed) {
        $Public.apps = @($updated | Sort-Object -Property Name)
        return (ConvertTo-CanonicalJsonText -RawJson (ConvertTo-Json -InputObject $Public -Depth 50) -SortObjectKeys)
    }
}

function Test-PortableScoopApp {
    param($App, [hashtable]$Buckets)

    foreach ($field in @("Source", "Name", "Version", "Info")) {
        if (-not $App.PSObject.Properties[$field] -or $App.$field -isnot [string]) { return $false }
    }
    return ($App.Source -cin $Buckets.Keys -and
        $App.Name -cmatch '^[A-Za-z0-9][A-Za-z0-9._+-]{0,62}\z' -and
        $App.Version -cmatch '^[0-9]{1,8}(?:[._+-][0-9]{1,8}){0,7}(?:-g?[a-f0-9]{7,12})?\z' -and
        $App.Info -cin @("", "Held package"))
}

function Set-PortablePreference {
    param($Public, $Snapshot, [string[]]$Keys, [switch]$AllowNumber)

    if ($Public -isnot [pscustomobject] -or $Snapshot -isnot [pscustomobject]) { return }
    foreach ($key in $Keys) {
        if (-not $Public.PSObject.Properties[$key] -or -not $Snapshot.PSObject.Properties[$key]) { continue }
        $old = $Public.$key
        $new = $Snapshot.$key
        if (($old -is [bool] -and $new -is [bool]) -or
            ($AllowNumber -and ($old -is [long] -or $old -is [int]) -and
            ($new -is [long] -or $new -is [int]) -and $new -ge 0 -and $new -le 10000)) {
            $Public.$key = $new
        }
    }
}

function Get-PortablePreferenceJson {
    param([string]$Path, $Public, $Snapshot)

    $before = ConvertTo-Json -InputObject $Public -Depth 80 -Compress
    if ($Path -eq "Config/WindowsTerminal/settings.json") {
        # Never import executable actions, profiles, paths, or machine GUIDs.
        # Split-pane directory inheritance remains governed by the Terminal tests.
        Set-PortablePreference $Public $Snapshot @("copyOnSelect", "copyFormatting", "alwaysShowTabs",
            "showTerminalTitleInTitlebar", "confirmCloseAllTabs", "snapToGridOnResize", "useAcrylicInTabRow")
        if ($Public.PSObject.Properties["profiles"] -and $Snapshot.PSObject.Properties["profiles"] -and
            $Public.profiles.PSObject.Properties["defaults"] -and $Snapshot.profiles.PSObject.Properties["defaults"]) {
            Set-PortablePreference $Public.profiles.defaults $Snapshot.profiles.defaults @(
                "useAcrylic", "opacity", "historySize", "snapOnInput", "suppressApplicationTitle") -AllowNumber
        }
    }
    elseif ($Path -eq "Config/PowerToys/settings.json") {
        Set-PortablePreference $Public $Snapshot @("show_tray_icon", "show_theme_adaptive_tray_icon",
            "show_new_updates_toast_notification", "show_whats_new_after_updates", "enable_quick_access")
        if ($Public.PSObject.Properties["enabled"] -and $Snapshot.PSObject.Properties["enabled"]) {
            $names = @($Public.enabled.PSObject.Properties | ForEach-Object { $_.Name })
            Set-PortablePreference $Public.enabled $Snapshot.enabled $names
        }
    }
    else {
        if (-not $Public.PSObject.Properties["properties"] -or -not $Snapshot.PSObject.Properties["properties"]) { return }
        foreach ($property in $Public.properties.PSObject.Properties) {
            $key = $property.Name
            if (-not $Snapshot.properties.PSObject.Properties[$key]) { continue }
            Set-PortablePreference $Public.properties.$key $Snapshot.properties.$key @("value") -AllowNumber
        }
    }
    $after = ConvertTo-Json -InputObject $Public -Depth 80 -Compress
    if ($before -ceq $after) { return }
    if ($Path -eq "Config/WindowsTerminal/settings.json") { return (ConvertTo-CanonicalJsonText -RawJson $after) }
    return $after
}

function Get-PortableWhkdConfig {
    param([string]$Public, [string]$Snapshot)

    # A chord can change. The command, comments and shell always come from Git.
    $key = '(?:[a-z0-9]|left|right|up|down|return|space|tab|backspace|home|end|escape|f(?:[1-9]|1[0-9]|2[0-4])|oem_(?:[1-8]|minus|plus|comma|period))'
    $binding = '^((?:(?:alt|shift|ctrl|win)\s*\+\s*){1,4}' + $key + ')(\s*:\s*)(komorebic [a-z0-9 -]+?)(\s*(?:#.*)?)$'
    $bindings = @{}
    foreach ($line in ($Snapshot -split "\r?\n")) {
        if ($line -cmatch $binding) {
            if ($bindings.ContainsKey($Matches[3])) { throw "E_SYNC_WHKD_AMBIGUOUS: Duplicate command." }
            $bindings[$Matches[3]] = $Matches[1]
        }
    }

    $keys = @{}
    $changed = $false
    $lines = @(
        # Keep the exact reviewed line separators. Replacing CRLF with LF here
        # would turn a single shortcut edit into a whole-file diff.
        foreach ($line in ($Public -split "(\r?\n)")) {
            $result = $line
            if ($line -cmatch $binding -and $bindings.ContainsKey($Matches[3])) {
                $chord = $bindings[$Matches[3]]
                if (($Matches[1] -replace '\s', '') -ne ($chord -replace '\s', '')) {
                    $result = $chord + $Matches[2] + $Matches[3] + $Matches[4]
                    $changed = $true
                }
            }
            if ($result -match '^\s*([^#.:]+):') {
                $index = (($Matches[1] -replace '\s', '') -split '\+' | Sort-Object) -join '+'
                if ($keys.ContainsKey($index)) { throw "E_SYNC_WHKD_COLLISION: Two commands would share a shortcut." }
                $keys[$index] = $true
            }
            $result
        }
    )
    if ($changed) { return ($lines -join "") }
}

function Write-PortableSettings {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$PublicRoot,
        [Parameter(Mandatory = $true)][string]$SnapshotRoot,
        [Parameter(Mandatory = $true)][string[]]$SuccessfulSteps,
        [switch]$Preview
    )

    $candidates = [ordered]@{
        "Config/scoopfile.json"               = "ScoopBackup"
        "Config/.config/whkdrc"              = "ConfigBackup"
        "Config/WindowsTerminal/settings.json" = "WindowsTerminalBackup"
        "Config/PowerToys/settings.json"        = "PowerToysBackup"
    }
    foreach ($module in @("AlwaysOnTop", "ColorPicker", "CropAndLock", "CursorWrap", "FancyZones",
            "FindMyMouse", "MouseHighlighter", "MouseJump", "MousePointerCrosshairs", "Peek",
            "QuickAccent", "Shortcut Guide", "TextExtractor")) {
        $candidates["Config/PowerToys/$module/settings.json"] = "PowerToysBackup"
    }
    foreach ($path in $candidates.Keys) {
        if ($candidates[$path] -notin $SuccessfulSteps) { continue }
        $target = Get-PortableSettingFile -Root $PublicRoot -RelativePath $path
        $inputPath = Get-PortableSettingFile -Root $SnapshotRoot -RelativePath $path
        if (-not $target -or -not $inputPath) { continue }

        try {
            if ($path -eq "Config/.config/whkdrc") {
                $text = Get-PortableWhkdConfig -Public ([System.IO.File]::ReadAllText($target)) -Snapshot ([System.IO.File]::ReadAllText($inputPath))
            }
            else {
                $current = Read-PortableJson -Path $target
                $local = Read-PortableJson -Path $inputPath
                if ($path -eq "Config/scoopfile.json") {
                    $text = Get-PortableScoopExport -Public $current -Snapshot $local
                }
                else {
                    $text = Get-PortablePreferenceJson -Path $path -Public $current -Snapshot $local
                }
            }
        }
        catch {
            # JSON parser errors can echo host data. Keep private values out of logs.
            throw "E_SYNC_PROJECTION: Invalid or ambiguous settings for '$path'."
        }
        if ($text -and $text -cne [System.IO.File]::ReadAllText($target)) {
            if (-not $Preview) { [System.IO.File]::WriteAllText($target, $text, [System.Text.UTF8Encoding]::new($false)) }
            $path
        }
    }
}
