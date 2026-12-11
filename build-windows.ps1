#Requires -Version 5.1
<#
.SYNOPSIS
    Build MPC-HC for Windows.

.DESCRIPTION
    Wraps tools\build.bat, which reuses the LAV filters when they are present
    and runs the full build otherwise. The shared build lock is held for the
    whole build, so two builds never run at the same time in any project.

    If build-lock.ps1 itself is missing, it is restored from build-lock.copy.ps1
    or the newest build-lock.backup-*.ps1 in the same directory.

.PARAMETER Arch
    x64 (default) or x86.

.PARAMETER Config
    Release (default) or Debug.

.PARAMETER ForceFull
    Always rebuild the LAV filters (about 45 minutes).

.PARAMETER ForceExe
    Always build only the exe, never touch LAV.

.PARAMETER Check
    Only report whether the LAV filter set is complete. No lock, no build.

.PARAMETER LockScript
    Path to build-lock.ps1. Defaults to %MPC_BUILD_LOCK%, else
    %USERPROFILE%\.config\opencode\bin\build-lock.ps1.

.EXAMPLE
    .\build-windows.ps1

.EXAMPLE
    .\build-windows.ps1 x86 Debug

.EXAMPLE
    .\build-windows.ps1 -Check
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('x64', 'x86')]
    [string]$Arch = 'x64',

    [Parameter(Position = 1)]
    [ValidateSet('Release', 'Debug')]
    [string]$Config = 'Release',

    [switch]$ForceFull,
    [switch]$ForceExe,
    [switch]$Check,

    [string]$LockScript
)

$ErrorActionPreference = 'Stop'

$root = $PSScriptRoot
$null = Set-Location -LiteralPath $root

if ($ForceFull -and $ForceExe) {
    Write-Error 'ForceFull and ForceExe cannot be used together.'
    exit 1
}

function Resolve-BuildLock {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        return (Resolve-Path -LiteralPath $Path).Path
    }

    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        throw "build lock directory not found: $dir"
    }

    $candidates = @()
    $copy = Join-Path $dir 'build-lock.copy.ps1'
    if (Test-Path -LiteralPath $copy -PathType Leaf) {
        $candidates += $copy
    }
    $candidates += @(Get-ChildItem -LiteralPath $dir -Filter 'build-lock.backup-*.ps1' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | ForEach-Object { $_.FullName })

    foreach ($candidate in $candidates) {
        if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            continue
        }
        Copy-Item -LiteralPath $candidate -Destination $Path -Force
        Write-Host ("[lock] restored {0} from {1}" -f $Path, $candidate)
        return (Resolve-Path -LiteralPath $Path).Path
    }

    throw "build lock script is missing and there is no copy to restore it from: $Path"
}

if ([string]::IsNullOrWhiteSpace($LockScript)) {
    $LockScript = if ($env:MPC_BUILD_LOCK) {
        $env:MPC_BUILD_LOCK
    } else {
        Join-Path $env:USERPROFILE '.config\opencode\bin\build-lock.ps1'
    }
}

$buildArgs = @($Arch, $Config)
if ($ForceFull) { $buildArgs += '--force-full' }
if ($ForceExe)  { $buildArgs += '--force-exe' }
if ($Check)      { $buildArgs += '--check' }

$cmdLine = 'call "tools\build.bat" ' + ($buildArgs -join ' ')

Write-Host '[build] project : mpc-hc'
Write-Host ("[build] platform: {0}" -f $Arch)
Write-Host ("[build] config  : {0}" -f $Config)
if ($ForceFull) { Write-Host '[build] mode    : full (LAV included)' }
if ($ForceExe)  { Write-Host '[build] mode    : exe only (LAV skipped)' }
if ($Check)     { Write-Host '[build] mode    : check only' }

if ($Check) {
    & $env:ComSpec /d /s /c $cmdLine
    exit $LASTEXITCODE
}

$lock = Resolve-BuildLock -Path $LockScript
$kind = 'windows-{0}-{1}' -f $Arch, $Config

& $lock 'run' -Project 'mpc-hc' -Kind $kind -WorkDir $root -CommandLine $cmdLine
$code = $LASTEXITCODE

if ($code -eq 2) {
    Write-Host '[build] another build holds the lock; nothing was built.'
    exit 2
}
if ($code -ne 0) {
    Write-Host ("[build] FAILED (exit code {0})" -f $code)
    exit $code
}

$exeName = if ($Arch -eq 'x64') { 'mpc-hc64.exe' } else { 'mpc-hc.exe' }
$exePath = Join-Path $root ('bin\mpc-hc_{0}\{1}' -f $Arch, $exeName)

if (-not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
    Write-Warning "build finished but $exePath was not found"
    exit 0
}

$exe = Get-Item -LiteralPath $exePath
$hash = (Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash

Write-Host ''
Write-Host '[build] OK'
Write-Host ("[build] exe    : {0}" -f $exePath)
Write-Host ("[build] size   : {0} bytes" -f $exe.Length)
Write-Host ("[build] time   : {0}" -f $exe.LastWriteTime)
Write-Host ("[build] sha256 : {0}" -f $hash)

exit 0
