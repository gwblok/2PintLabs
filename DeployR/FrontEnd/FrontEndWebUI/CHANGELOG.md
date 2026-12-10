# DeployR WebUI changelog

Notable WebUI changes are recorded by date. Earlier entries were reconstructed from Git history; add new changes under their date.

## 26.12.9

- Default to **Use ComputerName variable** when a name is supplied unless the device is identified as a VM. Hyper-V keeps its VM-name default; `isvm=True` prevents the variable default on other VMs. Missing `ISVM` no longer blocks the default on physical devices.

## 26.12.8

- Post `WebUIRan=True` on form submission for task-sequence conditions.
- Default to **Use ComputerName variable** on physical devices when DeployR supplies `ISVM=False` and a computer name.
- Added Pause and Resume controls for the automatic-submission countdown, preserving the remaining time.
- Added **Use ComputerName variable** to preview and submit the existing DeployR `ComputerName` value.
- Made the `computername` URL query key case-insensitive.
- Documented the optional WinPE `Build-ComputerName.ps1` lab setup and its effects on the variable and transcript.

## 26.11.9

- Added Hyper-V VM naming and host-name display for Microsoft virtual machines, with validation and missing-value handling.
- Documented the WinPE inventory and URL parameters needed for Hyper-V naming.

## 26.10.20

- Added help headers to the application and task-sequence catalog publishing scripts.

## 26.10.9

- Clarified how to place `postauth.ps1` and `Create-ExtraVariables.ps1` in WinPE Extra Files for sidebar inventory.

## 26.10.5

- Added a Locale step and configurable time-zone, language, region, and keyboard options.
- Added a five-minute countdown that submits the current selections after validation.

## 26.10.2

- Added a System and Network sidebar populated from WinPE inventory URL parameters.
- Updated the device and review layouts and added dialogs to display full inventory values.

## 26.10.1

- Added the initial DeployR WebUI wizard, configuration, catalog publishing scripts, application-selection helper, and setup documentation.
