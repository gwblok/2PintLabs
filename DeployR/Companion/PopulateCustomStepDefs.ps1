#Requires -Version 7.0

<#
.SYNOPSIS
    Exports custom DeployR step definitions and their referenced content items to DeployR Companion.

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
    Step definitions with "Test" or "Sample" in their names are excluded from the catalog export.

    With -ExportForSharing, selected definitions and all referenced content are bundled into
    a ZIP containing the contribution metadata required for a pull request. The Companion
    checkout is not modified in this mode.

    Stages and validates a complete export, reports added, updated, and removed definitions,
    then replaces the generated files. Curated descriptions and first-publication dates
    are preserved by GUID. New entries are dated by GitHub after publication, not by this export.

    Prerequisites: Run in PowerShell 7 on a DeployR server with the DeployR.Utility module installed and either
    a local DeployR client passcode in the registry or D:\DeployRPasscode.txt. The DeployR Companion
    repository must be a full Git checkout with an up-to-date origin/main.

.EXAMPLE
    .\PopulateCustomStepDefs.ps1

.EXAMPLE
    .\PopulateCustomStepDefs.ps1 -DeployRCompanionPath 'E:\Git\DeployRCompanion'

.EXAMPLE
    .\PopulateCustomStepDefs.ps1 -ExportForSharing

.EXAMPLE
    .\PopulateCustomStepDefs.ps1 -ExportForSharing -StepDefinitionId '753771ea-0a3b-4e34-9931-301e0971c3c3'

.PARAMETER DeployRCompanionPath
    Root directory of the DeployR Companion checkout. Defaults to D:\GitHub\DeployRCompanion.

.PARAMETER ExportForSharing
    Create a contribution ZIP for selected step definitions without replacing catalog files.

.PARAMETER StepDefinitionId
    One or more definition GUIDs to include. If omitted with -ExportForSharing, a selection
    window is shown.

.PARAMETER ContributionOutputPath
    Output ZIP path. Defaults to a timestamped ZIP in the current directory.

.NOTES
    Author: Not specified
    Created: 2026-12-10
    Change History:
    2026-12-10 - Initial script to export custom step definitions, referenced content, and manifest.
    2026-12-10 - Excluded step definitions with "Test" or "Sample" in their names.
    2026-12-10 - Grouped referenced content exports into friendly-name folders.
    2026-12-19 - Updated the export path and parameter for DeployR Companion.
    2026-12-19 - Preserved catalog metadata and validated staged exports before replacement.
    2026-12-20 - Added selected step-definition contribution ZIP export.
#>

[CmdletBinding()]
param(
    [ValidateNotNullOrEmpty()]
    [string]$DeployRCompanionPath = 'D:\GitHub\DeployRCompanion',
    [switch]$ExportForSharing,
    [guid[]]$StepDefinitionId = @(),
    [string]$ContributionOutputPath = (Join-Path (Get-Location).Path ("StepDefinitionContribution-{0}.zip" -f (Get-Date -Format 'yyyyMMdd-HHmmss')))
)

$ErrorActionPreference = 'Stop'
if ($StepDefinitionId.Count -gt 0 -and -not $ExportForSharing) {
    throw '-StepDefinitionId can only be used with -ExportForSharing.'
}
if ($ExportForSharing -and (Test-Path -LiteralPath $ContributionOutputPath)) {
    throw "Contribution ZIP already exists; choose a new -ContributionOutputPath: $ContributionOutputPath"
}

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

function Invoke-CatalogGit {
    $output = & git --no-pager -C $DeployRCompanionPath @args
    if ($LASTEXITCODE -ne 0) {
        throw "Could not read DeployR Companion Git history: git $($args -join ' ') (exit $LASTEXITCODE)."
    }
    $output
}

function Get-DefinitionKey([object]$Entry) {
    $id = [guid]::Empty
    if (-not [guid]::TryParse([string]$Entry.id, [ref]$id) -or $id -eq [guid]::Empty) {
        throw "Invalid step definition GUID '$($Entry.id)' for '$($Entry.name)'."
    }
    $id.ToString()
}

function Get-UtcTimestamp([object]$Value) {
    if ($Value -is [datetime] -or $Value -is [datetimeoffset]) {
        return $Value.ToUniversalTime().ToString('o')
    }
    return [datetimeoffset]::Parse([string]$Value, [cultureinfo]::InvariantCulture).UtcDateTime.ToString('o')
}

function Get-CatalogFileHashes([string]$Path, [hashtable]$Cache) {
    if (-not $Cache.ContainsKey($Path)) {
        $Cache[$Path] = @(
            if (Test-Path -LiteralPath $Path -PathType Leaf) {
                (Get-FileHash -LiteralPath $Path).Hash
            }
            elseif (Test-Path -LiteralPath $Path -PathType Container) {
                Get-ChildItem -LiteralPath $Path -File -Recurse -Force | Sort-Object FullName | ForEach-Object {
                    "$($_.FullName.Substring($Path.Length)): $((Get-FileHash -LiteralPath $_.FullName).Hash)"
                }
            }
            else {
                'Missing'
            }
        )
    }
    $Cache[$Path]
}

function Show-CatalogChanges($Previous, $Entries, [string]$CurrentRoot, [string]$StagedRoot) {
    $hashes = @{}
    $seen = @{}
    foreach ($entry in $Entries) {
        $id = Get-DefinitionKey $entry
        $seen[$id] = $true
        if (-not $Previous.ContainsKey($id)) {
            Write-Host "Added: $($entry.name) [$id]"
            continue
        }
        $old = $Previous[$id]
        $paths = @($entry.jsonFile; foreach ($reference in $entry.referencedContentItems) {
            $reference.metadataFile
            $reference.contentFolder
        })
        $oldReferences = ConvertTo-Json -InputObject @($old.referencedContentItems) -Depth 10 -Compress
        $newReferences = ConvertTo-Json -InputObject @($entry.referencedContentItems) -Depth 10 -Compress
        $oldDate = if ($old.addedAt) { Get-UtcTimestamp $old.addedAt }
        $changed = $old.name -cne $entry.name -or $old.jsonFile -cne $entry.jsonFile -or
            $old.description -cne $entry.description -or $oldDate -cne $entry.addedAt -or $oldReferences -cne $newReferences
        foreach ($path in $paths) {
            if ($changed) { break }
            $oldFiles = Get-CatalogFileHashes (Join-Path $CurrentRoot $path) $hashes
            $newFiles = Get-CatalogFileHashes (Join-Path $StagedRoot $path) $hashes
            $changed = ($oldFiles -join "`n") -cne ($newFiles -join "`n")
        }
        if ($changed) { Write-Host "Updated: $($entry.name) [$id]" }
    }
    foreach ($id in $Previous.Keys | Sort-Object { $Previous[$_].name }, { $_ }) {
        if (-not $seen.ContainsKey($id)) { Write-Host "Removed: $($Previous[$id].name) [$id]" }
    }
}

function Install-StagedCatalog([string]$StagedRoot, [string]$CurrentRoot, [ref]$KeepStage) {
    $backupRoot = Join-Path $StagedRoot 'Previous'
    New-Item -Path $backupRoot -ItemType Directory | Out-Null
    $backups = [System.Collections.Generic.List[string]]::new()
    $installed = [System.Collections.Generic.List[string]]::new()
    try {
        foreach ($name in @('StepDefJSONs', 'StepDefRefContent', 'StepDefinitions.json')) {
            $destination = Join-Path $CurrentRoot $name
            if (Test-Path -LiteralPath $destination) {
                Move-Item -LiteralPath $destination -Destination (Join-Path $backupRoot $name)
                $backups.Add($name)
            }
            Move-Item -LiteralPath (Join-Path $StagedRoot $name) -Destination $destination
            $installed.Add($name)
        }
    }
    catch {
        $installError = $_
        try {
            foreach ($name in $installed) {
                Move-Item -LiteralPath (Join-Path $CurrentRoot $name) -Destination (Join-Path $StagedRoot $name)
            }
            foreach ($name in $backups) {
                Move-Item -LiteralPath (Join-Path $backupRoot $name) -Destination (Join-Path $CurrentRoot $name)
            }
        }
        catch {
            $KeepStage.Value = $true
            throw "Catalog replacement failed: $installError. Rollback failed: $_. Recover the files from '$StagedRoot'."
        }
        throw $installError
    }
}

$modulePath = 'C:\Program Files\2Pint Software\DeployR\Client\PSModules\DeployR.Utility'
$registryPath = 'HKLM:\SOFTWARE\2Pint Software\DeployR\GeneralSettings'
$passcodePath = 'D:\DeployRPasscode.txt'
$stepDefinitionsPath = Join-Path -Path $DeployRCompanionPath -ChildPath 'StepDefinitions'
$manifestPath = Join-Path -Path $stepDefinitionsPath -ChildPath 'StepDefinitions.json'

if (-not (Test-Path -LiteralPath $DeployRCompanionPath -PathType Container)) {
    throw "DeployR Companion repository path does not exist: $DeployRCompanionPath"
}
if (-not (Test-Path -LiteralPath $stepDefinitionsPath -PathType Container)) {
    throw "StepDefinitions directory does not exist: $stepDefinitionsPath"
}
if (-not (Test-Path -LiteralPath $modulePath -PathType Container)) {
    throw "DeployR.Utility module was not found at: $modulePath"
}

$previousDefinitions = @{}
if (Test-Path -LiteralPath $manifestPath -PathType Leaf) {
    $previous = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    foreach ($entry in $previous.stepDefinitions) {
        $id = Get-DefinitionKey $entry
        if ($previousDefinitions.ContainsKey($id)) { throw "Duplicate step definition GUID '$id' in $manifestPath." }
        $previousDefinitions[$id] = $entry
    }
}

if ((Invoke-CatalogGit rev-parse --is-shallow-repository) -ne 'false') {
    throw 'A full DeployR Companion Git checkout is required to identify first publications.'
}
$publishedBranch = Invoke-CatalogGit rev-parse --verify refs/remotes/origin/main
$manifestGitPath = 'StepDefinitions/StepDefinitions.json'
$publishedDescriptions = @{}
$publishedDates = @{}
$firstSeenDates = @{}
# Traverse the branch's published snapshots, including definitions that have since been removed.
foreach ($revision in Invoke-CatalogGit log --first-parent --diff-filter=AM --format='%H|%cI' $publishedBranch -- $manifestGitPath) {
    $commit, $timestamp = $revision -split '\|', 2
    $snapshot = (Invoke-CatalogGit show "${commit}:$manifestGitPath") -join "`n" | ConvertFrom-Json
    foreach ($entry in $snapshot.stepDefinitions) {
        $id = Get-DefinitionKey $entry
        $firstSeenDates[$id] = Get-UtcTimestamp $timestamp
        if ($entry.addedAt -and -not $publishedDates.ContainsKey($id)) {
            $publishedDates[$id] = Get-UtcTimestamp $entry.addedAt
        }
        if ($entry.PSObject.Properties['description'] -and -not $publishedDescriptions.ContainsKey($id)) {
            $publishedDescriptions[$id] = $entry.description
        }
    }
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

# Apply the established custom-step exclusions and omit test/sample entries from the catalog.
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
if ($ExportForSharing) {
    if ($StepDefinitionId.Count -gt 0) {
        $selectedIds = @($StepDefinitionId | ForEach-Object { $_.ToString() })
        $missingIds = @($selectedIds | Where-Object { $_ -notin @($stepDefinitions | ForEach-Object { ([guid]$_.id).ToString() }) })
        if ($missingIds.Count -gt 0) {
            throw "Selected definition GUID(s) were not found or are excluded from the community catalog: $($missingIds -join ', ')"
        }
    }
    else {
        if (-not (Get-Command Out-GridView -ErrorAction SilentlyContinue)) {
            throw 'Install the Out-GridView module, or specify one or more -StepDefinitionId values.'
        }
        $selection = @(
            $stepDefinitions |
                Select-Object @{ Name = 'Id'; Expression = { [string]$_.id } }, name, typeName |
                Out-GridView -Title 'Select step definitions to share (Ctrl-click for multiple)' -PassThru
        )
        if ($selection.Count -eq 0) {
            throw 'No step definitions were selected for sharing.'
        }
        $selectedIds = @($selection | ForEach-Object { [string]$_.Id })
    }
    $stepDefinitions = @(
        $stepDefinitions | Where-Object { ([guid]$_.id).ToString() -in $selectedIds }
    )
}
if ($stepDefinitions.Count -eq 0) {
    throw 'DeployR returned no eligible step definitions. The existing catalog was not replaced.'
}
if ($ExportForSharing) {
    $contributorName = (Read-Host 'Contributor name to include with this contribution').Trim()
    $testedWithDeployR = (Read-Host 'DeployR version used to test these definitions').Trim()
    if ([string]::IsNullOrWhiteSpace($contributorName) -or [string]::IsNullOrWhiteSpace($testedWithDeployR)) {
        throw 'A contributor name and tested DeployR version are required for a sharing package.'
    }
}

$contentReferencesById = @{}
$stepDefinitionRecords = [System.Collections.Generic.List[object]]::new()
$currentIds = @{}

foreach ($stepDefinition in $stepDefinitions) {
    $id = Get-DefinitionKey $stepDefinition
    if ($currentIds.ContainsKey($id)) { throw "DeployR returned duplicate step definition GUID '$id'." }
    $currentIds[$id] = $true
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
            $contentGuid = [guid]::Empty
            if (-not [guid]::TryParse($contentItemId, [ref]$contentGuid) -or $contentGuid -eq [guid]::Empty) {
                throw "Invalid referenced content GUID '$contentItemId' for '$($stepDefinition.name)'."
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

$stagingPath = Join-Path $stepDefinitionsPath ('.catalog-export-' + [guid]::NewGuid().ToString('N'))
$stepDefinitionJsonPath = Join-Path $stagingPath 'StepDefJSONs'
$referencedContentPath = Join-Path $stagingPath 'StepDefRefContent'
$keepStage = $false
try {
    New-Item -Path $stagingPath -ItemType Directory | Out-Null
    New-Item -Path $stepDefinitionJsonPath, $referencedContentPath -ItemType Directory | Out-Null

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
                $contentFolder = Join-Path $contentExportPath $contentItemId
                if (-not (Test-Path -LiteralPath $contentFolder -PathType Container)) {
                    throw "Content item export did not create the expected folder: $contentFolder"
                }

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

        $id = Get-DefinitionKey $stepDefinition
        $entry = [ordered]@{
            id = $stepDefinitionId
            addedAt = if ($publishedDates.ContainsKey($id)) { $publishedDates[$id] } else { $firstSeenDates[$id] }
            name = [string]$stepDefinition.name
        }
        if ($ExportForSharing) {
            $description = (Read-Host "Short description for '$($stepDefinition.name)'").Trim()
            if ([string]::IsNullOrWhiteSpace($description)) {
                throw "A short description is required for '$($stepDefinition.name)'."
            }
            if (-not $script:contributionDescriptions) {
                $script:contributionDescriptions = @{}
            }
            $script:contributionDescriptions[$id] = $description
            $entry.description = $description
        }
        else {
            $oldEntry = $previousDefinitions[$id]
            if ($oldEntry -and $oldEntry.PSObject.Properties['description']) {
                $entry.description = $oldEntry.description
            }
            elseif ($publishedDescriptions.ContainsKey($id)) {
                $entry.description = $publishedDescriptions[$id]
            }
        }
        $entry.jsonFile = "StepDefJSONs/$stepDefinitionFile"
        $entry.referencedContentItems = $relatedContentItems.ToArray()
        $manifestStepDefinitions.Add($entry)
    }

    $manifest = [ordered]@{
        exportedAt = [datetime]::UtcNow.ToString('o')
        stepDefinitions = $manifestStepDefinitions.ToArray()
        referencedContentItems = @(
            $manifestContentItems.Values | Sort-Object -Property id
        )
    }

    $manifest |
        ConvertTo-Json -Depth 100 |
        Set-Content -LiteralPath (Join-Path $stagingPath 'StepDefinitions.json') -Encoding UTF8 -ErrorAction Stop

    if ($ExportForSharing) {
        $packageRoot = Join-Path $stagingPath 'package'
        $packageCatalogRoot = Join-Path $packageRoot 'StepDefinitions'
        New-Item -Path $packageCatalogRoot -ItemType Directory -Force | Out-Null
        Copy-Item -LiteralPath $stepDefinitionJsonPath -Destination $packageCatalogRoot -Recurse -Force -ErrorAction Stop
        Copy-Item -LiteralPath $referencedContentPath -Destination $packageCatalogRoot -Recurse -Force -ErrorAction Stop
        $packageMetadataRoot = Join-Path $packageCatalogRoot 'DefinitionMetadata'
        New-Item -Path $packageMetadataRoot -ItemType Directory -Force | Out-Null
        foreach ($record in $stepDefinitionRecords) {
            $id = Get-DefinitionKey $record.Metadata
            [ordered]@{
                id = $id
                description = $script:contributionDescriptions[$id]
                contributor = $contributorName
                testedWithDeployR = $testedWithDeployR
            } | ConvertTo-Json -Depth 10 |
                Set-Content -LiteralPath (Join-Path $packageMetadataRoot "$id.json") -Encoding utf8 -ErrorAction Stop
        }
        $outputParent = Split-Path -Parent $ContributionOutputPath
        if ([string]::IsNullOrWhiteSpace($outputParent)) {
            $outputParent = (Get-Location).Path
            $ContributionOutputPath = Join-Path $outputParent $ContributionOutputPath
        }
        if (-not (Test-Path -LiteralPath $outputParent -PathType Container)) {
            New-Item -Path $outputParent -ItemType Directory -Force -ErrorAction Stop | Out-Null
        }
        Compress-Archive -LiteralPath $packageCatalogRoot -DestinationPath $ContributionOutputPath -CompressionLevel Optimal -ErrorAction Stop
        Write-Host "Created contribution ZIP: $ContributionOutputPath" -ForegroundColor Green
        Write-Host 'Extract its StepDefinitions folder into a fork, review every file, then generate and commit StepDefinitions.json.'
    }
    else {
        Write-Host 'Catalog changes compared with the current checkout:'
        Show-CatalogChanges $previousDefinitions $manifest.stepDefinitions $stepDefinitionsPath $stagingPath
        Install-StagedCatalog $stagingPath $stepDefinitionsPath ([ref]$keepStage)
    }
}
finally {
    if (-not $keepStage -and (Test-Path -LiteralPath $stagingPath -PathType Container)) {
        Remove-Item -LiteralPath $stagingPath -Recurse -Force
    }
}

Write-Host "Exported $($stepDefinitions.Count) custom step definition(s) and $($manifestContentItems.Count) unique referenced content item(s)." -ForegroundColor Green
if (-not $ExportForSharing) {
    Write-Host "Manifest: $manifestPath" -ForegroundColor Green
}