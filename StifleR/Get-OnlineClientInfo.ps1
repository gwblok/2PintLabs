<#
.SYNOPSIS
    Retrieves a summary or details for clients currently online in StifleR.

.DESCRIPTION
    Defines functions that query the StifleR namespace for online clients.
    Get-OnlineClientInfo uses the Connections class; the
    Get-OnlineClientInfoFromClientsManaged function uses the ClientsManaged
    class.

.PARAMETER ComputerName
    The StifleR server to query. Defaults to localhost.

.PARAMETER IncludeServers
    Includes StifleR server connection instances in the results.

.PARAMETER Details
    Returns the current connection information for each online client instead
    of the total count and list of computer names.

.EXAMPLE
    . .\Get-OnlineClientInfo.ps1
    Get-OnlineClientInfo
    Returns the total count and names of currently connected clients.

.EXAMPLE
    Get-OnlineClientInfo -ComputerName StifleR01 -Details
    Returns current connection information for clients connected to StifleR01.

.EXAMPLE
    Get-OnlineClientInfoFromClientsManaged -ComputerName StifleR01
    Returns the count and names reported by the ClientsManaged class.

.NOTES
    Author: Not specified
    Created: 2026-12-04
    Change History:
    2026-12-04: Initial version.
    2026-12-04: Added a ClientsManaged-based online client query.
#>
function Get-OnlineClientInfo {
    [CmdletBinding()]
    param (
        [Parameter()]
        [ValidateNotNullOrEmpty()]
        [string]$ComputerName = 'localhost',

        [Parameter()]
        [switch]$IncludeServers,

        [Parameter()]
        [switch]$Details
    )

    # Connections contains active connections; unlike Clients, it does not
    # include clients that are only present in the StifleR database.
    $connections = @(Get-CimInstance -ComputerName $ComputerName -Namespace 'ROOT\StifleR' -ClassName 'Connections' -ErrorAction Stop)

    if (-not $IncludeServers) {
        $connections = @($connections | Where-Object {
            $_.CimClass.CimClassName -notmatch 'Server'
        })
    }

    $ActiveClients = @(
        $connections |
            Sort-Object -Property ComputerName |
            Select-Object -Property ComputerName, ConnectionID, AgentId, Connected, ClientIPAddress, IPAddress, NetworkGroupId, VPN
    )

    if ($Details) {
        return $ActiveClients
    }

    [PSCustomObject]@{
        TotalCount = $ActiveClients.Count
        Names      = @($ActiveClients | ForEach-Object { $_.ComputerName })
    }
}

function Get-OnlineClientInfoFromClientsManaged {
    <#
    .SYNOPSIS
        Retrieves online clients directly from the StifleR ClientsManaged class.

    .DESCRIPTION
        Queries ROOT\StifleR\ClientsManaged, which the StifleR scripting
        examples use to identify currently connected clients. By default,
        returns a count and computer-name list. Use Details to return each
        managed client's WMI properties.

    .PARAMETER ComputerName
        The StifleR server to query. Defaults to localhost.

    .PARAMETER Details
        Returns the current WMI properties for each online client instead of
        the total count and list of computer names.

    .EXAMPLE
        Get-OnlineClientInfoFromClientsManaged
        Returns the count and names of currently managed clients.

    .EXAMPLE
        Get-OnlineClientInfoFromClientsManaged -ComputerName StifleR01 -Details
        Returns WMI details for clients reported by StifleR01.
    #>
    [CmdletBinding()]
    param (
        [Parameter()]
        [ValidateNotNullOrEmpty()]
        [string]$ComputerName = 'localhost',

        [Parameter()]
        [switch]$Details
    )

    $managedClients = @(
        Get-CimInstance -ComputerName $ComputerName -Namespace 'ROOT\StifleR' -ClassName 'ClientsManaged' -ErrorAction Stop |
            Sort-Object -Property ComputerName
    )

    if ($Details) {
        return @($managedClients | Select-Object -Property *)
    }

    [PSCustomObject]@{
        TotalCount = $managedClients.Count
        Names      = @($managedClients | ForEach-Object { $_.ComputerName })
    }
}
