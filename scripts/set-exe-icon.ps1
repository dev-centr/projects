<#
.SYNOPSIS
  Embed the app icon into DevCentrProjects.exe (PE resources) with rcedit.

.DESCRIPTION
  The dub windowed build already links assets\windows\projects.res, which carries the icon.
  Run this on a staged exe to stamp it again, so an exe built before the resource existed still gets the icon.
  Same approach as DevCentr Home's scripts\set-exe-icon.ps1.
#>
param(
    [Parameter(Mandatory = $true)][string]$ExePath,
    [string]$IcoPath = "",
    [string]$RceditPath = "",
    [switch]$Quiet
)

$ErrorActionPreference = "Stop"

function Resolve-Rcedit([string]$hint) {
    if ($hint -and (Test-Path -LiteralPath $hint -PathType Leaf)) { return (Resolve-Path $hint).Path }
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA "AgentWorkspace\utilities\rcedit\rcedit-x64.exe"),
        (Join-Path $env:USERPROFILE "AgentWorkspace\utilities\rcedit\rcedit-x64.exe"),
        (Join-Path $PSScriptRoot "rcedit-x64.exe")
    )
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c -PathType Leaf) { return (Resolve-Path $c).Path }
    }
    $cmd = Get-Command rcedit-x64.exe, rcedit.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    return $null
}

if (-not (Test-Path -LiteralPath $ExePath -PathType Leaf)) {
    throw "Exe not found: $ExePath"
}
if (-not $IcoPath) {
    $IcoPath = Join-Path $PSScriptRoot "..\assets\icons\projects.ico"
}
if (-not (Test-Path -LiteralPath $IcoPath -PathType Leaf)) {
    throw "Icon not found: $IcoPath"
}

$rcedit = Resolve-Rcedit $RceditPath
if (-not $rcedit) {
    # No rcedit available: the icon from projects.res linked by dub is already in the exe.
    if (-not $Quiet) { Write-Host "rcedit not found; keeping the icon linked from projects.res in $ExePath" }
    return
}
& $rcedit $ExePath --set-icon $IcoPath
if ($LASTEXITCODE -ne 0) {
    throw "rcedit failed with exit $LASTEXITCODE"
}
if (-not $Quiet) {
    Write-Host "Set icon on $ExePath from $IcoPath"
}
