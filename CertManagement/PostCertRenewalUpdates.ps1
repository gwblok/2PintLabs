<#
.SYNOPSIS
	Updates 2Pint registry thumbprints after certificate renewal.

.DESCRIPTION
	Run locally after certificate renewal to update these supported 2Pint products:
	- StifleR Server: SignalRCertificateThumbprint and WSCertificateThumbprint.
	- StifleR MOM: CertificateThumbprint.
	- StifleR Action Hub: CertificateThumbprint.
	- DeployR: CertificateThumbprint.
	- 2PXE: HostCertificateThumbprint (when CertificateLocateBy is CertificateThumbprint).
	- iPXE Anywhere Web Service: HostCertificateThumbprint
	  (when CertificateLocateBy is CertificateThumbprint).

	The script performs the following operations:
	1. Selects the unexpired certificate with the latest NotAfter date from
	   Cert:\LocalMachine\My whose issuer matches IssuerMatch. The defaults
	   match the Let's Encrypt YR1 and YR2 issuers.
	2. Attempts to remove the certificate referenced by MOM's current thumbprint
	   from LocalMachine\Root, then adds the selected certificate to that store
	   if it is not already present.
	3. Updates the supported products' thumbprint values under
	   HKLM:\SOFTWARE\2Pint Software, creating missing registry keys as needed.
	4. Restarts DeployRService, StifleRMom, StifleRServer, StifleRActionHub, 2PXE, and iPXEWS,
	   waiting up to 30 seconds for each stop and start. Missing services
	   produce a warning and are skipped.
	5. Records execution in a timestamped transcript under D:\ServerAutomationLogs.

	Requires an elevated Windows PowerShell session, an existing renewed
	certificate in LocalMachine\My, and a writable D: drive for transcripts.
	Service restarts interrupt the affected products; schedule a maintenance
	window. Adding a certificate to LocalMachine\Root changes machine-wide trust.

.PARAMETER IssuerMatch
	Certificate issuer strings to match when selecting the newest valid certificate.

.EXAMPLE
	.\PostCertRenewalUpdates.ps1
	Updates certificate references and restarts DeployR, MOM, StifleR, Action Hub,
	2PXE, and iPXE Anywhere Web Service.

.EXAMPLE
	.\PostCertRenewalUpdates.ps1 -WhatIf
	Previews certificate-store changes, registry updates, and service restarts
	without modifying stores, registry values, services, or transcript files.

.NOTES
	Implementation with Certify The Web:
	Use Certify The Web (https://certifytheweb.com/) to automatically renew the
	Let's Encrypt certificate. Configure its tasks engine to run this PowerShell
	script after a successful renewal and deployment to LocalMachine\My.
	The script updates the supported 2Pint products' thumbprints and restarts
	their services so they use the renewed certificate.

	Run the task on the server hosting the supported products, using an account
	with administrator access to the certificate stores, HKLM, and services,
	and write access to D:\ServerAutomationLogs. Ensure IssuerMatch matches the
	renewed certificate's issuer. Validate the selected certificate, updated
	thumbprints, service status, and transcript after the first automated run.

	Scope and limitations:
	- Operates on this computer only; there is no remote-computer parameter.
	- Does not request, renew, or import a certificate into LocalMachine\My.
	- Selection is based on issuer and expiration, not subject/SAN or private key.
	  Verify the selected certificate is appropriate for all configured products.
	- No certificate updates are implemented for StifleR Dashboard, WMI Agent,
	  Beacon, or IIS/HTTP.sys bindings.
	- For 2PXE and iPXE Anywhere Web Service, configure CertificateLocateBy as
	  CertificateThumbprint beforehand.
	  This script updates HostCertificateThumbprint but does not change lookup mode.
	- Registry targets are updated even if the corresponding product is absent.
	- WhatIf previews changes using read-only queries and does not create logs.
	  A matching certificate and read access to stores, HKLM, and services are
	  still required. Confirm also applies to certificate-store changes.

	Author: Not specified
	Created: Not specified
	Change History:
	2026-12-08: Added Action Hub certificate thumbprint updates and service restart.
	2026-12-08: Documented supported products, workflow, prerequisites, and limitations.
	2026-12-08: Added Certify The Web post-renewal task implementation notes.
	2026-12-08: Added 2PXE host certificate thumbprint updates and service restart.
	2026-12-08: Added per-service restart progress messages in the service loop.
	2026-12-08: Added iPXE Anywhere Web Service thumbprint updates and service restart.
	2026-12-08: Extended WhatIf to certificate stores and transcript creation.

.LINK
	https://certifytheweb.com/
#>

[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
	[string[]]$IssuerMatch = @(
		'CN=YR1, O=Let''s Encrypt, C=US'
		'CN=YR2, O=Let''s Encrypt, C=US'
	)
)

$ErrorActionPreference = 'Stop'

$logRoot = 'D:\ServerAutomationLogs'
$transcriptStarted = $false
if ($WhatIfPreference) {
	Write-Host "WhatIf: No changes will be made; transcript creation in $logRoot is skipped." -ForegroundColor Yellow
}
else {
	if (-not (Test-Path -Path $logRoot)) {
		New-Item -Path $logRoot -ItemType Directory -Force | Out-Null
	}

	$logFile = Join-Path $logRoot ("PostCertRenewalUpdates_{0}.log" -f (Get-Date -Format 'yyyyMMdd_HHmmss'))
	Start-Transcript -Path $logFile -Force | Out-Null
	$transcriptStarted = $true
}

#region Functions
function Get-RegistryThumbprintTarget {
	param(
		[Parameter(Mandatory)]
		[string]$Path,

		[Parameter(Mandatory)]
		[string[]]$Names
	)

	[pscustomobject]@{
		Path  = $Path
		Names = $Names
	}
}

function Get-NewestMatchingCertificate {
	param(
		[Parameter(Mandatory)]
		[string[]]$IssuerFilters
	)

	$certificates = Get-ChildItem -Path Cert:\LocalMachine\My | Where-Object {
		$certificateIssuer = $_.Issuer
		$issuerMatches = $IssuerFilters | Where-Object { $certificateIssuer -like "*$_*" }
		$issuerMatches -and
		$_.NotAfter -gt (Get-Date)
	}

	if (-not $certificates) {
		throw "No valid certificate was found in Cert:\LocalMachine\My with issuer '$($IssuerFilters -join "' or '")'."
	}

	$certificates | Sort-Object NotAfter -Descending | Select-Object -First 1
}

function Set-RegistryThumbprintValue {
	[CmdletBinding(SupportsShouldProcess = $true)]
	param(
		[Parameter(Mandatory)]
		[string]$Path,

		[Parameter(Mandatory)]
		[string[]]$Names,

		[Parameter(Mandatory)]
		[string]$Thumbprint
	)

	foreach ($name in $Names) {
		$targetDescription = "$Path -> $name"
		$previousThumbprint = $null

		if (Test-Path -Path $Path) {
			try {
				$previousThumbprint = (Get-ItemProperty -Path $Path -Name $name -ErrorAction Stop).$name
			}
			catch {
				$previousThumbprint = $null
			}
		}

		if ($PSCmdlet.ShouldProcess($targetDescription, "Set thumbprint to $Thumbprint")) {
			if (-not (Test-Path -Path $Path)) {
				New-Item -Path $Path -Force | Out-Null
			}

			Set-ItemProperty -Path $Path -Name $name -Value $Thumbprint -Type String
			Write-Host "Updated $Path -> $name" -ForegroundColor Green
			Write-Host " Previous: $previousThumbprint" -ForegroundColor DarkGray
			Write-Host " New:      $Thumbprint" -ForegroundColor Green
		}
		else {
			Write-Host "Would update $Path -> $name" -ForegroundColor Yellow
			Write-Host " Previous: $previousThumbprint" -ForegroundColor DarkGray
			Write-Host " New:      $Thumbprint" -ForegroundColor Yellow
		}
	}
}

function Restart-ServiceWithWait {
	[CmdletBinding(SupportsShouldProcess = $true)]
	param(
		[Parameter(Mandatory)]
		[string]$Name,

		[Parameter(Mandatory)]
		[string]$DisplayName
	)

	$service = Get-Service -Name $Name -ErrorAction SilentlyContinue
	if (-not $service) {
		Write-Warning "Service $DisplayName ($Name) was not found; skipping restart."
		return
	}

	$actionDescription = "Restart $DisplayName ($Name)"

	if ($PSCmdlet.ShouldProcess($actionDescription, "Stop, start, and wait for the service to be running")) {
		Write-Host "Restarting $DisplayName service ($Name)..." -ForegroundColor Cyan
		Write-Host " Current status: $($service.Status)" -ForegroundColor DarkGray

		if ($service.Status -ne 'Stopped') {
			Stop-Service -Name $Name -Force -ErrorAction Stop
			$service.WaitForStatus('Stopped', '00:00:30')
			$service.Refresh()
			Write-Host " Stopped: $($service.Status)" -ForegroundColor Green
		}
		else {
			Write-Host " Service is already stopped." -ForegroundColor DarkGray
		}

		Start-Service -Name $Name -ErrorAction Stop
		$service.WaitForStatus('Running', '00:00:30')
		$service.Refresh()
		Write-Host " Running: $($service.Status)" -ForegroundColor Green
	}
	else {
		Write-Host "Would restart $DisplayName service ($Name)." -ForegroundColor Yellow
		Write-Host " Current status: $($service.Status)" -ForegroundColor DarkGray
	}
}

function Remove-CertificateFromStore {
	[CmdletBinding(SupportsShouldProcess = $true)]
	param(
		[Parameter(Mandatory)]
		[string]$StoreName,

		[Parameter(Mandatory)]
		[string]$Thumbprint,

		[string]$StoreLocation = 'LocalMachine'
	)

	if ([string]::IsNullOrWhiteSpace($Thumbprint)) {
		Write-Host "No thumbprint supplied for removal from $StoreLocation\\$StoreName." -ForegroundColor DarkGray
		return $false
	}

	$normalizedThumbprint = $Thumbprint.Trim().Replace(' ', '').ToUpperInvariant()
	$store = New-Object System.Security.Cryptography.X509Certificates.X509Store(
		[System.Security.Cryptography.X509Certificates.StoreName]::$StoreName,
		[System.Security.Cryptography.X509Certificates.StoreLocation]::$StoreLocation
	)

	try {
		$store.Open([System.Security.Cryptography.X509Certificates.OpenFlags]::ReadOnly)
		$certificates = @($store.Certificates | Where-Object {
			($_.Thumbprint.Trim().Replace(' ', '').ToUpperInvariant()) -eq $normalizedThumbprint
		})

		if (-not $certificates) {
			Write-Host "No certificate with thumbprint $Thumbprint was found in $StoreLocation\\$StoreName." -ForegroundColor DarkGray
			return $false
		}

		$removed = $false
		foreach ($certificate in $certificates) {
			if ($PSCmdlet.ShouldProcess("$StoreLocation\$StoreName -> $($certificate.Thumbprint)", 'Remove certificate')) {
				$store.Close()
				$store.Open([System.Security.Cryptography.X509Certificates.OpenFlags]::ReadWrite)
				$store.Remove($certificate)
				$removed = $true
				Write-Host "Removed certificate with thumbprint $($certificate.Thumbprint) from $StoreLocation\\$StoreName." -ForegroundColor Yellow
			}
		}

		return $removed
	}
	finally {
		$store.Close()
	}
}

function Add-CertificateToRootStore {
	[CmdletBinding(SupportsShouldProcess = $true)]
	param(
		[Parameter(Mandatory)]
		[System.Security.Cryptography.X509Certificates.X509Certificate2]$Certificate
	)

	$store = New-Object System.Security.Cryptography.X509Certificates.X509Store(
		[System.Security.Cryptography.X509Certificates.StoreName]::Root,
		[System.Security.Cryptography.X509Certificates.StoreLocation]::LocalMachine
	)

	try {
		$store.Open([System.Security.Cryptography.X509Certificates.OpenFlags]::ReadOnly)
		$existing = @($store.Certificates | Where-Object {
			($_.Thumbprint.Trim().Replace(' ', '').ToUpperInvariant()) -eq ($Certificate.Thumbprint.Trim().Replace(' ', '').ToUpperInvariant())
		})

		if ($existing) {
			Write-Host "Certificate with thumbprint $($Certificate.Thumbprint) is already present in LocalMachine\Root." -ForegroundColor DarkGray
			return $true
		}

		if ($PSCmdlet.ShouldProcess("LocalMachine\Root -> $($Certificate.Thumbprint)", 'Add certificate')) {
			$store.Close()
			$store.Open([System.Security.Cryptography.X509Certificates.OpenFlags]::ReadWrite)
			$store.Add($Certificate)
			Write-Host "Copied certificate to LocalMachine\Root with thumbprint $($Certificate.Thumbprint)." -ForegroundColor Green
			return $true
		}
		return $false
	}
	finally {
		$store.Close()
	}
}

#endregion

try {
	Write-Host "Searching for renewal certificate..." -ForegroundColor Cyan
	$certificate = Get-NewestMatchingCertificate -IssuerFilters $IssuerMatch

	Write-Host "Using certificate:" -ForegroundColor Cyan
	Write-Host " Subject:    $($certificate.Subject)" -ForegroundColor DarkGray
	Write-Host " Issuer:     $($certificate.Issuer)" -ForegroundColor DarkGray
	Write-Host " Thumbprint: $($certificate.Thumbprint)" -ForegroundColor Green
	Write-Host " Valid To:   $($certificate.NotAfter)" -ForegroundColor DarkGray

	$momRegistryPath = 'HKLM:\SOFTWARE\2Pint Software\StifleR\Mom\GeneralSettings'
	$currentMomThumbprint = $null

	if (Test-Path -Path $momRegistryPath) {
		try {
			$currentMomThumbprint = (Get-ItemProperty -Path $momRegistryPath -Name 'CertificateThumbprint' -ErrorAction Stop).'CertificateThumbprint'
			if (-not [string]::IsNullOrWhiteSpace($currentMomThumbprint)) {
				Write-Host "Current MOM certificate thumbprint: $currentMomThumbprint" -ForegroundColor Cyan
			}
		}
		catch {
			Write-Warning "Unable to read current MOM thumbprint from ${momRegistryPath}: $_"
		}
	}
	else {
		Write-Host "MOM registry path $momRegistryPath was not found; continuing with root-store cleanup only." -ForegroundColor DarkGray
	}

	if (-not [string]::IsNullOrWhiteSpace($currentMomThumbprint)) {
		Remove-CertificateFromStore -StoreName Root -Thumbprint $currentMomThumbprint -StoreLocation 'LocalMachine' | Out-Null
	}
	Add-CertificateToRootStore -Certificate $certificate | Out-Null

	$targets = @(
		Get-RegistryThumbprintTarget -Path 'HKLM:\SOFTWARE\2Pint Software\StifleR\Server\GeneralSettings' -Names @('SignalRCertificateThumbprint', 'WSCertificateThumbprint')
		Get-RegistryThumbprintTarget -Path $momRegistryPath -Names @('CertificateThumbprint')
		Get-RegistryThumbprintTarget -Path 'HKLM:\SOFTWARE\2Pint Software\StifleR\ActionHub\GeneralSettings' -Names @('CertificateThumbprint')
		Get-RegistryThumbprintTarget -Path 'HKLM:\SOFTWARE\2Pint Software\DeployR\GeneralSettings' -Names @('CertificateThumbprint')
		Get-RegistryThumbprintTarget -Path 'HKLM:\SOFTWARE\2Pint Software\2PXE\GeneralSettings' -Names @('HostCertificateThumbprint')
		Get-RegistryThumbprintTarget -Path 'HKLM:\SOFTWARE\2Pint Software\iPXE Anywhere Web Service\GeneralSettings' -Names @('HostCertificateThumbprint')
	)

	foreach ($target in $targets) {
		Set-RegistryThumbprintValue -Path $target.Path -Names $target.Names -Thumbprint $certificate.Thumbprint
	}

	Write-Host "Registry thumbprint processing completed." -ForegroundColor Cyan

	$serviceTargets = @(
		@{ Name = 'DeployRService'; DisplayName = 'DeployR' }
		@{ Name = 'StifleRMom'; DisplayName = 'MOM' }
		@{ Name = 'StifleRServer'; DisplayName = 'StifleR' }
		@{ Name = 'StifleRActionHub'; DisplayName = 'StifleR Action Hub' }
		@{ Name = '2PXE'; DisplayName = '2Pint Software 2PXE' }
		@{ Name = 'iPXEWS'; DisplayName = '2Pint Software iPXE Anywhere Web Service' }
	)

	foreach ($serviceTarget in $serviceTargets) {
		Write-Host "Processing service restart: $($serviceTarget.DisplayName) ($($serviceTarget.Name))..." -ForegroundColor Cyan
		Restart-ServiceWithWait -Name $serviceTarget.Name -DisplayName $serviceTarget.DisplayName
	}

	Write-Host "Service restart processing completed." -ForegroundColor Cyan
}
finally {
	if ($transcriptStarted) {
		Stop-Transcript | Out-Null
	}
}
