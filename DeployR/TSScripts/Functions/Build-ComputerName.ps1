<#
.SYNOPSIS
Defines a hardware-based computer naming function.

.DESCRIPTION
Build-ComputerName reads hardware information using CIM. By default it returns
the generated name. Use -Apply to rename the running Windows computer, or
-DeployR in a DeployR task sequence (including WinPE) to set ComputerName for
the deployed OS. WinPE requires CIM/WMI support and DeployR.Utility.

.EXAMPLE
. .\Build-ComputerName.ps1
Build-ComputerName -DeployR

.NOTES
Author: Gary Blok
Created:2026 at some point
Change History:
2026-12-08 - Added DeployR task sequence support and PowerShell 7-compatible Dell inventory.
#>


function Build-ComputerName {
    <#
    .SYNOPSIS
    Generates a computer name from the device manufacturer, model, and serial.
    .PARAMETER Apply
    Renames the running Windows computer unless -DeployR is specified.
    .PARAMETER DeployR
    Sets the DeployR ComputerName task sequence variable instead of renaming
    the running computer. Imports DeployR.Utility if needed.
    .EXAMPLE
    Build-ComputerName
    .EXAMPLE
    Build-ComputerName -Apply
    .EXAMPLE
    Build-ComputerName -DeployR
    #>
    [CmdletBinding()]
    param(
        [switch]$Apply,
        [switch]$DeployR
    )

    $ComputerSystem = Get-CimInstance -ClassName Win32_ComputerSystem
    $ComputerSystemProduct = Get-CimInstance -ClassName Win32_ComputerSystemProduct
    $Manufacturer = $ComputerSystem.Manufacturer
    $Model = $ComputerSystem.Model
    $CompanyName = "2Pint"
    $Serial = (Get-CimInstance -ClassName win32_bios).SerialNumber
    
    if ($Manufacturer -match "Lenovo"){
        $Model = (($ComputerSystemProduct).Version).split(" ")[1]
        
        $MachineType =  $ComputerSystemProduct.Name.Substring(0, 4)
        $ComputerName = "L$($Model)-$($MachineType)-$($Serial)"
        if ($ComputerName.Length -ge 15){
            $ComputerName = $ComputerName.Substring(0,15)
        }
    }
    elseif (($Manufacturer -match "HP") -or ($Manufacturer -match "Hew")){
        $Manufacturer = "HP"
        $Generation = $Model.split(" ") | Where-Object {$_ -match "G"}
        $Extra = $Model.split(" ") | Where-Object {$_ -like "(*)"}
        if ($Extra){$Model = $Model.replace("$Extra","")}
        if ($Model-match " DM"){$Model = $Model.replace(" DM","")}
        if ($Model-match " Desktop PC"){$Model = $Model.replace(" Desktop PC","")}
        if ($Model-match " Notebook PC"){$Model = $Model.replace(" Notebook PC","")}
        if ($Model-match " Desktop Mini PC"){$Model = $Model.replace(" Desktop Mini PC","")}
        if ($Model-match " Desktop Mini"){$Model = $Model.replace(" Desktop Mini","")}
        if ($Model-match "EliteDesk"){$Model = $Model.replace("EliteDesk","ED")}
        elseif($Model-match "EliteBook"){$Model = $Model.replace("EliteBook","EB")}
        elseif($Model-match "Elite Mini"){$Model = $Model.replace("Elite Mini","EM")}
        elseif($Model-match "Elite x360"){
            $Model = $Model.replace("Elite x360","EBX")
            $Size = $Model.Split(" ")[2]
            $Model = "$($Model.Substring(0,7))$($Size) $($Generation)"
        }
        elseif($Model-match "ProDesk"){$Model = $Model.replace("ProDesk","PD")}
        elseif($Model-match "ProBook"){$Model = $Model.replace("ProBook","PB")}
        elseif($Model-match "ZBook"){$Model = $Model.replace("ZBook","ZB")}
        if ($Model -match "inch"){
            $Split = ($Model.Split('inch')[0])
            $inch = $Split.TrimEnd().Split(" ") | Select-Object -Last 1
            $Model = $Model.replace("$inch inch","")
        }
        if($Model-match "Fury"){$Model = "$($Model.Substring(0,11))$Generation"}
        $Model = $model.replace(" ","")
        if ($Model.Length -gt 15){$ComputerName = $Model.Substring(0,15)}
        else {$ComputerName = $Model}
        if ($ComputerName.Length -lt 15){
            [int]$Extra = 15 - $ComputerName.Length -1
            $LastXofSerial = $Serial.Substring($Serial.Length - $Extra, $Extra)
            $ComputerName = "$($ComputerName)-$($LastXofSerial)"
        }
    }
    elseif($Manufacturer -match "Dell"){
        $Manufacturer = "Dell"
        $ModelNumber = $Model -replace "[^0-9]" , ''
        if ($Model-match "Latitude"){$Model = "DL-$($ModelNumber)"}#{$Model = $Model.replace("Latitude","L")}
        elseif($Model-match "OptiPlex"){$Model = "DO-$($ModelNumber)"}#{$Model = $Model.replace("OptiPlex","O")}
        elseif($Model-match "Precision"){$Model = "DP-$($ModelNumber)"}#{$Model = $Model.replace("Precision","P")}
        $Model = $model.replace(" ","-")
        $ComputerName = "$($Model)-$($Serial)"
    }
    elseif ($Manufacturer -match "Microsoft"){
        if ($Model -match "Virtual"){
            $Random = Get-Random -Maximum 99999
            $ComputerName = "VM-$($CompanyName)-$($Random )"
            if ($ComputerName.Length -gt 15){
                $ComputerName = $ComputerName.Substring(0,15)
            }
        }
    }
    elseif ($Manufacturer -match "Intel"){
        
        $ComputerName = "$($Model)-$($Serial)"
        $ComputerName = $ComputerName.Substring(0,15)
    }
    elseif ($Manufacturer -match "Panasonic"){
        $Model = $Model.Replace("-","")
        $PreFix = "P$($Model)-"
        $SuffixLenght = 15 - $PreFix.Length
        #Get Serial Number, but truncate it to the last $SuffixLenght characters
        if ($Serial.Length -gt $SuffixLenght){
            $Serial = $Serial.Substring($Serial.Length - $SuffixLenght, $SuffixLenght)
        }
        else {
            $Serial = $Serial.PadLeft($SuffixLenght, '0')
        }
        $ComputerName = "$($PreFix)$($Serial)"
        if ($ComputerName.Length -gt 15){
            $ComputerName = $ComputerName.Substring(0,15)
        }
    }
    else {
        if ($Serial.Length -ge 15){
            $ComputerName = $Serial.substring(0,15)
        }
        else{
            $ComputerName = $Serial 
        }
    }
    if ($ComputerName.Length -gt 15){
        Write-Output "-------------------------------------------------------------------------------------------------------------------------------"
        Write-Output "Computer Name is too long, can only be 15 characters."
        Write-Output "Current Computer name is set to: $ComputerName, trimming to....."
        $ComputerName = $ComputerName.Substring(0,15)
        Write-Output "New Name = $ComputerName"
        Write-Output "Your LOGIC Failed, you need to see why it was coming up longer than 15, so you can fix it, instead of having it use the bandaid"
        Write-Output "-------------------------------------------------------------------------------------------------------------------------------"
    }
    if ($DeployR){
        if (-not (Get-Module -Name DeployR.Utility)){
            if (Get-Module -Name DeployR.Utility -ListAvailable){
                Import-Module DeployR.Utility -ErrorAction Stop
            }
            else {
                Import-Module 'X:\_2P\Client\PSModules\DeployR.Utility\DeployR.Utility.psd1' -ErrorAction Stop
            }
        }
        Set-Item -LiteralPath 'TSEnv:ComputerName' -Value $ComputerName -ErrorAction Stop
    }
    elseif ($Apply){
        rename-computer -NewName $ComputerName -Force -Verbose
    }
    return $ComputerName
}

