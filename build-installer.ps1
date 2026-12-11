#Requires -Version 5.1
<#
.SYNOPSIS
    Build the MPC-HC installer with Inno Setup.

.DESCRIPTION
    Compiles distrib\mpc-hc_setup.iss against an already built exe in
    bin\mpc-hc_<arch>. Before compiling it stages the optional payload that
    the .iss includes only when present:
      - bin\mpc-hc_<arch>\mediainfo.dll  -> distrib\<arch>\MediaInfo.dll
      - bin\mpc-hc_<arch>\MPCVR\*.ax     -> distrib\mpcvr\
    Both destinations are gitignored build inputs; the repository stays clean.

    Inno Setup (ISCC.exe) is located through -IsccPath, %ISCC_PATH%, the
    registry (Inno Setup 5/6/7) or the standard install directories.

    The shared build lock is held while ISCC runs, so the installer cannot be
    packaged from an exe that is being rebuilt at the same time.

.PARAMETER Arch
    x64 (default) or x86. Must match an existing bin\mpc-hc_<arch> build.

.PARAMETER OutputDir
    Where the setup executable is written. Defaults to <repo>\bin.

.PARAMETER IsccPath
    Full path to ISCC.exe. Normally detected automatically.

.PARAMETER SkipStaging
    Do not copy MediaInfo/MPCVR into distrib; compile with what is there.

.PARAMETER LockScript
    Path to build-lock.ps1. Defaults to %MPC_BUILD_LOCK%, else
    %USERPROFILE%\.config\opencode\bin\build-lock.ps1.

.EXAMPLE
    .\build-installer.ps1

.EXAMPLE
    .\build-installer.ps1 x86
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('x64', 'x86')]
    [string]$Arch = 'x64',

    [string]$OutputDir,
    [string]$IsccPath,
    [switch]$SkipStaging,
    [string]$LockScript
)

$ErrorActionPreference = 'Stop'

$root = $PSScriptRoot
$null = Set-Location -LiteralPath $root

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

function Find-Iscc {
    param([string]$Explicit)

    if (-not [string]::IsNullOrWhiteSpace($Explicit)) {
        if (Test-Path -LiteralPath $Explicit -PathType Leaf) {
            return (Resolve-Path -LiteralPath $Explicit).Path
        }
        throw "ISCC.exe not found at -IsccPath: $Explicit"
    }

    if ($env:ISCC_PATH -and (Test-Path -LiteralPath $env:ISCC_PATH -PathType Leaf)) {
        return (Resolve-Path -LiteralPath $env:ISCC_PATH).Path
    }

    $registryKeys = @(
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Inno Setup 7_is1',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Inno Setup 7_is1',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Inno Setup 6_is1',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Inno Setup 6_is1',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Inno Setup 5_is1',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Inno Setup 5_is1'
    )
    foreach ($key in $registryKeys) {
        $appPath = (Get-ItemProperty -LiteralPath $key -Name 'Inno Setup: App Path' -ErrorAction SilentlyContinue).'Inno Setup: App Path'
        if ($appPath) {
            $candidate = Join-Path $appPath 'ISCC.exe'
            if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                return (Resolve-Path -LiteralPath $candidate).Path
            }
        }
    }

    $dirs = @()
    if (${env:ProgramFiles(x86)}) { $dirs += ${env:ProgramFiles(x86)} }
    if ($env:ProgramFiles)        { $dirs += $env:ProgramFiles }
    foreach ($base in $dirs) {
        foreach ($version in @('7', '6', '5')) {
            $candidate = Join-Path $base ('Inno Setup {0}\ISCC.exe' -f $version)
            if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                return (Resolve-Path -LiteralPath $candidate).Path
            }
        }
    }

    $command = Get-Command 'ISCC.exe' -ErrorAction SilentlyContinue
    if ($command) {
        return $command.Source
    }

    throw 'Inno Setup (ISCC.exe) was not found. Install it from https://jrsoftware.org/isdl.php or pass -IsccPath.'
}

if ([string]::IsNullOrWhiteSpace($LockScript)) {
    $LockScript = if ($env:MPC_BUILD_LOCK) {
        $env:MPC_BUILD_LOCK
    } else {
        Join-Path $env:USERPROFILE '.config\opencode\bin\build-lock.ps1'
    }
}

if ([string]::IsNullOrWhiteSpace($OutputDir)) {
    $OutputDir = Join-Path $root 'bin'
}
$OutputDir = [System.IO.Path]::GetFullPath($OutputDir)
if (-not (Test-Path -LiteralPath $OutputDir -PathType Container)) {
    $null = New-Item -ItemType Directory -Force -Path $OutputDir
}

$exeName = if ($Arch -eq 'x64') { 'mpc-hc64.exe' } else { 'mpc-hc.exe' }
$binDir = Join-Path $root ('bin\mpc-hc_{0}' -f $Arch)
$exePath = Join-Path $binDir $exeName
if (-not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
    throw "no $Arch build found at $exePath. Run .\build-windows.ps1 $Arch first."
}

$exe = Get-Item -LiteralPath $exePath
Write-Host '[installer] project : mpc-hc'
Write-Host ("[installer] platform: {0}" -f $Arch)
Write-Host ("[installer] exe     : {0} ({1} bytes, {2})" -f $exePath, $exe.Length, $exe.LastWriteTime)

$newestSource = Get-ChildItem -LiteralPath (Join-Path $root 'src\mpc-hc') -Recurse -File -Include '*.cpp', '*.h', '*.rc', '*.vcxproj' -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($newestSource -and $newestSource.LastWriteTime -gt $exe.LastWriteTime) {
    Write-Warning ("exe is older than {0} ({1}); run .\build-windows.ps1 {2} first if the installer should contain it" -f `
        $newestSource.FullName, $newestSource.LastWriteTime, $Arch)
}

if (-not $SkipStaging) {
    $mediaInfoSource = Join-Path $binDir 'mediainfo.dll'
    $mediaInfoDir = Join-Path $root ('distrib\{0}' -f $Arch)
    if (Test-Path -LiteralPath $mediaInfoSource -PathType Leaf) {
        $null = New-Item -ItemType Directory -Force -Path $mediaInfoDir
        Copy-Item -LiteralPath $mediaInfoSource -Destination (Join-Path $mediaInfoDir 'MediaInfo.dll') -Force
        Write-Host ("[installer] staged MediaInfo from {0}" -f $mediaInfoSource)
    } else {
        Write-Warning "mediainfo.dll not found in $binDir; the installer will not include MediaInfo"
    }

    $mpcvrDir = Join-Path $root 'distrib\mpcvr'
    if ($Arch -eq 'x64') {
        $axSource = Join-Path $binDir 'MPCVR\MpcVideoRenderer64.ax'
        $axName = 'MpcVideoRenderer64.ax'
        $probeName = 'MpcVideoRenderer.ax'
    } else {
        $axSource = Join-Path $binDir 'MPCVR\MpcVideoRenderer.ax'
        $axName = 'MpcVideoRenderer.ax'
        $probeName = 'MpcVideoRenderer.ax'
    }
    if (Test-Path -LiteralPath $axSource -PathType Leaf) {
        $null = New-Item -ItemType Directory -Force -Path $mpcvrDir
        Copy-Item -LiteralPath $axSource -Destination (Join-Path $mpcvrDir $axName) -Force
        if ($probeName -ne $axName) {
            # the .iss uses this name only as an existence probe for including MPCVR
            Copy-Item -LiteralPath $axSource -Destination (Join-Path $mpcvrDir $probeName) -Force
        }
        Write-Host ("[installer] staged MPCVR from {0}" -f $axSource)
    } else {
        Write-Warning "MpcVideoRenderer ax not found in $binDir; the installer will not include MPCVR"
    }
}

$iscc = Find-Iscc -Explicit $IsccPath
Write-Host ("[installer] ISCC    : {0}" -f $iscc)

$defines = if ($Arch -eq 'x64') { '/Dx64Build ' } else { '' }
$iss = Join-Path $root 'distrib\mpc-hc_setup.iss'
if (-not (Test-Path -LiteralPath $iss -PathType Leaf)) {
    throw "installer script not found: $iss"
}

$cmdLine = 'call "{0}" /Q {1}/O"{2}" "distrib\mpc-hc_setup.iss"' -f $iscc, $defines, $OutputDir
$lock = Resolve-BuildLock -Path $LockScript
$kind = 'installer-{0}' -f $Arch
$started = Get-Date

& $lock 'run' -Project 'mpc-hc' -Kind $kind -WorkDir $root -CommandLine $cmdLine
$code = $LASTEXITCODE

if ($code -eq 2) {
    Write-Host '[installer] another build holds the lock; nothing was packaged.'
    exit 2
}
if ($code -ne 0) {
    Write-Host ("[installer] FAILED (exit code {0})" -f $code)
    exit $code
}

$setup = Get-ChildItem -LiteralPath $OutputDir -Filter 'MPC-HC*.exe' -File -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -ge $started.AddSeconds(-5) } |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1

if (-not $setup) {
    Write-Warning "ISCC reported success but no new MPC-HC* setup was found in $OutputDir"
    exit 0
}

$hash = (Get-FileHash -LiteralPath $setup.FullName -Algorithm SHA256).Hash
$version = $setup.VersionInfo

Write-Host ''
Write-Host '[installer] OK'
Write-Host ("[installer] setup  : {0}" -f $setup.FullName)
Write-Host ("[installer] size   : {0} bytes" -f $setup.Length)
Write-Host ("[installer] time   : {0}" -f $setup.LastWriteTime)
Write-Host ("[installer] version: {0}" -f $version.FileVersion)
Write-Host ("[installer] sha256 : {0}" -f $hash)

exit 0
