# Sync every submodule to its tracked remote branch tip, then record the bump.
#
# A submodule pins one commit in the parent repository; Git has no automatic
# "track latest" mode. This script is the explicit synchronization action.
# Keeping submodules on their tracked branches lets VS Code show upstream drift.
# Do not replace this with `git submodule update --remote`: its default checkout
# detaches HEAD, hiding branch drift and leaving the local branch stale.
#
# Usage:  .\sync-submodules.ps1

$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    if (git diff --cached --name-only) {
        throw 'Parent repository has staged changes - commit or unstage them before syncing'
    }

    $names = git config --file .gitmodules --get-regexp '^submodule\..*\.path$' |
        ForEach-Object { ($_ -split ' ')[0] -replace '^submodule\.', '' -replace '\.path$', '' }

    if (-not $names) { throw '.gitmodules declares no submodules' }

    # Bare `submodule update` checks out the recorded SHA and detaches HEAD.
    # Run it only for submodules that are not initialized yet.
    if (git submodule status | Where-Object { $_ -match '^-' }) {
        Write-Host 'Initializing submodules...'
        git submodule update --init --quiet
        if ($LASTEXITCODE -ne 0) { throw 'git submodule update --init failed' }
    }

    $paths = @()
    foreach ($name in $names) {
        $path = git config --file .gitmodules "submodule.$name.path"
        $branch = git config --file .gitmodules "submodule.$name.branch"
        if (-not $path) { throw "submodule.$name.path is missing from .gitmodules" }
        if (-not $branch) { throw "submodule.$name.branch is missing from .gitmodules - cannot attach $path to a branch" }
        $paths += $path

        Push-Location $path
        try {
            if (git status --porcelain) {
                throw "$path has local changes - commit or discard them before syncing"
            }

            git fetch origin --quiet --prune
            if ($LASTEXITCODE -ne 0) { throw "git fetch failed in $path" }

            git symbolic-ref --quiet --short HEAD | Out-Null
            if ($LASTEXITCODE -ne 0) {
                Write-Host "$path is detached - attaching to '$branch'"
                git checkout $branch
                if ($LASTEXITCODE -ne 0) { throw "git checkout $branch failed in $path" }
            } elseif ((git symbolic-ref --short HEAD) -ne $branch) {
                throw "$path is on '$(git symbolic-ref --short HEAD)' but .gitmodules declares '$branch' - resolve manually"
            }

            git merge --ff-only "origin/$branch"
            if ($LASTEXITCODE -ne 0) { throw "$path has diverged from origin/$branch - resolve manually" }
        } finally {
            Pop-Location
        }
    }

    $changed = git status --porcelain -- $paths
    if (-not $changed) {
        Write-Host 'All submodules are on their tracked branches at the upstream tip.'
        return
    }

    Write-Host "Pointer(s) moved:`n$changed"
    git add -- $paths
    if ($LASTEXITCODE -ne 0) { throw 'Staging submodule pointers failed' }
    git commit -m 'chore: bump submodules to tracked branch tips'
    if ($LASTEXITCODE -ne 0) { throw 'Commit failed - resolve manually' }

    git log --oneline -1
} finally {
    Pop-Location
}
