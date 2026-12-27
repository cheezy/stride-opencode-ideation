<#
.SYNOPSIS
    Install the Stride ideation bundle for OpenCode.

.DESCRIPTION
    Copies the skills, commands and agents into the OpenCode discovery paths,
    the lib/ helpers and fixtures into a bundle-owned stride-ideation/
    directory beside them, and AGENTS.md to the root. By default installs
    project-local into .opencode/ ; use -Global to install into
    $XDG_CONFIG_HOME/opencode/ when that variable holds an absolute path,
    else into ~/.config/opencode/ ($HOME, falling back to USERPROFILE).

    There is NO plugin to install — ideation has no lifecycle hooks, so there
    is no "plugin" entry to add to opencode.json.

.PARAMETER Global
    Install into the global OpenCode folder instead of .opencode/ :
    $XDG_CONFIG_HOME/opencode/ when that variable holds an absolute path,
    else ~/.config/opencode/ .

.PARAMETER Help
    Print usage information and exit.

.EXAMPLE
    .\install.ps1

    Installs project-local into .\.opencode\ .

.EXAMPLE
    .\install.ps1 -Global

    Installs into the global OpenCode folder.
#>

[CmdletBinding()]
param(
    [switch]$Global,
    [switch]$Help
)

$ErrorActionPreference = 'Stop'

$Repo = 'https://github.com/cheezy/stride-opencode-ideation.git'

if ($Help) {
    Write-Host 'Usage: install.ps1 [-Global]'
    Write-Host ''
    Write-Host '  (default)   Install project-local into .opencode/'
    Write-Host '  -Global     Install into $XDG_CONFIG_HOME/opencode/ when that variable holds an'
    Write-Host '              absolute path, else into ~/.config/opencode/'
    return
}

$DefaultGlobal = $null
$Ignored = $false
if ($Global) {
    # The folder OpenCode reads its global settings from. The XDG rule: an
    # unset, empty or relative XDG_CONFIG_HOME means ~/.config. OpenCode itself
    # uses a relative one as it is, so a note says so at the end. IsPathRooted
    # also takes \folder and C:folder, which are relative on Windows.
    $Absolute = '^/'
    if ([System.Environment]::OSVersion.Platform -eq 'Win32NT') { $Absolute = '^([A-Za-z]:[\\/]|\\\\)' }
    # $HOME is set by PowerShell on every platform (on Windows it equals
    # USERPROFILE); USERPROFILE alone is null on macOS and Linux pwsh. Build the
    # path from separate segments so no '\' separator is baked in.
    $UserHome = $HOME
    if (-not $UserHome) { $UserHome = $env:USERPROFILE }
    if ($UserHome) { $DefaultGlobal = Join-Path (Join-Path $UserHome '.config') 'opencode' }
    if ($env:XDG_CONFIG_HOME -match $Absolute) {
        $OcDir = Join-Path $env:XDG_CONFIG_HOME 'opencode'
    } elseif ($DefaultGlobal) {
        $OcDir = $DefaultGlobal
        $Ignored = [bool]$env:XDG_CONFIG_HOME
    } else {
        throw 'install.ps1: cannot locate the home directory ($HOME and USERPROFILE are both empty).'
    }
    $RootDir = $OcDir
    Write-Host "Installing Stride Ideation for OpenCode into $OcDir (global)..."
} else {
    $OcDir   = Join-Path (Get-Location) '.opencode'
    $RootDir = (Get-Location).Path
    Write-Host 'Installing Stride Ideation for OpenCode into .opencode\ (project-local)...'
}

# Source: this script's directory if it IS this bundle, else clone.
# Run as `irm ... | iex` there is no script file, so $PSCommandPath is empty
# and the clone path is taken. The current directory is never a candidate: a
# directory only counts as the bundle when it carries this bundle's own files,
# so a user's project with its own AGENTS.md and skills/ is never copied.
function Test-IdeationBundle([string]$Dir) {
    if (-not $Dir) { return $false }
    # Nested Join-Path: the three-argument form requires PowerShell 6+.
    return (Test-Path -PathType Leaf -LiteralPath (Join-Path (Join-Path $Dir 'commands') 'stridify.md')) -and
           (Test-Path -PathType Leaf -LiteralPath (Join-Path (Join-Path $Dir 'commands') 'ideate.md')) -and
           (Test-Path -PathType Leaf -LiteralPath (Join-Path (Join-Path $Dir 'lib') 'filename.sh')) -and
           (Test-Path -PathType Leaf -LiteralPath (Join-Path $Dir 'AGENTS.md')) -and
           (Test-Path -PathType Container -LiteralPath (Join-Path $Dir 'skills'))
}
$ScriptDir = $null
if ($PSCommandPath) { $ScriptDir = Split-Path -Parent $PSCommandPath }
$Cleanup = $null
if (Test-IdeationBundle $ScriptDir) {
    $Src = $ScriptDir
} else {
    $Tmp = Join-Path ([System.IO.Path]::GetTempPath()) ([System.IO.Path]::GetRandomFileName())
    New-Item -ItemType Directory -Force -Path $Tmp | Out-Null
    $Cleanup = $Tmp
    Write-Host "Downloading from $Repo..."
    $Src = Join-Path $Tmp 'stride-opencode-ideation'
    git clone --quiet --depth 1 $Repo $Src
    if (-not (Test-IdeationBundle $Src)) {
        Remove-Item -Recurse -Force $Cleanup
        throw "install.ps1: the download from $Repo is not a stride-opencode-ideation bundle; nothing was installed."
    }
}

# lib/ and fixtures/ go to a bundle-owned directory, so the commands have one
# stable path to call them by and the sibling Stride OpenCode bundles, which
# share .opencode/lib and .opencode/fixtures, are never touched. They stay
# siblings: lib/run_smoke_test.* finds its fixture through ../fixtures.
$PkgDir = Join-Path $OcDir 'stride-ideation'
$Legacy = @()
$OldTests = @()
$OldGlobal = @()
# The bundle's own test suites, the script only they use and Python's cache are
# not installed: a project install is committed.
$NotInstalled = '^(test-.*|both_shells\.sh|__pycache__)$'

# Copies one file or folder into $Dest. -LiteralPath, because the folder comes
# from the environment and may hold a [ or a *. PowerShell 5.1 creates no
# missing folder for a file, so the caller makes $Dest first.
function Copy-Into([System.IO.FileSystemInfo]$Item, [string]$Dest) {
    Copy-Item -LiteralPath $Item.FullName -Destination $Dest -Recurse -Force
}

try {
    foreach ($d in @('skills', 'commands', 'agents', 'lib', 'fixtures')) {
        if (($d -eq 'lib') -or ($d -eq 'fixtures')) {
            $dest = Join-Path $PkgDir $d
            # Older installs copied these flat into the shared directory. Leave
            # them exactly where they are; name them once below.
            foreach ($f in (Get-ChildItem -Force -LiteralPath (Join-Path $Src $d))) {
                $old = Join-Path (Join-Path $OcDir $d) $f.Name
                if (Test-Path -LiteralPath $old) { $Legacy += $old }
            }
        } else {
            $dest = Join-Path $OcDir $d
        }
        New-Item -ItemType Directory -Force -Path $dest | Out-Null
        $items = @(Get-ChildItem -Force -LiteralPath (Join-Path $Src $d))
        if ($d -eq 'lib') {
            # What an earlier install copied stays; it is named once below.
            $OldTests = @(Get-ChildItem -Force -LiteralPath $dest | Where-Object { $_.Name -cmatch $NotInstalled } | ForEach-Object { $_.FullName })
            $items = @($items | Where-Object { $_.Name -cnotmatch $NotInstalled })
        }
        foreach ($item in $items) { Copy-Into $item $dest }
    }
    # With XDG_CONFIG_HOME set, OpenCode does not read ~/.config/opencode, where
    # older installers always wrote. Leave such an install alone; name it once.
    # A link may make both the same folder, which only a file in it can tell.
    $Apart = $false
    if ($DefaultGlobal -and (Test-Path -LiteralPath $DefaultGlobal)) {
        $probe = '.stride-ideation-' + [System.Guid]::NewGuid().ToString('N')
        [System.IO.File]::WriteAllText((Join-Path $OcDir $probe), '')
        try { $Apart = -not (Test-Path -LiteralPath (Join-Path $DefaultGlobal $probe)) }
        finally { Remove-Item -LiteralPath (Join-Path $OcDir $probe) -Force }
    }
    if ($Apart) {
        foreach ($rel in @('commands/ideate.md', 'commands/stridify.md', 'agents/requirements-decomposer.md', 'agents/requirements-reviewer.md', 'skills/stride-ideation', 'stride-ideation')) {
            $old = Join-Path $DefaultGlobal $rel
            if (Test-Path -LiteralPath $old) { $OldGlobal += $old }
        }
    }
    # AGENTS.md orients the main agent. Preserve any existing user-authored file
    # by confining our content to an idempotent, clearly delimited managed block:
    # a fresh file gets the block; an existing file keeps ALL of its content and
    # only the block is inserted or refreshed in place (never clobbered, never
    # duplicated). Mirrors the install.sh logic exactly.
    $DestAgents  = Join-Path $RootDir 'AGENTS.md'
    $BeginMarker = '<!-- BEGIN stride-ideation -->'
    $EndMarker   = '<!-- END stride-ideation -->'
    $NoteMarker  = '<!-- Managed by the stride-opencode-ideation installer; content between these markers is regenerated on each install. Add your own notes outside this block. -->'
    $Bundle      = (Get-Content -Raw -LiteralPath (Join-Path $Src 'AGENTS.md')).TrimEnd("`r", "`n")
    $Block       = $BeginMarker + "`n" + $NoteMarker + "`n" + $Bundle + "`n" + $EndMarker

    if (-not (Test-Path -LiteralPath $DestAgents)) {
        Set-Content -LiteralPath $DestAgents -Value ($Block + "`n") -NoNewline
    } else {
        # Read as plain text; never evaluate or source the destination contents.
        $Existing = Get-Content -Raw -LiteralPath $DestAgents
        # Locate a WELL-FORMED managed block: the first LINE that is exactly the
        # BEGIN marker and the first LINE that is exactly the END marker, where
        # END follows BEGIN. Whole-line matching mirrors install.sh's
        # `grep -nxF` semantics: marker text embedded mid-line in user prose is
        # NOT a block boundary and must never trigger an in-place refresh
        # (which could truncate user content). Anything ambiguous falls through
        # to the append path. (One known edge: a CRLF-ended marker line matches
        # here but not in install.sh, which appends instead — both outcomes
        # still preserve user content.)
        $lines = $Existing -split "`r?`n"
        $beginLine = -1
        $endLine   = -1
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if (($beginLine -lt 0) -and ($lines[$i] -ceq $BeginMarker)) { $beginLine = $i }
            if (($endLine -lt 0) -and ($lines[$i] -ceq $EndMarker)) { $endLine = $i }
        }
        if (($beginLine -ge 0) -and ($endLine -gt $beginLine)) {
            # Refresh the existing managed block in place (marker lines inclusive).
            $before = @()
            if ($beginLine -gt 0) { $before = $lines[0..($beginLine - 1)] }
            $after = @()
            if ($endLine -lt ($lines.Count - 1)) { $after = $lines[($endLine + 1)..($lines.Count - 1)] }
            $newLines = @($before) + ($Block -split "`n") + @($after)
            Set-Content -LiteralPath $DestAgents -Value (($newLines -join "`n")) -NoNewline
        } else {
            # Existing user file with no well-formed managed block (including an
            # orphaned BEGIN with no END after it): append, preserving content.
            $sep = if ($Existing.EndsWith("`n")) { "`n" } else { "`n`n" }
            Add-Content -LiteralPath $DestAgents -Value ($sep + $Block + "`n") -NoNewline
        }
    }
} finally {
    if ($Cleanup) { Remove-Item -Recurse -Force $Cleanup }
}

Write-Host ''
Write-Host "Stride Ideation for OpenCode installed into $OcDir"
Write-Host "Helpers and fixtures: $PkgDir"
Write-Host 'There is NO plugin to register in opencode.json — ideation has no hooks.'
if ($Ignored) {
    Write-Host 'Note: XDG_CONFIG_HOME does not hold an absolute path, so this install is in ~/.config/opencode. OpenCode uses the value as it is and will not list this install; set the variable to an absolute path and install again, or unset it.'
}
if ($OldGlobal.Count -gt 0) {
    Write-Host ("Note: another global install of stride-ideation is in ~/.config/opencode, which OpenCode does not read while XDG_CONFIG_HOME is set (left in place; remove these if you do not need them): " + ($OldGlobal -join ', '))
}
if ($OldTests.Count -gt 0) {
    Write-Host ("Note: an earlier install copied this bundle's own tests, which nothing uses (left in place; you can remove them): " + ($OldTests -join ', '))
}
if ($Legacy.Count -gt 0) {
    Write-Host ("Note: an older install left these stride-ideation files in the shared lib/ and fixtures/ (no longer used, left in place; remove them if no other bundle needs them): " + ($Legacy -join ', '))
}
Write-Host ''
Write-Host 'Next steps:'
Write-Host '  1. Restart OpenCode so it discovers the new commands (/ideate, /stridify).'
Write-Host '  2. For /stridify: create .stride_auth.md in your project root with your'
Write-Host '     Stride API credentials (see the README) and add it to .gitignore.'
