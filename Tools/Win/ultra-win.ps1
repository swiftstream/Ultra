[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("Build", "NativeCanary")]
    [string] $Action,

    [Parameter(Mandatory = $true)]
    [string] $ConsumerRoot,

    [Parameter(Mandatory = $true)]
    [string] $Product,

    [Parameter(Mandatory = $true)]
    [string] $ScratchRoot,

    [Parameter(Mandatory = $false)]
    [string] $NuGetPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

<#
.SYNOPSIS
    Prepares and verifies the UIKitUltra Windows ARM64 native bridge from source.

.DESCRIPTION
    This package-owned command implements the accepted Route B prerequisite.

    Build proves that ConsumerRoot resolves this exact UIKitUltra checkout,
    restores the checked-in native package pins, builds the Release|ARM64
    bridge and direct native canary, verifies provenance, AA64, the exact
    export surface and ABI v1, then compiles and links the selected external
    Swift product.

    NativeCanary performs the same source-first native preparation but requires
    the visible Explorer session before it invokes the reviewed direct native
    canary. It never treats SSH/Session 0 as the default runtime path.

    The emitted handoff JSON is provenance for the live invocation only. The
    scratch root is deleted before the command returns, so W1 must rerun this
    command to prepare a fresh verified DLL. This prerequisite does not prove
    Swift production DLL loading and does not set ULTRA_WIN_BRIDGE_DLL as
    evidence of Swift runtime consumption.

.PARAMETER ConsumerRoot
    Absolute root of an external SwiftPM consumer.

.PARAMETER Product
    SwiftPM product selected for Build. It is also required for NativeCanary so
    every invocation records a complete consumer/provenance request.

.PARAMETER ScratchRoot
    Absolute caller-selected non-existing scratch root owned by this invocation.
    It must be outside UIKitUltra and ConsumerRoot.

.PARAMETER NuGetPath
    Optional absolute path to an installed nuget.exe. If omitted, an installed
    NuGet executable is discovered without hard-coding a Visual Studio edition
    or NuGet version.
#>

$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$script:ScratchCreated = $false
$script:ExitCode = 0
$script:Transcript = New-Object System.Collections.Generic.List[string]

function Write-Trace {
    param([Parameter(Mandatory = $true)][string] $Message)
    $script:Transcript.Add($Message)
    [Console]::Out.WriteLine($Message)
}

function Throw-Contract {
    param([Parameter(Mandatory = $true)][string] $Message)
    throw [System.InvalidOperationException]::new("ultra-win: $Message")
}

function Get-FullPath {
    param(
        [Parameter(Mandatory = $true)][string] $Path,
        [Parameter(Mandatory = $true)][string] $Name
    )

    if ([string]::IsNullOrWhiteSpace($Path)) {
        Throw-Contract "$Name must not be empty."
    }
    if (-not [System.IO.Path]::IsPathRooted($Path)) {
        Throw-Contract "$Name must be an absolute path: $Path"
    }
    return [System.IO.Path]::GetFullPath($Path)
}

function Remove-TrailingSeparator {
    param([Parameter(Mandatory = $true)][string] $Path)

    $value = $Path
    while ($value.Length -gt 3 -and ($value.EndsWith("\") -or $value.EndsWith("/"))) {
        $value = $value.Substring(0, $value.Length - 1)
    }
    return $value
}

function Get-ComparablePath {
    param([Parameter(Mandatory = $true)][string] $Path)

    $full = Remove-TrailingSeparator (Get-FullPath $Path "path")
    $normalized = $full.Replace("/", "\")

    if ($normalized -match "^([A-Za-z]):\\") {
        $driveName = $matches[1]
        $drive = Get-PSDrive -Name $driveName -PSProvider FileSystem -ErrorAction SilentlyContinue
        if ($null -ne $drive -and -not [string]::IsNullOrWhiteSpace($drive.DisplayRoot)) {
            $suffix = $normalized.Substring(3)
            $normalized = (Remove-TrailingSeparator $drive.DisplayRoot) + "\" + $suffix
        }
    }

    return (Remove-TrailingSeparator $normalized).ToLowerInvariant()
}

function Test-PathWithin {
    param(
        [Parameter(Mandatory = $true)][string] $Candidate,
        [Parameter(Mandatory = $true)][string] $Root
    )

    $candidateComparable = Get-ComparablePath $Candidate
    $rootComparable = Get-ComparablePath $Root
    if ($candidateComparable -eq $rootComparable) {
        return $true
    }
    return $candidateComparable.StartsWith(
        $rootComparable + "\",
        [System.StringComparison]::OrdinalIgnoreCase
    )
}

function Get-Sha256 {
    param([Parameter(Mandatory = $true)][string] $Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        Throw-Contract "required file is missing: $Path"
    }

    $stream = $null
    $sha = $null
    try {
        $stream = [System.IO.File]::OpenRead($Path)
        $sha = [System.Security.Cryptography.SHA256]::Create()
        $hash = $sha.ComputeHash($stream)
        return ([System.BitConverter]::ToString($hash)).Replace("-", "").ToLowerInvariant()
    }
    finally {
        if ($null -ne $sha) {
            $sha.Dispose()
        }
        if ($null -ne $stream) {
            $stream.Dispose()
        }
    }
}

function Get-TextSha256 {
    param([Parameter(Mandatory = $true)][string] $Text)

    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $script:Utf8NoBom.GetBytes($Text)
        $hash = $sha.ComputeHash($bytes)
        return ([System.BitConverter]::ToString($hash)).Replace("-", "").ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
    }
}

function Write-Utf8File {
    param(
        [Parameter(Mandatory = $true)][string] $Path,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string] $Content
    )
    [System.IO.File]::WriteAllText($Path, $Content, $script:Utf8NoBom)
}

function ConvertTo-WindowsArgument {
    param([AllowEmptyString()][string] $Value)

    if ($null -eq $Value -or $Value.Length -eq 0) {
        return '""'
    }
    if ($Value -notmatch '[\s"]') {
        return $Value
    }

    $builder = New-Object System.Text.StringBuilder
    [void] $builder.Append('"')
    $backslashes = 0

    foreach ($character in $Value.ToCharArray()) {
        if ($character -eq '\') {
            $backslashes += 1
            continue
        }

        if ($character -eq '"') {
            if ($backslashes -gt 0) {
                [void] $builder.Append(('\' * ($backslashes * 2)))
                $backslashes = 0
            }
            [void] $builder.Append('\"')
            continue
        }

        if ($backslashes -gt 0) {
            [void] $builder.Append(('\' * $backslashes))
            $backslashes = 0
        }
        [void] $builder.Append($character)
    }

    if ($backslashes -gt 0) {
        [void] $builder.Append(('\' * ($backslashes * 2)))
    }

    [void] $builder.Append('"')
    return $builder.ToString()
}

function Format-CommandLine {
    param(
        [Parameter(Mandatory = $true)][string] $FilePath,
        [Parameter(Mandatory = $true)][string[]] $Arguments
    )

    $items = New-Object System.Collections.Generic.List[string]
    $items.Add((ConvertTo-WindowsArgument $FilePath))
    foreach ($argument in $Arguments) {
        $items.Add((ConvertTo-WindowsArgument $argument))
    }
    return ($items -join " ")
}

function Invoke-Captured {
    param(
        [Parameter(Mandatory = $true)][string] $Name,
        [Parameter(Mandatory = $true)][string] $FilePath,
        [Parameter(Mandatory = $true)][string[]] $Arguments,
        [Parameter(Mandatory = $true)][string] $WorkingDirectory,
        [Parameter(Mandatory = $true)][string] $LogPath,
        [Parameter(Mandatory = $false)][hashtable] $Environment
    )

    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) {
        Throw-Contract "$Name executable is missing: $FilePath"
    }

    $commandLine = Format-CommandLine $FilePath $Arguments
    Write-Trace "ULTRA_WIN_COMMAND[$Name]=$commandLine"

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $FilePath
    $startInfo.Arguments = (($Arguments | ForEach-Object { ConvertTo-WindowsArgument $_ }) -join " ")
    $startInfo.WorkingDirectory = $WorkingDirectory
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true

    if ($null -ne $Environment) {
        foreach ($key in $Environment.Keys) {
            $startInfo.EnvironmentVariables[$key] = [string] $Environment[$key]
        }
    }

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $startInfo
    try {
        if (-not $process.Start()) {
            Throw-Contract "$Name failed to start."
        }
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        $process.WaitForExit()
        $stdout = $stdoutTask.Result
        $stderr = $stderrTask.Result
        $exitCode = $process.ExitCode
    }
    finally {
        $process.Dispose()
    }

    $log = @(
        "NAME=$Name"
        "COMMAND=$commandLine"
        "EXIT_CODE=$exitCode"
        "----- STDOUT -----"
        $stdout
        "----- STDERR -----"
        $stderr
    ) -join [Environment]::NewLine
    Write-Utf8File $LogPath $log

    Write-Trace "ULTRA_WIN_EXIT[$Name]=$exitCode"
    Write-Trace "ULTRA_WIN_LOG[$Name]=$LogPath"

    return [pscustomobject]@{
        Name = $Name
        CommandLine = $commandLine
        ExitCode = $exitCode
        Stdout = $stdout
        Stderr = $stderr
        LogPath = $LogPath
    }
}

function Require-Success {
    param(
        [Parameter(Mandatory = $true)] $Result,
        [Parameter(Mandatory = $true)][string] $Diagnostic
    )

    if ($Result.ExitCode -ne 0) {
        $details = $Result.Stderr
        if ([string]::IsNullOrWhiteSpace($details)) {
            $details = $Result.Stdout
        }
        Throw-Contract "$Diagnostic Exit=$($Result.ExitCode). Output: $details"
    }
}

function Get-FileVersion {
    param([Parameter(Mandatory = $true)][string] $Path)
    return [System.Diagnostics.FileVersionInfo]::GetVersionInfo($Path).FileVersion
}

function Find-VsWhere {
    $candidates = New-Object System.Collections.Generic.List[string]
    $programFilesX86 = [Environment]::GetFolderPath([Environment+SpecialFolder]::ProgramFilesX86)
    $programFiles = [Environment]::GetFolderPath([Environment+SpecialFolder]::ProgramFiles)

    if (-not [string]::IsNullOrWhiteSpace($programFilesX86)) {
        $candidates.Add((Join-Path $programFilesX86 "Microsoft Visual Studio\Installer\vswhere.exe"))
    }
    if (-not [string]::IsNullOrWhiteSpace($programFiles)) {
        $candidates.Add((Join-Path $programFiles "Microsoft Visual Studio\Installer\vswhere.exe"))
    }

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return [System.IO.Path]::GetFullPath($candidate)
        }
    }

    Throw-Contract "Visual Studio Installer vswhere.exe was not found."
}

function Find-NuGet {
    param([string] $RequestedPath)

    if (-not [string]::IsNullOrWhiteSpace($RequestedPath)) {
        $absolute = Get-FullPath $RequestedPath "NuGetPath"
        if (-not (Test-Path -LiteralPath $absolute -PathType Leaf)) {
            Throw-Contract "NuGetPath does not exist: $absolute"
        }
        return $absolute
    }

    $command = Get-Command nuget.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -ne $command) {
        return [System.IO.Path]::GetFullPath($command.Source)
    }

    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $programRoot = Join-Path $env:LOCALAPPDATA "Programs\NuGet"
        if (Test-Path -LiteralPath $programRoot -PathType Container) {
            $installed = Get-ChildItem -LiteralPath $programRoot -Filter "nuget.exe" -File -Recurse -ErrorAction SilentlyContinue |
                Sort-Object FullName -Descending |
                Select-Object -First 1
            if ($null -ne $installed) {
                return [System.IO.Path]::GetFullPath($installed.FullName)
            }
        }
    }

    Throw-Contract "NuGet was not discovered. Install a supported standalone NuGet CLI or pass -NuGetPath with an absolute installed path."
}

function Find-Swift {
    $command = Get-Command swift.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $command) {
        Throw-Contract "swift.exe was not found in the current Windows development environment."
    }
    return [System.IO.Path]::GetFullPath($command.Source)
}

function Get-VsEnvironment {
    param(
        [Parameter(Mandatory = $true)][string] $VsDevCmd,
        [Parameter(Mandatory = $true)][string] $Scratch
    )

    $wrapper = Join-Path $Scratch "capture-vs-arm64-environment.cmd"
    $wrapperBody = @"
@echo off
call "$VsDevCmd" -no_logo -arch=arm64 -host_arch=arm64
if errorlevel 1 exit /b %errorlevel%
set
"@
    Write-Utf8File $wrapper $wrapperBody

    $result = Invoke-Captured -Name "vsdevcmd" -FilePath $env:ComSpec -Arguments @("/d", "/c", $wrapper) -WorkingDirectory $Scratch -LogPath (Join-Path $Scratch "vsdevcmd.log")
    Require-Success $result "Visual Studio ARM64 developer environment initialization failed."

    $environment = @{}
    foreach ($line in ($result.Stdout -split "\r?\n")) {
        if ($line -match "^([^=][^=]*)=(.*)$") {
            $environment[$matches[1]] = $matches[2]
        }
    }

    foreach ($required in @("VCToolsInstallDir", "VSCMD_ARG_HOST_ARCH", "VSCMD_ARG_TGT_ARCH")) {
        if (-not $environment.ContainsKey($required) -or [string]::IsNullOrWhiteSpace($environment[$required])) {
            Throw-Contract "Visual Studio environment did not provide $required."
        }
    }

    if ($environment["VSCMD_ARG_HOST_ARCH"] -ne "arm64" -or $environment["VSCMD_ARG_TGT_ARCH"] -ne "arm64") {
        Throw-Contract "Visual Studio environment is not ARM64-host/ARM64-target."
    }

    return $environment
}

function Get-SourceFingerprint {
    param([Parameter(Mandatory = $true)][string] $Root)

    $records = New-Object System.Collections.Generic.List[object]
    $files = Get-ChildItem -LiteralPath $Root -File -Recurse -ErrorAction SilentlyContinue | Sort-Object FullName

    foreach ($file in $files) {
        $relative = $file.FullName.Substring($Root.Length).TrimStart("\", "/")
        if ($relative.StartsWith(".build\", [System.StringComparison]::OrdinalIgnoreCase) -or
            $relative.StartsWith(".git\", [System.StringComparison]::OrdinalIgnoreCase) -or
            $relative.StartsWith(".swiftpm\", [System.StringComparison]::OrdinalIgnoreCase) -or
            $relative.Equals("Package.resolved", [System.StringComparison]::OrdinalIgnoreCase)) {
            continue
        }

        $records.Add([pscustomobject]@{
            Path = $relative.Replace("\", "/")
            Sha256 = (Get-Sha256 $file.FullName)
        })
    }

    $canonical = (($records | ForEach-Object { "$($_.Path)=$($_.Sha256)" }) -join [Environment]::NewLine)
    return [pscustomobject]@{
        Sha256 = (Get-TextSha256 $canonical)
        Files = $records
    }
}

function Get-UIKitUltraNode {
    param([Parameter(Mandatory = $true)] $RootNode)

    $foundNodes = New-Object System.Collections.Generic.List[object]

    function Visit-DependencyNode {
        param($Node)

        if ($null -eq $Node) {
            return
        }

        $identity = $null
        $nodeName = $null
        if ($Node.PSObject.Properties.Name -contains "identity") {
            $identity = [string] $Node.identity
        }
        if ($Node.PSObject.Properties.Name -contains "name") {
            $nodeName = [string] $Node.name
        }

        $isUIKitUltra = $false
        if (-not [string]::IsNullOrWhiteSpace($identity) -and $identity.ToLowerInvariant() -eq "uikitultra") {
            $isUIKitUltra = $true
        }
        if (-not [string]::IsNullOrWhiteSpace($nodeName) -and $nodeName.ToLowerInvariant() -eq "uikitultra") {
            $isUIKitUltra = $true
        }
        if ($isUIKitUltra) {
            $foundNodes.Add($Node)
        }

        if ($Node.PSObject.Properties.Name -contains "dependencies" -and $null -ne $Node.dependencies) {
            foreach ($dependency in $Node.dependencies) {
                Visit-DependencyNode $dependency
            }
        }
    }

    Visit-DependencyNode $RootNode
    return $foundNodes.ToArray()
}

function Invoke-Arm64AbiProbe {
    param(
        [Parameter(Mandatory = $true)][string] $ClPath,
        [Parameter(Mandatory = $true)][string] $LinkPath,
        [Parameter(Mandatory = $true)][hashtable] $Environment,
        [Parameter(Mandatory = $true)][string] $Scratch,
        [Parameter(Mandatory = $true)][string] $DllPath,
        [Parameter(Mandatory = $true)][string] $LogsRoot
    )

    $probeSource = Join-Path $Scratch "abi-probe.cpp"
    $probeObject = Join-Path $Scratch "abi-probe.obj"
    $probeExe = Join-Path $Scratch "abi-probe.exe"

    $source = @'
#include <Windows.h>
#include <cstdint>
#include <iostream>

using AbiVersionFn = std::uint32_t(__cdecl*)();

int wmain(int argc, wchar_t** argv) {
    if (argc != 2 || argv[1] == nullptr || argv[1][0] == L'\0') {
        std::wcerr << L"abi-probe: expected one absolute DLL path\n";
        return 2;
    }

    HMODULE module = LoadLibraryW(argv[1]);
    if (module == nullptr) {
        std::wcerr << L"abi-probe: LoadLibraryW failed: " << GetLastError() << L"\n";
        return 3;
    }

    const auto address = GetProcAddress(module, "UltraWinBridgeABIVersion");
    if (address == nullptr) {
        std::wcerr << L"abi-probe: UltraWinBridgeABIVersion export missing: " << GetLastError() << L"\n";
        FreeLibrary(module);
        return 4;
    }

    const auto version = reinterpret_cast<AbiVersionFn>(address)();
    std::wcout << version << L"\n";
    FreeLibrary(module);
    return 0;
}
'@
    Write-Utf8File $probeSource $source

    $compile = Invoke-Captured -Name "abi-probe-compile" -FilePath $ClPath -Arguments @(
        "/nologo",
        "/std:c++17",
        "/EHsc",
        "/W4",
        "/MD",
        "/c",
        "/Fo$probeObject",
        $probeSource
    ) -WorkingDirectory $Scratch -LogPath (Join-Path $LogsRoot "abi-probe-compile.log") -Environment $Environment
    Require-Success $compile "ARM64 ABI probe compilation failed."

    $linkResult = Invoke-Captured -Name "abi-probe-link" -FilePath $LinkPath -Arguments @(
        "/NOLOGO",
        "/MACHINE:ARM64",
        "/SUBSYSTEM:CONSOLE",
        "/INCREMENTAL:NO",
        "/OUT:$probeExe",
        $probeObject,
        "Kernel32.lib"
    ) -WorkingDirectory $Scratch -LogPath (Join-Path $LogsRoot "abi-probe-link.log") -Environment $Environment
    Require-Success $linkResult "ARM64 ABI probe link failed."

    $abiRuntimeDirectory = [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetFullPath($DllPath))
    if ([string]::IsNullOrWhiteSpace($abiRuntimeDirectory) -or -not (Test-Path -LiteralPath $abiRuntimeDirectory -PathType Container)) {
        Throw-Contract "ARM64 ABI probe runtime directory is invalid: $abiRuntimeDirectory"
    }
    Write-Trace "ULTRA_WIN_ABI_PROBE_RUNTIME_DIRECTORY=$abiRuntimeDirectory"

    $run = Invoke-Captured -Name "abi-probe-run" -FilePath $probeExe -Arguments @($DllPath) -WorkingDirectory $abiRuntimeDirectory -LogPath (Join-Path $LogsRoot "abi-probe-run.log") -Environment $Environment
    Require-Success $run "ARM64 ABI probe failed."

    if (-not [string]::IsNullOrWhiteSpace($run.Stderr)) {
        Throw-Contract "ARM64 ABI probe produced unexpected stderr: $($run.Stderr)"
    }

    $value = $run.Stdout.Trim()
    if ($value -notmatch "^[0-9]+$") {
        Throw-Contract "ARM64 ABI probe returned a non-numeric ABI value: '$value'"
    }

    return [uint32] $value
}

function Get-PackagePins {
    param([Parameter(Mandatory = $true)][string] $PackagesConfig)

    [xml] $document = Get-Content -LiteralPath $PackagesConfig -Raw
    $pins = New-Object System.Collections.Generic.List[object]
    foreach ($package in $document.packages.package) {
        $pins.Add([pscustomobject]@{
            Id = [string] $package.id
            Version = [string] $package.version
        })
    }

    if ($pins.Count -eq 0) {
        Throw-Contract "packages.config contains no package pins."
    }
    return $pins.ToArray()
}

function Get-RestoredPackageRecords {
    param(
        [Parameter(Mandatory = $true)][object[]] $Pins,
        [Parameter(Mandatory = $true)][string] $PackagesRoot
    )

    $records = New-Object System.Collections.Generic.List[object]
    foreach ($pin in ($Pins | Sort-Object Id)) {
        $directory = Join-Path $PackagesRoot "$($pin.Id).$($pin.Version)"
        if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
            Throw-Contract "restored package directory is missing: $directory"
        }

        $expectedName = "$($pin.Id).$($pin.Version).nupkg"
        $nupkgs = @(Get-ChildItem -LiteralPath $directory -Filter "*.nupkg" -File |
            Where-Object { $_.Name -ieq $expectedName })

        if ($nupkgs.Count -ne 1) {
            Throw-Contract "expected exactly one restored nupkg named $expectedName under $directory; found $($nupkgs.Count)."
        }

        $records.Add([pscustomobject]@{
            Id = $pin.Id
            Version = $pin.Version
            Sha256 = (Get-Sha256 $nupkgs[0].FullName)
        })
    }
    return $records.ToArray()
}

function New-Provenance {
    param(
        [Parameter(Mandatory = $true)][hashtable] $InputHashes,
        [Parameter(Mandatory = $true)][object[]] $PackageRecords,
        [Parameter(Mandatory = $true)][hashtable] $Tools,
        [Parameter(Mandatory = $true)][string] $ConsumerPackagePath
    )

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("schema=UltraWinRouteB/1")
    $lines.Add("architecture=ARM64")
    $lines.Add("configuration=Release")
    $lines.Add("abi=1")
    $lines.Add("consumerPackagePath=$ConsumerPackagePath")

    foreach ($key in ($InputHashes.Keys | Sort-Object)) {
        $lines.Add("input:$key=$($InputHashes[$key])")
    }
    foreach ($key in ($Tools.Keys | Sort-Object)) {
        $lines.Add("tool:$key=$($Tools[$key])")
    }
    foreach ($package in ($PackageRecords | Sort-Object Id)) {
        $lines.Add("package:$($package.Id)=$($package.Version):$($package.Sha256)")
    }

    $canonical = ($lines -join [Environment]::NewLine) + [Environment]::NewLine
    return [pscustomobject]@{
        Fingerprint = (Get-TextSha256 $canonical)
        Canonical = $canonical
    }
}

function Test-InteractiveExplorerSession {
    $current = (Get-Process -Id $PID).SessionId
    $explorers = @(Get-Process explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $current })

    if ($explorers.Count -eq 0) {
        Throw-Contract "NativeCanary requires the visible Explorer session. Current SessionId=$current has no matching explorer.exe. Do not run NativeCanary over SSH/Session 0."
    }

    Write-Trace "ULTRA_WIN_INTERACTIVE_SESSION=$current"
    return $current
}

$scriptPath = [System.IO.Path]::GetFullPath($MyInvocation.MyCommand.Path)
$toolsWinRoot = Split-Path -Parent $scriptPath
$packageRoot = [System.IO.Path]::GetFullPath((Join-Path $toolsWinRoot "..\.."))
$consumerRootFull = Get-FullPath $ConsumerRoot "ConsumerRoot"
$scratchRootFull = Get-FullPath $ScratchRoot "ScratchRoot"

$consumerResolvedPath = Join-Path $consumerRootFull "Package.resolved"
$consumerBuildPath = Join-Path $consumerRootFull ".build"
$consumerSwiftPmPath = Join-Path $consumerRootFull ".swiftpm"
$consumerResolvedExisted = Test-Path -LiteralPath $consumerResolvedPath -PathType Leaf
$consumerBuildExisted = Test-Path -LiteralPath $consumerBuildPath -PathType Container
$consumerSwiftPmExisted = Test-Path -LiteralPath $consumerSwiftPmPath -PathType Container
$consumerResolvedPreHash = $null

try {
    if ($env:OS -ne "Windows_NT") {
        Throw-Contract "this command is Windows-only."
    }

    if ($Product -notmatch "^[A-Za-z0-9_.-]+$") {
        Throw-Contract "Product contains unsupported characters: $Product"
    }

    if (-not (Test-Path -LiteralPath $packageRoot -PathType Container)) {
        Throw-Contract "resolved package root does not exist: $packageRoot"
    }
    if (-not (Test-Path -LiteralPath $consumerRootFull -PathType Container)) {
        Throw-Contract "ConsumerRoot does not exist: $consumerRootFull"
    }
    if ((Get-ComparablePath $consumerRootFull) -eq (Get-ComparablePath $packageRoot)) {
        Throw-Contract "ConsumerRoot must be an external consumer, not the UIKitUltra package root."
    }

    if (Test-Path -LiteralPath $scratchRootFull) {
        Throw-Contract "ScratchRoot must not pre-exist; stale or shared scratch is forbidden: $scratchRootFull"
    }
    if (Test-PathWithin $scratchRootFull $packageRoot) {
        Throw-Contract "ScratchRoot must be outside UIKitUltra: $scratchRootFull"
    }
    if (Test-PathWithin $scratchRootFull $consumerRootFull) {
        Throw-Contract "ScratchRoot must be outside ConsumerRoot: $scratchRootFull"
    }

    $processor = Get-CimInstance Win32_Processor | Select-Object -First 1
    if ($null -eq $processor -or [int] $processor.Architecture -ne 12) {
        Throw-Contract "unsupported host architecture; Windows ARM64 is required."
    }

    if ($Action -eq "NativeCanary") {
        [void] (Test-InteractiveExplorerSession)
    }

    New-Item -ItemType Directory -Path $scratchRootFull -ErrorAction Stop | Out-Null
    $script:ScratchCreated = $true

    $logsRoot = Join-Path $scratchRootFull "logs"
    $packagesRoot = Join-Path $scratchRootFull "packages"
    $outRoot = Join-Path $scratchRootFull "out"
    $objRoot = Join-Path $scratchRootFull "obj"
    $generatedRoot = Join-Path $scratchRootFull "generated"
    $canaryObjectRoot = Join-Path $scratchRootFull "canary-obj"
    $swiftScratch = Join-Path $scratchRootFull "swiftpm"

    foreach ($directory in @($logsRoot, $packagesRoot, $outRoot, $objRoot, $generatedRoot, $canaryObjectRoot, $swiftScratch)) {
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
    }

    Write-Trace "ULTRA_WIN_ACTION=$Action"
    Write-Trace "ULTRA_WIN_PACKAGE_ROOT=$packageRoot"
    Write-Trace "ULTRA_WIN_CONSUMER_ROOT=$consumerRootFull"
    Write-Trace "ULTRA_WIN_PRODUCT=$Product"
    Write-Trace "ULTRA_WIN_SCRATCH_ROOT=$scratchRootFull"

    $approvedInputs = [ordered]@{
        "Package.swift" = (Join-Path $packageRoot "Package.swift")
        "Sources/WinRuntimeBridge/UltraWinBridge.cpp" = (Join-Path $packageRoot "Sources\WinRuntimeBridge\UltraWinBridge.cpp")
        "Sources/WinRuntimeBridge/UltraWinBridge.h" = (Join-Path $packageRoot "Sources\WinRuntimeBridge\UltraWinBridge.h")
        "Tools/Win/UltraWinBridge.vcxproj" = (Join-Path $packageRoot "Tools\Win\UltraWinBridge.vcxproj")
        "Tools/Win/UltraWinCanary.cpp" = (Join-Path $packageRoot "Tools\Win\UltraWinCanary.cpp")
        "Tools/Win/packages.config" = (Join-Path $packageRoot "Tools\Win\packages.config")
        "Tools/Win/ultra-win.ps1" = $scriptPath
    }

    $inputHashes = @{}
    foreach ($entry in $approvedInputs.GetEnumerator()) {
        $inputHashes[$entry.Key] = Get-Sha256 $entry.Value
        Write-Trace "ULTRA_WIN_INPUT_SHA256[$($entry.Key)]=$($inputHashes[$entry.Key])"
    }

    $consumerPackageSwift = Join-Path $consumerRootFull "Package.swift"
    if (-not (Test-Path -LiteralPath $consumerPackageSwift -PathType Leaf)) {
        Throw-Contract "ConsumerRoot does not contain Package.swift: $consumerRootFull"
    }
    $consumerSourceBefore = Get-SourceFingerprint $consumerRootFull

    if ($consumerResolvedExisted) {
        $consumerResolvedPreHash = Get-Sha256 $consumerResolvedPath
    }

    $vswhere = Find-VsWhere
    $vswhereResult = Invoke-Captured -Name "vswhere" -FilePath $vswhere -Arguments @("-latest", "-products", "*", "-requires", "Microsoft.VisualStudio.Component.VC.Tools.ARM64", "-format", "json") -WorkingDirectory $scratchRootFull -LogPath (Join-Path $logsRoot "vswhere.log")
    Require-Success $vswhereResult "Visual Studio ARM64 discovery failed."

    $vsInstallations = @($vswhereResult.Stdout | ConvertFrom-Json)
    if ($vsInstallations.Count -ne 1) {
        Throw-Contract "Visual Studio discovery must return exactly one latest ARM64-capable installation; found $($vsInstallations.Count)."
    }

    $vsInstallation = $vsInstallations[0]
    $vsRoot = [System.IO.Path]::GetFullPath([string] $vsInstallation.installationPath)
    $vsVersion = [string] $vsInstallation.installationVersion
    $vsDevCmd = Join-Path $vsRoot "Common7\Tools\VsDevCmd.bat"
    $msbuild = Join-Path $vsRoot "MSBuild\Current\Bin\arm64\MSBuild.exe"

    if (-not (Test-Path -LiteralPath $vsDevCmd -PathType Leaf)) {
        Throw-Contract "VsDevCmd.bat is missing from discovered Visual Studio installation: $vsDevCmd"
    }
    if (-not (Test-Path -LiteralPath $msbuild -PathType Leaf)) {
        Throw-Contract "ARM64 MSBuild is missing from discovered Visual Studio installation: $msbuild"
    }

    $nuget = Find-NuGet $NuGetPath
    $swift = Find-Swift
    $vsEnvironment = Get-VsEnvironment $vsDevCmd $scratchRootFull

    if (-not $vsEnvironment.ContainsKey("WindowsSDKVersion") -or [string]::IsNullOrWhiteSpace([string] $vsEnvironment["WindowsSDKVersion"])) {
        Throw-Contract "Visual Studio environment did not provide WindowsSDKVersion."
    }
    $windowsSdkVersion = ([string] $vsEnvironment["WindowsSDKVersion"]).TrimEnd("\")
    if ($windowsSdkVersion -ne "10.0.26100.0") {
        Throw-Contract "Windows SDK 10.0.26100.0 is required; selected '$windowsSdkVersion'."
    }

    $vcToolsRoot = [string] $vsEnvironment["VCToolsInstallDir"]
    $cl = Join-Path $vcToolsRoot "bin\HostARM64\arm64\cl.exe"
    $link = Join-Path $vcToolsRoot "bin\HostARM64\arm64\link.exe"
    $dumpbin = Join-Path $vcToolsRoot "bin\HostARM64\arm64\dumpbin.exe"

    foreach ($tool in @($cl, $link, $dumpbin)) {
        if (-not (Test-Path -LiteralPath $tool -PathType Leaf)) {
            Throw-Contract "required ARM64 Visual C++ tool is missing: $tool"
        }
    }

    $swiftVersionResult = Invoke-Captured -Name "swift-version" -FilePath $swift -Arguments @("--version") -WorkingDirectory $scratchRootFull -LogPath (Join-Path $logsRoot "swift-version.log") -Environment $vsEnvironment
    Require-Success $swiftVersionResult "swift --version failed."

    $msbuildVersionResult = Invoke-Captured -Name "msbuild-version" -FilePath $msbuild -Arguments @("-version", "-nologo") -WorkingDirectory $scratchRootFull -LogPath (Join-Path $logsRoot "msbuild-version.log") -Environment $vsEnvironment
    Require-Success $msbuildVersionResult "MSBuild version query failed."

    $tools = @{
        "vswhere.sha256" = (Get-Sha256 $vswhere)
        "visualstudio.installationVersion" = $vsVersion
        "msbuild.fileVersion" = (Get-FileVersion $msbuild)
        "cl.fileVersion" = (Get-FileVersion $cl)
        "link.fileVersion" = (Get-FileVersion $link)
        "dumpbin.fileVersion" = (Get-FileVersion $dumpbin)
        "nuget.fileVersion" = (Get-FileVersion $nuget)
        "nuget.sha256" = (Get-Sha256 $nuget)
        "swift.sha256" = (Get-Sha256 $swift)
        "swift.version" = (($swiftVersionResult.Stdout -split "\r?\n") -join " ").Trim()
        "windowsSdk" = $windowsSdkVersion
        "v143" = $vcToolsRoot
    }

    foreach ($toolKey in ($tools.Keys | Sort-Object)) {
        Write-Trace "ULTRA_WIN_TOOL[$toolKey]=$($tools[$toolKey])"
    }

    $graphArguments = @("package")
    if ($consumerResolvedExisted) {
        $graphArguments += "--disable-automatic-resolution"
    }
    $graphArguments += @("show-dependencies", "--format", "json")

    $graphResult = Invoke-Captured -Name "swift-show-dependencies" -FilePath $swift -Arguments $graphArguments -WorkingDirectory $consumerRootFull -LogPath (Join-Path $logsRoot "swift-show-dependencies.log") -Environment $vsEnvironment
    Require-Success $graphResult "SwiftPM dependency graph discovery failed; fixed .build/checkouts guessing is forbidden."

    try {
        $graph = $graphResult.Stdout | ConvertFrom-Json
    }
    catch {
        Throw-Contract "SwiftPM dependency graph was not valid JSON: $($_.Exception.Message)"
    }

    $uikitUltraNodes = @(Get-UIKitUltraNode $graph)
    if ($uikitUltraNodes.Count -ne 1) {
        Throw-Contract "consumer dependency graph must contain exactly one UIKitUltra node; found $($uikitUltraNodes.Count)."
    }

    $uikitUltraNode = $uikitUltraNodes[0]
    if (-not ($uikitUltraNode.PSObject.Properties.Name -contains "path") -or [string]::IsNullOrWhiteSpace([string] $uikitUltraNode.path)) {
        Throw-Contract "resolved UIKitUltra dependency node did not expose a checkout/path; exact package-root proof is unavailable."
    }

    $graphPackagePath = [string] $uikitUltraNode.path
    if ([System.IO.Path]::IsPathRooted($graphPackagePath)) {
        $consumerPackagePath = [System.IO.Path]::GetFullPath($graphPackagePath)
    }
    else {
        $consumerPackagePath = [System.IO.Path]::GetFullPath((Join-Path $consumerRootFull $graphPackagePath))
    }

    if ((Get-ComparablePath $consumerPackagePath) -ne (Get-ComparablePath $packageRoot)) {
        Throw-Contract "consumer resolved UIKitUltra at '$consumerPackagePath', but this script belongs to '$packageRoot'. Refusing cross-checkout native preparation."
    }
    Write-Trace "ULTRA_WIN_RESOLVED_UIKITULTRA=$consumerPackagePath"

    $packagesConfig = Join-Path $packageRoot "Tools\Win\packages.config"
    $pins = @(Get-PackagePins $packagesConfig)

    $nugetConfig = Join-Path $scratchRootFull "NuGet.Config"
    $nugetConfigBody = @"
<?xml version="1.0" encoding="utf-8"?>
<configuration>
  <packageSources>
    <clear />
    <add key="nuget.org" value="https://api.nuget.org/v3/index.json" protocolVersion="3" />
  </packageSources>
</configuration>
"@
    Write-Utf8File $nugetConfig $nugetConfigBody

    $restoreResult = Invoke-Captured -Name "nuget-restore" -FilePath $nuget -Arguments @("restore", $packagesConfig, "-PackagesDirectory", $packagesRoot, "-Source", "https://api.nuget.org/v3/index.json", "-NonInteractive", "-Verbosity", "detailed", "-ConfigFile", $nugetConfig, "-NoCache") -WorkingDirectory $scratchRootFull -LogPath (Join-Path $logsRoot "nuget-restore.log") -Environment $vsEnvironment
    Require-Success $restoreResult "pinned NuGet restore failed."

    $packageRecords = @(Get-RestoredPackageRecords $pins $packagesRoot)
    if ($packageRecords.Count -ne $pins.Count) {
        Throw-Contract "restored package count does not match packages.config."
    }

    foreach ($package in $packageRecords) {
        Write-Trace "ULTRA_WIN_PACKAGE[$($package.Id)]=$($package.Version):$($package.Sha256)"
    }

    $versionHeader = Join-Path $packagesRoot "Microsoft.WindowsAppSDK.Runtime.2.4.0\include\WindowsAppSDK-VersionInfo.h"
    if (-not (Test-Path -LiteralPath $versionHeader -PathType Leaf)) {
        Throw-Contract "restored WindowsAppSDK-VersionInfo.h is missing: $versionHeader"
    }
    Write-Trace "ULTRA_WIN_VERSION_HEADER_SHA256=$(Get-Sha256 $versionHeader)"

    $provenance = New-Provenance -InputHashes $inputHashes -PackageRecords $packageRecords -Tools $tools -ConsumerPackagePath (Get-ComparablePath $consumerPackagePath)
    Write-Trace "ULTRA_WIN_FINGERPRINT=$($provenance.Fingerprint)"

    $provenancePath = Join-Path $outRoot "UltraWinBridge.provenance.json"
    $provenanceRecord = [ordered]@{
        schema = "UltraWinRouteB/1"
        fingerprint = $provenance.Fingerprint
        architecture = "ARM64"
        configuration = "Release"
        abi = 1
        packageRoot = $packageRoot
        consumerRoot = $consumerRootFull
        resolvedPackagePath = $consumerPackagePath
        inputs = $inputHashes
        tools = $tools
        packages = $packageRecords
    }
    Write-Utf8File $provenancePath ($provenanceRecord | ConvertTo-Json -Depth 12)

    $vcxproj = Join-Path $packageRoot "Tools\Win\UltraWinBridge.vcxproj"
    $commonMsbuildArguments = @(
        $vcxproj,
        "/nologo",
        "/m",
        "/p:Configuration=Release",
        "/p:Platform=ARM64",
        "/p:PlatformToolset=v143",
        "/p:WindowsTargetPlatformVersion=10.0.26100.0",
        "/p:WindowsAppSDKSelfContained=false",
        "/p:UltraScratchRoot=$scratchRootFull",
        "/p:UltraNativePackagesRoot=$packagesRoot",
        "/p:NugetPackageDirectory=$packagesRoot",
        "/p:OutDir=$outRoot\",
        "/p:IntDir=$objRoot\",
        "/p:GeneratedFilesDir=$generatedRoot\"
    )

    $validationResult = Invoke-Captured -Name "msbuild-import-validation" -FilePath $msbuild -Arguments (@($commonMsbuildArguments) + "/t:ValidatePinnedNativeInputs") -WorkingDirectory $toolsWinRoot -LogPath (Join-Path $logsRoot "msbuild-import-validation.log") -Environment $vsEnvironment
    Require-Success $validationResult "native import/toolchain validation failed."

    $expectedDll = [System.IO.Path]::GetFullPath((Join-Path $outRoot "UltraWinBridge.dll"))
    $expectedCanary = [System.IO.Path]::GetFullPath((Join-Path $outRoot "UltraWinCanary.exe"))

    if (Test-Path -LiteralPath $expectedDll) {
        Throw-Contract "stale bridge DLL existed before build in fresh scratch: $expectedDll"
    }
    if (Test-Path -LiteralPath $expectedCanary) {
        Throw-Contract "stale native canary existed before build in fresh scratch: $expectedCanary"
    }

    $buildResult = Invoke-Captured -Name "msbuild-release-arm64" -FilePath $msbuild -Arguments (@($commonMsbuildArguments) + "/t:Rebuild;BuildUltraWinCanary") -WorkingDirectory $toolsWinRoot -LogPath (Join-Path $logsRoot "msbuild-release-arm64.log") -Environment $vsEnvironment
    Require-Success $buildResult "Release|ARM64 bridge/canary build failed."

    $dllCandidates = @(Get-ChildItem -LiteralPath $scratchRootFull -Filter "UltraWinBridge.dll" -File -Recurse)
    if ($dllCandidates.Count -ne 1) {
        Throw-Contract "expected exactly one source-built UltraWinBridge.dll under scratch; found $($dllCandidates.Count)."
    }
    if ((Get-ComparablePath $dllCandidates[0].FullName) -ne (Get-ComparablePath $expectedDll)) {
        Throw-Contract "bridge DLL was produced at an unexpected location: $($dllCandidates[0].FullName); expected $expectedDll"
    }
    if (-not (Test-Path -LiteralPath $expectedCanary -PathType Leaf)) {
        Throw-Contract "expected source-built native canary is missing: $expectedCanary"
    }

    $runtimeCompanionSource = [System.IO.Path]::GetFullPath((Join-Path $packagesRoot "Microsoft.WindowsAppSDK.Foundation.2.3.9\runtimes-framework\win-arm64\native\Microsoft.WindowsAppRuntime.dll"))
    if (-not (Test-Path -LiteralPath $runtimeCompanionSource -PathType Leaf)) {
        Throw-Contract "pinned ARM64 Microsoft.WindowsAppRuntime.dll is missing: $runtimeCompanionSource"
    }
    $runtimeCompanionOut = [System.IO.Path]::GetFullPath((Join-Path $outRoot "Microsoft.WindowsAppRuntime.dll"))

    $runtimeCompanionSourceHeaders = Invoke-Captured -Name "runtime-companion-source-headers" -FilePath $dumpbin -Arguments @("/headers", $runtimeCompanionSource) -WorkingDirectory $outRoot -LogPath (Join-Path $logsRoot "runtime-companion-source-headers.log") -Environment $vsEnvironment
    Require-Success $runtimeCompanionSourceHeaders "pinned Microsoft.WindowsAppRuntime.dll source PE header inspection failed."
    if ($runtimeCompanionSourceHeaders.Stdout -notmatch "(?im)^\s*AA64 machine \(ARM64\)\s*$") {
        Throw-Contract "pinned Microsoft.WindowsAppRuntime.dll is not AA64/ARM64."
    }

    $runtimeCompanionSourceHash = Get-Sha256 $runtimeCompanionSource
    if (Test-Path -LiteralPath $runtimeCompanionOut) {
        if (-not (Test-Path -LiteralPath $runtimeCompanionOut -PathType Leaf)) {
            Throw-Contract "runtime companion output path exists but is not a file: $runtimeCompanionOut"
        }
        $existingRuntimeCompanionHash = Get-Sha256 $runtimeCompanionOut
        if ($existingRuntimeCompanionHash -ne $runtimeCompanionSourceHash) {
            Throw-Contract "runtime companion output differs from pinned source: $runtimeCompanionOut"
        }
    }
    else {
        [System.IO.File]::Copy($runtimeCompanionSource, $runtimeCompanionOut, $false)
    }

    if (-not (Test-Path -LiteralPath $runtimeCompanionOut -PathType Leaf)) {
        Throw-Contract "staged Microsoft.WindowsAppRuntime.dll is missing: $runtimeCompanionOut"
    }
    $runtimeCompanionOutHash = Get-Sha256 $runtimeCompanionOut
    if ($runtimeCompanionOutHash -ne $runtimeCompanionSourceHash) {
        Throw-Contract "staged Microsoft.WindowsAppRuntime.dll SHA-256 does not match pinned source."
    }

    $runtimeCompanionOutHeaders = Invoke-Captured -Name "runtime-companion-out-headers" -FilePath $dumpbin -Arguments @("/headers", $runtimeCompanionOut) -WorkingDirectory $outRoot -LogPath (Join-Path $logsRoot "runtime-companion-out-headers.log") -Environment $vsEnvironment
    Require-Success $runtimeCompanionOutHeaders "staged Microsoft.WindowsAppRuntime.dll PE header inspection failed."
    if ($runtimeCompanionOutHeaders.Stdout -notmatch "(?im)^\s*AA64 machine \(ARM64\)\s*$") {
        Throw-Contract "staged Microsoft.WindowsAppRuntime.dll is not AA64/ARM64."
    }

    Write-Trace "ULTRA_WIN_RUNTIME_COMPANION_SOURCE=$runtimeCompanionSource"
    Write-Trace "ULTRA_WIN_RUNTIME_COMPANION_SOURCE_SHA256=$runtimeCompanionSourceHash"
    Write-Trace "ULTRA_WIN_RUNTIME_COMPANION_OUT=$runtimeCompanionOut"
    Write-Trace "ULTRA_WIN_RUNTIME_COMPANION_OUT_SHA256=$runtimeCompanionOutHash"
    Write-Trace "ULTRA_WIN_RUNTIME_COMPANION_MACHINE=AA64"

    $postInputHashes = @{}
    foreach ($entry in $approvedInputs.GetEnumerator()) {
        $postInputHashes[$entry.Key] = Get-Sha256 $entry.Value
        if ($postInputHashes[$entry.Key] -ne $inputHashes[$entry.Key]) {
            Throw-Contract "source/config fingerprint became stale during the invocation: $($entry.Key)"
        }
    }

    $postProvenance = New-Provenance -InputHashes $postInputHashes -PackageRecords $packageRecords -Tools $tools -ConsumerPackagePath (Get-ComparablePath $consumerPackagePath)
    if ($postProvenance.Fingerprint -ne $provenance.Fingerprint) {
        Throw-Contract "stale source/tool/package fingerprint detected after native build."
    }

    $manifest = Get-Content -LiteralPath $provenancePath -Raw | ConvertFrom-Json
    if ([string] $manifest.fingerprint -ne $provenance.Fingerprint) {
        Throw-Contract "provenance manifest fingerprint does not match current inputs."
    }

    $dllHeaders = Invoke-Captured -Name "dumpbin-bridge-headers" -FilePath $dumpbin -Arguments @("/headers", $expectedDll) -WorkingDirectory $outRoot -LogPath (Join-Path $logsRoot "dumpbin-bridge-headers.log") -Environment $vsEnvironment
    Require-Success $dllHeaders "bridge PE header inspection failed."
    if ($dllHeaders.Stdout -notmatch "(?im)^\s*AA64 machine \(ARM64\)\s*$") {
        Throw-Contract "bridge PE machine is not AA64/ARM64."
    }

    $canaryHeaders = Invoke-Captured -Name "dumpbin-canary-headers" -FilePath $dumpbin -Arguments @("/headers", $expectedCanary) -WorkingDirectory $outRoot -LogPath (Join-Path $logsRoot "dumpbin-canary-headers.log") -Environment $vsEnvironment
    Require-Success $canaryHeaders "native canary PE header inspection failed."
    if ($canaryHeaders.Stdout -notmatch "(?im)^\s*AA64 machine \(ARM64\)\s*$") {
        Throw-Contract "native canary PE machine is not AA64/ARM64."
    }

    $exportsResult = Invoke-Captured -Name "dumpbin-bridge-exports" -FilePath $dumpbin -Arguments @("/exports", $expectedDll) -WorkingDirectory $outRoot -LogPath (Join-Path $logsRoot "dumpbin-bridge-exports.log") -Environment $vsEnvironment
    Require-Success $exportsResult "bridge export inspection failed."

    $requiredExports = @(
        "UltraWinBridgeABIVersion",
        "UltraWinBridgeCanaryCreate",
        "UltraWinBridgeCanaryInspect",
        "UltraWinBridgeCanaryRelease"
    )
    $observedExports = New-Object System.Collections.Generic.List[string]
    foreach ($line in ($exportsResult.Stdout -split "\r?\n")) {
        if ($line -match "^\s+\d+\s+[0-9A-Fa-f]+\s+[0-9A-Fa-f]+\s+([A-Za-z_][A-Za-z0-9_]*)\s+=") {
            $observedExports.Add($matches[1])
        }
    }

    $requiredSorted = @($requiredExports | Sort-Object)
    $observedSorted = @($observedExports | Sort-Object)
    if (($observedSorted -join [Environment]::NewLine) -ne ($requiredSorted -join [Environment]::NewLine)) {
        Throw-Contract "bridge export table mismatch. Required='$($requiredSorted -join ",")'; observed='$($observedSorted -join ",")'."
    }

    $reportedAbi = Invoke-Arm64AbiProbe -ClPath $cl -LinkPath $link -Environment $vsEnvironment -Scratch $scratchRootFull -DllPath $expectedDll -LogsRoot $logsRoot
    if ($reportedAbi -ne 1) {
        Throw-Contract "bridge ABI mismatch: expected v1, reported v$reportedAbi."
    }

    $dllHash = Get-Sha256 $expectedDll
    $canaryHash = Get-Sha256 $expectedCanary
    Write-Trace "ULTRA_WIN_DLL=$expectedDll"
    Write-Trace "ULTRA_WIN_DLL_SHA256=$dllHash"
    Write-Trace "ULTRA_WIN_CANARY=$expectedCanary"
    Write-Trace "ULTRA_WIN_CANARY_SHA256=$canaryHash"
    Write-Trace "ULTRA_WIN_MACHINE=AA64"
    Write-Trace "ULTRA_WIN_ABI=$reportedAbi"
    Write-Trace "ULTRA_WIN_EXPORTS=$($requiredSorted -join ",")"

    if ($Action -eq "NativeCanary") {
        [void] (Test-InteractiveExplorerSession)

        $nativeCanaryResult = Invoke-Captured -Name "native-canary" -FilePath $expectedCanary -Arguments @($expectedDll) -WorkingDirectory $outRoot -LogPath (Join-Path $logsRoot "native-canary.log") -Environment $vsEnvironment
        Require-Success $nativeCanaryResult "direct native canary failed."

        $expectedCanaryLine = "UltraWinCanary: ABI v1; WinUI metadata identity verified; handle released once"
        if ($nativeCanaryResult.Stdout.Trim() -ne $expectedCanaryLine) {
            Throw-Contract "native canary stdout did not match the reviewed success contract. Actual='$($nativeCanaryResult.Stdout.Trim())'"
        }
        if (-not [string]::IsNullOrWhiteSpace($nativeCanaryResult.Stderr)) {
            Throw-Contract "native canary produced unexpected stderr: $($nativeCanaryResult.Stderr)"
        }

        Write-Trace "ULTRA_WIN_NATIVE_CANARY=PASS"
    }
    else {
        $buildArguments = @("build", "--package-path", $consumerRootFull, "--scratch-path", $swiftScratch, "--product", $Product, "-v")
        if ($consumerResolvedExisted) {
            $buildArguments += "--disable-automatic-resolution"
        }

        $consumerBuildResult = Invoke-Captured -Name "swift-consumer-build" -FilePath $swift -Arguments $buildArguments -WorkingDirectory $consumerRootFull -LogPath (Join-Path $logsRoot "swift-consumer-build.log") -Environment $vsEnvironment
        Require-Success $consumerBuildResult "external Swift consumer compile/link failed."
        Write-Trace "ULTRA_WIN_SWIFT_BUILD=PASS"
    }

    $consumerSourceAfter = Get-SourceFingerprint $consumerRootFull
    if ($consumerSourceAfter.Sha256 -ne $consumerSourceBefore.Sha256) {
        Throw-Contract "consumer source/manifest changed during the command; consumer mutation is forbidden."
    }

    if ($consumerResolvedExisted) {
        if (-not (Test-Path -LiteralPath $consumerResolvedPath -PathType Leaf)) {
            Throw-Contract "pre-existing consumer Package.resolved disappeared."
        }
        $resolvedAfter = Get-Sha256 $consumerResolvedPath
        if ($resolvedAfter -ne $consumerResolvedPreHash) {
            Throw-Contract "pre-existing consumer Package.resolved changed; consumer resolution state must be preserved."
        }
    }
    elseif (Test-Path -LiteralPath $consumerResolvedPath -PathType Leaf) {
        Write-Trace "ULTRA_WIN_CREATED_CONSUMER_PACKAGE_RESOLVED=$consumerResolvedPath"
    }

    $handoff = [ordered]@{
        schema = "UltraWinRouteB-Handoff/1"
        action = $Action
        product = $Product
        dll = $expectedDll
        dllSha256 = $dllHash
        fingerprint = $provenance.Fingerprint
        abi = $reportedAbi
        machine = "AA64"
        exports = $requiredSorted
        packageRoot = $packageRoot
        resolvedPackagePath = $consumerPackagePath
        ephemeral = $true
        swiftRuntimeConsumptionProven = $false
    }

    $handoffJson = $handoff | ConvertTo-Json -Compress -Depth 8
    Write-Utf8File (Join-Path $outRoot "UltraWinBridge.handoff.json") $handoffJson
    Write-Trace "ULTRA_WIN_HANDOFF=$handoffJson"
    Write-Trace "ULTRA_WIN_RESULT=PASS"
}
catch {
    $script:ExitCode = 1
    Write-Output "ULTRA_WIN_RESULT=FAIL"
    Write-Output "ULTRA_WIN_DIAGNOSTIC=$($_.Exception.Message)"
}
finally {
    if (-not $consumerResolvedExisted -and (Test-Path -LiteralPath $consumerResolvedPath -PathType Leaf)) {
        try {
            Remove-Item -LiteralPath $consumerResolvedPath -Force -ErrorAction Stop
            Write-Output "ULTRA_WIN_CONSUMER_PACKAGE_RESOLVED_CLEANUP=PASS"
        }
        catch {
            Write-Output "ULTRA_WIN_CONSUMER_PACKAGE_RESOLVED_CLEANUP=FAIL:$($_.Exception.Message)"
            $script:ExitCode = 1
        }
    }

    if (-not $consumerBuildExisted -and (Test-Path -LiteralPath $consumerBuildPath -PathType Container)) {
        try {
            Remove-Item -LiteralPath $consumerBuildPath -Recurse -Force -ErrorAction Stop
            Write-Output "ULTRA_WIN_CONSUMER_BUILD_DIR_CLEANUP=PASS"
        }
        catch {
            Write-Output "ULTRA_WIN_CONSUMER_BUILD_DIR_CLEANUP=FAIL:$($_.Exception.Message)"
            $script:ExitCode = 1
        }
    }

    if (-not $consumerSwiftPmExisted -and (Test-Path -LiteralPath $consumerSwiftPmPath -PathType Container)) {
        try {
            Remove-Item -LiteralPath $consumerSwiftPmPath -Recurse -Force -ErrorAction Stop
            Write-Output "ULTRA_WIN_CONSUMER_SWIFTPM_DIR_CLEANUP=PASS"
        }
        catch {
            Write-Output "ULTRA_WIN_CONSUMER_SWIFTPM_DIR_CLEANUP=FAIL:$($_.Exception.Message)"
            $script:ExitCode = 1
        }
    }

    if ($script:ScratchCreated) {
        try {
            $transcriptPath = Join-Path $scratchRootFull "ultra-win-transcript.txt"
            Write-Utf8File $transcriptPath (($script:Transcript -join [Environment]::NewLine) + [Environment]::NewLine)
            Remove-Item -LiteralPath $scratchRootFull -Recurse -Force -ErrorAction Stop
            if (Test-Path -LiteralPath $scratchRootFull) {
                throw "scratch root still exists after deletion"
            }
            Write-Output "ULTRA_WIN_SCRATCH_CLEANUP=PASS"
        }
        catch {
            Write-Output "ULTRA_WIN_SCRATCH_CLEANUP=FAIL:$($_.Exception.Message)"
            $script:ExitCode = 1
        }
    }
}

exit $script:ExitCode
