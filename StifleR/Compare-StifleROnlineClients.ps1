<#
.SYNOPSIS
    Compares StifleR Connections and ClientsManaged membership and duplicates.

.DESCRIPTION
    Queries ROOT\StifleR on one server and compares non-empty AgentIds,
    ignoring case and surrounding whitespace. Returns a report containing
    counts, records present in only one class, duplicate groups within each
    class, and records without an AgentId.

    Duplicate computer names are reported separately from duplicate AgentIds:
    a shared name alone does not establish that records are the same device.
    Records without an AgentId are not matched by name.

    Requires Windows, the CimCmdlets module, and read access to the StifleR
    WMI provider. Remote queries require CIM connectivity to the server.
    Queries run sequentially, not as an atomic snapshot, so clients connecting
    or disconnecting during collection can cause temporary differences.
    No StifleR data is modified. Creates a local output directory containing
    a timestamped StifleRComparison XML file, including both queried populations and class
    breakdowns. Displays a summary, class counts, and duplicate groups.
    The export contains customer WMI data, potentially including computer
    names, IP addresses, domains, and other identifying details. Review it
    and obtain approval under customer policy before sharing.

.PARAMETER ComputerName
    The StifleR server to query. Defaults to localhost.

.PARAMETER IncludeServers
    Includes server connection instances. By default, Connections instances
    whose CIM class name contains Server are excluded, matching
    Get-OnlineClientInfo.

.PARAMETER OutputDirectory
    Local directory for the CLIXML report. Defaults to the current user's
    Downloads folder, including its redirected location if configured.
    The directory is created if needed. An existing report is not overwritten.

.EXAMPLE
    .\Compare-StifleROnlineClients.ps1 -ComputerName StifleR01
    Displays diagnostic counts and saves the full report automatically.

.EXAMPLE
    $report = .\Compare-StifleROnlineClients.ps1
    $report.Summary | Format-List
    $report.OnlyInConnections | Format-Table ComputerName, AgentId, ConnectionID
    $report.OnlyInClientsManaged | Format-Table ComputerName, AgentId

.EXAMPLE
    $report = .\Compare-StifleROnlineClients.ps1 -ComputerName StifleR01
    $report.Duplicates | Format-Table Source, Property, Value, Count
    $report.Duplicates | ForEach-Object { $_.Records }
    Shows duplicate groups and their original WMI records.

.EXAMPLE
    $report.MissingAgentId | Format-List
    $report.OnlyInConnections | Export-Csv -Path .\OnlyInConnections.csv -NoTypeInformation
    Inspects records that cannot be matched and exports connection-only records.

.NOTES
    Author: Not specified
    Created: 2026-12-04
    Change History:
    2026-12-04: Initial version.
    2026-12-04: Added class breakdowns, snapshots, console output, and CLIXML export.
    2026-12-04: Defaulted exports to Downloads with timestamped file names.
#>
[CmdletBinding()]
param (
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$ComputerName = 'localhost',

    [Parameter()]
    [switch]$IncludeServers,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputDirectory
)

# Resolve the Windows Downloads known folder, respecting folder redirection.
if (-not $PSBoundParameters.ContainsKey('OutputDirectory')) {
    $downloadsPath = Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -Name '{374DE290-123F-4565-9164-39C4925E467B}' -ErrorAction Stop
    $OutputDirectory = [Environment]::ExpandEnvironmentVariables($downloadsPath)
    if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
        throw 'The Windows Downloads folder is not configured. Specify OutputDirectory.'
    }
}

# Verify the output location before collecting potentially lengthy WMI queries.
$outputFolder = New-Item -Path $OutputDirectory -ItemType Directory -Force -ErrorAction Stop
$reportPath = Join-Path -Path $outputFolder.FullName -ChildPath "StifleRComparison-$(Get-Date -Format 'yyyyMMdd-HHmmss-fff').xml"
if (Test-Path -LiteralPath $reportPath -ErrorAction Stop) {
    throw "Report already exists: $reportPath. Specify a different OutputDirectory."
}

# Collect each class once; fail explicitly if either query fails.
$collectionStarted = Get-Date
$connections = @(
    Get-CimInstance -ComputerName $ComputerName -Namespace 'ROOT\StifleR' -ClassName 'Connections' -ErrorAction Stop
)
$managedClients = @(
    Get-CimInstance -ComputerName $ComputerName -Namespace 'ROOT\StifleR' -ClassName 'ClientsManaged' -ErrorAction Stop
)
$collectionCompleted = Get-Date

$excludedServerConnections = @(
    $connections | Where-Object { $_.CimClass.CimClassName -match 'Server' }
)
if (-not $IncludeServers) {
    $connections = @(
        $connections | Where-Object { $_.CimClass.CimClassName -notmatch 'Server' }
    )
}

$sources = [ordered]@{
    Connections    = $connections
    ClientsManaged = $managedClients
}
$agentLookups = @{}
$duplicates = @(
    foreach ($source in $sources.Keys) {
        $lookup = @{}
        foreach ($record in $sources[$source]) {
            $agentId = ([string]$record.AgentId).Trim()
            if ($agentId) {
                $lookup[$agentId] = $true
            }
        }
        $agentLookups[$source] = $lookup

        # Preserve the records in each group so duplicate identities can be
        # inspected without assuming they represent stale connections.
        foreach ($property in 'AgentId', 'ComputerName') {
            $groups = $sources[$source] |
                Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_.$property) } |
                Group-Object -Property { ([string]$_.$property).Trim().ToUpperInvariant() }

            foreach ($group in $groups) {
                if ($group.Count -gt 1) {
                    [PSCustomObject]@{
                        Source   = $source
                        Property = $property
                        Value    = $group.Name
                        Count    = $group.Count
                        Records  = @($group.Group)
                    }
                }
            }
        }
    }
)

$missingAgentId = @(
    foreach ($source in $sources.Keys) {
        foreach ($record in $sources[$source]) {
            if ([string]::IsNullOrWhiteSpace([string]$record.AgentId)) {
                [PSCustomObject]@{
                    Source = $source
                    Record = $record
                }
            }
        }
    }
)
if ($missingAgentId.Count -gt 0) {
    Write-Warning "$($missingAgentId.Count) record(s) have no AgentId and cannot be compared. See MissingAgentId."
}

# Keep original records, including duplicates, in the membership differences.
$onlyInConnections = @(
    $connections | Where-Object {
        $agentId = ([string]$_.AgentId).Trim()
        $agentId -and -not $agentLookups.ClientsManaged.ContainsKey($agentId)
    } | Sort-Object -Property ComputerName, AgentId
)
$onlyInClientsManaged = @(
    $managedClients | Where-Object {
        $agentId = ([string]$_.AgentId).Trim()
        $agentId -and -not $agentLookups.Connections.ContainsKey($agentId)
    } | Sort-Object -Property ComputerName, AgentId
)
$sharedAgentIds = @(
    $agentLookups.Connections.Keys | Where-Object { $agentLookups.ClientsManaged.ContainsKey($_) }
)

# Group the same snapshots used for comparison, rather than issuing more queries
# while live connection membership may be changing.
$classPopulations = [ordered]@{
    Connections          = $connections
    ClientsManaged       = $managedClients
    OnlyInConnections    = $onlyInConnections
    OnlyInClientsManaged = $onlyInClientsManaged
}
$classBreakdown = @(
    foreach ($population in $classPopulations.Keys) {
        $classPopulations[$population] |
            Group-Object -Property { $_.CimClass.CimClassName } |
            Sort-Object -Property Name |
            ForEach-Object {
                [PSCustomObject]@{
                    Population = $population
                    ClassName  = $_.Name
                    Count      = $_.Count
                }
            }
    }
)

$report = [PSCustomObject]@{
    Summary = [PSCustomObject]@{
        ComputerName                       = $ComputerName
        CollectionStarted                  = $collectionStarted
        CollectionCompleted                = $collectionCompleted
        IncludeServers                     = $IncludeServers.IsPresent
        ExcludedServerConnections          = $(if ($IncludeServers) { 0 } else { $excludedServerConnections.Count })
        ConnectionsCount                   = $connections.Count
        ClientsManagedCount                = $managedClients.Count
        UniqueConnectionAgentIds           = $agentLookups.Connections.Count
        UniqueClientsManagedAgentIds       = $agentLookups.ClientsManaged.Count
        SharedAgentIds                     = $sharedAgentIds.Count
        OnlyInConnectionsRecordCount       = $onlyInConnections.Count
        OnlyInClientsManagedRecordCount    = $onlyInClientsManaged.Count
        DuplicateAgentIdGroups             = @($duplicates | Where-Object { $_.Property -eq 'AgentId' }).Count
        DuplicateComputerNameGroups        = @($duplicates | Where-Object { $_.Property -eq 'ComputerName' }).Count
        MissingAgentIdRecordCount          = $missingAgentId.Count
    }
    OnlyInConnections    = $onlyInConnections
    OnlyInClientsManaged = $onlyInClientsManaged
    Duplicates           = $duplicates
    MissingAgentId       = $missingAgentId
    ClassBreakdown       = $classBreakdown
    Connections          = $connections
    ClientsManaged       = $managedClients
    ExcludedServers      = $(if ($IncludeServers) { @() } else { $excludedServerConnections })
    ReportPath           = $reportPath
}

# Preserve nested duplicate records and full WMI data for offline analysis.
$report | Export-Clixml -LiteralPath $reportPath -Depth 10 -NoClobber -ErrorAction Stop

Write-Host ($report.Summary | Format-List | Out-String)
Write-Host '--- CIM class populations ---'
Write-Host ($classBreakdown | Format-Table -AutoSize | Out-String)
Write-Host '--- Duplicate groups ---'
Write-Host ($duplicates | Format-Table Source, Property, Value, Count -AutoSize | Out-String)
Write-Host "Full report saved to: $reportPath"
Write-Warning 'The report contains customer WMI data. Review and obtain approval before sharing.'

$report
