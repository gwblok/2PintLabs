<#
.SYNOPSIS
    Exports custom DeployR step definitions and their referenced content items to DeployRMarket.

.DESCRIPTION
    Connects to the local DeployR instance using the configured client passcode, exports custom
    step definition JSON files and their referenced content items, and writes a manifest describing
    the exported definitions and their content-item relationships.

    The export follows the custom-step filtering rules used by DeployR-Backup.ps1. Referenced
    content items are exported with -Compressed so folder content remains in its downloaded WIM
    format. Each content item's metadata and ID-based content folder are placed together in
    a friendly-name folder under StepDefRefContent. Duplicate folder names receive an ID suffix.
    JSON filenames include a sanitized friendly name and the item ID. Content folders and WIM
    filenames remain ID-based for compatibility with DeployR content imports.
    Step definitions with "Test" or "Sample" in their names are excluded from the market export.

    The contents of StepDefJSONs and StepDefRefContent are cleared and regenerated on each run,
    preventing exports from removed or newly excluded items from lingering in those folders.

    Prerequisites: Run on a DeployR server with the DeployR.Utility module installed and either
    a local DeployR client passcode in the registry or D:\DeployRPasscode.txt. The DeployRMarket
    repository must be available at the path supplied to -DeployRMarketPath.

.EXAMPLE
    .\PopulateCustomStepDefs.ps1

.EXAMPLE
    .\PopulateCustomStepDefs.ps1 -DeployRMarketPath 'E:\Git\DeployRMarket'

.PARAMETER DeployRMarketPath
    Root directory of the DeployRMarket repository.

.NOTES
    Author: Not specified
    Created: 2026-12-10
    Change History:
    2026-12-10 - Initial script to export custom step definitions, referenced content, and manifest.
    2026-12-10 - Excluded step definitions with "Test" or "Sample" in their names.
    2026-12-10 - Grouped referenced content exports into friendly-name folders.
#>

[CmdletBinding()]
param(
    [string]$DeployRMarketPath = 'D:\GitHub\DeployRMarket'
)

$ErrorActionPreference = 'Stop'

function ConvertTo-SafeFileName {
    param(
        [AllowEmptyString()]
        [string]$Name
    )

    $safeName = [string]$Name
    foreach ($invalidCharacter in [System.IO.Path]::GetInvalidFileNameChars()) {
        $safeName = $safeName.Replace([string]$invalidCharacter, '_')
    }

    $safeName = $safeName.Trim().TrimEnd([char]'.')
    if ([string]::IsNullOrWhiteSpace($safeName)) {
        return 'Unnamed'
    }

    return $safeName
}

$modulePath = 'C:\Program Files\2Pint Software\DeployR\Client\PSModules\DeployR.Utility'
$registryPath = 'HKLM:\SOFTWARE\2Pint Software\DeployR\GeneralSettings'
$passcodePath = 'D:\DeployRPasscode.txt'
$stepDefinitionsPath = Join-Path -Path $DeployRMarketPath -ChildPath 'StepDefinitions'
$stepDefinitionJsonPath = Join-Path -Path $stepDefinitionsPath -ChildPath 'StepDefJSONs'
$referencedContentPath = Join-Path -Path $stepDefinitionsPath -ChildPath 'StepDefRefContent'
$manifestPath = Join-Path -Path $stepDefinitionsPath -ChildPath 'StepDefinitions.json'

if (-not (Test-Path -LiteralPath $DeployRMarketPath -PathType Container)) {
    throw "DeployRMarket repository path does not exist: $DeployRMarketPath"
}
if (-not (Test-Path -LiteralPath $stepDefinitionsPath -PathType Container)) {
    throw "StepDefinitions directory does not exist: $stepDefinitionsPath"
}
if (-not (Test-Path -LiteralPath $modulePath -PathType Container)) {
    throw "DeployR.Utility module was not found at: $modulePath"
}

Import-Module -Name $modulePath -ErrorAction Stop

# Use the client configuration and passcode already set up for this local DeployR instance.
if (Test-Path -LiteralPath $registryPath) {
    $clientPasscode = (Get-ItemProperty -LiteralPath $registryPath -Name 'ClientPasscode' -ErrorAction Stop).ClientPasscode
}
elseif (Test-Path -LiteralPath $passcodePath -PathType Leaf) {
    $clientPasscode = (Get-Content -LiteralPath $passcodePath -Raw -ErrorAction Stop).Trim()
}
else {
    throw "Cannot find the DeployR client passcode in the registry or $passcodePath"
}

if ([string]::IsNullOrWhiteSpace([string]$clientPasscode)) {
    throw 'The DeployR client passcode is empty.'
}

Connect-DeployR -Passcode $clientPasscode -ErrorAction Stop

foreach ($directory in @($stepDefinitionJsonPath, $referencedContentPath)) {
    if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
        New-Item -Path $directory -ItemType Directory -Force -ErrorAction Stop | Out-Null
    }
}

# These are dedicated generated-output folders; clear old files so deleted or newly excluded items do not linger.
foreach ($directory in @($stepDefinitionJsonPath, $referencedContentPath)) {
    Get-ChildItem -LiteralPath $directory -Force |
        Remove-Item -Recurse -Force -ErrorAction Stop
}

# Apply the established custom-step exclusions and omit test/sample entries from the market.
$stepDefinitions = @(
    Get-DeployRMetadata -Type StepDefinition -ErrorAction Stop |
        Where-Object {
            $_.id -notlike '0000*' -and
            $_.name -notmatch 'Delete' -and
            $_.name -notmatch 'Test' -and
            $_.name -notmatch 'Sample' -and
            $_.typeName -notmatch 'No Backup'
        } |
        Sort-Object -Property name, id
)

$contentReferencesById = @{}
$stepDefinitionRecords = [System.Collections.Generic.List[object]]::new()

foreach ($stepDefinition in $stepDefinitions) {
    $stepDefinitionReferences = @{}

    foreach ($version in @($stepDefinition.versions)) {
        foreach ($contentOption in @($version.options | Where-Object { $_.type -eq 'Content' })) {
            $contentValue = [string]$contentOption.defaultValue
            if ([string]::IsNullOrWhiteSpace($contentValue)) {
                continue
            }

            # DeployR stores the content item ID before the colon in a Content option value.
            $contentItemId = ($contentValue -split ':', 2)[0].Trim()
            if ([string]::IsNullOrWhiteSpace($contentItemId)) {
                continue
            }

            if (-not $stepDefinitionReferences.ContainsKey($contentItemId)) {
                $stepDefinitionReferences[$contentItemId] = [System.Collections.Generic.List[string]]::new()
            }

            $versionNumber = [string]$version.versionNo
            if (-not [string]::IsNullOrWhiteSpace($versionNumber) -and
                -not $stepDefinitionReferences[$contentItemId].Contains($versionNumber)) {
                $stepDefinitionReferences[$contentItemId].Add($versionNumber)
            }

            $contentReferencesById[$contentItemId] = $true
        }
    }

    $stepDefinitionRecords.Add([PSCustomObject]@{
        Metadata = $stepDefinition
        ContentReferences = $stepDefinitionReferences
    })
}

$contentItemsById = @{}
if ($contentReferencesById.Count -gt 0) {
    foreach ($contentItem in @(Get-DeployRContentItem -ErrorAction Stop)) {
        if ($contentItem.id) {
            $contentItemsById[[string]$contentItem.id] = $contentItem
        }
    }
}

foreach ($contentItemId in $contentReferencesById.Keys) {
    if (-not $contentItemsById.ContainsKey($contentItemId)) {
        throw "Referenced content item '$contentItemId' was not found in DeployR metadata."
    }
}

$manifestStepDefinitions = [System.Collections.Generic.List[object]]::new()
$manifestContentItems = @{}

# Export each step definition and each unique referenced content item once.
foreach ($record in $stepDefinitionRecords) {
    $stepDefinition = $record.Metadata
    $stepDefinitionId = [string]$stepDefinition.id
    $safeStepDefinitionName = ConvertTo-SafeFileName -Name ([string]$stepDefinition.name)
    $stepDefinitionFile = "$safeStepDefinitionName-$stepDefinitionId.json"
    $exportedStepDefinitionFile = Join-Path -Path $stepDefinitionJsonPath -ChildPath "$stepDefinitionId.json"
    $stepDefinitionFilePath = Join-Path -Path $stepDefinitionJsonPath -ChildPath $stepDefinitionFile

    Write-Host "Exporting step definition: $($stepDefinition.name) | $stepDefinitionId" -ForegroundColor Cyan
    Export-DeployRStepDefinition -Id $stepDefinitionId -DestinationFolder $stepDefinitionJsonPath -ErrorAction Stop
    if (-not (Test-Path -LiteralPath $exportedStepDefinitionFile -PathType Leaf)) {
        throw "Step definition export did not create the expected file: $exportedStepDefinitionFile"
    }
    Move-Item -LiteralPath $exportedStepDefinitionFile -Destination $stepDefinitionFilePath -ErrorAction Stop

    $relatedContentItems = [System.Collections.Generic.List[object]]::new()
    foreach ($contentItemId in @($record.ContentReferences.Keys | Sort-Object)) {
        $contentItem = $contentItemsById[$contentItemId]
        $versions = @($record.ContentReferences[$contentItemId].ToArray() | Sort-Object -Unique)
        if (-not $manifestContentItems.ContainsKey($contentItemId)) {
            $safeContentName = ConvertTo-SafeFileName -Name ([string]$contentItem.name)
            $contentExportFolderName = $safeContentName
            $contentExportPath = Join-Path -Path $referencedContentPath -ChildPath $contentExportFolderName
            if (Test-Path -LiteralPath $contentExportPath) {
                $contentExportFolderName = "$safeContentName-$contentItemId"
                $contentExportPath = Join-Path -Path $referencedContentPath -ChildPath $contentExportFolderName
                if (Test-Path -LiteralPath $contentExportPath) {
                    throw "Content export folder already exists: $contentExportPath"
                }
            }

            Write-Host "Exporting referenced content item: $($contentItem.name) | $contentItemId" -ForegroundColor Cyan
            Export-DeployRContentItem -Id $contentItemId -DestinationFolder $contentExportPath -Compressed -ErrorAction Stop

            $metadataFileName = "$safeContentName-$contentItemId.json"
            $exportedMetadataFile = Join-Path -Path $contentExportPath -ChildPath "$contentItemId.json"
            $metadataFilePath = Join-Path -Path $contentExportPath -ChildPath $metadataFileName
            if (-not (Test-Path -LiteralPath $exportedMetadataFile -PathType Leaf)) {
                throw "Content item export did not create the expected metadata file: $exportedMetadataFile"
            }
            Move-Item -LiteralPath $exportedMetadataFile -Destination $metadataFilePath -ErrorAction Stop

            $manifestContentItems[$contentItemId] = [ordered]@{
                id = $contentItemId
                name = [string]$contentItem.name
                contentFolder = "StepDefRefContent/$contentExportFolderName/$contentItemId"
                metadataFile = "StepDefRefContent/$contentExportFolderName/$metadataFileName"
                referencedBy = [System.Collections.Generic.List[object]]::new()
            }
        }

        $relatedContentItems.Add([ordered]@{
            id = $contentItemId
            name = [string]$contentItem.name
            contentFolder = [string]$manifestContentItems[$contentItemId].contentFolder
            metadataFile = [string]$manifestContentItems[$contentItemId].metadataFile
            stepDefinitionVersions = $versions
        })

        $manifestContentItems[$contentItemId].referencedBy.Add([ordered]@{
            stepDefinitionId = $stepDefinitionId
            stepDefinitionName = [string]$stepDefinition.name
            versions = $versions
        })
    }

    $manifestStepDefinitions.Add([ordered]@{
        id = $stepDefinitionId
        name = [string]$stepDefinition.name
        jsonFile = "StepDefJSONs/$stepDefinitionFile"
        referencedContentItems = $relatedContentItems.ToArray()
    })
}

$manifest = [ordered]@{
    exportedAt = (Get-Date).ToString('o')
    stepDefinitions = $manifestStepDefinitions.ToArray()
    referencedContentItems = @(
        $manifestContentItems.Values | Sort-Object -Property id
    )
}

# Write the manifest last so it only describes a completed set of exports.
$manifest |
    ConvertTo-Json -Depth 100 |
    Set-Content -LiteralPath $manifestPath -Encoding UTF8 -ErrorAction Stop

Write-Host "Exported $($stepDefinitions.Count) custom step definition(s) and $($manifestContentItems.Count) unique referenced content item(s)." -ForegroundColor Green
Write-Host "Manifest: $manifestPath" -ForegroundColor Green