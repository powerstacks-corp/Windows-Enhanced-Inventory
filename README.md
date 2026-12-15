# Windows Custom Inventory for Azure Log Analytics

This PowerShell script collects detailed hardware and software inventory from Windows devices and sends the data to an Azure Log Analytics workspace. It was designed for use by **PowerStacks BI for Intune** customers to extend inventory visibility beyond what Intune natively provides.

## Download

Download the scripts from the [latest release](https://github.com/powerstacks-corp/Windows-Enhanced-Inventory/releases/latest). They aren't in the repository's files. To decide which of the two scripts to use, see [Choose Your Script](#choose-your-script).

`Test-InventoryConnectivity.ps1`, which is in the repository's files, checks that a device can reach the endpoints the inventory script uses.

## Overview

The script provides granular control over the type of inventory collected, including device details, installed applications, drivers, warranty information, and Microsoft 365 metadata. It supports modular configuration, compression, and safe ingestion into Log Analytics under size constraints.

For implementation guidance and integration with the BI for Intune reporting solution, refer to the documentation below.

[Windows Inventory Collection Script: PowerStacks BI for Intune Documentation](https://powerstacks.com/docs/bi-for-intune/installation/custom-inventory/windows-inventory-collection-script/)

## Features

- Application inventory (system and user scope)
- Device hardware inventory (CPU, memory, disks, monitors, chassis, etc.)
- Microsoft 365 versioning, channel, and update insights
- Driver inventory from both PnP and optional updates
- Warranty information lookup (Dell, Lenovo, Getac)
- Compressed and Base64-encoded payloads for Azure ingestion
- Compatible with Intune (SYSTEM context), GPO, or Task Scheduler
- App Usage (software metering), off by default: which installed apps people actually use. See [App Usage](#app-usage).

## Parameters

| Parameter                 | Description                                                                 |
|---------------------------|-----------------------------------------------------------------------------|
| `CustomerId`              | Log Analytics Workspace ID                                                  |
| `SharedKey`               | Primary Key for the workspace                                               |
| `CollectDeviceInventory`  | Enable or disable device inventory collection (default: `$true`)           |
| `CollectAppInventory`     | Enable or disable application inventory (default: `$true`)                 |
| `CollectDriverInventory`  | Enable or disable driver inventory (default: `$true`)                      |
| `CollectUWPInventory`     | Include Store and MSIX apps in the app inventory, and in App Usage (default: `$false`) |
| `CollectAppMetering`      | Turn on App Usage (default: `$false`). See [App Usage](#app-usage).          |
| `MinFocusSecondsForUse`   | App Usage: seconds of focus or input that count as use (default: `1`)      |
| `AppUsageCustomerMappingsPath` | App Usage: your mapping rules file (default: `C:\ProgramData\PowerStacks\AppUsage\customer-mappings.json`) |
| `RemoveBuiltInMonitors`   | Exclude internal monitors from results (default: `$false`)                 |
| `InventoryDateFormat`     | Timestamp formatting for final status output (default: `"MM-dd HH:mm"`)    |

## Ingestion & authentication

`$LogAPIMode` (top of the script) selects how data reaches Log Analytics:

- **`DataCollectorAPI`**: the legacy HTTP Data Collector API (workspace ID + shared key).
- **`LogIngestionAPI`** (recommended): the modern Logs Ingestion API, posting to a Data Collection Endpoint (DCE) / Data Collection Rule (DCR).

Under `LogIngestionAPI`, the token used to post to the DCR can be obtained two ways:

1. **Client secret (classic).** An Entra app registration client id + secret embedded in the script (`$ClientId` / `$ClientSecret`). Simple, but every device carries a reusable secret.
2. **PowerStacks Entra Token Broker (secretless, recommended).** When `$BrokerUrl` is set, the device authenticates to the broker with its **Entra Join certificate** (mutual TLS), receives a short-lived signed assertion, and exchanges it for the inventory managed identity's token, with **no secret on the device and no relay hop**. The upload to the DCR is otherwise identical.

### Broker settings

| Setting          | Description                                                                                                   |
|------------------|---------------------------------------------------------------------------------------------------------------|
| `$BrokerUrl`     | The Entra Token Broker URL, e.g. `https://<broker>.azurewebsites.net`. Leave the placeholder to disable broker mode. |
| `$BrokerClientId`| The broker's **inventory user-assigned managed identity** client id (broker deploy output `inventoryIdentityClientId`). Not the app registration. |

Precedence: if `$BrokerUrl` is set it is used; otherwise the script falls back to `$ClientId` / `$ClientSecret`. `$TenantId`, `$DceURI`, and `$DcrImmutableId` are required in both cases.

Requirements for broker mode:
- The device must be **Entra joined** (or hybrid-joined) and the script must run as **SYSTEM / elevated**, because the Entra Join certificate's private key is TPM-bound and machine-scoped.
- The broker's inventory managed identity must hold **Monitoring Metrics Publisher** on the target DCR.

```powershell
# LogIngestionAPI via the broker (secretless)
$LogAPIMode     = "LogIngestionAPI"
$TenantId       = "<tenant guid>"
$DceURI         = "https://<dce>.<region>.ingest.monitor.azure.com"
$DcrImmutableId = "dcr-xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
$BrokerUrl      = "https://<broker>.azurewebsites.net"
$BrokerClientId = "<inventoryIdentityClientId>"
# leave $ClientId / $ClientSecret as placeholders
```

## Usage

A release has two inventory scripts. They collect the same inventory and have the same inventory settings. Choose one, set the variables at the top of it, and then deploy it. With Intune, deploy it as the detection script of a remediation that runs as SYSTEM in 64-bit PowerShell, once a day.

### Choose Your Script

**If you don't plan to collect App Usage, use the modular script, `Intune_Windows_Inventory_Modular.ps1`.** It leaves the App Usage collection code out, so it's less than half the size of the built-in script, and you upload it in the Intune admin center like any other remediation script. Leave `$CollectAppMetering = $false`. The script then needs nothing else on the device and collects the same inventory as before.

| Script | Size | Use it when |
|---|---|---|
| `Intune_Windows_Inventory_Modular.ps1` (the modular script) | About 190 KB | You don't plan to collect App Usage. Also when you want App Usage with the small script: App Usage then runs from the signed `PowerStacks.Intune.AppUsage` module on the device. The script can install it from the PowerShell Gallery, you can install it yourself, or you can host it yourself. See [Install the Module on Devices](https://powerstacks.com/docs/bi-for-intune/installation/custom-inventory/app-usage/#install-the-module-on-devices). |
| `Intune_Windows_Inventory.ps1` (the built-in script) | About 455 KB | You want App Usage with nothing else to install on devices. All of the App Usage code is in the script. It's too large for the Intune admin center's file picker, so you upload it through Microsoft Graph. See [Upload the Built-In Script to Intune](#upload-the-built-in-script-to-intune). |

Both scripts report the same data and keep the same usage history on the device, so you can move from one to the other later.

Download the script from the [latest release](https://github.com/powerstacks-corp/Windows-Enhanced-Inventory/releases/latest). Each release also has `Set-IntuneRemediationDetectionScript.ps1`, `Test-AppUsageMappings.ps1`, and `customer-mappings.example.json`; keep them with the script. See [What a Release Contains](https://powerstacks.com/docs/bi-for-intune/installation/custom-inventory/app-usage/#what-a-release-contains).

### Upload the Built-In Script to Intune

The Intune admin center's file picker accepts a remediation script of up to 200,000 bytes, and `Intune_Windows_Inventory.ps1` is larger than that. Microsoft Graph accepts a detection script of up to 524,288 bytes, so until the file picker's limit changes, upload the script through Graph with `Set-IntuneRemediationDetectionScript.ps1`, which comes with every release.

1. In the Intune admin center, create the remediation as usual, with any small detection script as a placeholder. Set it to run as SYSTEM in 64-bit PowerShell, and assign it.
2. On your own computer, install the Graph sign-in module once:

   ```powershell
   Install-Module Microsoft.Graph.Authentication -Scope CurrentUser
   ```

3. Run the helper with the remediation's name, or with its ID (the GUID after `/id/` in the remediation's admin center address). Sign in with an account that can manage remediations, such as an Intune Administrator.

   ```powershell
   .\Set-IntuneRemediationDetectionScript.ps1 -Path .\Intune_Windows_Inventory.ps1 -RemediationName "PowerStacks Inventory" -TenantId contoso.onmicrosoft.com
   .\Set-IntuneRemediationDetectionScript.ps1 -Path .\Intune_Windows_Inventory.ps1 -RemediationId <remediation ID>
   ```

The helper checks the file, saves the remediation's current detection script to a backup file, replaces only the detection script, and then reads the remediation back to confirm the stored script matches the file. Nothing else on the remediation changes: the remediation script, the run-as account, the 64-bit setting, the assignments, and the schedule stay as they are. Add `-WhatIf` to see what it would do without changing anything. Keep the backup file as safe as the script itself, because a configured script holds your settings.

The modular script, `Intune_Windows_Inventory_Modular.ps1`, is under the file picker's limit and doesn't need this step.

### Optional Vendor Configuration

For warranty collection, set the appropriate vendor credentials in the script:

```powershell
$WarrantyDellClientID = "<your Dell API client ID>"
$WarrantyDellClientSecret = "<your Dell API secret>"
$WarrantyLenovoClientID = "<your Lenovo API key>"
```

## Output

Data is posted to custom tables in Log Analytics:

- `PowerStacksDeviceInventory`
- `PowerStacksAppInventory`
- `PowerStacksDriverInventory`

Payloads are compressed, encoded, and split into safe chunks to meet Azure ingestion limits.

The script prints one line, the upload summary, with each table's result and payload size. Intune shows it in the detection output column. Everything else goes to the script log in `C:\Windows\Logs`.

## App Usage

App Usage (software metering) records which installed apps people actually use, from the Windows System Resource Usage Monitor (SRUM), and adds that to the App Inventory data in `PowerStacksAppInventory_CL`. It's off by default. The [App Usage guide](https://powerstacks.com/docs/bi-for-intune/installation/custom-inventory/app-usage/) on the PowerStacks documentation site covers it in full: what it reports, every field and status token, and the mapping rules.

- **Two scripts:** the built-in script has all of the App Usage code. The modular script has none of it and loads the signed `PowerStacks.Intune.AppUsage` module from the device instead. If you don't plan to collect App Usage, use the modular script: it's much smaller, and with `$CollectAppMetering = $false` it needs no module. See [Choose Your Script](#choose-your-script) and [The App Usage Module](https://powerstacks.com/docs/bi-for-intune/installation/custom-inventory/app-usage/#the-app-usage-module).
- **Turn it on:** set `$CollectAppMetering = $true` in the script, after these steps, in order:
  1. Install BI for Intune version 71 or later. No version combines the rows of a very large device yet. See [How the Data Is Sent](https://powerstacks.com/docs/bi-for-intune/installation/custom-inventory/app-usage/#how-the-data-is-sent).
  1. Add the App Usage columns to the `PowerStacksAppInventory_CL` table and its data collection rule with `Update-PowerStacksAppInventorySchema.ps1` from the `postdeploy` folder of [EnhancedInventoryDeploy](https://github.com/powerstacks-corp/EnhancedInventoryDeploy). [Add the App Usage columns to an existing deployment](https://github.com/powerstacks-corp/EnhancedInventoryDeploy/blob/main/README.md#add-the-app-usage-columns-to-an-existing-deployment) has the steps, the backup, and the rollback.
  1. Wait the full 30 minutes after the data collection rule changes. Until the change reaches the whole service, uploads still succeed, but rows can lose the new columns without any error.
  1. Deploy a script from the release (see [Usage](#usage)). With the modular script, also decide how the `PowerStacks.Intune.AppUsage` module gets on the devices.
- **The module, with the modular script:** as released, the modular script downloads nothing. There are three ways to get the module on devices. See [Install the Module on Devices](https://powerstacks.com/docs/bi-for-intune/installation/custom-inventory/app-usage/#install-the-module-on-devices).
  - **The script installs it:** set `$AppUsageInstallModule = $true`, and `$AppUsageKeepModuleLatest = $true` to have the script install newer versions too (it looks at most once every 24 hours). Devices then contact the PowerShell Gallery.
  - **You install it:** deploy the three install lines with Intune, as a platform script or a Win32 app.
  - **You host it:** put the module package (`.nupkg`) at an HTTPS address of yours, and set `$AppUsageCustomerHostedModule = $true` and `$AppUsageHostedModuleUrl`. The script then never contacts the PowerShell Gallery.

  Every downloaded copy must pass the same signature check as a module you install yourself, before it goes in the modules folder. A failed download never stops the inventory: the status reports `ModuleUnavailable:InstallFailed` or `ModuleUpdateFailed`, and the script tries again after 4 hours.
- **Supported devices:** Windows 11 25H2 (build 26200) or later, in 64-bit Windows PowerShell 5.1 as SYSTEM. On other devices App Usage skips and reports why (for example `UnsupportedOS`); the inventory runs as before.
- **Application control:** App Usage can't run in Constrained Language Mode, and neither can the inventory script: in that mode it writes no log and uploads nothing, whether App Usage is on or off, and nothing about App Usage is logged. On devices that enforce App Control for Business (WDAC) script rules, your policy must allow the script, for example because you signed it, so it runs in Full Language mode. See [Application Control](https://powerstacks.com/docs/bi-for-intune/installation/custom-inventory/app-usage/#application-control).
- **Privacy:** usage reporting is activity monitoring, and some organizations need approval first, for example from a works council. Everyone with access to the BI for Intune app sees all of its data, because template apps don't support row-level security. App Usage sends no user names or SIDs as fields, and its user fields are counts. But `RunPath`, and `ExeInfo` for some executables, can include a profile folder path such as `C:\Users\<profile folder>\...`, which often contains the user's name, so treat them as data that can identify a user in your reports. See [Privacy](https://powerstacks.com/docs/bi-for-intune/installation/custom-inventory/app-usage/#privacy).
- **Store apps:** Store and MSIX app usage follows `$CollectUWPInventory`, which is off by default. It's collected only when Store app inventory is.
- **Expanded inventory:** with App Usage on, the App Inventory lists the installed apps of every profile on the device, including users who aren't signed in, still one entry per app name with the newest version. If that read fails on a run, the run uses the earlier read.
- **Mapping rules:** PowerStacks rules are built into the script and the module. Your own rules go in a separate `customer-mappings.json` that you deliver to devices yourself; your rules always win. Check the file with `Test-AppUsageMappings.ps1` before you deploy it, and use `CustomerMappingsHash_s` to see which devices have it. See [Mapping Rules](https://powerstacks.com/docs/bi-for-intune/installation/custom-inventory/app-usage/#mapping-rules).
- **Status:** each run reports `AppUsageCollectionStatus_s`: `OK`, or tokens such as `SrumReadFailed:EsentMissing; ProfileUnread:1`. The full list, with what each one means, is in [Collection Status](https://powerstacks.com/docs/bi-for-intune/installation/custom-inventory/app-usage/#collection-status).
- **On the device:** the usage history is in `C:\Windows\AppUsage_<Serial>.json`, unsent rows wait in `C:\Windows\AppUsage_<Serial>_outbox\`, and the work folder is `C:\Windows\PowerStacksAppUsage`. Only SYSTEM and administrators can open them. If the work folder isn't a folder that only SYSTEM and administrators control (owned by SYSTEM or Administrators, with protected permissions that list only SYSTEM and Administrators), including a folder an administrator made by hand, App Usage reports `SrumReadFailed:WorkDirUntrusted` and skips on every run until an administrator deletes `C:\Windows\PowerStacksAppUsage`. The next run creates it again.
- **Locks:** App Usage and its unsent rows each use a lock, `Global\PowerStacksAppUsage` and `Global\PowerStacksAppUsageOutbox`. Any process on the device can hold one. A run that couldn't get a lock within 60 seconds (or couldn't open it) reports `AppUsageBusy` or `OutboxSkipped`.
- **No effect on the inventory:** no App Usage problem stops or changes the inventory, its exit code, or the one-line summary, apart from the App Inventory part reporting `OK` only when every row of the run was sent. With App Usage off, the script sends the same data as version 19, minus the empty entries version 19 made from its own log lines: one App Inventory entry with a blank name and the `Win32` type, and several driver inventory entries with every field blank.

## Requirements

- PowerShell 5.1 or later
- App Usage only: Windows 11 25H2 (build 26200) or later
- Azure Log Analytics Workspace
- API access for vendor warranty data (optional)
- Execution context with network access (SYSTEM context in Intune is supported)

## License

The scripts are licensed under the [PolyForm Noncommercial License 1.0.0](LICENSE).

Portions come from [IntuneEnhancedInventory](https://github.com/MSEndpointMgr/IntuneEnhancedInventory) by MSEndpointMgr, which uses the MIT License. See [NOTICE](NOTICE).

This script is provided as-is without warranty. Test thoroughly before deploying in production.

---

This script is maintained by the PowerStacks team and intended for integration with [BI for Intune](https://powerstacks.com/bi-for-intune/), a reporting solution built for Microsoft Intune environments.
