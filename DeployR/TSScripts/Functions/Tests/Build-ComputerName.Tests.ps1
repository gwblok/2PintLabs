<#
.SYNOPSIS
Tests computer naming and DeployR task sequence integration.
.DESCRIPTION
Mocks hardware inventory, module imports, and name changes. Does not rename
the computer or write task sequence variables.
.EXAMPLE
Invoke-Pester .\Build-ComputerName.Tests.ps1
.NOTES
Author: Not specified
Created: 2026-12-08
Change History:
2026-12-08 - Added DeployR regression tests.
#>

. (Join-Path $PSScriptRoot '..\Build-ComputerName.ps1')

# Pester 3 cannot mock Get-Module's PSEdition parameter on PowerShell 7.
function Get-Module {
    param([string[]]$Name, [switch]$ListAvailable)
    Microsoft.PowerShell.Core\Get-Module @PSBoundParameters
}

Describe 'Build-ComputerName' {
    BeforeEach {
        Mock Get-CimInstance {
            switch ($ClassName) {
                'Win32_ComputerSystem' { [pscustomobject]@{ Manufacturer = 'Dell Inc.'; Model = 'Latitude 7450' } }
                'Win32_ComputerSystemProduct' { [pscustomobject]@{} }
                'Win32_BIOS' { [pscustomobject]@{ SerialNumber = 'ABC1234' } }
            }
        }
        Mock Get-Module { [pscustomobject]@{ Name = 'DeployR.Utility' } }
        Mock Import-Module {}
        Mock Set-Item {}
        Mock Rename-Computer {}
    }

    It 'returns the Dell name without changing anything by default' {
        Build-ComputerName | Should Be 'DL-7450-ABC1234'
        Assert-MockCalled Rename-Computer -Times 0 -Scope It
        Assert-MockCalled Set-Item -Times 0 -Scope It
        Assert-MockCalled Import-Module -Times 0 -Scope It
    }

    It 'preserves Apply behavior outside DeployR' {
        Build-ComputerName -Apply | Should Be 'DL-7450-ABC1234'
        Assert-MockCalled Rename-Computer -Times 1 -Scope It -ParameterFilter { $NewName -eq 'DL-7450-ABC1234' }
        Assert-MockCalled Set-Item -Times 0 -Scope It
    }

    It 'sets the task sequence variable without renaming even with Apply' {
        Build-ComputerName -DeployR -Apply | Should Be 'DL-7450-ABC1234'
        Assert-MockCalled Set-Item -Times 1 -Scope It -ParameterFilter {
            $LiteralPath -eq 'TSEnv:ComputerName' -and $Value -eq 'DL-7450-ABC1234'
        }
        Assert-MockCalled Rename-Computer -Times 0 -Scope It
        Assert-MockCalled Import-Module -Times 0 -Scope It
    }

    It 'imports the discoverable DeployR module when not already loaded' {
        Mock Get-Module {
            if ($ListAvailable) { [pscustomobject]@{ Name = 'DeployR.Utility' } }
        }
        Build-ComputerName -DeployR | Should Be 'DL-7450-ABC1234'
        Assert-MockCalled Import-Module -Times 1 -Scope It -ParameterFilter { $Name -eq 'DeployR.Utility' }
    }

    It 'uses the WinPE module path when not discoverable' {
        Mock Get-Module {}
        Build-ComputerName -DeployR | Should Be 'DL-7450-ABC1234'
        Assert-MockCalled Import-Module -Times 1 -Scope It -ParameterFilter {
            $Name -eq 'X:\_2P\Client\PSModules\DeployR.Utility\DeployR.Utility.psd1'
        }
    }

    It 'fails explicitly when the task sequence variable cannot be written' {
        Mock Set-Item { throw 'Task sequence variable write failed' }
        { Build-ComputerName -DeployR } | Should Throw 'Task sequence variable write failed'
        Assert-MockCalled Rename-Computer -Times 0 -Scope It
    }
}
