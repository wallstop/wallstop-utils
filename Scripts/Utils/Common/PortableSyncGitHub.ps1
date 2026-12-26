Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Invoke-PortableTool {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Program,
        [Parameter(Mandatory = $true)][string[]]$Arguments,
        [Parameter(Mandatory = $true)][string]$Directory,
        [int]$TimeoutSeconds = 90,
        [string]$CommitLogin,
        [int[]]$SuccessCodes = @(0)
    )

    $info = [System.Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $Program
    $info.WorkingDirectory = $Directory
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.RedirectStandardInput = $true
    $info.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    Set-PortableProcessArguments -StartInfo $info -ArgumentList $Arguments
    foreach ($pair in @{ GIT_TERMINAL_PROMPT = "0"; GCM_INTERACTIVE = "never"; GH_PROMPT_DISABLED = "1"; GH_HOST = "github.com" }.GetEnumerator()) {
        Set-PortableProcessEnvironmentVariable -StartInfo $info -Name $pair.Key -Value $pair.Value
    }
    if ($CommitLogin) {
        foreach ($role in @("AUTHOR", "COMMITTER")) {
            Set-PortableProcessEnvironmentVariable -StartInfo $info -Name "GIT_$($role)_NAME" -Value $CommitLogin
            Set-PortableProcessEnvironmentVariable -StartInfo $info -Name "GIT_$($role)_EMAIL" -Value "$CommitLogin@users.noreply.github.com"
        }
    }

    $child = [System.Diagnostics.Process]::Start($info)
    try {
        $child.StandardInput.Close()
        $stdout = $child.StandardOutput.ReadToEndAsync()
        $stderr = $child.StandardError.ReadToEndAsync()
        $operation = [System.IO.Path]::GetFileName($Program) + " " + $Arguments[0]
        if (-not $child.WaitForExit($TimeoutSeconds * 1000)) {
            Stop-ProcessTreePortably -Process $child
            throw "E_SYNC_TIMEOUT: $operation exceeded $TimeoutSeconds seconds."
        }
        if (-not $stdout.Wait(5000) -or -not $stderr.Wait(5000)) { throw "E_SYNC_CAPTURE: $operation output timed out." }
        if ($child.ExitCode -notin $SuccessCodes) {
            # A raw error may contain a credential-bearing URL or host content.
            throw "E_SYNC_COMMAND: $operation failed with exit code $($child.ExitCode)."
        }
        return $stdout.Result.TrimEnd()
    }
    finally {
        $child.Dispose()
    }
}

function Invoke-PortableGit {
    param($Context, [string]$Directory, [string[]]$Arguments, [int[]]$SuccessCodes = @(0))
    $options = @{}
    if ($Arguments[0] -eq "commit") {
        $options.CommitLogin = $Context.Login
        $options.TimeoutSeconds = 660
    }
    return (Invoke-PortableTool -Program $Context.Git -Directory $Directory -Arguments $Arguments -SuccessCodes $SuccessCodes @options)
}

function Invoke-PortableGh {
    param($Context, [string[]]$Arguments)
    return (Invoke-PortableTool -Program $Context.Gh -Directory $Context.Root -Arguments $Arguments)
}

function Assert-PortableSyncSource {
    param($Context)

    foreach ($variable in @("GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_COMMON_DIR")) {
        if ([Environment]::GetEnvironmentVariable($variable)) { throw "E_SYNC_GIT_ENV: Refusing a redirected Git checkout." }
    }
    if ((Invoke-PortableGit $Context $Context.Root @("rev-parse", "--is-inside-work-tree") @(0, 128)) -cne "true" -or
        (Invoke-PortableGit $Context $Context.Root @("rev-parse", "--show-prefix"))) {
        throw "E_SYNC_GIT_REPOSITORY: Expected the root of the source checkout."
    }
    if ($Context.Base -cnotmatch '^[a-f0-9]{40}\z' -or
        (Invoke-PortableGit $Context $Context.Root @("symbolic-ref", "--short", "HEAD")) -cne "main" -or
        (Invoke-PortableGit $Context $Context.Root @("rev-parse", "HEAD")) -cne $Context.Base) {
        throw "E_SYNC_SOURCE_CHANGED: Expected the original main checkout."
    }
}

function Assert-PortableSyncDestination {
    param($Context, [string]$Directory = $Context.Root)

    $repo = $Context.Repository
    if ($repo -cnotmatch '^[a-zA-Z0-9][a-zA-Z0-9-]*/[a-zA-Z0-9][a-zA-Z0-9_.-]*\z') {
        throw "E_SYNC_DESTINATION: Configure an owner/repository in this clone only."
    }
    $urlPattern = '^(?:https://github\.com/|git@github\.com:|ssh://git@github\.com/)' + [regex]::Escape($repo) + '(?:\.git)?/?\z'
    # includeIf.onbranch and worktree-specific settings can override the main
    # checkout. Check the effective configuration where Git will actually push.
    $fetch = Invoke-PortableGit $Context $Directory @("remote", "get-url", "--all", "origin")
    $push = Invoke-PortableGit $Context $Directory @("remote", "get-url", "--push", "--all", "origin")
    $mirror = Invoke-PortableGit $Context $Directory @("config", "--bool", "--get", "remote.origin.mirror") @(0, 1)
    $tags = Invoke-PortableGit $Context $Directory @("config", "--bool", "--get", "push.followTags") @(0, 1)
    if ($fetch -notmatch $urlPattern -or $push -notmatch $urlPattern -or $mirror -eq "true" -or $tags -eq "true") {
        throw "E_SYNC_DESTINATION: Expected one matching GitHub origin for fetch and push, without mirroring or extra tags."
    }

    $details = ConvertFrom-JsonCompat -InputObject (Invoke-PortableGh $Context @("api", "repos/$repo"))
    if ($details.full_name -ne $repo -or $details.default_branch -cne "main" -or
        -not $details.allow_auto_merge -or -not $details.allow_squash_merge -or -not $details.permissions.push) {
        throw "E_SYNC_POLICY: This repository must support push access, squash auto-merge and main."
    }
    $checks = Invoke-PortableGh $Context @("api", "repos/$repo/rules/branches/main", "--jq",
        '.[] | select(.type == "required_status_checks") | .parameters.required_status_checks[] | select(.integration_id == 15368) | .context')
    if ("Validation summary" -cnotin ($checks -split "\r?\n")) {
        throw "E_SYNC_POLICY: Refusing publication without the required GitHub Actions Validation summary."
    }
    $login = Invoke-PortableGh $Context @("api", "user", "--jq", ".login")
    if ($login -notmatch '^[a-zA-Z0-9-]+\z' -or ($Context.ContainsKey("Login") -and $Context.Login -ne $login)) {
        throw "E_SYNC_AUTH: Expected the same authenticated GitHub account."
    }
    $Context.Login = $login
}

function Get-PortableRemoteHead {
    param($Context, [string]$Branch)

    $ref = "refs/heads/$Branch"
    $result = Invoke-PortableGit $Context $Context.Root @("ls-remote", "--refs", "origin", $ref)
    if (-not $result) { return }
    if ($result -cnotmatch ('^([a-f0-9]{40})\s+' + [regex]::Escape($ref) + '\z')) {
        throw "E_SYNC_REMOTE_VERIFY: Unable to verify the exact remote branch."
    }
    return $Matches[1]
}

function Get-PortablePull {
    param($Context, [int]$Number, [string]$Branch, [string]$Commit)

    $repo = $Context.Repository
    $pull = ConvertFrom-JsonCompat -InputObject (Invoke-PortableGh $Context @("api", "repos/$repo/pulls/$Number"))
    if ($pull.number -ne $Number -or $pull.user.login -ne $Context.Login -or $pull.draft -or
        $pull.base.repo.full_name -ne $repo -or $pull.base.ref -cne "main" -or $pull.head.repo.full_name -ne $repo -or
        $pull.head.ref -cne $Branch -or $pull.head.sha -cne $Commit) {
        throw "E_SYNC_PULL_CHANGED: PR #$Number no longer matches the generated branch, author and commit."
    }
    return $pull
}

function Assert-PortableMerge {
    param($Context, [int]$Number, [string]$Commit, [string]$Merge)

    if ($Merge -cnotmatch '^[a-f0-9]{40}\z' -or $Commit -cnotmatch '^[a-f0-9]{40}\z') {
        throw "E_SYNC_MERGE_VERIFY: Expected commit IDs for PR #$Number."
    }
    $root = $Context.Root
    [void](Invoke-PortableGit $Context $root @("merge-base", "--is-ancestor", $Merge, "origin/main"))
    # GitHub may have removed the branch and a later local GC may have pruned
    # the detached commit before this process could verify an earlier receipt.
    if ((Invoke-PortableGit $Context $root @("cat-file", "-t", $Commit) @(0, 128)) -cne "commit") {
        [void](Invoke-PortableGit $Context $root @("fetch", "--no-tags", "origin", "refs/pull/$Number/head"))
        if ((Invoke-PortableGit $Context $root @("rev-parse", "FETCH_HEAD")) -cne $Commit) {
            throw "E_SYNC_PULL_CHANGED: PR #$Number head changed before verification."
        }
    }
    $files = (Invoke-PortableGit $Context $root @("diff-tree", "--no-commit-id", "--no-renames", "--name-only", "-r", $Commit)) -split "\r?\n"
    if (-not $files[0]) { throw "E_SYNC_MERGE_VERIFY: No verifiable files in PR #$Number." }
    [void](Invoke-PortableGit $Context $root (@("diff", "--quiet", $Commit, $Merge, "--") + $files))
}

function Resolve-PreviousPortablePull {
    param($Context, [string]$Branch)

    $key = "wallstop.pendingPortableSync"
    $record = Invoke-PortableGit $Context $Context.Root @("config", "--local", "--get", $key) @(0, 1)
    if (-not $record) { return }
    if ($record -cnotmatch '^([1-9][0-9]*) (sync/portable-[a-f0-9]{12}-[a-f0-9]{16}) ([a-f0-9]{40})$') {
        throw "E_SYNC_RECEIPT: Invalid local PR receipt."
    }
    $number = [int]$Matches[1]
    $priorBranch = $Matches[2]
    $previous = Get-PortablePull $Context $number $priorBranch $Matches[3]
    if ($previous.merged) {
        Assert-PortableMerge $Context $number $previous.head.sha $previous.merge_commit_sha
        Write-Host "Verified previously merged portable settings PR #$number."
    }
    elseif ($previous.state -eq "open") {
        if ($priorBranch -ceq $Branch) { return }
        # A later export or a changed base supersedes this exact machine-generated
        # PR. Never leave its old auto-merge queued behind the current settings.
        [void](Invoke-PortableGh $Context @("pr", "close", "$number", "--repo", $Context.Repository))
        Write-Host "Superseded portable settings PR #$number."
    }
    [void](Invoke-PortableGit $Context $Context.Root @("config", "--local", "--unset", $key))
}

function Get-OrCreatePortablePull {
    param($Context, [string]$Branch, [string]$Commit)

    $repo = $Context.Repository
    $owner = $repo.Split('/')[0]
    $lookup = @("api", "--method", "GET", "repos/$repo/pulls", "-f", "state=open", "-f", "base=main",
        "-f", ("head={0}:{1}" -f $owner, $Branch), "--jq", ".[].number")
    $number = Invoke-PortableGh $Context $lookup
    if (-not $number) {
        $body = "Generated from approved portable preferences. Machine-specific snapshots stay local. Requires the GitHub Actions Validation summary."
        $created = Invoke-PortableGh $Context @("api", "--method", "POST", "repos/$repo/pulls", "-f", "base=main",
            "-f", "head=$Branch", "-f", "title=Sync portable Windows settings", "-f", "body=$body", "--jq", ".number")
        $number = $created
    }
    if ($number -notmatch '^[1-9][0-9]*\z') { throw "E_SYNC_PULL_LOOKUP: Expected one matching pull request." }
    $pull = Get-PortablePull $Context $number $Branch $Commit
    [void](Invoke-PortableGit $Context $Context.Root @("config", "--local", "wallstop.pendingPortableSync", "$number $Branch $Commit"))
    return $pull
}

function Wait-PortablePull {
    param($Context, $Pull, [int]$TimeoutSeconds = 1800, [int]$PollSeconds = 20)

    $repo = $Context.Repository
    $number = $Pull.number
    $branch = $Pull.head.ref
    $head = $Pull.head.sha
    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    $requested = $false
    $retried = $false
    while (-not $Pull.merged) {
        if ($Pull.auto_merge -and $Pull.auto_merge.merge_method -ne "squash") {
            throw "E_SYNC_MERGE_METHOD: PR #$number has a different auto-merge policy."
        }
        if ($Pull.state -ne "open" -or $Pull.mergeable_state -eq "dirty") {
            throw "E_SYNC_PULL_BLOCKED: PR #$number closed or conflicted. The next export will reconcile it."
        }
        if ($timer.Elapsed.TotalSeconds -ge $TimeoutSeconds) {
            throw "E_SYNC_PENDING: PR #$number is still pending. The next run will resume it."
        }
        if (-not $Pull.auto_merge -and -not $requested) {
            [void](Invoke-PortableGh $Context @("pr", "merge", "$number", "--repo", $repo, "--auto", "--squash",
                    "--match-head-commit", $head))
            $requested = $true
            Write-Host "Requested squash auto-merge for $repo PR #$number at $head."
        }

        # A cancelled run or a temporary CI failure must not strand an unchanged
        # export. Retry that exact PR's workflow at most once per scheduled run.
        $failed = Invoke-PortableGh $Context @("run", "list", "--repo", $repo, "--workflow", "script-quality.yml",
            "--branch", $branch, "--event", "pull_request", "--commit", $head, "--limit", "1",
            "--json", "databaseId,conclusion", "--jq", '.[] | select(.conclusion == "failure" or .conclusion == "cancelled") | .databaseId')
        if ($failed) {
            if ($failed -notmatch '^[0-9]+\z' -or $retried) { throw "E_SYNC_CI_FAILED: PR #$number has not passed CI." }
            [void](Invoke-PortableGh $Context @("run", "rerun", $failed, "--repo", $repo, "--failed"))
            $retried = $true
        }
        if ($PollSeconds -gt 0) { Start-Sleep -Seconds $PollSeconds }
        $Pull = Get-PortablePull $Context $number $branch $head
    }
    if ($Pull.merge_commit_sha -cnotmatch '^[a-f0-9]{40}$') { throw "E_SYNC_MERGE_VERIFY: GitHub returned no merge commit." }
    return $Pull.merge_commit_sha
}
