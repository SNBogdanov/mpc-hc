#Requires -Version 5.1
<#
.SYNOPSIS
    Check and install everything needed to build MPC-HC on a fresh Windows machine.

.DESCRIPTION
    Required components:
      - 64-bit Windows 10 2004 (build 19041) or newer
      - Visual Studio 2026 (18.x) with MSBuild, C++ tools x86/x64,
        ATL/MFC and a Windows 10/11 SDK
      - Git for Windows
      - NASM (needed when LAV filters are rebuilt from source)
      - Inno Setup 6 (needed by build-installer.ps1)

    Everything is downloaded from official sources; winget is used for Git
    when it works, with the official installer as a fallback. Visual Studio
    is installed or modified through the official bootstrapper/setup.exe.

    In -Check mode nothing is changed and no administrator rights are needed.
    Otherwise the script asks for elevation, installs only the missing parts
    and optionally initializes git submodules.

    Logs are written to bin\logs\setup-build-env_<timestamp>.log.

.PARAMETER Check
    Only report the environment. No downloads, no installs, no elevation.

.PARAMETER Force
    Reinstall/repair every component even when it is already detected.

.PARAMETER NoElevate
    Fail instead of asking for administrator rights (for unattended runs).

.PARAMETER NoWinget
    Do not use winget at all; always use the official installers.

.PARAMETER SkipGit
    Do not check or install Git.

.PARAMETER SkipVS
    Do not check or install Visual Studio.

.PARAMETER SkipNasm
    Do not check or install NASM.

.PARAMETER SkipInno
    Do not check or install Inno Setup.

.PARAMETER SkipSubmodules
    Do not initialize git submodules.

.PARAMETER With7Zip
    Also install 7-Zip (only needed for the ZIP "Packages" build target).

.PARAMETER WithClang
    Add the optional Clang/LLVM components to Visual Studio. LAV's MSVC
    build uses clang automatically when it is present.

.PARAMETER VSProduct
    Visual Studio edition to install on an empty machine: Community (default),
    Professional or Enterprise.

.PARAMETER VSChannel
    Visual Studio channel used for the bootstrapper. Default: 18/stable.

.PARAMETER InnoVersion
    Inno Setup version to download when it is missing. Default: 6.7.4.

.PARAMETER NasmVersion
    NASM version to download when it is missing. Default: 2.16.03.

.PARAMETER LogPath
    Override the log file path.

.EXAMPLE
    .\setup-build-env.ps1 -Check

.EXAMPLE
    .\setup-build-env.ps1

.EXAMPLE
    .\setup-build-env.ps1 -WithClang -With7Zip
#>
[CmdletBinding()]
param(
    [switch]$Check,
    [switch]$Force,
    [switch]$Elevated,
    [switch]$NoElevate,
    [switch]$NoWinget,
    [switch]$SkipGit,
    [switch]$SkipVS,
    [switch]$SkipNasm,
    [switch]$SkipInno,
    [switch]$SkipSubmodules,
    [switch]$With7Zip,
    [switch]$WithClang,
    [ValidateSet('Community', 'Professional', 'Enterprise')]
    [string]$VSProduct = 'Community',
    [string]$VSChannel = '18/stable',
    [string]$InnoVersion = '6.7.4',
    [string]$NasmVersion = '2.16.03',
    [string]$LogPath
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$script:root = $PSScriptRoot
$script:boundParams = $PSBoundParameters
$script:logFile = $null
$script:wingetOk = $null
$script:downloadDir = Join-Path $env:TEMP 'mpc-hc-setup'

function Write-Log {
    param(
        [Parameter(Position = 0)][string]$Message = '',
        [Parameter(Position = 1)][ValidateSet('INFO', 'OK', 'WARN', 'ERROR', 'STEP')][string]$Level = 'INFO'
    )
    $line = '[{0}] {1}' -f $Level, $Message
    $color = switch ($Level) {
        'OK'    { 'Green' }
        'WARN'  { 'Yellow' }
        'ERROR' { 'Red' }
        'STEP'  { 'Cyan' }
        default { 'Gray' }
    }
    Write-Host $line -ForegroundColor $color
    if ($script:logFile) {
        try { Add-Content -LiteralPath $script:logFile -Value $line -Encoding UTF8 } catch { }
    }
}

function Write-Status {
    param([string]$Name, [bool]$Ok, [string]$Detail)
    $flag = if ($Ok) { 'OK  ' } else { 'MISS' }
    $color = if ($Ok) { 'Green' } else { 'Yellow' }
    $line = '  [{0}] {1,-14} {2}' -f $flag, $Name, $Detail
    Write-Host $line -ForegroundColor $color
    if ($script:logFile) {
        try { Add-Content -LiteralPath $script:logFile -Value $line -Encoding UTF8 } catch { }
    }
}

function Write-Header {
    param([string]$Text)
    Write-Log ''
    Write-Log ('=== ' + $Text + ' ===') 'STEP'
}

function Exit-Script {
    param([int]$Code)
    Write-Log ("finished with exit code {0}" -f $Code)
    exit $Code
}

function Test-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Update-SessionPath {
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @($machine, $user) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    $env:Path = $parts -join ';'
}

function Add-MachinePath {
    param([string]$Directory)
    if ([string]::IsNullOrWhiteSpace($Directory)) { return }
    $current = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $parts = @($current -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($parts -notcontains $Directory) {
        $parts += $Directory
        [Environment]::SetEnvironmentVariable('Path', ($parts -join ';'), 'Machine')
        Write-Log ("added to machine PATH: {0}" -f $Directory)
    }
}

function Get-VsWhere {
    $candidates = @()
    if (${env:ProgramFiles(x86)}) {
        $candidates += (Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe')
    }
    if ($env:ProgramFiles) {
        $candidates += (Join-Path $env:ProgramFiles 'Microsoft Visual Studio\Installer\vswhere.exe')
    }
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }
    $command = Get-Command 'vswhere.exe' -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    return $null
}

function Get-WindowsSdkStatus {
    $result = [pscustomobject]@{ Ok = $false; Detail = ''; Versions = @() }
    $registryKeys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows Kits\Installed Roots',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows Kits\Installed Roots'
    )
    $kits = $null
    foreach ($key in $registryKeys) {
        try {
            $value = (Get-ItemProperty -LiteralPath $key -ErrorAction Stop).KitsRoot10
            if (-not [string]::IsNullOrWhiteSpace($value)) { $kits = $value; break }
        } catch { }
    }
    if ([string]::IsNullOrWhiteSpace($kits)) {
        $result.Detail = 'Windows SDK not installed'
        return $result
    }
    $lib = Join-Path $kits 'Lib'
    $versions = @()
    if (Test-Path -LiteralPath $lib) {
        $versions = @(Get-ChildItem -LiteralPath $lib -Directory -ErrorAction SilentlyContinue |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'um\x64\kernel32.lib') } |
            Select-Object -ExpandProperty Name)
    }
    if ($versions.Count -eq 0) {
        $result.Detail = 'Windows SDK has no x64 libraries'
        return $result
    }
    $result.Ok = $true
    $result.Versions = $versions
    $result.Detail = 'Windows SDK ' + (@($versions | Sort-Object -Descending)[0])
    return $result
}

function Get-GitStatus {
    $result = [pscustomobject]@{ Ok = $false; Detail = ''; Path = $null }
    $command = Get-Command 'git.exe' -ErrorAction SilentlyContinue
    if (-not $command) {
        $command = Get-Command 'git' -ErrorAction SilentlyContinue
    }
    if (-not $command) {
        $result.Detail = 'git not found in PATH'
        return $result
    }
    try {
        $version = @(& $command.Source --version 2>&1 | Where-Object { $_ }) | Select-Object -First 1
        if ($LASTEXITCODE -eq 0 -and $version) {
            $result.Ok = $true
            $result.Path = $command.Source
            $result.Detail = $version.Trim()
        } else {
            $result.Detail = 'git.exe did not run'
        }
    } catch {
        $result.Detail = 'git.exe did not run: ' + $_.Exception.Message
    }
    return $result
}

function Get-VsStatus {
    $status = [pscustomobject]@{
        Ok           = $false
        AnyPath      = $null
        Path         = $null
        Detail       = ''
        Sdk          = $null
        MissingParts = @()
    }
    $vswhere = Get-VsWhere
    if (-not $vswhere) {
        $status.Detail = 'vswhere.exe not found (Visual Studio is not installed)'
        $status.MissingParts = @('Visual Studio 2026')
        return $status
    }

    $installed = @(& $vswhere -latest -products * -version '[18.0,19.0)' -property installationPath 2>$null |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($installed.Count -eq 0) {
        $status.Detail = 'Visual Studio 2026 (18.x) not installed'
        $status.MissingParts = @('Visual Studio 2026')
        return $status
    }
    $status.AnyPath = $installed[0].Trim()

    $status.Sdk = Get-WindowsSdkStatus

    $required = @(& $vswhere -latest -products * -version '[18.0,19.0)' `
            -requires Microsoft.Component.MSBuild Microsoft.VisualStudio.Component.VC.ATLMFC Microsoft.VisualStudio.Component.VC.Tools.x86.x64 `
            -property installationPath 2>$null | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $candidate = if ($required.Count -gt 0) { $required[0].Trim() } else { $status.AnyPath }

    $atl = $false
    $cl = $false
    $completeToolsets = @()
    $msvcRoot = Join-Path $candidate 'VC\Tools\MSVC'
    if (Test-Path -LiteralPath $msvcRoot) {
        foreach ($dir in (Get-ChildItem -LiteralPath $msvcRoot -Directory -ErrorAction SilentlyContinue)) {
            $hasAtl = Test-Path -LiteralPath (Join-Path $dir.FullName 'atlmfc\include\afxwin.h')
            $hasCl = Test-Path -LiteralPath (Join-Path $dir.FullName 'bin\Hostx64\x64\cl.exe')
            if ($hasAtl) { $atl = $true }
            if ($hasCl) { $cl = $true }
            if ($hasAtl -and $hasCl) { $completeToolsets += $dir.Name }
        }
    }

    $missing = @()
    if ($required.Count -eq 0) { $missing += 'MSBuild/VC tools/ATL-MFC components' }
    if (-not $atl) { $missing += 'ATL/MFC (afxwin.h)' }
    if (-not $cl) { $missing += 'C++ compiler (cl.exe)' }
    if ($completeToolsets.Count -eq 0) { $missing += 'an MSVC toolset with both cl.exe and ATL/MFC' }
    if (-not $status.Sdk.Ok) { $missing += 'Windows SDK' }

    if ($missing.Count -eq 0) {
        $status.Ok = $true
        $status.Path = $candidate
        $toolset = @($completeToolsets | Sort-Object -Descending)[0]
        $sdkVersion = @($status.Sdk.Versions | Sort-Object -Descending)[0]
        $status.Detail = 'VS 2026, MSVC {0}, SDK {1}' -f $toolset, $sdkVersion
    } else {
        $status.MissingParts = $missing
        $status.Detail = 'incomplete: ' + ($missing -join ', ')
    }
    return $status
}

function Get-NasmStatus {
    $result = [pscustomobject]@{ Ok = $false; Detail = ''; Path = $null }
    $command = Get-Command 'nasm.exe' -ErrorAction SilentlyContinue
    if (-not $command) {
        $result.Detail = 'nasm.exe not found in PATH'
        return $result
    }
    try {
        $version = @(& $command.Source -v 2>&1 | Where-Object { $_ }) | Select-Object -First 1
        if ($LASTEXITCODE -eq 0 -and $version) {
            $result.Ok = $true
            $result.Path = $command.Source
            $result.Detail = $version.Trim()
        } else {
            $result.Detail = 'nasm.exe did not run'
        }
    } catch {
        $result.Detail = 'nasm.exe did not run: ' + $_.Exception.Message
    }
    return $result
}

function Find-Iscc {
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

    $bases = @()
    if (${env:ProgramFiles(x86)}) { $bases += ${env:ProgramFiles(x86)} }
    if ($env:ProgramFiles) { $bases += $env:ProgramFiles }
    foreach ($base in $bases) {
        foreach ($version in @('7', '6', '5')) {
            $candidate = Join-Path $base ('Inno Setup {0}\ISCC.exe' -f $version)
            if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                return (Resolve-Path -LiteralPath $candidate).Path
            }
        }
    }

    $command = Get-Command 'ISCC.exe' -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    return $null
}

function Get-IsccStatus {
    $result = [pscustomobject]@{ Ok = $false; Detail = ''; Path = $null }
    $iscc = Find-Iscc
    if (-not $iscc) {
        $result.Detail = 'Inno Setup (ISCC.exe) not found'
        return $result
    }
    $result.Ok = $true
    $result.Path = $iscc
    $result.Detail = $iscc
    return $result
}

function Get-SevenZipStatus {
    $result = [pscustomobject]@{ Ok = $false; Detail = ''; Path = $null }
    $command = Get-Command '7z.exe' -ErrorAction SilentlyContinue
    if ($command) {
        $result.Ok = $true
        $result.Path = $command.Source
        $result.Detail = $command.Source
        return $result
    }
    foreach ($key in @('HKLM:\SOFTWARE\7-Zip', 'HKLM:\SOFTWARE\Wow6432Node\7-Zip')) {
        $path = (Get-ItemProperty -LiteralPath $key -Name 'Path' -ErrorAction SilentlyContinue).Path
        if ($path) {
            $candidate = Join-Path $path '7z.exe'
            if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                $result.Ok = $true
                $result.Path = $candidate
                $result.Detail = $candidate
                return $result
            }
        }
    }
    $result.Detail = 'not installed (optional, only for ZIP packages)'
    return $result
}

function Get-SubmoduleStatus {
    $result = [pscustomobject]@{ IsRepo = $false; Ok = $true; Uninitialized = 0; Detail = '' }
    if (-not (Test-Path -LiteralPath (Join-Path $script:root '.git'))) {
        $result.Detail = 'not a git checkout'
        return $result
    }
    $result.IsRepo = $true
    $git = Get-GitStatus
    if (-not $git.Ok) {
        $result.Ok = $false
        $result.Detail = 'cannot check: git is not available'
        return $result
    }
    $lines = @(& git -C $script:root submodule status --recursive 2>$null)
    $uninitialized = @($lines | Where-Object { $_ -match '^-' })
    $result.Uninitialized = $uninitialized.Count
    if ($uninitialized.Count -gt 0) {
        $result.Ok = $false
        $result.Detail = ('{0} submodule(s) not initialized' -f $uninitialized.Count)
    } else {
        $result.Detail = 'all submodules initialized'
    }
    return $result
}

function Test-WingetAvailable {
    if ($null -ne $script:wingetOk) { return $script:wingetOk }
    $command = Get-Command 'winget.exe' -ErrorAction SilentlyContinue
    if (-not $command) {
        $script:wingetOk = $false
        return $false
    }
    try {
        $null = & $command.Source --version 2>&1
        $script:wingetOk = ($LASTEXITCODE -eq 0)
    } catch {
        $script:wingetOk = $false
    }
    if (-not $script:wingetOk) {
        Write-Log 'winget is present but cannot run (session 0 or missing permissions); using direct downloads' 'WARN'
    }
    return $script:wingetOk
}

function Get-DownloadDirectory {
    if (-not (Test-Path -LiteralPath $script:downloadDir -PathType Container)) {
        $null = New-Item -ItemType Directory -Force -Path $script:downloadDir
    }
    return $script:downloadDir
}

function Invoke-Download {
    param([string]$Url, [string]$Destination)
    Write-Log ("downloading {0}" -f $Url)
    $oldProgress = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        Invoke-WebRequest -Uri $Url -OutFile $Destination -UseBasicParsing -TimeoutSec 3600
    } finally {
        $ProgressPreference = $oldProgress
    }
    if (-not (Test-Path -LiteralPath $Destination -PathType Leaf)) {
        throw "download failed: $Url"
    }
    Write-Log ("saved {0} ({1} bytes)" -f $Destination, (Get-Item -LiteralPath $Destination).Length)
}

function Show-Signature {
    param([string]$Path)
    try {
        $signature = Get-AuthenticodeSignature -LiteralPath $Path
        $signer = if ($signature.SignerCertificate) { $signature.SignerCertificate.Subject } else { 'n/a' }
        Write-Log ("signature: {0} ({1})" -f $signature.Status, $signer)
        if ($signature.Status -ne 'Valid') {
            Write-Log ("the downloaded file is not validly signed: {0}" -f $Path) 'WARN'
        }
    } catch {
        Write-Log ("signature check failed: {0}" -f $_.Exception.Message) 'WARN'
    }
}

function Get-GitHubAssetUrl {
    param([string]$Repo, [string]$Pattern)
    $headers = @{ 'User-Agent' = 'mpc-hc-setup-build-env' }
    $release = Invoke-RestMethod -Uri ("https://api.github.com/repos/{0}/releases/latest" -f $Repo) -Headers $headers -TimeoutSec 120
    $asset = @($release.assets | Where-Object { $_.name -match $Pattern } | Sort-Object name -Descending) | Select-Object -First 1
    if (-not $asset) {
        throw ("no asset matching {0} in the latest {1} release" -f $Pattern, $Repo)
    }
    return $asset.browser_download_url
}

function Install-Git {
    if ((Test-WingetAvailable) -and -not $NoWinget) {
        Write-Log 'installing Git with winget' 'STEP'
        try {
            & winget install --id Git.Git -e --source winget --scope machine --silent `
                --accept-package-agreements --accept-source-agreements --disable-interactivity 2>&1 |
                ForEach-Object { Write-Log ([string]$_) }
        } catch {
            Write-Log ("winget failed: {0}" -f $_.Exception.Message) 'WARN'
        }
        Update-SessionPath
        if ((Get-GitStatus).Ok) {
            Write-Log 'Git installed with winget' 'OK'
            return $true
        }
        Write-Log 'winget did not provide Git; falling back to the official installer' 'WARN'
    }

    $url = Get-GitHubAssetUrl -Repo 'git-for-windows/git' -Pattern '^Git-.*-64-bit\.exe$'
    $file = Join-Path (Get-DownloadDirectory) 'git-installer.exe'
    Invoke-Download -Url $url -Destination $file
    Show-Signature -Path $file
    Write-Log 'running the Git installer (silent)' 'STEP'
    $process = Start-Process -FilePath $file `
        -ArgumentList '/VERYSILENT /NORESTART /NOCANCEL /SP- /CLOSEAPPLICATIONS /RESTARTAPPLICATIONS' `
        -Wait -PassThru
    Write-Log ("Git installer exit code: {0}" -f $process.ExitCode)
    Update-SessionPath
    if ((Get-GitStatus).Ok) {
        Write-Log 'Git installed' 'OK'
        return $true
    }
    Write-Log 'Git is still not available after installation' 'ERROR'
    return $false
}

function Install-Nasm {
    $url = 'https://www.nasm.us/pub/nasm/releasebuilds/{0}/win64/nasm-{0}-win64.zip' -f $NasmVersion
    $zip = Join-Path (Get-DownloadDirectory) ('nasm-{0}-win64.zip' -f $NasmVersion)
    Invoke-Download -Url $url -Destination $zip

    $extract = Join-Path (Get-DownloadDirectory) 'nasm-extract'
    if (Test-Path -LiteralPath $extract) {
        Remove-Item -LiteralPath $extract -Recurse -Force
    }
    Write-Log 'extracting NASM' 'STEP'
    Expand-Archive -LiteralPath $zip -DestinationPath $extract -Force

    $sourceDir = @(Get-ChildItem -LiteralPath $extract -Directory -ErrorAction SilentlyContinue) | Select-Object -First 1
    if (-not $sourceDir) {
        throw 'unexpected NASM archive layout'
    }

    $destination = Join-Path $env:ProgramFiles 'NASM'
    $null = New-Item -ItemType Directory -Force -Path $destination
    Copy-Item -Path (Join-Path $sourceDir.FullName '*') -Destination $destination -Recurse -Force
    Write-Log ("NASM files copied to {0}" -f $destination)

    Add-MachinePath -Directory $destination
    Update-SessionPath
    if ((Get-NasmStatus).Ok) {
        Write-Log 'NASM installed' 'OK'
        return $true
    }
    Write-Log 'NASM is still not available after installation' 'ERROR'
    return $false
}

function Install-InnoSetup {
    $tag = 'is-' + ($InnoVersion -replace '\.', '_')
    $url = 'https://github.com/jrsoftware/issrc/releases/download/{0}/innosetup-{1}.exe' -f $tag, $InnoVersion
    $file = Join-Path (Get-DownloadDirectory) ('innosetup-{0}.exe' -f $InnoVersion)
    Invoke-Download -Url $url -Destination $file
    Show-Signature -Path $file
    Write-Log 'running the Inno Setup installer (silent)' 'STEP'
    $process = Start-Process -FilePath $file `
        -ArgumentList '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP- /NOICONS' `
        -Wait -PassThru
    Write-Log ("Inno Setup installer exit code: {0}" -f $process.ExitCode)
    if ((Get-IsccStatus).Ok) {
        Write-Log 'Inno Setup installed' 'OK'
        return $true
    }
    Write-Log 'Inno Setup is still not available after installation' 'ERROR'
    return $false
}

function Install-SevenZip {
    if (Test-WingetAvailable) {
        Write-Log 'installing 7-Zip with winget' 'STEP'
        try {
            & winget install --id 7zip.7zip -e --source winget --silent `
                --accept-package-agreements --accept-source-agreements --disable-interactivity 2>&1 |
                ForEach-Object { Write-Log ([string]$_) }
        } catch {
            Write-Log ("winget failed: {0}" -f $_.Exception.Message) 'WARN'
        }
        Update-SessionPath
        if ((Get-SevenZipStatus).Ok) {
            Write-Log '7-Zip installed' 'OK'
            return $true
        }
    }
    Write-Log 'could not install 7-Zip automatically; download it from https://www.7-zip.org/' 'WARN'
    return $false
}

function Install-VisualStudio {
    $components = @(
        'Microsoft.VisualStudio.Workload.NativeDesktop',
        'Microsoft.VisualStudio.Component.VC.Tools.x86.x64',
        'Microsoft.VisualStudio.Component.VC.ATLMFC',
        'Microsoft.VisualStudio.Component.Windows11SDK.26100'
    )
    if ($WithClang) {
        $components += 'Microsoft.VisualStudio.Component.VC.Llvm.Clang'
        $components += 'Microsoft.VisualStudio.Component.VC.Llvm.ClangToolset'
    }
    $addArguments = (($components | ForEach-Object { '--add ' + $_ }) -join ' ')

    $vs = Get-VsStatus
    if ($vs.AnyPath) {
        $installer = $null
        if (${env:ProgramFiles(x86)}) {
            $installer = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\setup.exe'
        }
        if (-not $installer -or -not (Test-Path -LiteralPath $installer -PathType Leaf)) {
            throw "Visual Studio installer (setup.exe) not found; repair Visual Studio manually"
        }
        $argumentString = 'modify --installPath "{0}" --quiet --wait --norestart {1}' -f $vs.AnyPath, $addArguments
        Write-Log 'adding the missing Visual Studio components (this can take a while)' 'STEP'
        Write-Log ("setup.exe {0}" -f $argumentString)
        $process = Start-Process -FilePath $installer -ArgumentList $argumentString -Wait -PassThru
    } else {
        $product = $VSProduct.ToLowerInvariant()
        $url = 'https://aka.ms/vs/{0}/vs_{1}.exe' -f $VSChannel, $product
        $file = Join-Path (Get-DownloadDirectory) ('vs_{0}.exe' -f $product)
        Invoke-Download -Url $url -Destination $file
        Show-Signature -Path $file
        $argumentString = '--quiet --wait --norestart --nocache {0}' -f $addArguments
        Write-Log 'installing Visual Studio 2026 (this can take 20-60 minutes)' 'STEP'
        Write-Log ("vs_{0}.exe {1}" -f $product, $argumentString)
        $process = Start-Process -FilePath $file -ArgumentList $argumentString -Wait -PassThru
    }

    Write-Log ("Visual Studio installer exit code: {0}" -f $process.ExitCode)
    if ($process.ExitCode -eq 3010) {
        Write-Log 'a reboot is required to finish the Visual Studio installation' 'WARN'
    } elseif ($process.ExitCode -ne 0) {
        Write-Log ("Visual Studio installation failed with exit code {0}" -f $process.ExitCode) 'ERROR'
        return $false
    }

    Update-SessionPath
    $status = Get-VsStatus
    if ($status.Ok) {
        Write-Log 'Visual Studio is ready' 'OK'
        return $true
    }
    Write-Log ("Visual Studio is still incomplete: {0}" -f $status.Detail) 'ERROR'
    return $false
}

function Initialize-Submodules {
    if ($SkipSubmodules) { return $false }
    $submodules = Get-SubmoduleStatus
    if (-not $submodules.IsRepo) {
        Write-Log 'not a git checkout; submodules are not checked' 'WARN'
        return $false
    }
    if ($submodules.Ok) { return $true }
    if (-not (Get-GitStatus).Ok) {
        Write-Log 'cannot initialize submodules: git is not available' 'ERROR'
        return $false
    }

    & git -C $script:root config --system core.longpaths true 2>$null
    Write-Log ("initializing {0} git submodule(s), this downloads a lot of data" -f $submodules.Uninitialized) 'STEP'
    & git -C $script:root submodule update --init --recursive
    if ($LASTEXITCODE -ne 0) {
        Write-Log 'git submodule update failed' 'ERROR'
        return $false
    }
    $after = Get-SubmoduleStatus
    if ($after.Ok) {
        Write-Log 'submodules initialized' 'OK'
        return $true
    }
    Write-Log ("submodules are still incomplete: {0}" -f $after.Detail) 'ERROR'
    return $false
}

function Invoke-ElevatedSelf {
    $argumentList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $PSCommandPath))
    foreach ($entry in $script:boundParams.GetEnumerator()) {
        if ($entry.Key -eq 'Elevated') { continue }
        $value = $entry.Value
        if ($value -is [System.Management.Automation.SwitchParameter]) {
            if ($value.IsPresent) { $argumentList += ('-{0}' -f $entry.Key) }
        } elseif ($null -ne $value -and -not [string]::IsNullOrWhiteSpace([string]$value)) {
            $argumentList += ('-{0}' -f $entry.Key)
            $argumentList += ('"{0}"' -f ([string]$value))
        }
    }
    $argumentList += '-Elevated'

    Write-Log 'requesting administrator rights (confirm the UAC prompt)' 'STEP'
    try {
        $process = Start-Process -FilePath 'powershell.exe' -ArgumentList $argumentList -Verb RunAs -Wait -PassThru
        return $process.ExitCode
    } catch {
        Write-Log ("could not elevate: {0}" -f $_.Exception.Message) 'ERROR'
        return 1
    }
}

# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------

if (-not (Test-Path -LiteralPath $script:root -PathType Container)) {
    throw 'cannot determine the repository root'
}
Set-Location -LiteralPath $script:root

$logDirectory = Join-Path $script:root 'bin\logs'
$null = New-Item -ItemType Directory -Force -Path $logDirectory
if ([string]::IsNullOrWhiteSpace($LogPath)) {
    $LogPath = Join-Path $logDirectory ('setup-build-env_{0}.log' -f (Get-Date -Format 'yyyyMMdd_HHmmss'))
}
$script:logFile = [System.IO.Path]::GetFullPath($LogPath)
$null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $script:logFile)
Set-Content -LiteralPath $script:logFile -Value '' -Encoding UTF8

$isAdmin = Test-Administrator

Write-Log 'MPC-HC build environment setup'
Write-Log ("repository : {0}" -f $script:root)
Write-Log ("log file   : {0}" -f $script:logFile)
Write-Log ("powershell : {0}" -f $PSVersionTable.PSVersion)
Write-Log ("administrator: {0}" -f $isAdmin)

$os = $null
try {
    $currentVersion = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
    $os = [pscustomobject]@{
        Name    = $currentVersion.ProductName
        Build   = [int]$currentVersion.CurrentBuildNumber
        UBR     = $currentVersion.UBR
        Is64Bit = [Environment]::Is64BitOperatingSystem
    }
} catch { }

if ($os) {
    $osName = if ($os.Build -ge 22000) { 'Windows 11' } else { $os.Name }
    Write-Log ("OS         : {0} build {1}.{2} ({3})" -f $osName, $os.Build, $os.UBR, $(if ($os.Is64Bit) { 'x64' } else { 'x86' }))
    if (-not $os.Is64Bit) {
        Write-Log 'a 64-bit Windows installation is required' 'ERROR'
        Exit-Script 1
    }
    if ($os.Build -lt 19041) {
        Write-Log 'Windows 10 2004 (build 19041) or newer is required by Visual Studio 2026' 'WARN'
    }
}

try {
    $driveLetter = (Split-Path -Qualifier $script:root).TrimEnd(':')
    $drive = Get-PSDrive -Name $driveLetter -ErrorAction Stop
    $freeGb = [math]::Round($drive.Free / 1GB, 1)
    Write-Log ("free space : {0} GB on {1}:" -f $freeGb, $driveLetter)
    if ($freeGb -lt 15) {
        Write-Log 'Visual Studio 2026 needs roughly 10-15 GB; free space may be insufficient' 'WARN'
    }
} catch { }

# ---------------------------------------------------------------------------
# Detect
# ---------------------------------------------------------------------------

Write-Header 'Environment'

$git = Get-GitStatus
$vs = Get-VsStatus
$nasm = Get-NasmStatus
$iscc = Get-IsccStatus
$sevenZip = Get-SevenZipStatus
$submodules = Get-SubmoduleStatus

Write-Status -Name 'Git' -Ok $git.Ok -Detail $git.Detail
Write-Status -Name 'Visual Studio' -Ok $vs.Ok -Detail $vs.Detail
Write-Status -Name 'NASM' -Ok $nasm.Ok -Detail $nasm.Detail
Write-Status -Name 'Inno Setup' -Ok $iscc.Ok -Detail $iscc.Detail
Write-Status -Name '7-Zip' -Ok $sevenZip.Ok -Detail $sevenZip.Detail
Write-Status -Name 'Submodules' -Ok $submodules.Ok -Detail $submodules.Detail

$missing = @()
if (-not $git.Ok -and -not $SkipGit) { $missing += 'Git' }
if (-not $vs.Ok -and -not $SkipVS) { $missing += 'Visual Studio 2026' }
if (-not $nasm.Ok -and -not $SkipNasm) { $missing += 'NASM' }
if (-not $iscc.Ok -and -not $SkipInno) { $missing += 'Inno Setup 6' }
$needSubmodules = ($submodules.IsRepo -and -not $submodules.Ok -and -not $SkipSubmodules)

if ($Check) {
    Write-Header 'Result'
    if ($missing.Count -eq 0) {
        Write-Log 'all required build tools are present' 'OK'
    } else {
        Write-Log ('missing: ' + ($missing -join ', ')) 'WARN'
    }
    if ($needSubmodules) {
        Write-Log 'run .\setup-build-env.ps1 to initialize git submodules' 'WARN'
    }
    Exit-Script $(if ($missing.Count -eq 0) { 0 } else { 1 })
}

if ($missing.Count -eq 0 -and -not $Force) {
    if ($needSubmodules) {
        $ok = Initialize-Submodules
        Write-Header 'Result'
        if ($ok) {
            Write-Log 'environment is ready' 'OK'
            Exit-Script 0
        }
        Exit-Script 1
    }
    Write-Header 'Result'
    Write-Log 'nothing to install; environment is ready' 'OK'
    Write-Log 'next: .\build-windows.ps1 ; then .\build-installer.ps1'
    Exit-Script 0
}

if (-not $isAdmin) {
    if ($NoElevate) {
        Write-Log 'administrator rights are required to install components (NoElevate was specified)' 'ERROR'
        Exit-Script 1
    }
    $code = Invoke-ElevatedSelf
    Exit-Script $code
}

# ---------------------------------------------------------------------------
# Install
# ---------------------------------------------------------------------------

if ($missing.Count -gt 0 -or $Force) {
    Write-Header 'Installation'
}

if ((-not $git.Ok -and -not $SkipGit) -or ($Force -and -not $SkipGit)) {
    if (-not (Install-Git)) { Write-Log 'Git installation failed' 'ERROR' }
}

if ((-not $vs.Ok -and -not $SkipVS) -or ($Force -and -not $SkipVS)) {
    if (-not (Install-VisualStudio)) { Write-Log 'Visual Studio installation failed' 'ERROR' }
}

if ((-not $nasm.Ok -and -not $SkipNasm) -or ($Force -and -not $SkipNasm)) {
    if (-not (Install-Nasm)) { Write-Log 'NASM installation failed' 'ERROR' }
}

if ((-not $iscc.Ok -and -not $SkipInno) -or ($Force -and -not $SkipInno)) {
    if (-not (Install-InnoSetup)) { Write-Log 'Inno Setup installation failed' 'ERROR' }
}

if ($With7Zip -and -not $sevenZip.Ok) {
    $null = Install-SevenZip
}

if (-not $SkipSubmodules) {
    $null = Initialize-Submodules
}

# ---------------------------------------------------------------------------
# Verify
# ---------------------------------------------------------------------------

Write-Header 'Verification'

$git = Get-GitStatus
$vs = Get-VsStatus
$nasm = Get-NasmStatus
$iscc = Get-IsccStatus
$sevenZip = Get-SevenZipStatus
$submodules = Get-SubmoduleStatus

Write-Status -Name 'Git' -Ok $git.Ok -Detail $git.Detail
Write-Status -Name 'Visual Studio' -Ok $vs.Ok -Detail $vs.Detail
Write-Status -Name 'NASM' -Ok $nasm.Ok -Detail $nasm.Detail
Write-Status -Name 'Inno Setup' -Ok $iscc.Ok -Detail $iscc.Detail
Write-Status -Name '7-Zip' -Ok $sevenZip.Ok -Detail $sevenZip.Detail
Write-Status -Name 'Submodules' -Ok $submodules.Ok -Detail $submodules.Detail

$failed = @()
if (-not $git.Ok -and -not $SkipGit) { $failed += 'Git' }
if (-not $vs.Ok -and -not $SkipVS) { $failed += 'Visual Studio 2026' }
if (-not $nasm.Ok -and -not $SkipNasm) { $failed += 'NASM' }
if (-not $iscc.Ok -and -not $SkipInno) { $failed += 'Inno Setup 6' }
if ($submodules.IsRepo -and -not $submodules.Ok -and -not $SkipSubmodules) { $failed += 'git submodules' }

Write-Header 'Result'
if ($failed.Count -eq 0) {
    Write-Log 'environment is ready' 'OK'
    Write-Log 'next: .\build-windows.ps1 ; then .\build-installer.ps1'
    Exit-Script 0
}

Write-Log ('still missing: ' + ($failed -join ', ')) 'ERROR'
Write-Log 'check the log above; some installs may need a reboot or manual action' 'ERROR'
Exit-Script 1
