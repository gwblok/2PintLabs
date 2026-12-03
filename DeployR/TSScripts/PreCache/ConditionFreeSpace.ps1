<#
.SYNOPSIS
Checks whether the BranchCache volume has enough capacity for pre-caching.

.DESCRIPTION
Returns one Boolean for a DeployR PowerShell condition. The condition is true
when the primary BranchCache data cache volume and its reclaimable space meet
the minimum sizes configured below (500 GiB and 250 GiB by default).
This measures potential space if the cache is reclaimed; it does not clear
the cache or change any settings.

Run in full Windows with the BranchCache and Storage PowerShell modules
available and access to the BranchCache data cache and its volume. The primary
cache location must be configured and accessible. Errors skip the step.
Hosted cache server extensions are not included.

.EXAMPLE
Copy the script into a DeployR step's PowerShell condition.

.NOTES
Formula:
    Reclaimable space = volume free space + current BranchCache size on disk
    True = volume size >= minimum volume size AND
           reclaimable space >= minimum reclaimable space
    False = either value is below its threshold.

With the default thresholds, a 600 GiB volume with 200 GiB free and a 50 GiB
cache returns true. With 199 GiB free and a 50 GiB cache it returns false.

Author: gwblok + copilot
Created: 2026-12-02
Change History:
    2026-12-02: Initial condition.
    2026-12-02: Explain the condition formula and examples.
    2026-12-02: Make the size thresholds easy to configure.
#>

# Configure minimum sizes using PowerShell's binary GB units (GiB).
$minimumVolumeSize = 500GB
$minimumReclaimableSpace = 250GB

$cache = Get-BCDataCache -ErrorAction Stop
if ($null -eq $cache -or [string]::IsNullOrWhiteSpace($cache.CacheFileDirectoryPath)) {
    throw 'Unable to determine the BranchCache data cache location.'
}
if ($null -eq $cache.CurrentSizeOnDiskAsNumberOfBytes) {
    throw 'Unable to determine the BranchCache data cache size on disk.'
}

$volume = Get-Volume -FilePath $cache.CacheFileDirectoryPath -ErrorAction Stop
if ($null -eq $volume -or $null -eq $volume.Size -or $null -eq $volume.SizeRemaining) {
    throw 'Unable to determine the BranchCache volume size and free space.'
}

$cacheBytes = $cache.CurrentSizeOnDiskAsNumberOfBytes
$availableBytes = $volume.SizeRemaining + $cacheBytes
$conditionMet = $volume.Size -ge $minimumVolumeSize -and $availableBytes -ge $minimumReclaimableSpace

Write-Host ("BranchCache volume: {0:N2} GiB total, {1:N2} GiB free, {2:N2} GiB cache, {3:N2} GiB free including reclaimable cache. Condition: {4}" -f
    ($volume.Size / 1GB), ($volume.SizeRemaining / 1GB), ($cacheBytes / 1GB), ($availableBytes / 1GB), $conditionMet)

return $conditionMet