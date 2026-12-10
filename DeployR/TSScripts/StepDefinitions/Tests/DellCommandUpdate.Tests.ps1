<#
.SYNOPSIS
Tests Dell Command Update edition selection.
.DESCRIPTION
Loads the catalog selection function without running the DeployR step.
Downloads, installers, runtime checks, and catalog access are mocked.
.EXAMPLE
Invoke-Pester .\DellCommandUpdate.Tests.ps1
.NOTES
Author: Not specified
Created: 2026-12-10
Change History:
    2026-12-10: Added Classic and Universal selection regression tests.
#>

$scriptPath = Join-Path $PSScriptRoot '..\DellCommandUpdate.ps1'
$tokens = $null
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count -gt 0) {
    throw "Unable to parse Dell Command Update script: $($parseErrors -join '; ')"
}
$selectionFunction = $ast.FindAll({
    param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-DCUAppUpdates'
}, $true) | Select-Object -First 1
if (-not $selectionFunction) {
    throw 'Unable to find Get-DCUAppUpdates.'
}
Invoke-Expression $selectionFunction.Extent.Text
$mainIf = $ast.FindAll({
    param($node)
    $node -is [System.Management.Automation.Language.IfStatementAst] -and
        $node.Extent.Text.StartsWith('if ((Get-DCUVersion) -match "False")') -and
        $node.Extent.Text.Contains('Get-DCUAppUpdates -Latest')
}, $true) | Select-Object -First 1
if (-not $mainIf) {
    throw 'Unable to find the DCU installation flow.'
}
$mainBlock = [scriptblock]::Create($mainIf.Extent.Text)
$classicConversion = $ast.FindAll({
    param($node)
    $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and
        $node.Extent.Text.StartsWith('[bool]$DCUUseClassic =')
}, $true) | Select-Object -First 1
if (-not $classicConversion) {
    throw 'Unable to find the DCUUseClassic conversion.'
}
$classicConversionBlock = [scriptblock]::Create($classicConversion.Extent.Text)

function Get-DCUUpdateList {
    [CmdletBinding()]
    param([string]$SystemSKUNumber, [string[]]$updateType)
}
function Get-DCUVersion {}
function Test-WindowsDesktopRuntime {
    param([string]$RequiredBaseVersion)
}
function Start-BitsTransfer {
    [CmdletBinding()]
    param([string]$Source, [string]$Destination, [string]$DisplayName, [string]$Description)
}

Describe 'Dell Command Update task sequence setting' {
    It 'enables Classic for the task sequence string true' {
        $DCUUseClassic = 'True'
        . $classicConversionBlock
        $DCUUseClassic | Should Be $true
    }

    It 'defaults to Universal when the setting is empty' {
        $DCUUseClassic = ''
        . $classicConversionBlock
        $DCUUseClassic | Should Be $false
    }
}

Describe 'Dell Command Update catalog edition selection' {
    BeforeEach {
        $script:apps = @(
            [pscustomobject]@{ PackageID = 'C59'; Name = 'Dell Command | Update'; VendorVersion = '5.9.0'; ReleaseDate = [datetime]'2026-01-01'; Path = 'https://example.test/classic59.exe' }
            [pscustomobject]@{ PackageID = 'C510'; Name = 'Dell Command | Update'; VendorVersion = '5.10.0'; ReleaseDate = [datetime]'2026-02-01'; Path = 'https://example.test/classic510.exe' }
            [pscustomobject]@{ PackageID = 'U515'; Name = 'Dell Command | Update Windows Universal Application'; VendorVersion = '5.15.0'; ReleaseDate = [datetime]'2026-03-01'; Path = 'https://example.test/universal515.exe' }
        )
        Mock Get-CimInstance { [pscustomobject]@{ Manufacturer = 'Dell Inc.'; SystemSKUNumber = '0C08' } }
        Mock Get-DCUUpdateList { $script:apps }
        Mock Get-DCUVersion { $false }
        Mock Test-Path { $true }
        Mock Start-BitsTransfer {}
        Mock Invoke-WebRequest {}
        Mock Start-Process { [pscustomobject]@{ HasExited = $true; ExitCode = 0 } }
        Mock Start-Sleep {}
        Mock Write-Progress {}
    }

    It 'selects the newest Classic version numerically' {
        $selected = Get-DCUAppUpdates -SystemSKUNumber '0C08' -Classic -Latest
        $selected.PackageID | Should Be 'C510'
    }

    It 'selects Universal by default' {
        $selected = Get-DCUAppUpdates -SystemSKUNumber '0C08' -Latest
        $selected.PackageID | Should Be 'U515'
    }

    It 'fails if the requested Classic edition is not in the catalog' {
        $script:apps = @($script:apps | Where-Object { $_.PackageID -eq 'U515' })
        { Get-DCUAppUpdates -SystemSKUNumber '0C08' -Classic -Latest } |
            Should Throw 'No Classic Dell Command Update package found'
    }

    It 'fails instead of selecting an invalid version' {
        $script:apps[0].VendorVersion = 'invalid'
        { Get-DCUAppUpdates -SystemSKUNumber '0C08' -Classic -Latest } |
            Should Throw 'Invalid Dell Command Update version'
    }

    It 'downloads and installs the selected Classic package' {
        Get-DCUAppUpdates -SystemSKUNumber '0C08' -Classic -Install | Out-Null

        Assert-MockCalled Start-BitsTransfer -Times 1 -Scope It -ParameterFilter {
            $Source -eq 'https://example.test/classic510.exe'
        }
        Assert-MockCalled Start-Process -Times 1 -Scope It
    }

    It 'honors an explicit download URL even when Classic is selected' {
        Get-DCUAppUpdates -Classic -Install -DownloadURL 'https://example.test/custom.exe' | Out-Null

        Assert-MockCalled Get-DCUUpdateList -Times 0 -Scope It
        Assert-MockCalled Start-BitsTransfer -Times 1 -Scope It -ParameterFilter {
            $Source -eq 'https://example.test/custom.exe'
        }
    }
}

Describe 'Dell Command Update installation flow' {
    BeforeEach {
        $DCUUseClassic = $true
        $DCUDownloadURL = ''
        $WindowsDesktopRuntimeVerRequired = '10.0'
        Mock Get-DCUVersion { $false }
        Mock Test-WindowsDesktopRuntime { $true }
        Mock Write-Host {}
    }

    It 'passes Classic to catalog selection and both installation attempts' {
        Mock Get-DCUAppUpdates {
            if ($Latest) {
                [pscustomobject]@{ VendorVersion = '5.10.0' }
            }
            elseif (-not $UseWebRequest) {
                throw 'BITS failed'
            }
        }

        . $mainBlock

        Assert-MockCalled Get-DCUAppUpdates -Times 1 -Scope It -ParameterFilter { $Latest -and $Classic }
        Assert-MockCalled Get-DCUAppUpdates -Times 1 -Scope It -ParameterFilter { $Install -and $Classic -and -not $UseWebRequest }
        Assert-MockCalled Get-DCUAppUpdates -Times 1 -Scope It -ParameterFilter { $Install -and $Classic -and $UseWebRequest }
    }

    It 'retains the URL override while requesting the Classic fallback version' {
        $DCUDownloadURL = 'https://example.test/custom.exe'
        Mock Get-DCUAppUpdates {
            if ($Latest) {
                [pscustomobject]@{ VendorVersion = '5.10.0' }
            }
        }

        . $mainBlock

        Assert-MockCalled Get-DCUAppUpdates -Times 1 -Scope It -ParameterFilter { $Latest -and $Classic }
        Assert-MockCalled Get-DCUAppUpdates -Times 1 -Scope It -ParameterFilter {
            $Install -and $Classic -and $DownloadURL -eq 'https://example.test/custom.exe'
        }
    }
}
