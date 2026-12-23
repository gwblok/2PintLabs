# Sharing DeployR Step Definitions

Use this guide to export selected step definitions and submit them to the DeployR Companion community catalog without replacing other contributors' files.

## Prerequisites

- PowerShell 7 on a DeployR server with the DeployR.Utility module installed.
- A local DeployR client passcode in the registry or `D:\DeployRPasscode.txt`.
- A full clone of your fork of `gwblok/DeployRCompanion`, with `origin/main` fetched.
- `Out-GridView` for selecting definitions interactively. If it is unavailable, install `Microsoft.PowerShell.ConsoleGuiTools`, or select by GUID with `-StepDefinitionId`.

Install the selection-window command in PowerShell 7 if needed:

```powershell
Install-Module Microsoft.PowerShell.ConsoleGuiTools -Scope CurrentUser
```

## Export a contribution

1. Fork `gwblok/DeployRCompanion` on GitHub and clone your fork. On the DeployR server, fetch its latest `main`:

   ```powershell
   git -C 'E:\Git\DeployRCompanion' fetch origin main
   ```

2. Run the exporter in PowerShell 7. Select one or more definitions in the window, then enter the contributor name, DeployR version tested, and a short description for each definition:

   ```powershell
   pwsh -File 'C:\Scripts\PopulateCustomStepDefs.ps1' `
       -DeployRCompanionPath 'E:\Git\DeployRCompanion' `
       -ExportForSharing
   ```

   The exporter includes each selected definition and its referenced content, and creates a timestamped ZIP in the current directory. It does not change the Companion checkout.

   To select by GUID without the window, pass one or more IDs:

   ```powershell
   pwsh -File 'C:\Scripts\PopulateCustomStepDefs.ps1' `
       -DeployRCompanionPath 'E:\Git\DeployRCompanion' `
       -ExportForSharing `
       -StepDefinitionId '753771ea-0a3b-4e34-9931-301e0971c3c3'
   ```

   To choose a different ZIP location, add `-ContributionOutputPath 'E:\Exports\MySteps.zip'`. The destination must not already exist.

## Add the package to your fork

1. Review the ZIP contents, especially every `.ps1` script. Remove credentials, private URLs, organization-specific settings, and anything you do not have permission to publish.
2. Extract the ZIP into the root of your fork. It adds files under `StepDefinitions\StepDefSources` and `StepDefinitions\DefinitionMetadata`. Content items are not exported; Content options are left empty.
3. From the repository root, regenerate the manifest:

   ```powershell
   pwsh -File .github/scripts/Build-StepDefinitionCatalog.ps1 -Mode Generate
   ```

4. Review the complete diff, commit the exported files and `StepDefinitions\StepDefinitions.json` together, push your branch, and open a pull request against `main`.

The PR workflow checks that the manifest matches the files, definition and content GUIDs are valid, dependencies exist, and files meet catalog limits. It reads but never executes contributed scripts or content. WIM contents are opaque in GitHub diffs, so a person must review those files before merging. See the [Companion contribution guide](https://github.com/gwblok/DeployRCompanion/blob/main/CONTRIBUTING.md) for the PR checklist and repository review policy.

## Important

Use `-ExportForSharing` when contributing selected definitions. Running the exporter without that switch performs a full catalog refresh and replaces the generated definition and referenced-content folders with the contents of the connected DeployR server; it is not a way to add a selected subset to a shared catalog.
