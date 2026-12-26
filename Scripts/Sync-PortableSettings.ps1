[CmdletBinding()]
param(
    [string]$SnapshotRoot,
    [string[]]$SuccessfulSteps,
    [string]$BaseCommit,
    [switch]$Publish,
    [switch]$NoInvokeMain
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

foreach ($library in @("CompatibilityHelpers", "CanonicalJsonHelpers", "BackupSecretHygieneHelpers",
        "PortableSettingsHelpers", "PortableSyncGitHub")) {
    . (Join-Path -Path $PSScriptRoot -ChildPath "Utils/Common/$library.ps1")
}

function Assert-PortableCandidate {
    param($Context, [string]$Directory, [string[]]$Files)

    $hashes = (Invoke-PortableGit $Context $Directory (@("hash-object", "--no-filters", "--") + $Files)) -split "\r?\n"
    if ($hashes.Count -ne $Files.Count) { throw "E_SYNC_BLOBS: Cannot identify all projected files." }
    $expected = @{}
    for ($i = 0; $i -lt $Files.Count; $i++) { $expected[$Files[$i]] = $hashes[$i] }
    $sanitized = Invoke-BackupSecretHygieneSanitizeKnownSecrets -RepositoryRoot $Directory -RelativePaths $Files
    $unknown = @(Find-BackupSecretHygieneUnknownSecretFindings -RepositoryRoot $Directory -RelativePaths $Files)
    if (@($sanitized.RedactedFiles).Count -or @($sanitized.SkippedBinaryFiles).Count -or $unknown.Count) {
        throw "E_SYNC_SECRET: Unsafe projected data. Nothing was published."
    }

    [void](Invoke-PortableGit $Context $Directory (@("add", "--") + $Files))
    $paths = (Invoke-PortableGit $Context $Directory @("diff", "--cached", "--name-only", "--no-renames")) -split "\r?\n"
    if ($paths.Count -ne $Files.Count -or (Compare-Object -ReferenceObject $Files -DifferenceObject $paths -CaseSensitive)) {
        throw "E_SYNC_PATHS: Staged changes differ from the portable settings selection."
    }
    $staged = (Invoke-PortableGit $Context $Directory (@("ls-files", "--stage", "--") + $Files)) -split "\r?\n"
    if ($staged.Count -ne $Files.Count) { throw "E_SYNC_BLOBS: Incomplete index." }
    foreach ($entry in $staged) {
        if ($entry -cnotmatch '^100644 ([a-f0-9]{40}) 0\t(.+)\z' -or $expected[$Matches[2]] -cne $Matches[1]) {
            throw "E_SYNC_BLOBS: Staged bytes or file modes differ from the approved settings."
        }
    }
    [void](Invoke-PortableGit $Context $Directory @("diff", "--cached", "--check"))
    $tree = Invoke-PortableGit $Context $Directory @("write-tree")
    [void](Invoke-PortableGit $Context $Directory @("commit", "--quiet", "-m", "chore(config): sync portable Windows settings"))
    $actual = Invoke-PortableGit $Context $Directory @("show", "-s", "--format=%T %P", "HEAD")
    if ($tree -cnotmatch '^[a-f0-9]{40}$' -or $actual -cne "$tree $($Context.Base)" -or
        (Invoke-PortableGit $Context $Directory @("status", "--porcelain", "--untracked-files=all"))) {
        throw "E_SYNC_ANCESTRY: Expected the projected tree and a single verified main parent."
    }
    return $tree
}

function Publish-PortableBranch {
    param($Context, [string]$Directory, [string]$Branch, [string]$Tree)

    $head = Invoke-PortableGit $Context $Directory @("rev-parse", "HEAD")
    $existing = Get-PortableRemoteHead $Context $Branch
    if ($existing) {
        # A push may have succeeded before a lost response or process interruption.
        [void](Invoke-PortableGit $Context $Directory @("fetch", "--no-tags", "origin", "refs/heads/$Branch"))
        $shape = Invoke-PortableGit $Context $Directory @("show", "-s", "--format=%H %T %P", "FETCH_HEAD")
        if ($shape -cne "$existing $Tree $($Context.Base)") {
            throw "E_SYNC_BRANCH_CHANGED: Existing branch has different content or ancestry."
        }
        return $existing
    }

    [void](Invoke-PortableGit $Context $Directory @("switch", "--quiet", "--no-track", "-c", $Branch))
    try {
        Assert-PortableSyncSource $Context
        Assert-PortableSyncDestination -Context $Context -Directory $Directory
        if ((Invoke-PortableGit $Context $Directory @("symbolic-ref", "--short", "HEAD")) -cne $Branch -or
            (Invoke-PortableGit $Context $Directory @("rev-parse", "HEAD")) -cne $head) {
            throw "E_SYNC_BRANCH_CHANGED: Refusing to push a different branch or commit."
        }
        $helper = Join-Path -Path $Directory -ChildPath "Scripts/Utils/Quality/Invoke-GitPushWithUpstream.ps1"
        [void](Invoke-PortableTool -Program $Context.PowerShell -Directory $Directory -TimeoutSeconds 1900 -Arguments @(
                "-NoLogo", "-NoProfile", "-NonInteractive", "-File", $helper, "-Remote", "origin", "-RepositoryRoot", $Directory))
        if ((Get-PortableRemoteHead $Context $Branch) -cne $head) {
            throw "E_SYNC_REMOTE_VERIFY: Published head does not match the verified commit."
        }
    }
    finally {
        if ((Invoke-PortableGit $Context $Directory @("rev-parse", "HEAD")) -ceq $head -and
            (Invoke-PortableGit $Context $Directory @("symbolic-ref", "--short", "HEAD")) -ceq $Branch) {
            [void](Invoke-PortableGit $Context $Directory @("switch", "--quiet", "--detach"))
            [void](Invoke-PortableGit $Context $Directory @("branch", "-d", $Branch))
        }
    }
    return $head
}

function Complete-PortableSync {
    param($Context, $Pull, [string]$Merge)

    Assert-PortableSyncSource $Context
    $root = $Context.Root
    [void](Invoke-PortableGit $Context $root @("fetch", "--no-tags", "origin", "refs/heads/main:refs/remotes/origin/main"))
    Assert-PortableMerge $Context $Pull.number $Pull.head.sha $Merge
    [void](Invoke-PortableGit $Context $root @("config", "--local", "--unset", "wallstop.pendingPortableSync"))
    if (Invoke-PortableGit $Context $root @("status", "--porcelain", "--untracked-files=all")) {
        Write-Warning "W_SYNC_LOCAL_EDITS: Published successfully. Preserving checkout edits for the next managed pull."
        return
    }
    Assert-PortableSyncSource $Context
    [void](Invoke-PortableGit $Context $root @("merge", "--ff-only", "--no-overwrite-ignore", "origin/main"))
    if ((Invoke-PortableGit $Context $root @("rev-parse", "HEAD")) -cne (Invoke-PortableGit $Context $root @("rev-parse", "origin/main"))) {
        throw "E_SYNC_FAST_FORWARD: Could not confirm local main."
    }
    Write-Host "Verified merged settings at $Merge and fast-forwarded the checkout."
}

function Invoke-PortableSync {
    [CmdletBinding()]
    param($Context, [string]$Snapshot, [string[]]$Steps, [switch]$Preview)

    $root = $Context.Root
    if ($Preview) {
        return (Write-PortableSettings -PublicRoot $root -SnapshotRoot $Snapshot -SuccessfulSteps $Steps -Preview)
    }
    Assert-PortableSyncSource $Context
    Assert-PortableSyncDestination $Context
    # The private commit is never a parent, and its index is never used for publication.
    $directory = Join-Path -Path $root -ChildPath (".tools/portable-" + [guid]::NewGuid().ToString("N"))
    [void](Invoke-PortableGit $Context $root @("worktree", "add", "--quiet", "--detach", $directory, $Context.Base))
    try {
        $paths = @(Write-PortableSettings -PublicRoot $directory -SnapshotRoot $Snapshot -SuccessfulSteps $Steps)
        if ((Get-PortableRemoteHead $Context "main") -cne $Context.Base) {
            throw "E_SYNC_STALE_BASE: Origin advanced during export. Retry on the next run."
        }
        if (-not $paths.Count) {
            Resolve-PreviousPortablePull $Context ""
            Write-Host "Portable settings are current. No PR needed."
            return
        }
        $tree = Assert-PortableCandidate $Context $directory $paths
        $branch = "sync/portable-" + $Context.Base.Substring(0, 12) + "-" + $tree.Substring(0, 16)
        Resolve-PreviousPortablePull $Context $branch
        $commit = Publish-PortableBranch $Context $directory $branch $tree
        $pull = Get-OrCreatePortablePull $Context $branch $commit
    }
    finally {
        try {
            [void](Invoke-PortableGit $Context $root @("worktree", "remove", $directory))
        }
        catch {
            Write-Warning "W_SYNC_WORKTREE_RETAINED: Inspect the incomplete candidate at '$directory'."
        }
    }

    $merge = Wait-PortablePull $Context $pull
    Complete-PortableSync $Context $pull $merge
}

if (-not $NoInvokeMain) {
    if (-not $SnapshotRoot -or -not $SuccessfulSteps) { throw "E_SYNC_INPUT: Supply a snapshot and the successful export steps." }
    $git = Get-Command -Name "git" -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $git) { throw "E_SYNC_GIT_NOT_AVAILABLE: Git is required." }
    $source = (Resolve-Path -LiteralPath (Join-Path -Path $PSScriptRoot -ChildPath "..")).Path
    $context = @{
        Root = $source
        Git  = $git.Source
        Base = $BaseCommit
    }
    if (-not $BaseCommit) { $context.Base = Invoke-PortableGit $context $source @("rev-parse", "HEAD") }
    if ($Publish) {
        $context.Repository = Invoke-PortableGit $context $source @("config", "--local", "--get", "wallstop.portableSync") @(0, 1)
        if (-not $context.Repository) { throw "E_SYNC_DISABLED: This checkout has no configured sync destination." }
        # Earlier JSON readers can rewrite unchanged timestamps in the reviewed
        # manifest. Windows PowerShell callers can use the installed modern host.
        if (-not (Get-Command -Name ConvertFrom-Json).Parameters.ContainsKey("DateKind")) {
            $modern = Get-Command -Name "pwsh" -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($PSVersionTable.PSVersion.Major -ne 5 -or -not $modern) {
                throw "E_SYNC_RUNTIME: Portable publication requires PowerShell 7.5 or later to preserve unchanged JSON dates."
            }
            & $modern.Source -NoLogo -NoProfile -NonInteractive -File $PSCommandPath -SnapshotRoot $SnapshotRoot -BaseCommit $context.Base -SuccessfulSteps ($SuccessfulSteps -join ",") -Publish
            if ($LASTEXITCODE -ne 0) { throw "E_SYNC_RUNTIME: Portable publication failed in pwsh." }
            return
        }
        $context.Gh = (Get-Command -Name "gh" -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        $context.PowerShell = Resolve-PowerShellExecutablePath
    }
    Invoke-PortableSync -Context $context -Snapshot (Resolve-Path -LiteralPath $SnapshotRoot).Path -Steps ($SuccessfulSteps -split ",") -Preview:(-not $Publish)
}
