# DeployR WebUI

A self-hosted, JSON-driven setup wizard for DeployR's custom web page support. DeployR opens `WebUI.html` before task-sequence selection; the page collects device, join, locale, software, and task-sequence choices, then posts applicable task-sequence variables to `deployr://submit`. This is a community example, not an officially supported DeployR frontend. Test the complete handoff on your DeployR build before production use.

## Files

| File | Purpose |
| --- | --- |
| `WebUI.html` | Five-step wizard and native DeployR form submission. |
| `config.json` | Domain suffix, OUs, roles, Autopilot tags, catalog URLs, and optional default task-sequence ID. |
| `locale.json` | Time-zone, system/user locale, UI language, and keyboard options and defaults, extracted from the supplied Set Windows settings definition. |
| `Logo.png`, `DeployR-Icon.png` | Header artwork; host beside the HTML. |
| `Publish-WebUIApplications.ps1` | Queries DeployR for applications tagged `FrontEnd` and publishes `applications.json`. |
| `Publish-WebUITaskSequences.ps1` | Queries DeployR for task sequences tagged `FrontEnd` and publishes `tasksequences.json`. |
| `Set-WebUIApplications.ps1` | Runs later **inside the selected task sequence** to turn selected application IDs into `TSENVLIST:Applications`. |
| `URL-Variables.md` | Bootstrap URL template, supported query inputs, and posted variable names. |
| [CHANGELOG.md](./CHANGELOG.md) | Dated history of WebUI changes. |

The generated `applications.json` and `tasksequences.json` files are not checked in; run the publishers to create them. Both catalogs contain arrays of `{ "id": "<DeployR GUID>", "displayName": "Friendly name" }` objects. The browser never uses a DeployR passcode or queries the DeployR PowerShell module directly.

## Setup

1. Host `WebUI.html`, `config.json`, `locale.json`, `Logo.png`, and `DeployR-Icon.png` together on an HTTPS webserver reachable from WinPE. Serve HTML as `text/html`, JSON as `application/json`, and images as `image/png`. A content/download endpoint that returns HTML as `application/octet-stream` will cause the browser to download it instead of displaying the wizard.
2. Adjust `config.json` for your domain suffix, OUs, roles, Autopilot tags, and optional `taskSequenceId`. Its `applicationsUrl` and `taskSequencesUrl` point to `applications.json` and `tasksequences.json` in the same directory. An ID from config or the URL is preselected only if it appears in the published `FrontEnd` task-sequence catalog.
3. Tag the desired applications and task sequences `FrontEnd` in DeployR. On a machine with `DeployR.Utility` access and working DeployR authentication, place the two publish scripts in the hosted WebUI directory and run:

   ```powershell
   .\Publish-WebUIApplications.ps1
   .\Publish-WebUITaskSequences.ps1
   ```

   Each script writes its JSON file beside itself by default. If stored elsewhere, pass `-OutputPath 'C:\inetpub\wwwroot\WebUI\applications.json'` or the corresponding task-sequence path. `-Tag` defaults to `FrontEnd`. Run both once before opening the page; schedule them on the server if the tagged catalogs change. They do not set task-sequence variables.
4. Set `CustomWebUrl` in DeployR's `Bootstrap.json` (or supply it through 2PXE/iPXE) using the full example in [URL-Variables.md](URL-Variables.md). If you want the System and Network sidebar to show WinPE inventory, add both [`postauth.ps1` and `Create-ExtraVariables.ps1` from the DeployR WinPE folder](https://github.com/2pintsoftware/2Pint-DeployR/tree/main/WinPE) to the root of the WinPE Extra Files content item. DeployR calls `postauth.ps1` during post-authentication; it loads `Create-ExtraVariables.ps1` from the same directory to populate the `PA_` variables before the URL is expanded. Verify substitutions on your build and URL-encode values when needed. The page cannot read hardware identifiers or the client hostname directly from Windows/WinPE.

To use the current DeployR `ComputerName` variable, include `&computername=%COMPUTERNAME%` in `CustomWebUrl` and ensure the variable is set before the URL is expanded. **Use ComputerName variable** is selected by default when a name is available unless the device is identified as a VM. Hyper-V is identified by make/model; include `&isvm=%ISVM%` so other VMs are excluded when DeployR supplies `True`. Missing, unexpanded, or unrecognized `isvm` values do not block the default on devices not identified as Hyper-V. The option remains manually selectable on VMs and is disabled if the name is missing, `NA`, or unexpanded. An invalid name blocks continuation; a valid selection is shown in the preview and review and posted as `ComputerName` with `NamingStrategy=CurrentComputerName`. This is separate from the WinPE hostname shown by **Keep existing name**.

### Optional: generate a computer name in a lab

To populate `ComputerName` automatically in WinPE for lab testing:

1. Alongside `postauth.ps1` and `Create-ExtraVariables.ps1`, add [`Build-ComputerName.ps1`](https://github.com/2pintsoftware/2Pint-DeployR/blob/main/WinPE/Build-ComputerName.ps1) from the same WinPE folder to the root of the Extra Files content item.
2. Update the boot media to include the files. During post-authentication, the supplied `postauth.ps1` loads `Build-ComputerName.ps1` when present. The script generates a hardware-based name and sets the DeployR `ComputerName` variable using `-DeployR`; it does not rename WinPE. DeployR's `TSENV` drive must be available.
3. Include `&computername=%COMPUTERNAME%&isvm=%ISVM%` in `CustomWebUrl` and verify the variables are populated before URL expansion. The wizard selects **Use ComputerName variable** by default when the generated name is available unless the device is identified as a VM.

This lab sample overwrites any existing `ComputerName` variable during post-authentication. Review its naming rules and test on representative hardware before using it broadly. Both sample scripts write `Create-ExtraVariables.log` with `-Force`, so the computer-name transcript replaces the inventory transcript when both run.

## Hyper-V naming and host inventory

Microsoft Virtual Machines offer **Use HyperV Machine Name** on the Device page. When a VM name is supplied, this option is selected by default even if a DeployR `ComputerName` is also available. Selecting it displays the actual name in the preview and review and posts it as `ComputerName` with `NamingStrategy=HyperVVMName`. The make/model strip also appends the host name, for example **Running on HV01**, when available.

1. Use the updated `postauth.ps1` and `Create-ExtraVariables.ps1` described in Setup. Inventory must run before `CustomWebUrl` is expanded, not later in the selected task sequence. The inventory script creates `PA_HyperVVMName` and `PA_HyperVHostName` only on Microsoft Virtual Machines, reading `VirtualMachineName` and `HostName` from `HKLM:\SOFTWARE\Microsoft\Virtual Machine\Guest\Parameters`.
2. Append these parameters to your existing `CustomWebUrl`, preserving the other inventory inputs:

   ```text
   &hypervvmname=%PA_HyperVVMName%&hypervhostname=%PA_HyperVHostName%
   ```

3. Verify that `make` is `Microsoft` or `Microsoft Corporation` and `model` is `Virtual Machine`. The page uses these URL values to show the Hyper-V controls; the browser cannot detect the hypervisor directly.

Missing, `NA`, or unexpanded VM-name values leave the option visible but disabled on a Microsoft VM. Missing host values omit the "Running on" text. The two values are independent: an available VM name can still be used without the host name. VM names must contain 1 to 15 letters, numbers, or hyphens; invalid names block continuation until another naming option is chosen. Neither Hyper-V element appears on other hardware.

## Wizard and task-sequence handoff

- **Device:** Keep the existing computer name, use the DeployR `ComputerName` variable, enter a name, generate one from a MAC address or serial number provided in the URL, or use the supplied Hyper-V VM name on Microsoft Virtual Machines. The default is the Hyper-V VM name when available on a Microsoft VM, the `ComputerName` variable when available on a device not identified as a VM, or otherwise **Keep existing name**. Manual naming starts with a MAC-based suggestion when available. Hardware naming keeps the rightmost identifier characters so the resulting `PC-...` name fits the 15-character limit. The System and Network sidebar displays read-only `PA_` inventory passed in the URL, using `NA` for missing values; click an inventory value to view its full text. A populated `hostname` also updates the current-name preview; without it, the page says "Current name unavailable" and does not post a replacement `ComputerName` when keeping the name.
- **Join:** Choose workgroup, Entra ID, Autopilot, or offline domain join. The page shows relevant UPN, group-tag, or OU inputs and limits finish actions by join type. It also collects the optional role and P2P setting.
- **Locale:** Choose time zone, system locale, user locale, UI language, and input locale. Defaults are Central Standard Time and en-US with the English `0409:00000409` keyboard. Edit `locale.json` to change defaults or restrict options; `defaultDisplayName` disambiguates keyboard entries sharing the same code. The five selections are posted as `TimeZone`, `SystemLocale`, `UserLocale`, `UILanguage`, and `InputLocale`. No progress timeout is added. A missing or invalid locale catalog blocks submission rather than silently applying unspecified settings.
- **Software:** Choose from the published `FrontEnd`-tagged application catalog. If it cannot be fetched, the page warns and uses the `applications` fallback in `config.json` (empty by default).
- **Review:** Inspect choices and select a published `FrontEnd`-tagged task sequence. `taskSequenceId` from config (or `?tsid=` from the URL) is selected only when present in the catalog. Choose **Use DeployR selection prompt** to omit `TSID` and retain DeployR's built-in task-sequence picker. If the task-sequence catalog is unavailable, the page leaves `TSID` blank.

**Start deployment** sends the selected values through a native form POST to `deployr://submit`. A selected `TSID` skips DeployR's normal task-sequence prompt. Application selections are posted as a comma-separated `SelectedApplicationIds` value; a browser form cannot directly create the `TSENVLIST:Applications` array required by Install Multiple Applications.

When the WebUI submits successfully, manually or by countdown, it also posts `WebUIRan=True`. To skip a step or group after the WebUI ran, add a Query Builder condition for `WebUIRan` **does not equal** `True` on its **Options** tab. Verify the condition's behavior when `WebUIRan` is unset on your DeployR build. Do not set or reuse this variable elsewhere if you rely on it to indicate WebUI submission; merely opening the page or failing validation does not post it. See [DeployR conditions](https://documentation.2pintsoftware.com/deployr/task-sequences/conditions).

The white header beside the 2Pint logo shows **Automatically closing in 5:00**. The countdown starts after setup data has loaded; navigation and edits do not reset it. Select **Pause** to stop automatic submission, then **Resume** to continue with the remaining time. Manual submission remains available while paused. At expiry, the wizard submits the **current selections**, preserving any edits. An untouched page submits its initial defaults. Invalid input prevents continuation and displays "Needs attention"; the operator can correct it and submit manually. Manual submission stops the timer, and a page with failed setup does not automatically continue. This hands control back to DeployR through the form submission, rather than attempting to close the browser window.

Locale output names follow the existing `Set-InitialVariables.ps1` mapping, rather than its `Initial...` step-option names. Ensure later task-sequence steps consume the posted variables without overwriting them with fixed settings. UI language availability also depends on the Windows image and installed language packs; the dropdown does not install language packs.

If using software selections, add `Set-WebUIApplications.ps1` as a PowerShell step in the task sequence **after the web wizard and before Install Multiple Applications**. It reads `SelectedApplicationIds`, queries tagged DeployR apps for their current versions, and sets `TSENVLIST:Applications`. It does nothing when no apps were selected. Confirm that `DeployR.Utility`, its authentication, and the posted variable are available in that task-sequence context.

## Validation and troubleshooting

1. Open the hosted page with `?make=Microsoft&model=Virtual%20Machine&hypervvmname=Client&hypervhostname=HV01`. Confirm **Use HyperV Machine Name** is selected, the preview and review show `Client`, and the make/model strip ends with **Running on HV01**. On a test deployment, verify `ComputerName=Client` and `NamingStrategy=HyperVVMName` after the handoff.
2. Test `hypervvmname=NA` and `hypervhostname=NA`: the naming option should be disabled and the host label absent. If real inventory produces this result, check the Create-ExtraVariables transcript and Hyper-V guest registry values in WinPE. Guest parameters may not be available in every WinPE environment.
3. Test a non-Microsoft make or a model other than `Virtual Machine`; neither Hyper-V element should appear, even if Hyper-V URL values are supplied.
4. If `%PA_HyperVVMName%` or `%PA_HyperVHostName%` reaches the browser unchanged, check post-authentication script placement and URL-substitution timing. If a VM name is too long or contains unsupported characters, use manual or hardware-based naming instead; the page does not silently truncate the VM name.
5. Open the page with `?make=Dell&computername=PC-123`, without `isvm`. Confirm **Use ComputerName variable** is selected, the preview and review show `PC-123`, and the submitted values include `ComputerName=PC-123` and `NamingStrategy=CurrentComputerName`. Repeat with both `computername` and Hyper-V values to confirm Hyper-V naming takes priority. Test `isvm=True` on another VM to confirm **Keep existing name** remains the default. Check that missing and unexpanded names disable the option and invalid names prevent continuation.

## Demo

These screenshots show the earlier four-step layout; the current wizard also includes Locale between Join and Software, the inventory sidebar, and conditional Hyper-V naming and host details.

**1. Device:** A MAC-suggested manual computer name, name preview, domain suffix, and P2P option.

![Device step showing computer naming and network options](media/1-Device.png)

**2. Join:** Offline domain join with OU, role, and finish-action choices.

![Join step showing offline domain join settings](media/2-Join.png)

**3. Software:** Published applications presented as checkboxes; the example selects OBS Studio, Paint.NET, and VS Code.

![Software step showing selectable applications](media/3-Software.png)

**4. Review:** Summary of selections and the task-sequence dropdown, including the option to use DeployR's own selection prompt.

![Review step showing deployment summary and task-sequence choices](media/4-Review.png)
