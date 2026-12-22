#Requires -Version 7.2

<#
.SYNOPSIS
    Exports custom DeployR step definitions into the DeployR Companion step-definition catalog.

.DESCRIPTION
    Connects to the local DeployR instance using the configured client passcode and exports the
    custom step definitions. Each one is converted into a catalog source folder,
    StepDefinitions/StepDefSources/<Name>-<GUID>/, holding StepDefinition.json and one .ps1 file per
    script. Build-StepDefinitionCatalog.ps1 -Mode Generate then rebuilds StepDefJSONs and
    StepDefinitions.json from those folders.

    The catalog carries scripts only: no content items are exported. Content options with a hidden
    default are removed and visible ones are cleared, so users choose their own content.

    Existing source folders are updated in place and new ones are added. Catalog steps that are not on
    this server (for example steps from other contributors) are listed but never removed. Curated
    descriptions and publication dates are kept by the catalog build.

    With -ExportForSharing, the selected definitions are converted into a temporary folder and bundled
    into a ZIP with their contribution metadata. The Companion checkout is not modified in this mode.
    The DeployR Companion app's Export for GitHub action produces the same ZIP.

    Step definitions with "Test", "Sample" or "Delete" in their names, or a "No Backup" type, are skipped.

    Prerequisites: Run in PowerShell 7.2 or later on a DeployR server with the DeployR.Utility module
    installed and either a local DeployR client passcode in the registry or D:\DeployRPasscode.txt.

.PARAMETER DeployRCompanionPath
    Root directory of the DeployR Companion checkout. Defaults to D:\GitHub\DeployRCompanion.

.PARAMETER ExportForSharing
    Create a contribution ZIP for selected step definitions without changing the checkout.

.PARAMETER StepDefinitionId
    One or more definition GUIDs to include. Without it, -ExportForSharing shows a selection window and
    a catalog export includes every eligible custom step.

.PARAMETER ScriptSourcePath
    Folder of scripts for older steps whose Script option names a .ps1 file in a content item instead of
    holding the code. The named files are read from this folder.

.PARAMETER ContributionOutputPath
    Output ZIP path. Defaults to a timestamped ZIP in the current directory.

.EXAMPLE
    .\PopulateCustomStepDefs.ps1

.EXAMPLE
    .\PopulateCustomStepDefs.ps1 -DeployRCompanionPath 'E:\Git\DeployRCompanion' -StepDefinitionId '753771ea-0a3b-4e34-9931-301e0971c3c3'

.EXAMPLE
    .\PopulateCustomStepDefs.ps1 -ExportForSharing

.NOTES
    Created: 2026-12-10
    Change History:
    2026-12-10 - Initial script to export custom step definitions, referenced content, and manifest.
    2026-12-10 - Excluded step definitions with "Test" or "Sample" in their names.
    2026-12-10 - Grouped referenced content exports into friendly-name folders.
    2026-12-19 - Updated the export path and parameter for DeployR Companion.
    2026-12-19 - Preserved catalog metadata and validated staged exports before replacement.
    2026-12-20 - Added selected step-definition contribution ZIP export.
    2026-12-22 - Write source folders with embedded scripts and build the catalog; stop exporting content
                 items and stop removing catalog steps that are not on this server.
#>

[CmdletBinding()]
param(
    [ValidateNotNullOrEmpty()]
    [string]$DeployRCompanionPath = 'D:\GitHub\DeployRCompanion',
    [switch]$ExportForSharing,
    [guid[]]$StepDefinitionId = @(),
    [string]$ScriptSourcePath,
    [string]$ContributionOutputPath = (Join-Path (Get-Location).Path ("StepDefinitionContribution-{0}.zip" -f (Get-Date -Format 'yyyyMMdd-HHmmss')))
)

$ErrorActionPreference = 'Stop'
$DeployRCompanionPath = (Resolve-Path -LiteralPath $DeployRCompanionPath).Path
$ContributionOutputPath = [IO.Path]::GetFullPath($ContributionOutputPath, (Get-Location).Path)
if ($ExportForSharing -and (Test-Path -LiteralPath $ContributionOutputPath)) {
    throw "Contribution ZIP already exists; choose a new -ContributionOutputPath: $ContributionOutputPath"
}

$modulePath = 'C:\Program Files\2Pint Software\DeployR\Client\PSModules\DeployR.Utility'
$registryPath = 'HKLM:\SOFTWARE\2Pint Software\DeployR\GeneralSettings'
$passcodePath = 'D:\DeployRPasscode.txt'
$converter = Join-Path $DeployRCompanionPath '.github\scripts\ConvertTo-StepDefinitionSource.ps1'
$builder = Join-Path $DeployRCompanionPath '.github\scripts\Build-StepDefinitionCatalog.ps1'
$manifestPath = Join-Path $DeployRCompanionPath 'StepDefinitions\StepDefinitions.json'

foreach ($required in $converter, $builder) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Update the DeployR Companion checkout; this script needs $required"
    }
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
$selectedIds = @($StepDefinitionId | ForEach-Object { $_.ToString() })
if ($selectedIds.Count -eq 0 -and $ExportForSharing) {
    if (-not (Get-Command Out-GridView -ErrorAction SilentlyContinue)) {
        throw 'Install the Out-GridView module, or specify one or more -StepDefinitionId values.'
    }
    $selectedIds = @(
        $stepDefinitions |
            Select-Object @{ Name = 'Id'; Expression = { [string]$_.id } }, name, typeName |
            Out-GridView -Title 'Select step definitions to share (Ctrl-click for multiple)' -PassThru |
            ForEach-Object { ([guid]$_.Id).ToString() }
    )
    if ($selectedIds.Count -eq 0) { throw 'No step definitions were selected for sharing.' }
}
if ($selectedIds.Count -gt 0) {
    $available = @($stepDefinitions | ForEach-Object { ([guid]$_.id).ToString() })
    $missingIds = @($selectedIds | Where-Object { $_ -notin $available })
    if ($missingIds.Count -gt 0) {
        throw "Selected definition GUID(s) were not found or are excluded from the catalog: $($missingIds -join ', ')"
    }
    $stepDefinitions = @($stepDefinitions | Where-Object { ([guid]$_.id).ToString() -in $selectedIds })
}
if ($stepDefinitions.Count -eq 0) {
    throw 'DeployR returned no eligible step definitions. The catalog was not changed.'
}

$stagingPath = Join-Path ([IO.Path]::GetTempPath()) ('DeployRCatalogExport-' + [guid]::NewGuid().ToString('N'))
try {
    $exportPath = Join-Path $stagingPath 'Export'
    New-Item -Path $exportPath -ItemType Directory | Out-Null
    foreach ($stepDefinition in $stepDefinitions) {
        Write-Host "Exporting step definition: $($stepDefinition.name) | $($stepDefinition.id)" -ForegroundColor Cyan
        Export-DeployRStepDefinition -Id ([string]$stepDefinition.id) -DestinationFolder $exportPath -ErrorAction Stop
    }
    $exported = @(Get-ChildItem -LiteralPath $exportPath -Filter '*.json' -File | ForEach-Object FullName)
    if ($exported.Count -ne $stepDefinitions.Count) {
        throw "Expected $($stepDefinitions.Count) exported step definition(s) but found $($exported.Count)."
    }
    $convert = @{ Path = $exported }
    if ($ScriptSourcePath) { $convert.ScriptSourcePath = $ScriptSourcePath }

    if ($ExportForSharing) {
        $contributor = (Read-Host 'Contributor name to include with this contribution').Trim()
        $testedWithDeployR = (Read-Host 'DeployR version used to test these definitions').Trim()
        if (-not $contributor -or -not $testedWithDeployR) {
            throw 'A contributor name and tested DeployR version are required for a sharing package.'
        }
        $packageRoot = Join-Path $stagingPath 'Package'
        & $converter @convert -RepositoryRoot $packageRoot -Contributor $contributor -TestedWithDeployR $testedWithDeployR
        foreach ($stepDefinition in $stepDefinitions) {
            $id = ([guid]$stepDefinition.id).ToString()
            $description = (Read-Host "Short description for '$($stepDefinition.name)'").Trim()
            if (-not $description -or $description.Length -gt 500) {
                throw "A description of 1-500 characters is required for '$($stepDefinition.name)'."
            }
            $metadataFile = Join-Path $packageRoot "StepDefinitions\DefinitionMetadata\$id.json"
            $metadata = Get-Content -LiteralPath $metadataFile -Raw | ConvertFrom-Json
            $metadata.description = $description
            $metadata | ConvertTo-Json | Set-Content -LiteralPath $metadataFile -Encoding utf8
        }
        $outputParent = Split-Path -Parent $ContributionOutputPath
        New-Item -Path $outputParent -ItemType Directory -Force | Out-Null
        Compress-Archive -LiteralPath (Join-Path $packageRoot 'StepDefinitions') -DestinationPath $ContributionOutputPath -CompressionLevel Optimal
        Write-Host "Created contribution ZIP: $ContributionOutputPath" -ForegroundColor Green
        Write-Host 'Extract it into the root of a DeployR Companion branch, run .github\scripts\Build-StepDefinitionCatalog.ps1 -Mode Generate, review every file, and open a PR.'
        return
    }

    $previousIds = @()
    if (Test-Path -LiteralPath $manifestPath -PathType Leaf) {
        $previousIds = @((Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json).stepDefinitions | ForEach-Object { ([guid]$_.id).ToString() })
    }
    & $converter @convert -RepositoryRoot $DeployRCompanionPath
    & $builder -Mode Generate
    $exportedIds = @($stepDefinitions | ForEach-Object { ([guid]$_.id).ToString() })
    $added = @($exportedIds | Where-Object { $_ -notin $previousIds })
    Write-Host "Exported $($exportedIds.Count) step definition(s); $($added.Count) new to the catalog." -ForegroundColor Green
    if ($selectedIds.Count -eq 0) {
        $notOnServer = @($previousIds | Where-Object { $_ -notin $exportedIds })
        if ($notOnServer.Count -gt 0) {
            Write-Host "$($notOnServer.Count) catalog step(s) are not on this server and were left unchanged." -ForegroundColor Yellow
        }
    }
    Write-Host 'Review the changes with git diff before committing.' -ForegroundColor Green
}
finally {
    if (Test-Path -LiteralPath $stagingPath) { Remove-Item -LiteralPath $stagingPath -Recurse -Force }
}
