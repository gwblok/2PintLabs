<#
.SYNOPSIS
Provisions Microsoft Intune Company Portal during DeployR OSD under SYSTEM.

.DESCRIPTION
Run in the installed Windows OS after leaving WinPE and before users sign in.
Downloads Microsoft's Company Portal preinstall kit, expands it, and provisions
the app bundle with its license and architecture-appropriate dependencies.
Provisioning makes the app available at user sign-in; it does not install it
into the SYSTEM profile, launch it, enroll the device, or sign in to Intune.

Requires elevated Windows PowerShell 5.1 or PowerShell 7 with the DISM module,
Windows 10 build 18362 or later / Windows 11, and Internet access under SYSTEM
unless PreinstallKitPath is provided. Use native 64-bit PowerShell on a 64-bit OS.
No DeployR module or task-sequence variables are required.

An equal or newer provisioned version is left unchanged. Temporary files are
removed; the DISM log remains under Windows\Logs\DISM. Failures are terminating.
The Download Center package may be older than the Microsoft Store version;
use your normal Intune/Store management process for subsequent updates.

.PARAMETER PreinstallKitPath
Optional local path to the original Microsoft preinstall kit ZIP, for example
a file already downloaded through DeployR content. If omitted, downloads it.

.EXAMPLE
.\Install-CompanyPortal.ps1

.EXAMPLE
.\Install-CompanyPortal.ps1 -PreinstallKitPath 'C:\DeployRContent\CompanyPortal-PreinstallKit.zip'

.NOTES
Author: Copilot
Created: 2026-12-05
Change History:
    2026-12-05: Initial SYSTEM-compatible Company Portal provisioning script.

Download source (verified 2026-12-05):
https://www.microsoft.com/en-us/download/details.aspx?id=108156
Provisioning documentation:
https://learn.microsoft.com/en-us/powershell/module/dism/add-appxprovisionedpackage
#>
[CmdletBinding()]
param(
    [string]$PreinstallKitPath
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$downloadUrl = 'https://download.microsoft.com/download/ac93b367-7b17-4838-a079-c6f3377bf582/CompanyPortal-Universal-Production_x64_x86_ARM_ARM64.appxupload_Windows10_PreinstallKit.zip'
$packageName = 'Microsoft.CompanyPortal'

if (Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT') {
    throw 'Run this script in the installed Windows OS, not Windows PE.'
}
$identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
$principal = [System.Security.Principal.WindowsPrincipal]::new($identity)
if (-not $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Company Portal provisioning requires SYSTEM or an elevated administrator.'
}
if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
    throw 'Run this script in native 64-bit PowerShell on a 64-bit Windows OS.'
}
$os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
if ($os.ProductType -ne 1 -or [int]$os.BuildNumber -lt 18362) {
    throw 'Company Portal requires Windows 10 build 18362 or later, or Windows 11.'
}

$nativeArchitecture = if ($env:PROCESSOR_ARCHITEW6432) {
    $env:PROCESSOR_ARCHITEW6432
}
else {
    $env:PROCESSOR_ARCHITECTURE
}
$architecture = switch ($nativeArchitecture) {
    'AMD64' { 'x64' }
    'ARM64' { 'arm64' }
    'x86' { 'x86' }
    default { throw "Unsupported Windows architecture: '$nativeArchitecture'." }
}
Import-Module Dism -ErrorAction Stop
Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop

$runId = [guid]::NewGuid().ToString('N')
$workingDirectory = Join-Path $env:TEMP "DeployR-CompanyPortal-$runId"
$logDirectory = Join-Path $env:WINDIR 'Logs\DISM'
$logPath = Join-Path $logDirectory "Install-CompanyPortal-$runId.log"
New-Item -ItemType Directory -Path $logDirectory -Force -ErrorAction Stop | Out-Null
New-Item -ItemType Directory -Path $workingDirectory -ErrorAction Stop | Out-Null

try {
    Write-Host "Provisioning Company Portal as '$($identity.Name)' on $architecture Windows. DISM log: $logPath"
    if ($PreinstallKitPath) {
        $kitFile = Get-Item -LiteralPath $PreinstallKitPath -ErrorAction Stop
        if ($kitFile.PSIsContainer -or $kitFile.Extension -ne '.zip') {
            throw 'PreinstallKitPath must point to the Microsoft preinstall kit ZIP file.'
        }
        $zipPath = $kitFile.FullName
    }
    else {
        $zipPath = Join-Path $workingDirectory 'CompanyPortal-PreinstallKit.zip'
        Write-Host "Downloading Company Portal preinstall kit from $downloadUrl"
        Invoke-WebRequest -Uri $downloadUrl -OutFile $zipPath -UseBasicParsing -ErrorAction Stop
    }

    $packageDirectory = Join-Path $workingDirectory 'Package'
    Expand-Archive -LiteralPath $zipPath -DestinationPath $packageDirectory -ErrorAction Stop
    $bundles = @(Get-ChildItem -LiteralPath $packageDirectory -Filter '*.appxbundle' -File -Recurse -ErrorAction Stop)
    if ($bundles.Count -ne 1) {
        throw "Expected one app bundle in the preinstall kit; found $($bundles.Count)."
    }
    $bundle = $bundles[0]
    $archive = [System.IO.Compression.ZipFile]::OpenRead($bundle.FullName)
    try {
        $manifestEntry = $archive.GetEntry('AppxMetadata/AppxBundleManifest.xml')
        if (-not $manifestEntry) {
            throw 'The app bundle is missing AppxBundleManifest.xml.'
        }
        $reader = [System.IO.StreamReader]::new($manifestEntry.Open())
        try {
            [xml]$manifest = $reader.ReadToEnd()
        }
        finally {
            $reader.Dispose()
        }
    }
    finally {
        $archive.Dispose()
    }
    if ($manifest.Bundle.Identity.Name -ne $packageName) {
        throw "Unexpected app bundle identity: '$($manifest.Bundle.Identity.Name)'."
    }
    $targetVersion = [version]$manifest.Bundle.Identity.Version
    if (-not ($manifest.Bundle.Packages.Package | Where-Object {
        $_.Type -eq 'application' -and $_.Architecture -eq $architecture
    })) {
        throw "The Company Portal bundle does not contain a $architecture application."
    }

    $existing = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop |
        Where-Object { $_.DisplayName -eq $packageName -and [version]$_.Version -ge $targetVersion })
    if ($existing.Count -gt 0) {
        Write-Host "Company Portal $($existing[0].Version) is already provisioned; no changes required."
        return
    }

    $licenses = @(Get-ChildItem -LiteralPath $bundle.DirectoryName -Filter "$($bundle.BaseName)_License*.xml" -File -ErrorAction Stop)
    if ($licenses.Count -eq 0) {
        throw 'The preinstall kit is missing the app license. Provisioning without a license is not attempted.'
    }
    # Include x86 frameworks on 64-bit Windows as well as the native dependencies.
    $dependencyArchitectures = @($architecture, 'x86') | Select-Object -Unique
    $architecturePattern = '_(' + ($dependencyArchitectures -join '|') + ')__'
    $dependencies = @(Get-ChildItem -LiteralPath $packageDirectory -Filter '*.appx' -File -Recurse -ErrorAction Stop |
        Where-Object { $_.Name -match $architecturePattern })
    if ($dependencies.Count -eq 0) {
        throw "No applicable $architecture dependency packages were found in the preinstall kit."
    }

    Write-Host "Provisioning Company Portal $targetVersion with $($dependencies.Count) dependency packages."
    $result = Add-AppxProvisionedPackage -Online -PackagePath $bundle.FullName `
        -DependencyPackagePath $dependencies.FullName -LicensePath $licenses.FullName `
        -Regions All -LogPath $logPath -ErrorAction Stop

    $provisioned = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop |
        Where-Object { $_.DisplayName -eq $packageName -and [version]$_.Version -ge $targetVersion })
    if ($provisioned.Count -eq 0) {
        throw "Company Portal $targetVersion was not found in the provisioned package inventory after installation."
    }
    if ($result.RestartNeeded) {
        Write-Warning 'DISM reports a restart is required. Restart through the DeployR task sequence before user sign-in.'
    }
    Write-Host "Company Portal $($provisioned[0].Version) is provisioned. Users receive the app at sign-in."
}
catch {
    Write-Warning "Company Portal provisioning failed. Review the error and DISM log (if created): $logPath"
    throw
}
finally {
    try {
        Remove-Item -LiteralPath $workingDirectory -Recurse -Force -ErrorAction Stop
    }
    catch {
        Write-Warning "Unable to remove Company Portal temporary files at '$workingDirectory': $($_.Exception.Message)"
    }
}