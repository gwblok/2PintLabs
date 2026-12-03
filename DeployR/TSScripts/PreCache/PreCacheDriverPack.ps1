<#
.SYNOPSIS
Pre-caches matching DeployR driver packs for this device.

.DESCRIPTION
Runs in a full Windows DeployR task sequence. Uses the same hardware, status,
and OS tag matching as the Inject drivers step, then requests each matching
content item through the DeployR downloader. This script does not copy or
install drivers. The downloader manages its own content and may prepare it
for use after the download.

BranchCache must be enabled and the task sequence's Peering setting must
allow caching. OSImage task sequence variables should describe the OS being
deployed so that OS tag filtering selects the intended packs. Successful
downloads do not guarantee that content will remain cached indefinitely.

.EXAMPLE
Run this script in a DeployR task sequence after enabling BranchCache.

.NOTES
Author: 2Pint Software (original); Copilot (adaptation)
Created: Unknown (original); 2026-12-02 (adaptation)
Change History:
    2026-12-02: Adapt the Inject drivers script to pre-cache matching packs.
#>

$ErrorActionPreference = "Stop"
Write-Host "Pre-cache matching driver packs"
Import-Module DeployR.Utility -ErrorAction Stop

if (-not (Test-Path "tsenv:")) {
    throw "This script must run inside a DeployR task sequence."
}
if ($env:SystemDrive -eq "X:") {
    throw "Run this pre-cache script in full Windows, not Windows PE."
}
if ($tsenv:Peering -in @("false", "NoCache")) {
    throw "Task sequence Peering is set to '$($tsenv:Peering)'; enable BranchCache caching before pre-caching."
}
$branchCache = Get-BCStatus -ErrorAction Stop
if (-not $branchCache.BranchCacheIsEnabled) {
    throw "BranchCache is not enabled. Run the Enable BranchCache step first."
}

$script:driverPackList = @{}
$tsenv:DriverPackCount = "0"

function AddPacks {
	param (
		$newPacks
	)
	process {
		foreach ($p in $newPacks) {
			if (-not $driverPackList.ContainsKey($p.Id)) {
				Write-Host "Found matching driver pack: $($p.Name)"
				$script:driverPackList[$p.Id] = $p
			}
		}
	}
}

# See if we can find some driver packs
if ($tsenv:DevelopmentMode -ieq "true") {
	$statuses = "In_Development", "Active"
	Write-Host "Development mode, will consider in development driver packs first"
} else {
	$statuses = "Active", "In_Development"
	Write-Host "Not in development mode, will consider active driver packs first then fall back to development driver packs"
}

foreach ($status in $statuses) {

	Write-Host "Checking for $status drivers with MODELALIAS=$($tsenv:MODELALIAS) and MAKEALIAS=$($tsenv:MAKEALIAS)"
	$newPacks = Get-DeployRDriverPackFiltered -Manufacturer $tsenv:MAKEALIAS -Model $tsenv:MODELALIAS -Status $status
	AddPacks $newPacks

	Write-Host "Checking for $status drivers with MODEL=$($tsenv:MODEL) and MAKE=$($tsenv:MAKE)"
	$newPacks = Get-DeployRDriverPackFiltered -Manufacturer $tsenv:MAKE -Model $tsenv:MODEL -Status $status
	AddPacks $newPacks

	Write-Host "Checking for $status drivers with SYSTEMALIAS=$($tsenv:SYSTEMALIAS) and MAKE=$($tsenv:MAKE)"
	$newPacks = Get-DeployRDriverPackFiltered -Manufacturer $tsenv:MAKE -Model $tsenv:SYSTEMALIAS -Status $status
	AddPacks $newPacks

	Write-Host "Checking for $status drivers with SYSTEMALIAS=$($tsenv:SYSTEMALIAS) and MAKEALIAS=$($tsenv:MAKEALIAS)"
	$newPacks = Get-DeployRDriverPackFiltered -Manufacturer $tsenv:MAKEALIAS -Model $tsenv:SYSTEMALIAS -Status $status
	AddPacks $newPacks

	Write-Host "Checking for $status drivers with TAGS=$($tsenv:SYSTEMALIAS) and MAKEALIAS=$($tsenv:MAKEALIAS)"
	$newPacks = Get-DeployRDriverPackFiltered -Manufacturer $tsenv:MAKEALIAS -Tags $tsenv:SYSTEMALIAS -Status $status
	AddPacks $newPacks

	Write-Host "Number of driver packs found with Status = $($status): $($script:driverPackList.Count)"
	if ($script:driverPackList.Count -gt 0) {
		break
	}
	Write-Host "No $status driver packs found"
}

# Filter the list based on the configured tags
Write-Host "Number of driver packs found: $($script:driverPackList.Count)"
$filtered = @($script:driverPackList.Values | Select-DeployRTags -Verbose)
Write-Host "Number of driver packs after tag filtering: $($filtered.Count)"
if ($filtered.Count -eq 0) {
	Write-Warning "No matching driver packs found; nothing was pre-cached."
	return
}

# Set the count in a variable
$tsenv:DriverPackCount = "$($filtered.Count)"

# Loop through them
$driverCount = 0
$filtered | ForEach-Object {

	# Download
	Write-Host "Downloading driver pack $($_.Name)"
	$driverCount++
	$driverID = "DRIVERS$($driverCount.ToString("D3"))"
	$loc = Request-DeployRContent -ContentName $driverID -ContentItemId $_.ContentItemId -ContentItemVersion $_.Version
	Write-Host "Driver pack downloaded to $loc"
}
