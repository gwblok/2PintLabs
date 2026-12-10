# DeployR WebUI URL and variables

Host `WebUI.html`, `config.json`, `locale.json`, `Logo.png`, and `DeployR-Icon.png` together over HTTPS. Serve HTML as `text/html`, JSON as `application/json`, and images as `image/png`. Set `CustomWebUrl` in `Bootstrap.json` (or inject it through 2PXE/iPXE). For the current deployment, use:

```text
https://deployr.2p.garytown.com:7281/Web/WebUI.html?make=%MAKEALIAS%&model=%MODELALIAS%&macaddress=%MACADDRESS001%&serialnumber=%SERIALNUMBER%&stiflerversion=%PA_STIFLERVERSION%&networkdhcp=%PA_NETWORKDHCP%&networkgateway=%PA_NETWORKGATEWAY%&networkdnsservers=%PA_NETWORKDNSSERVERS%&diskmodel=%PA_DISKMODEL%&disktype=%PA_DISKTYPE%&networkmacaddress=%PA_NETWORKMACADDRESS%&hostname=%PA_HOSTNAME%&securebootstatus=%PA_SECUREBOOTSTATUS%&tpmversion=%PA_TPMVERSION%&networkadapter=%PA_NETWORKADAPTER%&networkipaddress=%PA_NETWORKIPADDRESS%&networksubnetmask=%PA_NETWORKSUBNETMASK%&diskcount=%PA_DISKCOUNT%&disksizegb=%PA_DISKSIZEGB%&hypervvmname=%PA_HyperVVMName%&hypervhostname=%PA_HyperVHostName%&computername=%COMPUTERNAME%&isvm=%ISVM%
```

For example, the `Variables` section of `Bootstrap.json` can contain:

```json
{
  "Variables": {
    "CustomWebUrl": "https://deployr.2p.garytown.com:7281/Web/WebUI.html?make=%MAKEALIAS%&model=%MODELALIAS%&macaddress=%MACADDRESS001%&serialnumber=%SERIALNUMBER%&stiflerversion=%PA_STIFLERVERSION%&networkdhcp=%PA_NETWORKDHCP%&networkgateway=%PA_NETWORKGATEWAY%&networkdnsservers=%PA_NETWORKDNSSERVERS%&diskmodel=%PA_DISKMODEL%&disktype=%PA_DISKTYPE%&networkmacaddress=%PA_NETWORKMACADDRESS%&hostname=%PA_HOSTNAME%&securebootstatus=%PA_SECUREBOOTSTATUS%&tpmversion=%PA_TPMVERSION%&networkadapter=%PA_NETWORKADAPTER%&networkipaddress=%PA_NETWORKIPADDRESS%&networksubnetmask=%PA_NETWORKSUBNETMASK%&diskcount=%PA_DISKCOUNT%&disksizegb=%PA_DISKSIZEGB%&hypervvmname=%PA_HyperVVMName%&hypervhostname=%PA_HyperVHostName%&computername=%COMPUTERNAME%&isvm=%ISVM%"
  }
}
```

DeployR substitutes the `%...%` task-sequence variables before loading the page. Run `Create-ExtraVariables.ps1` early enough for the `PA_` variables to exist **before** `CustomWebUrl` is expanded. Encode values for a URL if your injection mechanism does not do so; characters such as `&` or `#` in adapter or disk names must not split the query string. Test substitutions on the target DeployR build.

## Optional URL inputs

The page recognizes these query keys. **Only add a `%VARIABLE%` placeholder if you have verified it exists at this pre-task-sequence stage.** An unexpanded placeholder must not be used as a device identifier or task sequence ID.

| Query key | Use |
| --- | --- |
| `make`, `model` | Hardware identification from `%MAKEALIAS%` and `%MODELALIAS%`. A make of `Microsoft` or `Microsoft Corporation` with model `Virtual Machine` enables the Hyper-V controls (case-insensitive). |
| `hostname` | WinPE hostname from `%PA_HOSTNAME%`, if populated before the page opens. Also updates the Keep existing name preview. With no usable value, that preview says "Current name unavailable"; no replacement `ComputerName` is posted. |
| `computername` | Existing DeployR `%COMPUTERNAME%` variable, distinct from the WinPE hostname. The query key is case-insensitive, so `ComputerName` also works. Selects **Use ComputerName variable** by default when supplied unless the device is identified as a VM. Remains manually selectable on VMs. Missing, `NA`, or unexpanded values disable the option; names must contain 1 to 15 letters, numbers, or hyphens. |
| `isvm` | DeployR Gather's `%ISVM%` value. `True` prevents the ComputerName-variable default on VMs; the key and value are case-insensitive. Hyper-V make/model identification also excludes VMs independently. Missing, unexpanded, or unrecognized values do not block the default on other devices, so pass this parameter to identify non-Hyper-V VMs reliably. |
| `hypervvmname` | VM name from `%PA_HyperVVMName%`. On Microsoft Virtual Machines, selects **Use HyperV Machine Name** by default even when DeployR `computername` is available. Selecting it supplies the actual preview, review, and posted `ComputerName`. Missing, `NA`, or unexpanded values disable the option. Names must contain 1 to 15 letters, numbers, or hyphens. |
| `hypervhostname` | Hyper-V host name from `%PA_HyperVHostName%`. Appends the host name after the model on Microsoft Virtual Machines, for example **Running on HV01**. Missing, `NA`, or unexpanded values omit the label. This value is not the VM's own computer name. |
| `macaddress` | Valid 12-digit MAC (with or without colon/hyphen separators) pre-fills Enter a name as `PC-` plus the MAC and enables MAC-based naming. |
| `serialnumber` | Enables serial-based naming. Hardware-generated names default to prefix `PC` and keep the rightmost characters of the identifier within the 15-character name limit. |
| `stiflerversion`, `tpmversion`, `securebootstatus` | Read-only System details from `PA_STIFLERVERSION`, `PA_TPMVERSION`, and `PA_SECUREBOOTSTATUS`. |
| `diskmodel`, `disktype`, `disksizegb`, `diskcount` | Read-only physical disk details from the corresponding `PA_` variables. |
| `networkadapter`, `networkipaddress`, `networksubnetmask`, `networkdhcp`, `networkgateway`, `networkdnsservers`, `networkmacaddress` | Read-only Network details from the corresponding `PA_` variables. |
| `peering` | Initial P2P setting (`true` or `false`); defaults to enabled when absent. |
| `tsid` | Optional override for `taskSequenceId` in `config.json`. The ID is preselected only if it appears in the `FrontEnd`-tagged `tasksequences.json` list. Choose "Use DeployR selection prompt" to leave `TSID` unset. |

For an environment that also supplies the optional P2P and task-sequence values, append:

```text
&peering=true&tsid=<TASK-SEQUENCE-GUID>
```

Verify each `%VARIABLE%` substitution in your DeployR build, and omit keys whose values are unavailable. All the configuration choices below are **POST variables**, not URL parameters; no credentials should be placed in either URL or client-side configuration.

Browser JavaScript cannot read the client computer name or hardware from Windows or WinPE. `location.hostname` is the web server's host, not the device's. The sidebar displays URL values as text only and shows `NA` for missing or unexpanded placeholders. Inventory query keys are not posted back under their URL names; choosing Hyper-V naming uses the supplied `hypervvmname` as the posted `ComputerName`.

## Hyper-V inventory prerequisites

1. Place the updated [`postauth.ps1` and `Create-ExtraVariables.ps1`](https://github.com/2pintsoftware/2Pint-DeployR/tree/main/WinPE) together in the root of the WinPE Extra Files content item. DeployR calls `postauth.ps1` after authentication to populate inventory before opening the WebUI.
2. The inventory script creates `PA_HyperVVMName` and `PA_HyperVHostName` only when `Win32_ComputerSystem` reports manufacturer `Microsoft Corporation` and model `Virtual Machine`. It reads `VirtualMachineName` and `HostName` from `HKLM:\SOFTWARE\Microsoft\Virtual Machine\Guest\Parameters`; unavailable values are recorded as `NA`.
3. Ensure both variables exist before `CustomWebUrl` substitution. Running inventory later in the selected task sequence cannot update an already-open page. If extending an existing URL, append:

  ```text
  &hypervvmname=%PA_HyperVVMName%&hypervhostname=%PA_HyperVHostName%
  ```

Validate with a Microsoft VM: the preview should show its VM name and the model strip should show its host. On physical hardware, neither addition should appear. If the VM option is disabled or the host is missing, inspect the inventory transcript, the guest registry key, and the expanded URL. Hyper-V guest parameters may be unavailable in WinPE; missing host data does not prevent using an available VM name. Invalid VM names block continuation rather than being truncated.

## Posted TS variables

The form submits by native `POST` to `deployr://submit`, the mechanism in the developer's sample. It sets only applicable values:

| Variable | When / value |
| --- | --- |
| `WebUIRan` | Always `True` on a successful manual or automatic form submission; not posted if setup or validation prevents submission. |
| `NamingStrategy` | Always: `None` (keep existing), `Manual`, `HardwareBased`, `HyperVVMName`, or `CurrentComputerName`. Defaults to `HyperVVMName` on Microsoft Virtual Machines with a supplied VM name, or `CurrentComputerName` when a computer name is supplied and the device is not identified as a VM. Otherwise defaults to `None`. |
| `ComputerName` | Manual, hardware-based, supplied Hyper-V VM name, or existing DeployR `ComputerName` variable, at most 15 characters; not posted when keeping the existing name. |
| `HardwareIdType` | Hardware-based naming only: `Serial` or `MAC`. |
| `DomainSuffix` | If provided. |
| `WorkplaceJoin` | Always: `Workgroup`, `EntraID`, `Autopilot`, or `ODJ`. |
| `EntraIDUserUPN`, `ENTRAUPN` | Entra ID join, if a primary user was entered. |
| `DomainJoinOU`, `OU` | Offline domain join. |
| `AutopilotGroupTag`, `GROUPTAG` | Autopilot; `Hub Self Deploy` is submitted as `Hub`. |
| `SelectedUserRole` | If a non-default role was chosen. |
| `FINISHACTION` | Always: `Restart`, `Shutdown`, `Reseal`, `Log Off`, or `Nothing`, restricted by join method. |
| `Peering` | Always: `True` or `False`. |
| `TimeZone` | Windows time-zone ID chosen in Locale; default `Central Standard Time`. |
| `SystemLocale`, `UserLocale`, `UILanguage` | Locale selections; default `en-US`. |
| `InputLocale` | Windows keyboard/input-method code, not its descriptive prefix; default `0409:00000409`. |
| `SelectedApplicationIds` | Only if apps were selected: comma-separated DeployR application GUIDs. A task-sequence step must resolve these to `TSENVLIST:Applications`. |
| `TSID` | Submitted when an available tagged task sequence is selected; this skips DeployR's built-in selection prompt in the tested internal build. Choose the prompt option to omit it. |

## Task sequences

Place `Publish-WebUITaskSequences.ps1` in the hosted WebUI directory and run it on a machine with `DeployR.Utility` access:

```powershell
.\Publish-WebUITaskSequences.ps1
```

It uses `Get-DeployRMetadata -Type TaskSequence` and writes `tasksequences.json` beside the script, containing `{ "id": "<DeployR task sequence GUID>", "displayName": "Task sequence name" }` for sequences tagged `FrontEnd`. The server must serve it as `application/json`. Run it before opening the WebUI and schedule it for updates; use `-OutputPath` if the publisher is stored outside the webroot. `taskSequencesUrl` in `config.json` points to that file. The `taskSequenceId` default or a `?tsid=` override is selected only when it appears in the published list. If the file is missing or the configured ID is not tagged, the page leaves `TSID` blank and lets DeployR show its own selection prompt.

## Applications

The `applications` array in `config.json` is an empty fallback; the static software IDs in the PowerShell frontend are not DeployR GUIDs. `applicationsUrl` points to `applications.json` alongside `WebUI.html`. Place `Publish-WebUIApplications.ps1` in the hosted WebUI directory and run it on a machine with `DeployR.Utility` access:

```powershell
.\Publish-WebUIApplications.ps1
```

The default output is `applications.json` in the **script's directory**, regardless of the current PowerShell directory. Use `-OutputPath 'C:\path\to\WebUI\applications.json'` if the script is stored elsewhere; `-Tag` defaults to `FrontEnd`. The script uses `Get-DeployRApplication` and writes a JSON array of `{ "id": "<DeployR application GUID>", "displayName": "App name" }`. Run it once before opening the WebUI and schedule it on the server for automatic updates. It does not set any task-sequence variables. The server must serve this file as `application/json`; never publish DeployR credentials or passcodes. If fetching the file fails, the page shows a warning and falls back to the `applications` array in `config.json`.

When supporting software installs, run `Set-WebUIApplications.ps1` as a PowerShell step **after** this wizard and before DeployR's Install Multiple Applications step. It resolves selected GUIDs to the latest versions and sets `TSENVLIST:Applications`. A browser cannot set that array through the demonstrated form POST. Ensure `DeployR.Utility` and `Get-DeployRApplication` are available in that step. Verify the POST variable names and helper behavior on your internal DeployR build before production use.
