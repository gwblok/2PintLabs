<#
.SYNOPSIS
Tests Company Portal download and failure diagnostics.
.DESCRIPTION
Loads only the script's helper functions and mocks web requests and delays.
Does not download, provision, or install Company Portal.
.EXAMPLE
Invoke-Pester .\Install-CompanyPortal.Tests.ps1
.NOTES
Author: Not specified
Created: 2026-12-10
Change History:
    2026-12-10: Added download and diagnostic regression tests.
#>

# Load helpers without running the provisioning script on the test computer.
$scriptPath = Join-Path $PSScriptRoot '..\Install-CompanyPortal.ps1'
$tokens = $null
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count -gt 0) {
    throw "Unable to parse Company Portal script: $($parseErrors -join '; ')"
}
$functions = $ast.FindAll({
    param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst]
}, $false)
foreach ($function in $functions) {
    Invoke-Expression $function.Extent.Text
}
$mainTry = $ast.FindAll({
    param($node)
    $node -is [System.Management.Automation.Language.TryStatementAst] -and
        $node.Extent.Text -match 'Write-CompanyPortalFailure'
}, $true) | Select-Object -First 1
if (-not $mainTry) {
    throw 'Unable to find the Company Portal provisioning block.'
}
$mainBlock = [scriptblock]::Create($mainTry.Extent.Text)

function New-TestPreinstallKit {
    param([string]$Root)

    $packageContent = Join-Path $Root 'package'
    New-Item -ItemType Directory -Path $packageContent -Force | Out-Null
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $bundlePath = Join-Path $packageContent 'CompanyPortal.appxbundle'
    $bundle = [System.IO.Compression.ZipFile]::Open($bundlePath, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        $entry = $bundle.CreateEntry('AppxMetadata/AppxBundleManifest.xml')
        $writer = [System.IO.StreamWriter]::new($entry.Open())
        try {
            $writer.Write('<Bundle><Identity Name="Microsoft.CompanyPortal" Version="1.2.3.4"/><Packages><Package Type="application" Architecture="x64"/></Packages></Bundle>')
        }
        finally {
            $writer.Dispose()
        }
    }
    finally {
        $bundle.Dispose()
    }
    Set-Content -LiteralPath (Join-Path $packageContent 'CompanyPortal_License1.xml') -Value 'test license'
    Set-Content -LiteralPath (Join-Path $packageContent 'Framework_1.0.0.0_x64__test.appx') -Value 'test dependency'
    $kitPath = Join-Path $Root 'kit.zip'
    Compress-Archive -Path (Join-Path $packageContent '*') -DestinationPath $kitPath
    return $kitPath
}

Describe 'Company Portal download' {
    BeforeEach {
        $script:messages = @()
        $script:attempts = 0
        $script:downloadPath = Join-Path $TestDrive 'kit.zip'
        Mock Write-Host { $script:messages += [string]$Object }
        Mock Start-Sleep {}
    }

    It 'logs the size only after a successful download' {
        Mock Invoke-WebRequest {
            Set-Content -LiteralPath $OutFile -Value 'test archive'
        }

        Save-CompanyPortalKit -Uri 'https://example.test/kit.zip' -Destination $script:downloadPath

        ($script:messages -join "`n") | Should Match 'Download completed: \d+ bytes'
        Assert-MockCalled Invoke-WebRequest -Times 1 -Scope It
    }

    It 'retries a closed connection and replaces the partial file' {
        Mock Invoke-WebRequest {
            $script:attempts++
            if ($script:attempts -eq 1) {
                Set-Content -LiteralPath $OutFile -Value 'partial'
                throw [System.Net.WebException]::new('Connection closed', [System.Net.WebExceptionStatus]::ConnectionClosed)
            }
            if (Test-Path -LiteralPath $OutFile) {
                throw 'Partial download was not removed.'
            }
            Set-Content -LiteralPath $OutFile -Value 'complete'
        }

        Save-CompanyPortalKit -Uri 'https://example.test/kit.zip' -Destination $script:downloadPath

        (Get-Content -LiteralPath $script:downloadPath) | Should Be 'complete'
        Assert-MockCalled Invoke-WebRequest -Times 2 -Scope It
        Assert-MockCalled Start-Sleep -Times 1 -Scope It
    }

    It 'fails after three transient failures without reporting success' {
        Mock Invoke-WebRequest {
            throw [System.Net.WebException]::new('Connection closed', [System.Net.WebExceptionStatus]::ConnectionClosed)
        }

        { Save-CompanyPortalKit -Uri 'https://example.test/kit.zip' -Destination $script:downloadPath } |
            Should Throw 'Connection closed'
        Assert-MockCalled Invoke-WebRequest -Times 3 -Scope It
        Assert-MockCalled Start-Sleep -Times 2 -Scope It
        ($script:messages -join "`n") | Should Not Match 'Download completed'
    }

    It 'does not retry a non-transient download error' {
        Mock Invoke-WebRequest { throw [System.UnauthorizedAccessException]::new('Access denied') }

        { Save-CompanyPortalKit -Uri 'https://example.test/kit.zip' -Destination $script:downloadPath } |
            Should Throw 'Access denied'
        Assert-MockCalled Invoke-WebRequest -Times 1 -Scope It
        Assert-MockCalled Start-Sleep -Times 0 -Scope It
    }

    It 'rejects an empty downloaded file' {
        Mock Invoke-WebRequest { New-Item -Path $OutFile -ItemType File -Force | Out-Null }

        { Save-CompanyPortalKit -Uri 'https://example.test/kit.zip' -Destination $script:downloadPath } |
            Should Throw 'empty or not a file'
        ($script:messages -join "`n") | Should Not Match 'Download completed'
    }
}

Describe 'Company Portal failure diagnostics' {
    BeforeEach {
        $script:messages = @()
        $script:warnings = @()
        $script:logPath = Join-Path $TestDrive "$([guid]::NewGuid().ToString('N')).log"
        Mock Write-Host { $script:messages += [string]$Object }
        Mock Write-Warning { $script:warnings += [string]$Message }
        try {
            throw [System.IO.IOException]::new('Outer failure', [System.Exception]::new('Inner failure'))
        }

        catch {
            $script:failure = $_
        }
    }

    It 'prints a bounded DISM log and nested error details for a DISM failure' {
        1..100 | ForEach-Object { "DISM line $_" } | Set-Content -LiteralPath $script:logPath

        Write-CompanyPortalFailure -Failure $script:failure -Stage 'provisioning with DISM' `
            -DismLogPath $script:logPath -DismInProgress $true

        $output = $script:messages -join "`n"
        $output | Should Match 'Outer failure'
        $output | Should Match 'Inner failure'
        $output | Should Match 'DISM line 21'
        $output | Should Match 'DISM line 100'
        $output | Should Not Match 'DISM line 20(\r?\n|$)'
        ($script:warnings -join "`n") | Should Match 'provisioning with DISM'
    }

    It 'does not report a DISM log for a download failure' {
        Set-Content -LiteralPath $script:logPath -Value 'unrelated DISM content'

        Write-CompanyPortalFailure -Failure $script:failure -Stage 'downloading' `
            -DismLogPath $script:logPath -DismInProgress $false

        ($script:messages -join "`n") | Should Match 'did not occur during a DISM operation'
        ($script:messages -join "`n") | Should Not Match 'unrelated DISM content'
    }

    It 'reports when a DISM failure has no log file' {
        Write-CompanyPortalFailure -Failure $script:failure -Stage 'checking DISM' `
            -DismLogPath $script:logPath -DismInProgress $true

        ($script:warnings -join "`n") | Should Match 'did not create its log file'
    }
}

Describe 'Company Portal provisioning flow' {
    BeforeEach {
        $ErrorActionPreference = 'Stop'
        $script:messages = @()
        $script:warnings = @()
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $workingDirectory = Join-Path $root 'working'
        New-Item -ItemType Directory -Path $workingDirectory -Force | Out-Null
        $logPath = Join-Path $root 'dism.log'
        $identity = [pscustomobject]@{ Name = 'test SYSTEM' }
        $architecture = 'x64'
        $packageName = 'Microsoft.CompanyPortal'
        $downloadUrl = 'https://example.test/kit.zip'
        $stage = 'initialization'
        $dismInProgress = $false
        Mock Write-Host { $script:messages += [string]$Object }
        Mock Write-Warning { $script:warnings += [string]$Message }
        Mock Start-Sleep {}
        Mock Get-AppxProvisionedPackage {}
        Mock Add-AppxProvisionedPackage {}
    }

    It 'reports a download failure without calling DISM and cleans up' {
        $PreinstallKitPath = ''
        Mock Invoke-WebRequest {
            throw [System.Net.WebException]::new('Connection closed', [System.Net.WebExceptionStatus]::ConnectionClosed)
        }

        { . $mainBlock } | Should Throw 'Connection closed'

        ($script:warnings -join "`n") | Should Match 'downloading the preinstall kit'
        ($script:messages -join "`n") | Should Match 'did not occur during a DISM operation'
        Assert-MockCalled Get-AppxProvisionedPackage -Times 0 -Scope It
        Assert-MockCalled Add-AppxProvisionedPackage -Times 0 -Scope It
        Test-Path -LiteralPath $workingDirectory | Should Be $false
    }

    It 'reports DISM diagnostics and preserves the provisioning failure' {
        $PreinstallKitPath = New-TestPreinstallKit -Root $root
        Mock Add-AppxProvisionedPackage {
            Set-Content -LiteralPath $LogPath -Value 'DISM test failure details'
            throw 'Provisioning failed'
        }

        { . $mainBlock } | Should Throw 'Provisioning failed'

        ($script:warnings -join "`n") | Should Match 'provisioning Company Portal with DISM'
        ($script:messages -join "`n") | Should Match 'DISM test failure details'
        Assert-MockCalled Get-AppxProvisionedPackage -Times 1 -Scope It
        Assert-MockCalled Add-AppxProvisionedPackage -Times 1 -Scope It
        Test-Path -LiteralPath $workingDirectory | Should Be $false
    }

    It 'verifies and reports a successful provisioning operation' {
        $PreinstallKitPath = New-TestPreinstallKit -Root $root
        $script:inventoryCalls = 0
        Mock Get-AppxProvisionedPackage {
            $script:inventoryCalls++
            if ($script:inventoryCalls -eq 2) {
                [pscustomobject]@{ DisplayName = 'Microsoft.CompanyPortal'; Version = '1.2.3.4' }
            }
        }
        Mock Add-AppxProvisionedPackage { [pscustomobject]@{ RestartNeeded = $false } }

        . $mainBlock

        ($script:messages -join "`n") | Should Match 'Company Portal 1.2.3.4 is provisioned'
        Assert-MockCalled Get-AppxProvisionedPackage -Times 2 -Scope It
        Assert-MockCalled Add-AppxProvisionedPackage -Times 1 -Scope It
        Test-Path -LiteralPath $workingDirectory | Should Be $false
    }
}
