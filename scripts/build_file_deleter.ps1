[CmdletBinding()]
param([ValidateSet('x64', 'x86', 'both')][string] $Architecture = 'both')
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$output = Join-Path $root 'lib'
$null = New-Item -ItemType Directory -Force -Path $output
$architectures = if ($Architecture -eq 'both') { @('x64', 'x86') } else { @($Architecture) }
$zig = Get-Command zig -ErrorAction SilentlyContinue
if (!$zig) { throw 'Install Zig to build the native deletion helper (zig cc).' }
foreach ($arch in $architectures) {
    $target = if ($arch -eq 'x64') { 'x86_64-windows-gnu' } else { 'x86-windows-gnu' }
    & $zig.Source cc -target $target -O2 -s -Wall -Wextra -shared (Join-Path $root 'Native\FileDeleter.c') (Join-Path $root 'Native\FileDeleter.def') -o (Join-Path $output "FileDeleter-$arch.dll")
    if ($LASTEXITCODE) { throw "Native deletion helper build failed ($arch)" }
}
