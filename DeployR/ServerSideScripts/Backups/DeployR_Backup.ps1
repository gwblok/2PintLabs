<#
   .SYNOPSIS
    Backup script for a DeployR server, including all other related 2Pint products hosted on the same server.
    Supports both DeployR Community Edition and Enterprise Edition.

   .DESCRIPTION
   Backs up the databases and configuration of a DeployR server and the related 2Pint products hosted on it:
   DeployR, StifleR (Server, ActionHub, Dashboard), and iPXE Anywhere (2PXE and iPXE Anywhere WS).
   Each product can be enabled or disabled in the settings section, products not installed are skipped.
   The DeployR database can be either SQL Server / SQL Server Express or SQLite, detected automatically.

   Creates a backup folder using a time/date stamp for the folder name, and in it:
   DeployR:       Backs up the DeployR database, SQL Server or SQLite (detected from the registry)
                    SQLite online (default): consistent copy using sqlite3.exe, DeployR keeps running
                    SQLite offline: stops the DeployR service, copies the database file, starts the service again
                  Exports the DeployR registry configuration
   StifleR:       Backs up the StifleR ESE databases (StifleR 2.10 and 3.x), using registry locations or default paths
                    Online (default): ESENTUTL.EXE VSS copy while the service is running
                    Offline: stops the StifleR Server service, copies the database folders, starts the service again
                  Exports the StifleR registry configuration (StifleR stores its configuration in the registry)
                  Backs up custom scripts
                  Backs up the SQL History database (optional)
   iPXE Anywhere: Backs up the iPXE Anywhere SQL database
                  Backs up the 2PXE and iPXE Anywhere WS configuration (files or registry, depending on version)
   Also backs up the 2Pint Maintenance and HealthCheck solution scripts.
   Zips the backup, copies the zip to a remote file share, and cleans up old backups and logs.
   Old backups are only cleaned up when the current backup completed without errors.

   NOTE: After restoring a StifleR EDB file from an online backup, it must be repaired, sample syntax: ESENTUTL.EXE /p database.edb /o
   NOTE: To restore a registry export, use: reg.exe import <file>.reg
   NOTE: The online SQLite backup requires sqlite3.exe, the official SQLite command-line tool (a single file, no install needed).
         Download it from https://sqlite.org/download.html, section "Precompiled Binaries for Windows":
           Windows x64:   sqlite-tools-win-x64-<version>.zip
           Windows ARM64: sqlite-tools-win-arm64-<version>.zip
         Pick the "sqlite-tools" zip, not "sqlite-dll" (the DLL packages do not include sqlite3.exe).
         Extract sqlite3.exe and place it at the path set in $SQLite3Path (default: E:\2Pint_Maintenance\Tools\sqlite3.exe).
         Without sqlite3.exe the script falls back to the offline SQLite backup (DeployR service stopped during the copy).
   NOTE: To restore a SQLite backup: stop the DeployR service, replace DeployR.db in the DeployR content location,
         delete any DeployR.db-wal and DeployR.db-shm files next to it, and start the DeployR service again.

   .REQUIREMENTS
   Must be run as Admin
   The StifleR online database backup will only work on Windows Server 2016 or higher
   The SqlServer PowerShell module for SQL Server backups; if approved in settings, installs from PSGallery for all users
   Automatic installation requires PowerShellGet, access to PSGallery, and an available NuGet package provider
   sqlite3.exe for the online SQLite backup (optional, see NOTE above)
   The SQL Server service account needs write permissions to the backup folder

   .USAGE
   .\DeployR_Backup.ps1

   .NOTES
    AUTHOR: 2Pint Software
    EMAIL: support@2pintsoftware.com
    VERSION: 1.0.0.0
    DATE: 12/06/2026

    CHANGE LOG:
    2026-12-08 : Add an enabled-by-default setting to install the missing SqlServer module from PSGallery for all users.
                 Log installation and import failures and distinguish unavailable SQL tools from missing databases.
    2026-12-08 : Resolve each StifleR database path from its registry override or the ProgramData default.
                 Select named database files instead of the first .edb file; report missing databases and registry read failures.
                 Verify online and offline database backup files, report ESENTUTL launch errors, and clean up its temporary files.
                 Do not stop the StifleR service for an offline backup when no database files were found.
    Local configuration changes (date not recorded): Use D: as the shared volume root for maintenance, health check,
                 backup, and archive paths; disable the remote archive destination; export the 2Pint Software root registry key.
    1.0.0.0 : 12/06/2026 : Initial version. Based on StifleR_Backup.ps1 (1.0.0.7) and the iPXE Anywhere backup script.
                           StifleR 2.6 support removed, StifleR 2.10 and 3.x supported. Added StifleR offline backup option,
                           DeployR SQL database backup, DeployR and StifleR registry exports, and version based
                           2PXE / iPXE Anywhere WS configuration backup.

   .LINK
    https://2pintsoftware.com

    Sample Code to schedule this script with a service account
    $Cred = Get-Credential
    $UserName = $Cred.UserName
    $Password = $Cred.GetNetworkCredential().password
    & schtasks /create /ru $UserName /rp $Password /sc DAILY /ST 02:00  /tn "2Pint Software\DeployR Backup" /TR "PowerShell.exe -ExecutionPolicy ByPass -File E:\2Pint_Maintenance\Scripts\DeployR_Backup.ps1"

#>

#--------------------------------
# Settings, edit these to match your environment
#--------------------------------

# What to back up (set to $false for products not installed on this server)
$BackupDeployR = $true
$BackupStifleR = $true
$BackupStifleRSQLHistory = $false # Not used in most DeployR setups, set to $true if the StifleR SQL History database is in use
$BackupiPXEAnywhere = $true

# Allow automatic installation of the SqlServer module from PSGallery for all users when SQL backup is enabled
$AutoInstallSqlServerModule = $true

# Maintenance Solution Scripts Location
$VolumeRoot = "D:"
$MaintenancePath = "$VolumeRoot\2Pint_Maintenance"

# HealthCheck Solution Scripts Location (Optional)
$HealthCheckPath = "$VolumeRoot\2Pint_HealthCheck"

# Local backup folder (one subfolder per backup run)
$MainBackupPath = "$VolumeRoot\2Pint_Backup\DeployR_Server_Backup"

# Local archive folder (zip files)
$ArchivePath = "$VolumeRoot\2Pint_Backup_Archive"

# Remote archive folder (set to "" to skip the remote copy)
$RemoteDestination = "" #\\FS01\Backup\2Pint

# Retention in days (set to 0 to disable cleanup)
$BackupRetentionDays = 7
$ArchiveRetentionDays = 7
$RemoteRetentionDays = 30
$LogRetentionDays = 30

# Log folder
$LogsPath = "$MaintenancePath\Logs\DeployR_Backup"

# SQL Server settings (all databases on the same instance)
# Verify the database names in SQL Server Management Studio before the first run
# Leave iPXEAnywhereSQLDatabase empty to auto-detect it (first database whose name starts with iPXEAnywhere)
$SQLInstance = "$env:COMPUTERNAME\SQLEXPRESS"
$StifleRSQLDatabase = "StifleR"
$iPXEAnywhereSQLDatabase = ""
$DeployRSQLDatabase = "DeployR"

# DeployR settings
# The database type is read from SqlConnectionBy in the registry: "SQLite" or "ServerInstanceAndDB" (SQL Server)
# For SQLite, the database file is located in the ContentLocation folder (also read from the registry)
$DeployRSettingsKey = "HKLM:\SOFTWARE\2Pint Software\DeployR\GeneralSettings"
$DeployRServiceName = "DeployRService" # Display name: 2Pint Software DeployR Service
$DeployRSQLiteFileName = "DeployR.db"
# SQLite backup method
# "Online"  = Consistent copy using the SQLite backup API via sqlite3.exe, DeployR keeps running (recommended)
#             Download sqlite3.exe from https://sqlite.org/download.html (sqlite-tools-win-x64) and place it at $SQLite3Path
#             Falls back to Offline if sqlite3.exe is not found
# "Offline" = Stops the DeployR service, copies the database file(s), and starts the service again
$DeployRSQLiteBackupMethod = "Online"
$SQLite3Path = "$MaintenancePath\Tools\sqlite3.exe"
$SQLiteBusyTimeoutMs = 30000 # How long sqlite3.exe waits if DeployR is writing to the database
$DeployRServiceTimeoutSeconds = 300 # How long to wait for the DeployR service to stop or start

# StifleR settings
$StifleRServiceName = "StifleRServer" # Display name: 2Pint Software StifleR Server
$StifleRMinVersion = [version]"2.10"
$StifleRCustomScriptsPath = "C:\ProgramData\2Pint Software\StifleR" # Change this if not using default locations

# StifleR backup mode
# $false = Online backup, the service keeps running and ESENTUTL.EXE takes a VSS snapshot copy of each database
#          (restored databases must be repaired with ESENTUTL.EXE /p database.edb /o)
# $true  = Offline backup, the StifleR Server service is stopped, the database folders are copied, and the service is started again
#          (consistent copy, no repair needed, but StifleR is unavailable during the copy)
$StifleROfflineBackup = $false
$StifleRServiceTimeoutSeconds = 300 # How long to wait for the service to stop or start

# StifleR 3.x ESE databases (also used by StifleR 2.10)
# Missing registry values use the corresponding default folders under ProgramData.
$StifleRSettingsKey = "HKLM:\SOFTWARE\2Pint Software\StifleR\Server\GeneralSettings"
$StifleRDefaultDatabasePath = "$env:ProgramData\2Pint Software\StifleR\Server\Databases"
$StifleRDatabases = @(
    @{ Name = "History"; Value = "HistoryDatabasePath" }
    @{ Name = "Main"; Value = "MainDatabasePath" }
    @{ Name = "NewLocations"; Value = "NewLocationDatabasePath" }
)

# The Locations database (LocationDatabasePath) is only used when upgrading from earlier StifleR versions, set to $true to include it
$BackupStifleRLocationDatabase = $false

# Registry keys to export (StifleR and DeployR store their configuration in the registry)
# Note: these include license keys and certificate thumbprints, protect the backup share accordingly
$RegistryExports = @(
    @{ Name = "StifleR"; Enabled = $BackupStifleR; Key = "HKLM\SOFTWARE\2Pint Software\StifleR"; File = "StifleR\Registry\StifleR.reg" }
    @{ Name = "DeployR"; Enabled = $BackupDeployR; Key = "HKLM\SOFTWARE\2Pint Software\DeployR"; File = "DeployR\Registry\DeployR.reg" }
    @{ Name = "2PintRoot"; Enabled = $BackupDeployR; Key = "HKLM\SOFTWARE\2Pint Software"; File = "2PintRoot\Registry\2PintRoot.reg" }
)

# iPXE Anywhere products to back up the configuration for
# The install folder is detected from the Windows service that runs the executable, DefaultInstallDir is only used as a fallback
# Name              = Display name, used in the log
# Folder            = Subfolder in the backup
# ExeNames          = Possible service executable names (4.0 and later first, then older versions), used to find the install folder and version
# DefaultInstallDir = Installation folder used if no matching service is found
# NewConfigVersion  = First version that stores its configuration in the registry
# OldVersionItems   = Files/folders in the install folder to back up for versions older than NewConfigVersion
# NewVersionItems   = Files/folders in the install folder to back up for NewConfigVersion and later
#                     {Exe} is replaced with the detected executable name, e.g. "{Exe}.config"
# RegistryKey       = Registry key to export for NewConfigVersion and later
# NoConfigVersion   = Optional, first version without a config file ({Exe}.config is skipped for this version and later)
$iPXEAnywhereProducts = @(
    @{
        Name              = "2PXE"
        Folder            = "2PXE"
        ExeNames          = @("TwoPint.TwoPxe.Service.exe", "2Pint.2PXE.Service.exe")
        DefaultInstallDir = "C:\Program Files\2Pint Software\2PXE"
        NewConfigVersion  = [version]"4.0"
        OldVersionItems   = @("{Exe}.config")
        NewVersionItems   = @()
        RegistryKey       = "HKLM\SOFTWARE\2Pint Software\2PXE"
    }
    @{
        Name              = "iPXE Anywhere WS"
        Folder            = "iPXEAnywhereWS"
        ExeNames          = @("TwoPint.iPXEAnywhere.Service.exe", "iPXEAnywhere.Service.exe")
        DefaultInstallDir = "C:\Program Files\2Pint Software\iPXE AnywhereWS"
        NewConfigVersion  = [version]"3.7"
        OldVersionItems   = @("{Exe}.config")
        NewVersionItems   = @("{Exe}.config", "Scripts")
        NoConfigVersion   = [version]"4.0" # 4.0 and later have no config file, only the registry and the Scripts folder
        RegistryKey       = "HKLM\SOFTWARE\2Pint Software\iPXE Anywhere Web Service"
    }
)

#--------------------------------
# Functions
#--------------------------------

function Write-Log {
    [CmdletBinding()]
    Param (
        [Parameter(Mandatory=$false)]
        $Message,
        [Parameter(Mandatory=$false)]
        $Component = "Script",
        [Parameter(Mandatory=$false)]
        [int]$Type = 1
    )
    <#
    Type: 1 = Normal, 2 = Warning (yellow), 3 = Error (red)
    CMTrace / 2Pint Log Viewer compatible format:
    time = HH:mm:ss.fff plus the time zone bias in minutes (UTC minus local time, e.g. +360 for US Central)
    thread = numeric (process ID), file = script name
    Written as UTF-8 without BOM
    #>
    $Now = Get-Date
    $Bias = [int](-[System.TimeZoneInfo]::Local.GetUtcOffset($Now).TotalMinutes)
    $Time = $Now.ToString("HH:mm:ss.fff") + ("{0:+000;-000}" -f $Bias)
    $Date = $Now.ToString("MM-dd-yyyy")
    $File = Split-Path -Path $PSCommandPath -Leaf
    $LogMessage = "<![LOG[$Message" + "]LOG]!><time=`"$Time`" date=`"$Date`" component=`"$Component`" context=`"`" type=`"$Type`" thread=`"$PID`" file=`"$File`">"
    [System.IO.File]::AppendAllText($LogFile, $LogMessage.Replace("`0","") + "`r`n", (New-Object System.Text.UTF8Encoding($false)))

    switch ($Type) {
        2       { Write-Host $Message -ForegroundColor Yellow }
        3       { Write-Host $Message -ForegroundColor Red }
        default { Write-Host $Message }
    }
}

function New-FolderIfMissing {
    Param (
        [Parameter(Mandatory=$true)]
        [string]$Path
    )
    If (!(Test-Path -Path $Path)) {
        New-Item -ItemType Directory -Force -Path $Path | Out-Null
        Write-Log "Created folder $Path"
    }
}

function Backup-SQLDatabaseToFile {
    # Returns $true on success, $false on failure
    Param (
        [Parameter(Mandatory=$true)]
        [string]$Database,
        [Parameter(Mandatory=$true)]
        [string]$BackupFile,
        [Parameter(Mandatory=$true)]
        [string]$Component
    )
    # Note: SQL Express does not support compression on database backup
    If (!$SqlModuleAvailable) {
        Write-Log "Cannot back up database $Database, the SqlServer PowerShell module is unavailable. Review the earlier module error" -Component $Component -Type 3
        Return $false
    }
    New-FolderIfMissing -Path (Split-Path -Path $BackupFile -Parent)
    Try {
        Write-Log "Backing up database $Database on $SQLInstance to $BackupFile" -Component $Component
        Backup-SqlDatabase -ServerInstance $SQLInstance -Database $Database -BackupFile $BackupFile -ErrorAction Stop
        Write-Log "Backup of database $Database completed successfully, file size is: $((Get-Item $BackupFile).Length) bytes" -Component $Component
        Return $true
    }
    Catch {
        Write-Log "Backup of database $Database failed. Reason: $($_.Exception.Message)" -Component $Component -Type 3
        Return $false
    }
}

function Test-SQLDatabase {
    # Returns $true if the database exists on $SQLInstance
    Param (
        [Parameter(Mandatory=$true)]
        [string]$Database
    )
    If (!$SqlModuleAvailable) { Return $false }
    Try {
        $Result = Get-SqlDatabase -ServerInstance $SQLInstance -Name $Database -ErrorAction Stop
        Return [bool]$Result
    }
    Catch {
        Return $false
    }
}

function Remove-OldItems {
    Param (
        [Parameter(Mandatory=$true)]
        [string]$Path,
        [Parameter(Mandatory=$true)]
        [string]$Filter,
        [Parameter(Mandatory=$true)]
        [int]$RetentionDays,
        [switch]$Directory
    )

    If ($RetentionDays -le 0) {
        Write-Log "Cleanup disabled for $Path" -Component "Cleanup"
        Return
    }
    If (!(Test-Path -Path $Path)) {
        Write-Log "$Path not found, skipping cleanup" -Component "Cleanup" -Type 2
        Return
    }

    $CutOff = (Get-Date).AddDays(-$RetentionDays)
    $GciParams = @{ Path = $Path; Filter = $Filter }
    If ($Directory) { $GciParams.Directory = $true } Else { $GciParams.File = $true }

    $ItemsToDelete = @(Get-ChildItem @GciParams | Where-Object { $_.LastWriteTime -lt $CutOff })

    If ($ItemsToDelete.Count -gt 0) {
        ForEach ($Item in $ItemsToDelete) {
            Write-Log "$($Item.FullName) is older than $CutOff and will be deleted" -Component "Cleanup"
            Remove-Item -Path $Item.FullName -Recurse -Force
        }
    }
    Else {
        Write-Log "No items older than $CutOff to delete in $Path" -Component "Cleanup"
    }
}

#--------------------------------
# Prepare folders and variables
#--------------------------------

$ts = Get-Date -Format "yyyyMMdd-HHmmss"
$LogFile = "$LogsPath\DeployR_Backup_$($ts).log"
If (!(Test-Path $LogsPath)) { New-Item -ItemType Directory -Path $LogsPath -Force | Out-Null }

$BackupPath = "$MainBackupPath\DeployRBackup.$ts.bak"
$ArchiveFile = Join-Path -Path $ArchivePath -ChildPath "DeployR_Backup_$($ts).zip"

# Any error sets this to $true, which skips the cleanup of old backups and makes the script exit with code 1
$BackupErrors = $false

Write-Log "Backup started on $(Get-Date -Format 'MM-dd-yyyy HH:mm:ss')"

# The script must run elevated (VSS snapshots, stopping services, and reading protected folders all require it)
$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
If (!$IsAdmin) {
    Write-Log "The script is not running elevated. Start PowerShell with Run as administrator and try again. Aborting script..." -Type 3
    Exit 1
}

Write-Log "Creating backup folders"
New-FolderIfMissing -Path $MainBackupPath
New-FolderIfMissing -Path $BackupPath
New-FolderIfMissing -Path $ArchivePath

# Detect the DeployR database type (SQLite or SQL Server) from the registry
$DeployRUsesSQLite = $false
If ($BackupDeployR) {
    $DeployRSettings = Get-ItemProperty -Path $DeployRSettingsKey -ErrorAction SilentlyContinue
    If ($DeployRSettings.SqlConnectionBy -eq "SQLite") {
        $DeployRUsesSQLite = $true
        Write-Log "DeployR is configured to use SQLite" -Component "DeployR"
    }
    Else {
        Write-Log "DeployR is configured to use SQL Server (SqlConnectionBy: $($DeployRSettings.SqlConnectionBy))" -Component "DeployR"
    }
}

# Load or install the module only when a configured backup may require SQL Server.
$SqlModuleAvailable = $false
If ($BackupStifleRSQLHistory -or $BackupiPXEAnywhere -or ($BackupDeployR -and !$DeployRUsesSQLite)) {
    $SqlModuleInstalled = [bool](Get-Module -ListAvailable -Name SqlServer)
    If (!$SqlModuleInstalled) {
        If ($AutoInstallSqlServerModule) {
            Try {
                Write-Log "Installing the SqlServer PowerShell module from PSGallery for all users" -Component "SQL"
                Install-Module -Name SqlServer -Repository PSGallery -Scope AllUsers -Force -ErrorAction Stop
                $SqlModuleInstalled = $true
                Write-Log "SqlServer PowerShell module installation completed" -Component "SQL"
            }
            Catch {
                Write-Log "Failed to install the SqlServer PowerShell module: $($_.Exception.Message)" -Component "SQL" -Type 3
                $BackupErrors = $true
            }
        }
        Else {
            Write-Log "The SqlServer PowerShell module is not installed and automatic installation is disabled. Install it with Install-Module SqlServer" -Component "SQL" -Type 3
            $BackupErrors = $true
        }
    }

    If ($SqlModuleInstalled) {
        Try {
            Import-Module SqlServer -ErrorAction Stop
            $SqlModuleAvailable = $true
        }
        Catch {
            Write-Log "Failed to import the SqlServer PowerShell module: $($_.Exception.Message)" -Component "SQL" -Type 3
            $BackupErrors = $true
        }
    }
}

#--------------------------------
# StifleR backup
#--------------------------------

If ($BackupStifleR) {

    $Component = "StifleR"
    $StifleRBackupPath = "$BackupPath\StifleR"
    New-FolderIfMissing -Path $StifleRBackupPath

    # Check for supported StifleR Version
    Write-Log "Checking for supported StifleR Version" -Component $Component
    Try {
        $StifleRVersion = [version](Get-CimInstance -Namespace root\StifleR -ClassName StifleREngine -ErrorAction Stop).Version
    }
    Catch {
        $StifleRVersion = $null
        Write-Log "Could not read the StifleR version from WMI: $($_.Exception.Message)" -Component $Component -Type 3
    }

    If ($StifleRVersion -and ($StifleRVersion -ge $StifleRMinVersion)) {
        Write-Log "Supported version detected: $StifleRVersion" -Component $Component

        # Registry values are only present when the corresponding default has been overridden.
        $DatabaseDefinitions = @($StifleRDatabases)
        If ($BackupStifleRLocationDatabase) { $DatabaseDefinitions += @{ Name = "Locations"; Value = "LocationDatabasePath" } }

        $DatabaseEntries = @()
        $StifleRSettings = $null
        Try {
            If (Test-Path -Path $StifleRSettingsKey -ErrorAction Stop) {
                $StifleRSettings = Get-ItemProperty -Path $StifleRSettingsKey -ErrorAction Stop
            }
            Else {
                Write-Log "Registry key $StifleRSettingsKey not found, using default database paths" -Component $Component
                $StifleRSettings = [pscustomobject]@{}
            }
        }
        Catch {
            Write-Log "Cannot read StifleR settings from $($StifleRSettingsKey): $($_.Exception.Message)" -Component $Component -Type 3
            $BackupErrors = $true
        }
        If (!$StifleRSettings) {
            $BackupErrors = $true
        }
        Else {
            ForEach ($Definition in $DatabaseDefinitions) {
                $Folder = $StifleRSettings.($Definition.Value)
                If ([string]::IsNullOrWhiteSpace($Folder)) {
                    $Folder = Join-Path -Path $StifleRDefaultDatabasePath -ChildPath $Definition.Name
                    Write-Log "$($Definition.Value) not set in the registry, using default path $Folder" -Component $Component
                }
                Else {
                    Write-Log "$($Definition.Value) is $Folder" -Component $Component
                }

                $SourcePath = Join-Path -Path $Folder -ChildPath "$($Definition.Name).edb"
                If (!(Test-Path -LiteralPath $SourcePath -PathType Leaf)) {
                    Write-Log "StifleR database $SourcePath not found" -Component $Component -Type 3
                    $BackupErrors = $true
                }
                Else {
                    $DatabaseEntries += @{ Name = $Definition.Name; Folder = $Folder; SourcePath = $SourcePath }
                }
            }
        }

        If ($StifleROfflineBackup -and $DatabaseEntries.Count -gt 0) {

            # Offline backup: stop the service, copy the database folders, start the service again
            Write-Log "Offline backup selected, the $StifleRServiceName service will be stopped during the copy" -Component $Component
            $Service = Get-Service -Name $StifleRServiceName -ErrorAction SilentlyContinue

            If (!$Service) {
                Write-Log "Service $StifleRServiceName not found, skipping StifleR database backup" -Component $Component -Type 3
                $BackupErrors = $true
            }
            Else {
                $WasRunning = $Service.Status -eq "Running"
                $RunningDependents = @($Service.DependentServices | Where-Object { $_.Status -eq "Running" })

                Try {
                    If ($WasRunning) {
                        Write-Log "Stopping service $StifleRServiceName" -Component $Component
                        Stop-Service -Name $StifleRServiceName -Force -ErrorAction Stop
                        (Get-Service -Name $StifleRServiceName).WaitForStatus("Stopped", [TimeSpan]::FromSeconds($StifleRServiceTimeoutSeconds))
                        Write-Log "Service $StifleRServiceName stopped" -Component $Component
                    }
                    Else {
                        Write-Log "Service $StifleRServiceName was not running, it will not be started after the backup" -Component $Component -Type 2
                    }

                    ForEach ($Entry in $DatabaseEntries) {
                        $Folder = $Entry.Folder
                        $Destination = "$StifleRBackupPath\Databases\$(Split-Path -Path $Folder -Leaf)"
                        Write-Log "Copying $Folder to $Destination" -Component $Component
                        & robocopy.exe $Folder $Destination /E /R:2 /W:5 /NP /NFL /NDL | Out-Null
                        # Robocopy exit codes 0-7 are success, 8 and higher are failures
                        $DestinationDatabase = Join-Path -Path $Destination -ChildPath "$($Entry.Name).edb"
                        If (($LASTEXITCODE -lt 8) -and (Test-Path -LiteralPath $DestinationDatabase -PathType Leaf) -and ((Get-Item -LiteralPath $DestinationDatabase).Length -gt 0)) {
                            Write-Log "Copy of $Folder completed successfully" -Component $Component
                        }
                        Else {
                            Write-Log "Copy of $Folder failed or produced an empty database, robocopy exit code $LASTEXITCODE" -Component $Component -Type 3
                            $BackupErrors = $true
                        }
                    }
                }
                Catch {
                    Write-Log "Failed to stop service $($StifleRServiceName): $($_.Exception.Message). Skipping the offline database copy" -Component $Component -Type 3
                    $BackupErrors = $true
                }
                Finally {
                    # Always start the service again if it was running before
                    If ($WasRunning) {
                        Try {
                            Write-Log "Starting service $StifleRServiceName" -Component $Component
                            Start-Service -Name $StifleRServiceName -ErrorAction Stop
                            (Get-Service -Name $StifleRServiceName).WaitForStatus("Running", [TimeSpan]::FromSeconds($StifleRServiceTimeoutSeconds))
                            Write-Log "Service $StifleRServiceName started" -Component $Component
                            ForEach ($Dependent in $RunningDependents) {
                                Start-Service -Name $Dependent.Name -ErrorAction Stop
                                Write-Log "Dependent service $($Dependent.Name) started" -Component $Component
                            }
                        }
                        Catch {
                            Write-Log "Failed to start service $($StifleRServiceName): $($_.Exception.Message). Start it manually!" -Component $Component -Type 3
                            $BackupErrors = $true
                        }
                    }
                }
            }
        }
        ElseIf (!$StifleROfflineBackup) {
            # Online backup of the ESE databases using ESENTUTL.EXE
            Write-Log "Online backup selected, using ESENTUTL.EXE" -Component $Component
            ForEach ($Entry in $DatabaseEntries) {
                $Database = $Entry.Name
                $SourcePath = $Entry.SourcePath
                $DestinationPath = "$StifleRBackupPath\Databases\$(Split-Path -Path $Entry.Folder -Leaf)"
                $DestinationDatabaseName = "$DestinationPath\$Database.edb"

                If (Test-Path -LiteralPath $SourcePath -PathType Leaf) {

                    New-FolderIfMissing -Path $DestinationPath

                    Write-Log "$Database.edb found, file size is: $((Get-Item $SourcePath).Length) bytes" -Component $Component
                    Write-Log "Backing up $Database database" -Component $Component

                    $RedirectStandardOutput = $null
                    $RedirectStandardError = $null
                    Try {
                        $RedirectStandardOutput = [System.IO.Path]::GetTempFileName()
                        $RedirectStandardError = [System.IO.Path]::GetTempFileName()
                        $ESENTUTL = Start-Process ESENTUTL.EXE "/y ""$($SourcePath)"" /vssrec epc . /d ""$($DestinationDatabaseName)""" -NoNewWindow -Wait -PassThru -RedirectStandardOutput $RedirectStandardOutput -RedirectStandardError $RedirectStandardError -ErrorAction Stop

                        If ((Get-Item $RedirectStandardOutput).Length -gt 0) {
                            Write-Log "----------- ESENTUTL: Begin Standard Output -----------" -Component $Component
                            Get-Content $RedirectStandardOutput | Where-Object { $_.Trim() -ne "" } | ForEach-Object { Write-Log $_ -Component $Component }
                            Write-Log "----------- ESENTUTL: End Standard Output -----------" -Component $Component
                        }
                        If ((Get-Item $RedirectStandardError).Length -gt 0) {
                            Write-Log "----------- ESENTUTL: Begin Standard Error -----------" -Component $Component
                            Get-Content $RedirectStandardError | Where-Object { $_.Trim() -ne "" } | ForEach-Object { Write-Log $_ -Component $Component -Type 3 }
                            Write-Log "----------- ESENTUTL: End Standard Error -----------" -Component $Component
                        }

                        If (($ESENTUTL.ExitCode -eq 0) -and (Test-Path -LiteralPath $DestinationDatabaseName -PathType Leaf) -and ((Get-Item -LiteralPath $DestinationDatabaseName).Length -gt 0)) {
                            Write-Log "Backup of $Database.edb completed successfully" -Component $Component
                        }
                        Else {
                            Write-Log "Backup of $Database.edb failed or produced an empty file. Exit code is $($ESENTUTL.ExitCode)" -Component $Component -Type 3
                            $BackupErrors = $true
                        }
                    }
                    Catch {
                        Write-Log "Backup of $Database.edb failed: $($_.Exception.Message)" -Component $Component -Type 3
                        $BackupErrors = $true
                    }
                    Finally {
                        $TemporaryFiles = @($RedirectStandardOutput, $RedirectStandardError) | Where-Object { $_ }
                        If ($TemporaryFiles) { Remove-Item -Path $TemporaryFiles -Force -ErrorAction SilentlyContinue }
                    }
                }
                Else {
                    Write-Log "$Database.edb not found at $SourcePath" -Component $Component -Type 3
                    $BackupErrors = $true
                }
            }
        } # End of online backup
    }
    Else {
        Write-Log "Unsupported or unknown StifleR version: $StifleRVersion. StifleR $StifleRMinVersion or later is required. Skipping StifleR database backup" -Component $Component -Type 3
        $BackupErrors = $true
    }

    # Backup custom scripts
    [array]$CustomScripts = Get-ChildItem $StifleRCustomScriptsPath -Filter *.ps1 -Recurse -ErrorAction SilentlyContinue
    If ($CustomScripts) {
        New-FolderIfMissing -Path "$StifleRBackupPath\Scripts"
        ForEach ($Script in $CustomScripts) {
            Copy-Item $Script.FullName "$StifleRBackupPath\Scripts" -Force
            Write-Log "Copied custom script $($Script.FullName)" -Component $Component
        }
    }
    Else {
        Write-Log "No custom scripts found in $StifleRCustomScriptsPath" -Component $Component
    }

    # Backup of SQL History database
    If ($BackupStifleRSQLHistory) {
        Write-Log "BackupStifleRSQLHistory set to $BackupStifleRSQLHistory. Starting SQL History Backup" -Component $Component
        If (!$SqlModuleAvailable) {
            Write-Log "Cannot detect or back up StifleR SQL History because the SqlServer module is unavailable" -Component $Component -Type 3
            $BackupErrors = $true
        }
        ElseIf (Test-SQLDatabase -Database $StifleRSQLDatabase) {
            If (!(Backup-SQLDatabaseToFile -Database $StifleRSQLDatabase -BackupFile "$StifleRBackupPath\SQLHistory\StifleR.bak" -Component $Component)) {
                $BackupErrors = $true
            }
        }
        Else {
            Write-Log "Database $StifleRSQLDatabase not found on $SQLInstance, SQL History is probably not in use. Skipping SQL History Backup (set BackupStifleRSQLHistory to `$false to remove this warning)" -Component $Component -Type 2
        }
    }
    Else {
        Write-Log "BackupStifleRSQLHistory set to $BackupStifleRSQLHistory. Skipping SQL History Backup" -Component $Component
    }
}
Else {
    Write-Log "BackupStifleR set to $BackupStifleR. Skipping StifleR backup"
}

#--------------------------------
# iPXE Anywhere backup (database, 2PXE and iPXE Anywhere WS configuration)
#--------------------------------

# Detect which iPXE Anywhere components are installed on this server
$iPXEAnywhereAutoSkipped = $false
If ($BackupiPXEAnywhere) {

    # Find each product's executable, first from the Windows services, then from the default install folder
    $AllServices = @(Get-CimInstance -ClassName Win32_Service)
    ForEach ($Product in $iPXEAnywhereProducts) {
        $Product.ExePath = $null
        ForEach ($ExeName in $Product.ExeNames) {
            $Service = $AllServices | Where-Object { $_.PathName -like "*\$ExeName*" } | Select-Object -First 1
            If ($Service -and ($Service.PathName -match '^"?(?<Path>.+?\.exe)')) {
                $Product.ExePath = $Matches.Path
                Write-Log "$($Product.Name): found service $($Service.Name) running $($Product.ExePath)" -Component "iPXEAnywhere"
                Break
            }
            $DefaultPath = Join-Path -Path $Product.DefaultInstallDir -ChildPath $ExeName
            If (Test-Path -Path $DefaultPath) {
                $Product.ExePath = $DefaultPath
                Write-Log "$($Product.Name): no service found, using $DefaultPath" -Component "iPXEAnywhere" -Type 2
                Break
            }
        }
    }

    # Find the iPXE Anywhere database (auto-detect if no name is set)
    If ([string]::IsNullOrEmpty($iPXEAnywhereSQLDatabase) -and $SqlModuleAvailable) {
        $FoundDatabases = @(Get-SqlDatabase -ServerInstance $SQLInstance -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "iPXEAnywhere*" })
        If ($FoundDatabases.Count -gt 1) {
            Write-Log "Multiple iPXE Anywhere databases found ($($FoundDatabases.Name -join ', ')), using $($FoundDatabases[0].Name). Set iPXEAnywhereSQLDatabase to choose another" -Component "iPXEAnywhere" -Type 2
        }
        If ($FoundDatabases.Count -gt 0) { $iPXEAnywhereSQLDatabase = $FoundDatabases[0].Name }
    }
    $iPXEAnywhereDatabaseFound = (![string]::IsNullOrEmpty($iPXEAnywhereSQLDatabase)) -and (Test-SQLDatabase -Database $iPXEAnywhereSQLDatabase)
    If ($iPXEAnywhereDatabaseFound) {
        Write-Log "Found iPXE Anywhere database $iPXEAnywhereSQLDatabase on $SQLInstance" -Component "iPXEAnywhere"
    }

    If ($SqlModuleAvailable -and !$iPXEAnywhereDatabaseFound -and !($iPXEAnywhereProducts | Where-Object { $_.ExePath })) {
        Write-Log "iPXE Anywhere (2PXE, iPXE Anywhere WS, or database) not found on this server. Skipping iPXE Anywhere backup" -Component "iPXEAnywhere"
        $BackupiPXEAnywhere = $false
        $iPXEAnywhereAutoSkipped = $true
    }
}

If ($BackupiPXEAnywhere) {

    $Component = "iPXEAnywhere"
    $iPXEAnywhereBackupPath = "$BackupPath\iPXEAnywhere"
    New-FolderIfMissing -Path $iPXEAnywhereBackupPath

    # iPXE Anywhere database (required when iPXE Anywhere WS is installed, 2PXE can run without it)
    If (!$SqlModuleAvailable) {
        Write-Log "Cannot detect or back up the iPXE Anywhere database because the SqlServer module is unavailable" -Component $Component -Type 3
        $BackupErrors = $true
    }
    ElseIf ($iPXEAnywhereDatabaseFound) {
        If (!(Backup-SQLDatabaseToFile -Database $iPXEAnywhereSQLDatabase -BackupFile "$iPXEAnywhereBackupPath\SQL\$iPXEAnywhereSQLDatabase.bak" -Component $Component)) {
            $BackupErrors = $true
        }
    }
    ElseIf ($iPXEAnywhereProducts | Where-Object { $_.Folder -eq "iPXEAnywhereWS" -and $_.ExePath }) {
        Write-Log "iPXE Anywhere WS is installed, but no iPXE Anywhere database was found on $SQLInstance" -Component $Component -Type 3
        $BackupErrors = $true
    }
    Else {
        Write-Log "No iPXE Anywhere database found on $SQLInstance, skipping database backup" -Component $Component -Type 2
    }

    # Configuration backups, the installed version decides what to back up:
    # config files for older versions, registry (plus listed items) for newer versions
    ForEach ($Product in $iPXEAnywhereProducts) {

        If (!$Product.ExePath) {
            Write-Log "$($Product.Name): not installed on this server, skipping configuration backup" -Component $Component
            Continue
        }

        # Detect the installed version from the service executable
        $ExePath = $Product.ExePath
        $ExeName = Split-Path -Path $ExePath -Leaf
        $InstallDir = Split-Path -Path $ExePath -Parent

        $VersionInfo = (Get-Item -Path $ExePath).VersionInfo
        $InstalledVersion = [version]"$($VersionInfo.FileMajorPart).$($VersionInfo.FileMinorPart).$($VersionInfo.FileBuildPart).$($VersionInfo.FilePrivatePart)"
        $ProductBackupPath = Join-Path -Path $iPXEAnywhereBackupPath -ChildPath $Product.Folder
        New-FolderIfMissing -Path $ProductBackupPath

        If ($InstalledVersion -lt $Product.NewConfigVersion) {
            Write-Log "$($Product.Name): detected version $InstalledVersion, configuration is stored in files" -Component $Component
            $ItemsToCopy = $Product.OldVersionItems
        }
        Else {
            Write-Log "$($Product.Name): detected version $InstalledVersion, configuration is stored in the registry" -Component $Component
            $ItemsToCopy = $Product.NewVersionItems

            # Export the registry key (64-bit view)
            New-FolderIfMissing -Path "$ProductBackupPath\Registry"
            $RegFile = Join-Path -Path "$ProductBackupPath\Registry" -ChildPath "$($Product.Folder).reg"
            If (Test-Path -Path "Registry::$($Product.RegistryKey)") {
                & reg.exe export $Product.RegistryKey $RegFile /y /reg:64 | Out-Null
                If ($LASTEXITCODE -eq 0) {
                    Write-Log "$($Product.Name): exported $($Product.RegistryKey) to $RegFile" -Component $Component
                }
                Else {
                    Write-Log "$($Product.Name): failed to export $($Product.RegistryKey), reg.exe exit code $LASTEXITCODE" -Component $Component -Type 3
                    $BackupErrors = $true
                }
            }
            Else {
                Write-Log "$($Product.Name): registry key $($Product.RegistryKey) not found, skipping" -Component $Component -Type 2
            }
        }

        # Copy files and folders from the installation folder
        ForEach ($ItemName in $ItemsToCopy) {
            # Skip the config file for versions that no longer use one
            If (($ItemName -eq "{Exe}.config") -and $Product.NoConfigVersion -and ($InstalledVersion -ge $Product.NoConfigVersion)) {
                Continue
            }
            $SourcePath = Join-Path -Path $InstallDir -ChildPath ($ItemName -replace '\{Exe\}', $ExeName)
            If (Test-Path -Path $SourcePath) {
                Try {
                    # Files (config files) go in the Config folder, folders (like Scripts) keep their own name
                    If (Test-Path -Path $SourcePath -PathType Leaf) {
                        $Destination = "$ProductBackupPath\Config"
                        New-FolderIfMissing -Path $Destination
                    }
                    Else {
                        $Destination = $ProductBackupPath
                    }
                    Copy-Item -Path $SourcePath -Destination $Destination -Recurse -Force -ErrorAction Stop
                    Write-Log "$($Product.Name): copied $SourcePath" -Component $Component
                }
                Catch {
                    Write-Log "$($Product.Name): failed to copy $($SourcePath): $($_.Exception.Message)" -Component $Component -Type 3
                    $BackupErrors = $true
                }
            }
            Else {
                Write-Log "$($Product.Name): $SourcePath not found, skipping" -Component $Component -Type 2
            }
        }
    }
}
ElseIf (!$iPXEAnywhereAutoSkipped) {
    Write-Log "BackupiPXEAnywhere set to $BackupiPXEAnywhere. Skipping iPXE Anywhere backup"
}

#--------------------------------
# DeployR backup
#--------------------------------

If ($BackupDeployR -and !$DeployRUsesSQLite) {

    # SQL Server database
    If (!(Backup-SQLDatabaseToFile -Database $DeployRSQLDatabase -BackupFile "$BackupPath\DeployR\SQL\DeployR.bak" -Component "DeployR")) {
        $BackupErrors = $true
    }
}
ElseIf ($BackupDeployR -and $DeployRUsesSQLite) {

    # SQLite database
    $Component = "DeployR"
    $SQLiteFile = Join-Path -Path $DeployRSettings.ContentLocation -ChildPath $DeployRSQLiteFileName
    $SQLiteBackupPath = "$BackupPath\DeployR\SQLite"

    If (!(Test-Path -Path $SQLiteFile)) {
        Write-Log "SQLite database $SQLiteFile not found" -Component $Component -Type 3
        $BackupErrors = $true
    }
    Else {
        New-FolderIfMissing -Path $SQLiteBackupPath

        # Use the online method only when sqlite3.exe is available, otherwise fall back to offline
        $SQLiteMethod = $DeployRSQLiteBackupMethod
        If (($SQLiteMethod -eq "Online") -and !(Test-Path -Path $SQLite3Path)) {
            Write-Log "$SQLite3Path not found, falling back to the offline SQLite backup (the DeployR service will be stopped during the copy)" -Component $Component -Type 2
            $SQLiteMethod = "Offline"
        }

        If ($SQLiteMethod -eq "Online") {

            # Online backup: the SQLite backup API makes a consistent copy while DeployR keeps running
            $SQLiteDestination = Join-Path -Path $SQLiteBackupPath -ChildPath $DeployRSQLiteFileName
            If (Test-Path -Path $SQLiteDestination) { Remove-Item -Path $SQLiteDestination -Force }
            Write-Log "Online SQLite backup of $SQLiteFile using $SQLite3Path" -Component $Component

            $SQLiteOutput = & $SQLite3Path $SQLiteFile ".timeout $SQLiteBusyTimeoutMs" ".backup '$SQLiteDestination'" 2>&1
            If (($LASTEXITCODE -eq 0) -and (Test-Path -Path $SQLiteDestination)) {
                # Verify the copy
                $IntegrityResult = (& $SQLite3Path $SQLiteDestination "PRAGMA integrity_check;" 2>&1) -join " "
                If ($IntegrityResult -eq "ok") {
                    Write-Log "SQLite backup completed successfully, integrity check ok, file size is: $((Get-Item $SQLiteDestination).Length) bytes" -Component $Component
                }
                Else {
                    Write-Log "SQLite backup created, but the integrity check failed: $IntegrityResult" -Component $Component -Type 3
                    $BackupErrors = $true
                }
            }
            Else {
                Write-Log "SQLite backup failed, sqlite3.exe exit code $LASTEXITCODE. Output: $($SQLiteOutput -join ' ')" -Component $Component -Type 3
                $BackupErrors = $true
            }
        }
        Else {

            # Offline backup: stop the DeployR service, copy the database file and any WAL / journal files, start the service again
            $SQLiteFiles = @(Get-ChildItem -Path (Split-Path -Path $SQLiteFile -Parent) -File | Where-Object {
                $_.Name -in @($DeployRSQLiteFileName, "$DeployRSQLiteFileName-wal", "$DeployRSQLiteFileName-shm", "$DeployRSQLiteFileName-journal")
            })

            $WasRunning = $false
            Try {
                $Service = Get-Service -Name $DeployRServiceName -ErrorAction Stop
                $WasRunning = $Service.Status -eq "Running"
                If ($WasRunning) {
                    Write-Log "Stopping service $DeployRServiceName for the offline SQLite backup" -Component $Component
                    Stop-Service -Name $DeployRServiceName -Force -ErrorAction Stop
                    (Get-Service -Name $DeployRServiceName).WaitForStatus("Stopped", [TimeSpan]::FromSeconds($DeployRServiceTimeoutSeconds))
                    Write-Log "Service $DeployRServiceName stopped" -Component $Component
                }

                ForEach ($File in $SQLiteFiles) {
                    Copy-Item -Path $File.FullName -Destination $SQLiteBackupPath -Force -ErrorAction Stop
                    Write-Log "Copied $($File.FullName), file size is: $($File.Length) bytes" -Component $Component
                }
            }
            Catch {
                Write-Log "SQLite backup failed: $($_.Exception.Message)" -Component $Component -Type 3
                $BackupErrors = $true
            }
            Finally {
                # Always start the service again if it was running before
                If ($WasRunning) {
                    Try {
                        Write-Log "Starting service $DeployRServiceName" -Component $Component
                        Start-Service -Name $DeployRServiceName -ErrorAction Stop
                        (Get-Service -Name $DeployRServiceName).WaitForStatus("Running", [TimeSpan]::FromSeconds($DeployRServiceTimeoutSeconds))
                        Write-Log "Service $DeployRServiceName started" -Component $Component
                    }
                    Catch {
                        Write-Log "Failed to start service $($DeployRServiceName): $($_.Exception.Message). Start it manually!" -Component $Component -Type 3
                        $BackupErrors = $true
                    }
                }
            }
        }
    }
}
Else {
    Write-Log "BackupDeployR set to $BackupDeployR. Skipping DeployR backup"
}

#--------------------------------
# Registry exports (StifleR and DeployR configuration)
#--------------------------------

ForEach ($Export in $RegistryExports) {
    If (!$Export.Enabled) { Continue }
    $RegFile = Join-Path -Path $BackupPath -ChildPath $Export.File
    New-FolderIfMissing -Path (Split-Path -Path $RegFile -Parent)
    If (Test-Path -Path "Registry::$($Export.Key)") {
        & reg.exe export $Export.Key $RegFile /y /reg:64 | Out-Null
        If ($LASTEXITCODE -eq 0) {
            Write-Log "Exported $($Export.Key) to $RegFile" -Component $Export.Name
        }
        Else {
            Write-Log "Failed to export $($Export.Key), reg.exe exit code $LASTEXITCODE" -Component $Export.Name -Type 3
            $BackupErrors = $true
        }
    }
    Else {
        Write-Log "Registry key $($Export.Key) not found, skipping" -Component $Export.Name -Type 2
    }
}

#--------------------------------
# 2Pint Maintenance and HealthCheck solutions
#--------------------------------

# Backup 2Pint Maintenance Solution (logs excluded)
Write-Log "Backup 2Pint Maintenance Solution" -Component "Maintenance"
New-FolderIfMissing -Path "$BackupPath\2Pint_Maintenance"
Get-ChildItem -Path $MaintenancePath | Where-Object { $_.Name -ne "Logs" } | ForEach-Object {
    Copy-Item -Path $_.FullName -Destination "$BackupPath\2Pint_Maintenance" -Recurse -Force
}

# Backup of HealthCheck Scripts (if exist)
If (Test-Path "$HealthCheckPath\Scripts") {
    Write-Log "Backup 2Pint HealthCheck Solution" -Component "Maintenance"
    New-FolderIfMissing -Path "$BackupPath\HealthCheck"
    Copy-Item "$HealthCheckPath\Scripts" "$BackupPath\HealthCheck" -Recurse -Force
}

#--------------------------------
# Zip the backup and copy to remote file server
#--------------------------------

Write-Log "Archive the backup in ZIP format to the backup archive folder: $ArchivePath" -Component "Archive"
Try {
    If (Test-Path $ArchiveFile) { Remove-Item $ArchiveFile -Force }
    Add-Type -AssemblyName "System.IO.Compression.FileSystem"
    [IO.Compression.ZipFile]::CreateFromDirectory($BackupPath, $ArchiveFile)
    Write-Log "Archive completed. $ArchiveFile size is: $((Get-Item $ArchiveFile).Length) bytes" -Component "Archive"
}
Catch {
    Write-Log "Failed to create archive: $($_.Exception.Message)" -Component "Archive" -Type 3
    $BackupErrors = $true
}

$RemoteCopyOK = $false
If (($RemoteDestination -ne "") -and (Test-Path $ArchiveFile)) {
    Write-Log "Copy the backup archive to remote file server: $RemoteDestination" -Component "Archive"
    Try {
        If (!(Test-Path -Path $RemoteDestination -PathType Container)) {
            New-Item -ItemType Directory -Force -Path $RemoteDestination -ErrorAction Stop | Out-Null
            Write-Log "Created folder $RemoteDestination" -Component "Archive"
        }
        Copy-Item -Path $ArchiveFile -Destination $RemoteDestination -Force -ErrorAction Stop
        Write-Log "Copied $ArchiveFile to $RemoteDestination" -Component "Archive"
        $RemoteCopyOK = $true
    }
    Catch {
        Write-Log "Failed to copy archive to $($RemoteDestination): $($_.Exception.Message)" -Component "Archive" -Type 3
        $BackupErrors = $true
    }
}
ElseIf ($RemoteDestination -eq "") {
    Write-Log "No remote destination configured, skipping remote copy" -Component "Archive"
}

#--------------------------------
# Cleanup old backups and logs
#--------------------------------

If ($BackupErrors) {
    Write-Log "Errors occurred during the backup, skipping cleanup of old backups so previous good backups are kept" -Component "Cleanup" -Type 3
}
Else {
    # Local backup folders
    Remove-OldItems -Path $MainBackupPath -Filter "*.bak" -RetentionDays $BackupRetentionDays -Directory

    # Local zip archives
    Remove-OldItems -Path $ArchivePath -Filter "*.zip" -RetentionDays $ArchiveRetentionDays

    # Remote zip archives
    If ($RemoteCopyOK) {
        Remove-OldItems -Path $RemoteDestination -Filter "DeployR_Backup_*.zip" -RetentionDays $RemoteRetentionDays
    }
}

# Log files (cleaned up regardless of backup result)
Remove-OldItems -Path $LogsPath -Filter "DeployR_Backup_*.log" -RetentionDays $LogRetentionDays

#--------------------------------
# Done
#--------------------------------

If ($BackupErrors) {
    Write-Log "Backup completed with errors on $(Get-Date -Format 'MM-dd-yyyy HH:mm:ss'). Review the log file: $LogFile" -Type 3
    Exit 1
}
Else {
    Write-Log "Backup completed successfully on $(Get-Date -Format 'MM-dd-yyyy HH:mm:ss')"
    Write-Host "Review the backup log file: $LogFile"
    Exit 0
}
