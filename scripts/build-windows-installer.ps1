#Requires -Version 7
<#
.SYNOPSIS
  Build the DevCentr Projects Windows installer (per-user MSI).

.DESCRIPTION
  1. Compiles assets\windows\projects.rc (icon + version info) with the Windows SDK rc.exe.
  2. Builds the windowed app (dub -c windowed), release, ldc2.
  3. Stamps the icon again with rcedit when available.
  4. Stages the files in dist\stage-msi and builds dist\DevCentrProjects-<version>-x64.msi with WiX.

  This script never installs anything and never touches the Start menu or the registry.

.PARAMETER SkipBuild
  Reuse bin\DevCentrProjects.exe.

.PARAMETER VelloBridgeDir
  Folder that holds vello_bridge.lib / vello_bridge.dll.
#>
[CmdletBinding()]
param(
    [string]$Version = "0.1.0",
    [switch]$SkipBuild,
    [string]$VelloBridgeDir = $(if ($env:VELLO_BRIDGE_DIR) { $env:VELLO_BRIDGE_DIR } else { "Z:\code\github.com\dlang-supplemental\vello-d\vello_bridge\target\release" })
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$repoRoot = (Resolve-Path "$PSScriptRoot\..").Path
$stageDir = Join-Path $repoRoot "dist\stage-msi"
$msiOut   = Join-Path $repoRoot "dist\DevCentrProjects-$Version-x64.msi"
$icon     = Join-Path $repoRoot "assets\icons\projects.ico"

function Find-Rc {
    $kits = "${env:ProgramFiles(x86)}\Windows Kits\10\bin"
    $rc = Get-ChildItem $kits -Recurse -Filter rc.exe -ErrorAction SilentlyContinue |
        Where-Object FullName -match '\\x64\\' | Sort-Object FullName -Descending | Select-Object -First 1
    if ($rc) { return $rc.FullName }
    $llvm = Get-Command llvm-rc -ErrorAction SilentlyContinue
    if ($llvm) { return $llvm.Source }
    throw "No resource compiler found (rc.exe from the Windows SDK, or llvm-rc)."
}

Push-Location $repoRoot
try {
    $rcExe = Find-Rc
    $res = Join-Path $repoRoot "assets\windows\projects.res"
    & $rcExe /nologo /fo $res (Join-Path $repoRoot "assets\windows\projects.rc")
    if ($LASTEXITCODE -ne 0) { throw "rc.exe failed with exit code $LASTEXITCODE" }

    if (-not $SkipBuild) {
        $env:VELLO_BRIDGE_DIR = $VelloBridgeDir
        & dub build -c windowed --compiler=ldc2 --build=release
        if ($LASTEXITCODE -ne 0) { throw "build failed with exit code $LASTEXITCODE" }
    }

    $exe = Join-Path $repoRoot "bin\DevCentrProjects.exe"
    $dll = Join-Path $VelloBridgeDir "vello_bridge.dll"
    foreach ($f in $exe, $dll, $icon, (Join-Path $repoRoot "LICENSE")) {
        if (-not (Test-Path $f)) { throw "Missing required artifact: $f" }
    }

    if (Test-Path $stageDir) { Remove-Item -Recurse -Force $stageDir }
    New-Item -ItemType Directory -Force -Path $stageDir | Out-Null
    Copy-Item $exe, $dll, (Join-Path $repoRoot "LICENSE") -Destination $stageDir -Force

    # The dub build already links projects.res. Stamping again keeps an older exe correct too.
    & (Join-Path $PSScriptRoot "set-exe-icon.ps1") -ExePath (Join-Path $stageDir "DevCentrProjects.exe") -IcoPath $icon -Quiet

    $wxs = Join-Path $repoRoot "packaging\wix\Projects.wxs"
    & wix build $wxs -arch x64 -d "StageDir=$stageDir" -d "IconFile=$icon" -d "ProductVersion=$Version" -o $msiOut
    if ($LASTEXITCODE -ne 0) { throw "wix build failed with exit code $LASTEXITCODE" }

    Write-Host "Built MSI: $msiOut"
}
finally {
    Pop-Location
}
