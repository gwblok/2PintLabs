# DeployR

## DeployR Companion catalog

[PopulateCustomStepDefs.ps1](./Companion/PopulateCustomStepDefs.ps1) exports custom
step definitions and their referenced content from the local DeployR server and
writes the Companion catalog manifest.

Run the exporter in PowerShell 7 on the DeployR server with the DeployR.Utility
module and local client passcode available. Use a full Git checkout and fetch
`origin/main` before exporting. The default checkout is
`D:\GitHub\DeployRCompanion`. For a different checkout, run this from the
exporter's folder:

```powershell
git -C 'E:\Git\DeployRCompanion' fetch origin main
.\PopulateCustomStepDefs.ps1 -DeployRCompanionPath 'E:\Git\DeployRCompanion'
```

To package selected definitions and all referenced content for a community pull
request without replacing files in your checkout, run:

```powershell
.\PopulateCustomStepDefs.ps1 -ExportForSharing
```

Choose definitions in the selection window, then provide a short description for
each one. The script creates a timestamped ZIP with the definition JSON, referenced
content, and contribution metadata. To select by GUID instead of using the window,
pass `-StepDefinitionId '<guid>'`. Extract the ZIP into a fork of DeployR Companion,
review its contents, and follow the repository's contribution guide.

Check for uncommitted changes in `StepDefinitions` before running the exporter.
It preserves curated descriptions and first-publication dates by GUID, reports
added, updated, and removed entries, and replaces the generated files only after
the staged export is complete and validated. Review the diff before committing.
New definitions have no date until the publication workflow records their first
push to `main`.