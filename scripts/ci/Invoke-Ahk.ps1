<#
.SYNOPSIS
    Runs an AutoHotkey v2 script to completion and fails if the script fails.

.DESCRIPTION
    AutoHotkey32.exe / AutoHotkey64.exe are GUI-subsystem programs. When
    PowerShell runs one as a bare command (or with `&`) it does NOT wait for the
    process, does NOT set $LASTEXITCODE and does NOT capture its output. A CI
    step written that way reports success immediately - whatever the script
    does afterwards - and a later `if ($LASTEXITCODE -ne 0)` fails spuriously
    because the variable is $null.

    This wrapper starts the process directly instead. It

      * waits for the script to exit, with a timeout, so a hidden dialog (for
        example an AutoHotkey #Warn MsgBox) cannot hang the job;
      * copies stdout and stderr to the log (AutoHotkey writes load errors,
        selected by /ErrorStdOut, to stderr and FileAppend "*" output to stdout);
      * injects scripts\ci\Headless.ahk with /include, so load-time warnings go
        to stdout and uncaught runtime errors to stderr (exit code 2) instead of
        opening dialogs nobody can click;
      * turns "FAIL ..." lines, AutoHotkey warnings and a non-zero exit code into
        GitHub Actions error annotations; and
      * throws, so a PowerShell step stops, on a non-zero exit code, a timeout or
        (unless -AllowWarnings) any load-time warning: without #Warn each of
        those would be a modal dialog for the user.

    The scripts under scripts\ exit with 0 when every check passed.

.PARAMETER Script
    The .ahk file to run (or, with -Validate, to load and syntax-check).

.PARAMETER Validate
    Pass /Validate: load the script, report load-time errors and exit without
    running it. The exit code is 0 only if the script loaded successfully.

.PARAMETER Architecture
    x64 (AutoHotkey64.exe, the default) or x86 (AutoHotkey32.exe).

.PARAMETER Executable
    Explicit AutoHotkey executable. Overrides -Architecture. When neither is
    given, the executable is searched in the AHK_EXE environment variable's
    folder, <repo>\autohotkey (installed by holy-tao/install-autohotkey) and
    the usual AutoHotkey v2 install folders.

.PARAMETER AllowWarnings
    Do not fail when AutoHotkey reports load-time warnings (they are still
    printed).

.PARAMETER NoHeadless
    Do not inject scripts\ci\Headless.ahk (AutoHotkey's own #Warn MsgBoxes and
    error dialogs are then used, and will hit the timeout when unattended).

.PARAMETER Compiled
    The Script is a compiled .exe instead of a .ahk source file. /include is not
    injected, because a compiled script carries its source as a resource and has
    no load step the wrapper could hook into; the script itself has to report
    failures and exit with a non-zero code.

.PARAMETER TimeoutSeconds
    The script is killed, and the step fails, if it runs longer than this.

.EXAMPLE
    .\scripts\ci\Invoke-Ahk.ps1 .\CapsLock-.ahk -Validate
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string] $Script,

    [switch] $Validate,

    [ValidateSet('x64', 'x86')]
    [string] $Architecture = 'x64',

    [string] $Executable = '',

    [switch] $AllowWarnings,

    [switch] $NoHeadless,

    [switch] $Compiled,

    [ValidateRange(1, 3600)]
    [int] $TimeoutSeconds = 120
)

$ErrorActionPreference = 'Stop'

function Find-AutoHotkey {
    param([string] $Explicit, [string] $Arch)

    if ($Explicit) {
        if (-not (Test-Path -LiteralPath $Explicit -PathType Leaf)) {
            throw "AutoHotkey executable not found: $Explicit"
        }
        return (Resolve-Path -LiteralPath $Explicit).ProviderPath
    }

    $name = if ($Arch -eq 'x86') { 'AutoHotkey32.exe' } else { 'AutoHotkey64.exe' }
    $repoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).ProviderPath
    $folders = @()
    if ($env:AHK_EXE) { $folders += (Split-Path -Parent $env:AHK_EXE) }
    $folders += (Join-Path $repoRoot 'autohotkey')
    foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA)) {
        if ($base) {
            $folders += (Join-Path $base 'AutoHotkey\v2')
            $folders += (Join-Path $base 'Programs\AutoHotkey\v2')
        }
    }
    foreach ($folder in $folders) {
        $candidate = Join-Path $folder $name
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return (Resolve-Path -LiteralPath $candidate).ProviderPath
        }
    }
    throw "$name was not found. Pass -Executable, set AHK_EXE, or install AutoHotkey v2 into <repo>\autohotkey."
}

function ConvertTo-QuotedArgument {
    param([string] $Value)
    # Windows PowerShell 5.1 has no ProcessStartInfo.ArgumentList, so the command
    # line has to be built here with the rules the Windows C runtime unwinds:
    # quote on whitespace or quotes, double the backslashes that precede a quote,
    # and double trailing backslashes.
    if ($Value.Length -gt 0 -and $Value -notmatch '[\s"]') { return $Value }
    $quoted = [System.Text.StringBuilder]::new()
    [void] $quoted.Append('"')
    $backslashes = 0
    foreach ($character in $Value.ToCharArray()) {
        if ($character -eq '\') { $backslashes++; continue }
        if ($character -eq '"') {
            [void] $quoted.Append('\', (($backslashes * 2) + 1))
            [void] $quoted.Append('"')
            $backslashes = 0
            continue
        }
        if ($backslashes -gt 0) {
            [void] $quoted.Append('\', $backslashes)
            $backslashes = 0
        }
        [void] $quoted.Append($character)
    }
    if ($backslashes -gt 0) { [void] $quoted.Append('\', ($backslashes * 2)) }
    [void] $quoted.Append('"')
    return $quoted.ToString()
}

function ConvertTo-WorkflowData {
    param([string] $Text)
    # Escaping required by GitHub Actions workflow commands.
    return $Text.Replace('%', '%25').Replace("`r", '%0D').Replace("`n", '%0A')
}

function Get-StreamText {
    param($Task, [string] $Name)
    # The pipe stays open if AutoHotkey left a child process behind; never hang on it.
    if ($Task.Wait(10000)) { return [string] $Task.Result }
    return "($Name did not close within 10 s)"
}

# A compiled .exe is its own interpreter: there is nothing to look up.
if ($Compiled -and $Executable -eq '') { $Executable = $Script }
$exe = Find-AutoHotkey -Explicit $Executable -Arch $Architecture
$scriptPath = (Resolve-Path -LiteralPath $Script).ProviderPath
$scriptLabel = $Script

$arguments = [System.Collections.Generic.List[string]]::new()
# /ErrorStdOut sends load-time errors to stderr instead of a dialog.
$arguments.Add('/ErrorStdOut=UTF-8')
if (-not $NoHeadless -and -not $Compiled) {
    $arguments.Add('/include')
    $arguments.Add((Resolve-Path -LiteralPath (Join-Path $PSScriptRoot 'Headless.ahk')).ProviderPath)
}
if ($Validate) { $arguments.Add('/Validate') }
# A compiled exe takes no script path; its arguments are the script's own.
if (-not $Compiled) { $arguments.Add($scriptPath) }

$startInfo = [System.Diagnostics.ProcessStartInfo]::new()
$startInfo.FileName = $exe
$startInfo.UseShellExecute = $false
$startInfo.CreateNoWindow = $true
$startInfo.RedirectStandardOutput = $true
$startInfo.RedirectStandardError = $true
$startInfo.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
$startInfo.StandardErrorEncoding = [System.Text.UTF8Encoding]::new($false)
$startInfo.WorkingDirectory = (Get-Location).ProviderPath
foreach ($argument in $arguments) {
    if ($startInfo.PSObject.Properties.Match('ArgumentList').Count -gt 0) {
        $startInfo.ArgumentList.Add($argument)
    }
}
if ($startInfo.PSObject.Properties.Match('ArgumentList').Count -eq 0) {
    $startInfo.Arguments = (@($arguments | ForEach-Object { ConvertTo-QuotedArgument $_ }) -join ' ')
}

Write-Host "AutoHotkey: $exe"
Write-Host "Command   : $($arguments -join ' ')"

$process = [System.Diagnostics.Process]::new()
$process.StartInfo = $startInfo
$watch = [System.Diagnostics.Stopwatch]::StartNew()
[void] $process.Start()
$stdoutTask = $process.StandardOutput.ReadToEndAsync()
$stderrTask = $process.StandardError.ReadToEndAsync()

$exited = $process.WaitForExit($TimeoutSeconds * 1000)
if ($exited) {
    # Second call: make sure the process object is fully settled.
    $process.WaitForExit()
}
else {
    try {
        # Kill($true) also ends child processes, but only .NET Core provides it.
        if ($process.GetType().GetMethod('Kill', [type[]] @([bool]))) { $process.Kill($true) }
        else { $process.Kill() }
    }
    catch { Write-Warning "Could not stop AutoHotkey: $_" }
    [void] $process.WaitForExit(10000)
}
$watch.Stop()

$stdout = Get-StreamText -Task $stdoutTask -Name 'stdout'
$stderr = Get-StreamText -Task $stderrTask -Name 'stderr'
$exitCode = if ($exited) { $process.ExitCode } else { -1 }
$process.Dispose()

if ($stdout.Trim().Length -gt 0) {
    Write-Host '--- stdout ---'
    Write-Host $stdout.TrimEnd()
}
if ($stderr.Trim().Length -gt 0) {
    Write-Host '--- stderr ---'
    Write-Host $stderr.TrimEnd()
}
Write-Host ('--- {0}: exit code {1} after {2:N1} s ---' -f $scriptLabel, $exitCode, $watch.Elapsed.TotalSeconds)

$combined = @(($stdout + "`n" + $stderr) -split "\r?\n")
$warnings = @($combined | Where-Object { $_ -match '==> Warning:' })
$timedOut = -not $exited
$badExit = $exited -and ($exitCode -ne 0)
$badWarnings = (-not $AllowWarnings) -and ($warnings.Count -gt 0)

# Surface failures in the PR checks UI (GitHub keeps at most 10 annotations per
# step): the scripts print "FAIL <check>" for every failed check, load-time
# errors are written to stderr as "<file> (<line>) : ==> <message>", and
# warnings use the same shape on stdout.
if ($timedOut -or $badExit -or $badWarnings) {
    $annotated = 0
    $candidates = @()
    $candidates += @($stdout -split "\r?\n" | Where-Object { $_ -match '^\s*FAIL\b' })
    $candidates += @($stderr -split "\r?\n" | Where-Object { $_.Trim().Length -gt 0 })
    $candidates += $warnings
    foreach ($line in $candidates) {
        if ($annotated -ge 8) { break }
        Write-Host ('::error::{0}: {1}' -f (ConvertTo-WorkflowData $scriptLabel), (ConvertTo-WorkflowData $line.Trim()))
        $annotated++
    }

    if ($annotated -eq 0) {
        # Nothing matched those shapes - a compiled EXE reporting its own
        # failure through a CLI switch, for instance. Annotations are the only
        # part of a run that stays readable when the job log cannot be
        # downloaded, so fall back to the tail of stdout rather than reporting
        # an exit code with no reason attached.
        $tail = @($stdout -split "\r?\n" | Where-Object { $_.Trim().Length -gt 0 } | Select-Object -Last 8)
        foreach ($line in $tail) {
            Write-Host ('::error::{0}: {1}' -f (ConvertTo-WorkflowData $scriptLabel), (ConvertTo-WorkflowData $line.Trim()))
            $annotated++
        }
    }
}

if (-not $exited) {
    Write-Host "::error::$(ConvertTo-WorkflowData $scriptLabel): timed out after $TimeoutSeconds s. A dialog (for example an AutoHotkey #Warn MsgBox) may be waiting."
    throw "$scriptLabel timed out after $TimeoutSeconds s."
}
if ($badExit) {
    Write-Host "::error::$(ConvertTo-WorkflowData $scriptLabel): AutoHotkey exited with code $exitCode."
    throw "$scriptLabel failed with exit code $exitCode."
}
if ($badWarnings) {
    throw "$scriptLabel printed $($warnings.Count) AutoHotkey warning(s); without #Warn each one would be a modal dialog. Fix them or pass -AllowWarnings."
}
