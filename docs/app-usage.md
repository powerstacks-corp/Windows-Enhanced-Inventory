# App Usage

App Usage (software metering) records which installed apps people actually use, from the Windows System Resource Usage Monitor (SRUM). If you used software metering in Configuration Manager (SCCM), this is the same idea for Intune-managed devices. It's off by default. To turn it on, set `$CollectAppMetering = $true` in the inventory script.

## Choose Your Script

A release has two inventory scripts. They collect the same inventory, have the same inventory settings, and report the same App Usage data.

**If you don't plan to collect App Usage, use the modular script, `Intune_Windows_Inventory_Modular.ps1`.** It leaves the App Usage collection code out, so it's less than half the size of the built-in script, and you upload it in the Intune admin center like any other remediation script. Leave `$CollectAppMetering = $false`. The script then needs nothing else on the device, downloads nothing, and collects the same inventory as before.

| Script | Size | App Usage code | How you upload it |
|---|---|---|---|
| `Intune_Windows_Inventory_Modular.ps1` (the modular script) | About 190 KB | Not in the script. When App Usage is on, the script loads the signed `PowerStacks.Intune.AppUsage` module from the device. See [The App Usage Module](#the-app-usage-module). | In the Intune admin center. |
| `Intune_Windows_Inventory.ps1` (the built-in script) | About 455 KB | All of it is in the script. There's nothing else to install on devices. | Through Microsoft Graph, with `Set-IntuneRemediationDetectionScript.ps1`, because it's over the 200,000-byte limit of the admin center's file picker. The repository's README has the steps. |

Which one to use:

- **No App Usage:** the modular script, with `$CollectAppMetering = $false`.
- **App Usage, and nothing else to install on devices:** the built-in script.
- **App Usage, with the small script:** the modular script, and the module on your devices. The script can install the module, or you can.

Both scripts keep the same usage history on the device (see [Usage History on the Device](#usage-history-on-the-device)), so you can move from one to the other later without losing it.

## Turn On App Usage

App Usage runs only where it's supported. On any other device, the inventory runs as before, and App Usage reports why it skipped in `AppUsageCollectionStatus_s`.

- **Windows:** Windows 11 25H2 (build 26200) or later. Windows 10 and earlier Windows 11 releases report `UnsupportedOS`.
- **PowerShell:** 64-bit Windows PowerShell 5.1, running as SYSTEM, the way Intune runs the script, in Full Language mode. App Usage can't run in Constrained Language Mode. See [Application Control](#application-control).

Before you turn it on:

1. Install the BI for Intune release that reads split runs. With App Usage on, a large device can send its App Inventory data as several rows (see [How the Data Is Sent](#how-the-data-is-sent)), and earlier releases don't read those rows.
1. Add the App Usage columns to the `PowerStacksAppInventory_CL` table and its data collection rule. Run `Update-PowerStacksAppInventorySchema.ps1` from the `postdeploy` folder of [EnhancedInventoryDeploy](https://github.com/powerstacks-corp/EnhancedInventoryDeploy). Until it reaches the main branch, the updater is on the repository's release branch, `release/app-usage-v1`. [Add the App Usage columns to an existing deployment](https://github.com/powerstacks-corp/EnhancedInventoryDeploy/blob/release/app-usage-v1/README.md#add-the-app-usage-columns-to-an-existing-deployment) has the steps, including the backup it saves and how to roll back. A deployment made from a version of EnhancedInventoryDeploy that includes App Usage already has the columns.
1. Wait the full 30 minutes after the data collection rule changes. A change reaches the service's ingestion points unevenly. Until it reaches them all, uploads still succeed, but a row can lose its new columns without any error, and a test row that keeps them doesn't prove that every upload will. Reports ignore a row that lost its run columns, and the rest of its run.
1. Get the release build of the script you chose. See [Deploy the Release Build](#deploy-the-release-build).
1. With the modular script only, decide how the `PowerStacks.Intune.AppUsage` module gets on the devices: the script installs it, you install it, or you host it yourself. See [Install the Module on Devices](#install-the-module-on-devices).

Then set `$CollectAppMetering = $true` in the release build of the script, and deploy it as before. Start with a few devices, and then the rest.

These settings, at the top of the script, control App Usage:

| Setting | Default | What it does |
|---|---|---|
| `$CollectAppMetering` | `$false` | Turns App Usage on. |
| `$CollectUWPInventory` | `$false` | The existing Store app inventory setting. Store and MSIX apps are discovered, and their usage collected, only when it's `$true`, so their inventory and usage are on or off together. |
| `$MinFocusSecondsForUse` | `1` | How many seconds of focus or input count as use. |
| `$AppUsageCustomerMappingsPath` | `C:\ProgramData\PowerStacks\AppUsage\customer-mappings.json` | Where the script looks for your mapping rules. |
| `$AppUsageInstallModule` | `$false` | The modular script only: the script installs the module when it isn't on the device. See [Install the Module on Devices](#install-the-module-on-devices). |
| `$AppUsageKeepModuleLatest` | `$false` | The modular script only: the script looks for a newer module, at most once every 24 hours, and installs it. |
| `$AppUsageCustomerHostedModule` | `$false` | The modular script only: the script gets the module from your own location, and never from the PowerShell Gallery. If the value isn't `$true` or `$false`, the script downloads nothing until you fix it. See [Host the Module Yourself](#host-the-module-yourself). |
| `$AppUsageHostedModuleUrl` | Blank | The modular script only: the HTTPS address of the module package you host. |
| `$AppUsageModuleSigner` | The PowerStacks signer ID | The modular script only: who must have signed the module. Leave it as it is unless you sign the module yourself. See [The App Usage Module](#the-app-usage-module). |

The script checks these settings before it uses them. A switch must be a real `$true` or `$false`: PowerShell counts any text as on, so `"False"` in quotation marks would turn a switch on. A setting with a wrong value gets its safe default (off, 1, or blank), the log gets one error line that names the setting and says how to fix it, and the status gets `ConfigInvalid:<setting>`. The value itself is never logged. A wrong `$CollectAppMetering` counts as off, and shows in the log only.

To turn App Usage off, set `$CollectAppMetering = $false`. The next run sends the same data as version 19, minus the empty entries version 19 made from its own log lines: one App Inventory entry with a blank name and the `Win32` type, and several driver inventory entries with every field blank. The usage history stays on the device. If you also roll back the data collection rule, change the script first and the rule only after devices stop sending App Usage rows. The updater's `-RollbackFrom` parameter puts back the rule it saved; see [Roll back](https://github.com/powerstacks-corp/EnhancedInventoryDeploy/blob/release/app-usage-v1/README.md#roll-back).

### Deploy the Release Build

Deploy a script from a release of this repository, `Intune_Windows_Inventory.ps1` or `Intune_Windows_Inventory_Modular.ps1`, not the file in the repository itself. The repository file is the source. It's over the 512 KB size limit Intune puts on a remediation script, and it doesn't have the PowerStacks mapping rules built in, so App Usage would skip and report `MappingsUnavailable:Missing`. PowerStacks makes the release build from it with `Build-InventoryRelease.ps1`, which builds the rules in and removes the comments inside functions. Keep `Test-AppUsageMappings.ps1` and `customer-mappings.example.json` from the same release with it. See [What a Release Contains](#what-a-release-contains).

## The App Usage Module

The modular script doesn't hold the App Usage code. When `$CollectAppMetering = $true`, it loads the code from a PowerShell module on the device, `PowerStacks.Intune.AppUsage`. The built-in script doesn't use the module, and neither script uses it while App Usage is off.

As released, the modular script downloads nothing. It installs or updates the module only when you turn that on.

| | |
|---|---|
| Name | `PowerStacks.Intune.AppUsage` |
| Where it's published | The [PowerShell Gallery](https://www.powershellgallery.com/packages/PowerStacks.Intune.AppUsage) |
| Signed by | PowerStacks Corporation, with Azure Artifact Signing. Every signature has a time stamp. |
| Where the script loads it from | `C:\Program Files\WindowsPowerShell\Modules\PowerStacks.Intune.AppUsage\<version>`, and nowhere else |

### Install the Module on Devices

There are three ways to get the module on devices. As released, the modular script downloads nothing, so choose one before you turn on App Usage.

| Way | What you do | What devices contact |
|---|---|---|
| [The script installs it](#let-the-script-install-the-module) | Set `$AppUsageInstallModule = $true`. Also set `$AppUsageKeepModuleLatest = $true` if you want new module versions without deploying anything. | The PowerShell Gallery |
| [You install it](#install-the-module-yourself) | Deploy three lines with Intune, and again for each new version you want. | The PowerShell Gallery, when your install runs. The inventory script downloads nothing. |
| [You host it](#host-the-module-yourself) | Put the module package at an HTTPS address of yours, and point the script at it. | Your address only |

Whichever way you choose, the script runs the same checks before it loads the module. See [What the Script Checks Before It Loads the Module](#what-the-script-checks-before-it-loads-the-module).

#### Let the Script Install the Module

Two settings at the top of the modular script do this. Both are off as released.

- **`$AppUsageInstallModule = $true`:** when no module version that the script can use is on the device, the script installs one from the PowerShell Gallery. It installs the version the script was built with (`20.1.0` for this release), so every device gets the same version. With `$AppUsageKeepModuleLatest` also on, it installs the newest version the script accepts instead.
- **`$AppUsageKeepModuleLatest = $true`:** at most once every 24 hours, the script asks whether there's a newer version that it accepts, which is a version with the same first number (`20`). If there is one, the script installs it and uses it in the same run. This setting doesn't install a missing module. `$AppUsageInstallModule` does that.

The settings work alone or together:

| `$AppUsageInstallModule` | `$AppUsageKeepModuleLatest` | Result |
|---|---|---|
| `$false` | `$false` | The script downloads nothing. You install the module, and every newer version. |
| `$true` | `$false` | The script installs the version it was built with, once. A device stays on that version until you deploy a newer script or install a newer module yourself. |
| `$false` | `$true` | You install the module the first time. The script keeps it current. |
| `$true` | `$true` | The script installs the newest version and keeps it current. |

What a download does on a device:

1. The download goes to a new folder under `C:\Program Files\PowerStacks\AppUsageModuleStaging`, never straight to the modules folder.
1. The script checks the downloaded files the way it checks a module before it loads one: both files must have a valid signature with a time stamp, made by the signer in `$AppUsageModuleSigner`, and the folder must hold nothing else.
1. Only a copy that passes goes to `C:\Program Files\WindowsPowerShell\Modules\PowerStacks.Intune.AppUsage\<version>`. The script checks it there once more, and removes it if that check fails.
1. The script removes the download folder.

After an update, the script keeps the new version and the one it used before, and removes the versions older than both that have the same first number. A newer version, or a version with another first number, stays on the device, because another script might use it.

The first install on a device also installs the NuGet package provider (version 2.8.5.201 or later) from Microsoft, if the device doesn't have it. The PowerShell Gallery tools in Windows PowerShell 5.1 need it.

A run that downloads takes longer than other runs. The script waits up to 180 seconds for the PowerShell Gallery, or up to 60 seconds for a file you host, and then stops waiting. See [When a Download Fails](#when-a-download-fails).

A new module version reaches a device that keeps the module current without any change from you. PowerStacks signs every version, and the script loads only a version that passes the checks. If you want to decide which version your devices run, and when, leave `$AppUsageKeepModuleLatest` off, or [host the module yourself](#host-the-module-yourself).

#### Install the Module Yourself

With `$AppUsageInstallModule` and `$AppUsageKeepModuleLatest` off, the modular script doesn't download or install the module. Install it for all users, in 64-bit Windows PowerShell 5.1, as an administrator or as SYSTEM:

```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Scope AllUsers -Force | Out-Null
Install-Module -Name PowerStacks.Intune.AppUsage -Repository PSGallery -Scope AllUsers -Force
```

With Intune, deploy those lines as a platform script (**Devices** > **Scripts and remediations** > **Platform scripts**) that runs as SYSTEM in 64-bit PowerShell, or as the install command of a Win32 app. Windows PowerShell 5.1 puts an all-users module in `C:\Program Files\WindowsPowerShell\Modules`, which is where the script looks. Don't install it with PowerShell 7 or for the current user only: those go to other folders, and the script doesn't look there.

To update the module, install the newer version the same way. The script uses the newest version on the device that it accepts, and older versions can stay.

#### Host the Module Yourself

Host the module when devices can't reach the PowerShell Gallery, or when you want to decide which version devices get, and when. The script then downloads the module package from an address of yours, and never contacts the PowerShell Gallery.

1. Get the package. On the module's [PowerShell Gallery page](https://www.powershellgallery.com/packages/PowerStacks.Intune.AppUsage), under **Installation Options**, select **Manual Download**, and then select **Download the raw nupkg file**. The file is named `PowerStacks.Intune.AppUsage.<version>.nupkg`. Don't unpack it or change it.
1. Put the file at an HTTPS address that devices can read without signing in. The script runs as SYSTEM and sends no credentials. For example, use Azure Blob Storage with a read-only shared access signature (SAS) for that one file, or a web server inside your network. The device must trust the server's certificate.
1. In the modular script, set:

   ```powershell
   $AppUsageInstallModule = $true
   $AppUsageCustomerHostedModule = $true
   $AppUsageHostedModuleUrl = 'https://files.contoso.com/appusage/PowerStacks.Intune.AppUsage.nupkg'
   ```

   Also set `$AppUsageKeepModuleLatest = $true` if you want devices to pick up a newer package from the same address.
1. To move devices to a newer version, replace the file at the same address with the newer `.nupkg`. With `$AppUsageKeepModuleLatest = $true`, each device downloads the file at most once every 24 hours, reads its version, and installs it when it's newer than the version on the device. The address doesn't need the version number in it. Without that setting, a device that has a module it can use never downloads again.

What to know about hosting:

- `$AppUsageCustomerHostedModule` only says where a download comes from. `$AppUsageInstallModule` and `$AppUsageKeepModuleLatest` still decide whether the script downloads. With hosting on and both of those off, the script downloads nothing, and the log says so.
- With hosting on, the script never falls back to the PowerShell Gallery. If `$AppUsageHostedModuleUrl` is blank, isn't a full address, or doesn't start with `https://`, nothing is downloaded and the status gets `ConfigInvalid:AppUsageHostedModuleUrl`.
- If `$AppUsageCustomerHostedModule` itself is wrong (for example, `'true'` in quotation marks) or its line is missing, the script can't tell where you want the module to come from. It downloads nothing in that run, from your location or from the PowerShell Gallery, whatever the other settings say. A module that's already on the device is still used, the status gets `ConfigInvalid:AppUsageCustomerHostedModule`, and the log says how to fix the setting.
- The address is never written to the log, and neither is any error text that could repeat it, so a SAS token in the address stays out of `C:\Windows\Logs`. The address is in the script itself, so use a token that can only read that one file.
- The package can be at most 20 MB, and the download gets 60 seconds. The script follows up to 5 redirects. When they end at an address that isn't HTTPS, the script refuses the download and saves nothing from it.
- The script takes only `PowerStacks.Intune.AppUsage.psd1` and `PowerStacks.Intune.AppUsage.psm1` from the top level of the package, and reads the version from the module's manifest, not from the file name.
- The signature check is the same as for any module. A package that PowerStacks published passes with `$AppUsageModuleSigner` as released. If you sign the two module files with your own certificate, put your signed files in place of the two in the package (a `.nupkg` is a ZIP file), and set `$AppUsageModuleSigner` to your certificate's thumbprint. See [The Signer Setting](#the-signer-setting).

#### What Devices Contact

The inventory script contacts nothing for the module unless `$AppUsageInstallModule` or `$AppUsageKeepModuleLatest` is on. Then it contacts these addresses, on TCP port 443:

| Settings | Address | When |
|---|---|---|
| Install or keep latest on, hosting off | The PowerShell Gallery: `www.powershellgallery.com` and `cdn.powershellgallery.com` | When the module isn't on the device (install), and at most once every 24 hours (keep latest) |
| Install or keep latest on, hosting off | `go.microsoft.com` and `cdn.oneget.org`, for the NuGet package provider | Once on a device, and only if the device doesn't have the provider |
| Hosting on | The address in `$AppUsageHostedModuleUrl`, and nothing else | When the module isn't on the device (install), and at most once every 24 hours (keep latest) |

Microsoft keeps the list of PowerShell Gallery addresses current in [Network access to the PowerShell Gallery](https://learn.microsoft.com/powershell/gallery/getting-started#network-access-to-the-powershell-gallery). The PowerShell Gallery requires TLS 1.2 or later, and the script turns on TLS 1.2 for its own download.

#### What the Script Keeps on the Device

Only when `$AppUsageInstallModule` or `$AppUsageKeepModuleLatest` is on:

| Where | What |
|---|---|
| `C:\Program Files\PowerStacks\AppUsageModuleStaging\<random name>` | A download, while the script checks it. Removed at the end of the download. If a run is interrupted, a later download removes the folder it left, once that folder is 30 minutes old. |
| `HKEY_LOCAL_MACHINE\SOFTWARE\PowerStacks\AppUsage` | Two times, in UTC. `ModuleCheckedUtc` is the last time a download, or a look for a newer version, worked. `ModuleFailedUtc` is the last time one failed. |

After a failed download, the script waits 4 hours before it tries again, so a device that can't reach the address doesn't spend every run waiting for it. To have a device try again on its next run, delete the `ModuleFailedUtc` value. To have a device look for a newer version on its next run, delete the `ModuleCheckedUtc` value.

#### When a Download Fails

A failed download never stops the inventory, and never changes the script's exit code.

- **No module on the device can be used, and the install failed.** That's a device with no module, or one whose only versions failed the signature or version check. App Usage doesn't run. The App Inventory is read and sent the way it is when App Usage is off, and the status is `ModuleUnavailable:InstallFailed`. Runs in the next 4 hours report the same status without trying again.
- **A look for a newer version failed.** App Usage runs with the version on the device, and the status gets `ModuleUpdateFailed`, after anything else the run reports. If that version then can't be loaded, App Usage doesn't run, and the status has `ModuleUnavailable:LoadFailed` too.

The script log in `C:\Windows\Logs` says why, in a line that starts with `App Usage:`.

| The log says | What to check |
|---|---|
| `the PowerShell Gallery work didn't finish within 180 seconds, so it was stopped` | The device can't reach the PowerShell Gallery, or reaches it too slowly. Check the addresses under [What Devices Contact](#what-devices-contact), and the proxy settings that the SYSTEM account uses. |
| `the PowerShell Gallery request failed: <error>` | The error comes from the PowerShell Gallery tools in Windows. It usually names an address the device couldn't reach, or a version that isn't in the PowerShell Gallery. |
| `the server that hosts the module package couldn't be reached (<reason>)` | The address, DNS, the firewall, or the server's certificate (`TrustFailure`). |
| `the server that hosts the module package answered <status code>` | `403` or `404` usually means an expired SAS token, a wrong path, or a file that needs sign-in. |
| `the hosted module package is version <version>, which this script doesn't accept` | The package is older than the version the script was built with, or its first number isn't `20`. |
| `the downloaded module, version <version>, didn't pass the signature check` | The files aren't signed by the signer in `$AppUsageModuleSigner`. The line before it names the file and the reason. |
| `the last download failed less than 4 hours ago, so this run doesn't try again` | Nothing new. An earlier run's log has the reason. |
| `customer hosting is on and $AppUsageHostedModuleUrl can't be used, so the module isn't downloaded` | `$AppUsageHostedModuleUrl` is blank or isn't an HTTPS address. Fix the setting. |

### What the Script Checks Before It Loads the Module

On every run with App Usage on, before any module code runs, the modular script checks that:

- The module is in `C:\Program Files\WindowsPowerShell\Modules`, which only administrators and SYSTEM can write, and that neither its folder nor the version folder is a link to somewhere else.
- The version is one this script accepts: its first number is the one the script was built for (`20`), and it's at or above the version the script was built with.
- The version folder holds only the module's two files, `PowerStacks.Intune.AppUsage.psd1` and `PowerStacks.Intune.AppUsage.psm1` (and `PSGetModuleInfo.xml`, the note the PowerShell Gallery tools leave).
- Both files have a valid signature with a time stamp, made by the signer in `$AppUsageModuleSigner`.

A version that fails a check isn't used, the log says why, and the script tries the next lower version. With no version it can use, App Usage doesn't run. The App Inventory is read and sent the way it is when App Usage is off, with the App Usage device columns added so that the status says why: `ModuleUnavailable:NotInstalled`, `ModuleUnavailable:VersionUnsupported`, `ModuleUnavailable:SignatureInvalid`, `ModuleUnavailable:InstallFailed`, or `ModuleUnavailable:LoadFailed`. See [Collection Status](#collection-status).

### The Signer Setting

`$AppUsageModuleSigner`, at the top of the modular script, says who must have signed the module. In a release it's the ID of the PowerStacks signing certificate profile:

```
1.3.6.1.4.1.311.97.759273147.622674762.985930130.612854526
```

Leave it as it is. Azure Artifact Signing gives PowerStacks a new certificate every day, so a certificate thumbprint can't identify PowerStacks; this ID is in every one of those certificates, and in no one else's. To see it on a file, look at the Enhanced Key Usage list of the file's signing certificate:

```powershell
$Signature = Get-AuthenticodeSignature 'C:\Program Files\WindowsPowerShell\Modules\PowerStacks.Intune.AppUsage\20.1.0\PowerStacks.Intune.AppUsage.psm1'
$Signature.Status
$Signature.SignerCertificate.Subject
$Signature.SignerCertificate.EnhancedKeyUsageList
```

The status is `Valid`, the subject starts with `CN=PowerStacks Corporation`, and the list includes the ID above.

Change the setting only if you sign the module with your own certificate. Then set it to that certificate's thumbprint (40 characters, 0 to 9 and A to F). A value that's neither a thumbprint nor the ID of one signing certificate profile is refused: the script reports `ConfigInvalid:AppUsageModuleSigner` and trusts no module.

## Privacy

App Usage records which apps people use on their devices, and for how long. That's activity monitoring, and some organizations need approval first, for example from a works council.

- Everyone with access to the BI for Intune app sees all of its data. BI for Intune is a Power BI template app, and template apps don't support row-level security, so you can't limit who sees which devices' usage. Turning App Usage on or off is the control.
- App Usage sends no user names or SIDs as fields, and its user fields are counts. But `RunPath`, and `ExeInfo` for some executables, is the path the executable ran from. For an app installed in a user's profile, that path includes the profile folder, such as `C:\Users\<profile folder>\...`, which often contains the user's name. Treat `RunPath` and `ExeInfo` as data that can identify a user in your reports.
- Who used what stays in the usage history on each device, which only SYSTEM and administrators can read (see [Usage History on the Device](#usage-history-on-the-device)).
- App Usage writes no user names, SIDs, or profile paths to the script log in `C:\Windows\Logs`, because standard users can read that log.

## Application Control

App Control for Business (formerly WDAC) script rules apply to the whole inventory script, not only App Usage. On a device that enforces them, PowerShell runs any script the policy doesn't allow in Constrained Language Mode.

The inventory script doesn't work in Constrained Language Mode. It writes no log and uploads nothing, whether App Usage is on or off. App Usage can't run in that mode, and nothing about App Usage is logged.

For the inventory script to run in Full Language mode, your application control policy must allow it:

- If your policy doesn't already allow scripts that Intune deploys, sign `Intune_Windows_Inventory.ps1` with a code-signing certificate your policy trusts. The certificate's root must also be in the device's trusted root store.
- Sign the script after you set its settings, and sign it again after any change, because editing the file invalidates the signature.
- Your mapping rules are a separate file, so changing them doesn't mean signing the script again.

For more information, see [Understand App Control script enforcement](https://learn.microsoft.com/windows/security/application-security/application-control/app-control-for-business/design/script-enforcement).

## Usage History on the Device

SRUM keeps only about 30 to 60 days of usage, so the script keeps its own history on each device, in `C:\Windows\AppUsage_<Serial>.json`. `<Serial>` is the device's serial number, with any character that isn't allowed in a file name replaced by `_`. When the device reports no serial number, the computer name is used instead. The file holds each user's usage of each executable build. Each run adds the usage SRUM recorded since the last run. SRUM records the script has already counted add nothing when they're read again, and usage moves into the history once SRUM drops it, so the history outlasts SRUM.

- Only SYSTEM and administrators can read or change the file, because it holds every user's activity on the device. Standard users can't open it.
- The script writes a new copy of the file to disk and then swaps it in, so a run that stops partway, or a power loss, leaves the earlier file in place.
- If the file can't be read, the script never overwrites it. It renames the file to `AppUsage_<Serial>.corrupt-<yyyyMMddHHmmss>.json`, with the time in UTC, starts a new history from what SRUM still holds, and reports `LedgerReset`. The renamed copy can also be read only by SYSTEM and administrators.
- An app update brings a new build of its executable. Once SRUM holds no usage of the old build, the script combines the old build's history into a newer build of the same app for the same user. It combines builds only when both are mapped to the same app, or, for unmapped builds, when the script verified both builds and they have the same company and product names. Executables that only share a file name, such as two `setup.exe` files from different publishers, are never combined.

### The Work Folder

While it runs, App Usage copies the SRUM database, and the registry hives of users who aren't signed in, into a folder for the run under `C:\Windows\PowerStacksAppUsage`, and deletes the copies when it's done. The script creates `C:\Windows\PowerStacksAppUsage` so that only SYSTEM and administrators can open it, because the copies hold every user's activity.

If `C:\Windows\PowerStacksAppUsage` already exists and isn't a folder that only SYSTEM and administrators control, the script never changes, reads, or deletes it, and App Usage skips the run with `SrumReadFailed:WorkDirUntrusted`. That includes a folder an administrator made by hand or with another tool, which gets the permissions of `C:\Windows`. App Usage skips on every run until an administrator deletes the folder. The next run then creates it again.

## Installed Apps and Profiles

App Usage reads the installed apps of every profile on the device, not only the signed-in user's:

- **Profiles:** every profile Windows lists in `ProfileList` (`HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList`), signed in or not. Apps come from signed-in and signed-out users, plus SYSTEM's own per-user installs, which deployment tools often make. Per-user installs under the LocalService and NetworkService accounts aren't listed, because those aren't anyone's profile.
- **Signed-in users:** their apps are read from their loaded registry hive.
- **Signed-out users:** the script copies the user's `NTUSER.DAT` from a shadow copy of the system drive into a folder that only SYSTEM and administrators can open, reads the copy, and deletes it. It never opens a user's live hive file, so a user who signs in during the run isn't affected.
- **Apps:** the uninstall entries (the apps in **Installed apps** or **Programs and Features**) of the device, 64-bit and 32-bit, and of each profile. Store and MSIX apps are included only when `$CollectUWPInventory` is `$true`, the same setting the App Inventory uses. Windows Installer records tell the script which installed app an executable belongs to; they never add an app to the inventory. A per-user installation's records count only for files in that user's profile folder, so one user's installation can't claim a file every user runs.

A profile the script can't read is a coverage gap, never a reason to call an app missing. That's a profile whose folder isn't on the device (for example, a profile container or roaming profile that isn't attached), or a signed-out user whose hive couldn't be copied or loaded. Apps in that profile are never `NotInstalled`, and their usage status stays blank. Unread profiles are counted in the App Usage device columns and the collection status.

### The Expanded App Inventory

When App Usage is on, the App Inventory data lists the installed apps of every profile the script read. A device can report more apps than before, mostly per-user installs of users who aren't signed in. Entries are still combined into one per DisplayName, with the newest version, by the same code as before, and they carry no user. When App Usage is off, the App Inventory is read exactly as before: the device's apps and the signed-in user's apps. If the all-profile read fails on a run, that run's App Inventory falls back to the earlier read.

## What App Usage Reports

App Usage adds usage fields to each app in the App Inventory data (`PowerStacksAppInventory_CL`), and sends a list of the executables it has seen. Both combine every user on the device: their user fields are counts, not names. An executable's path can still include a user's profile folder (see [Privacy](#privacy)). Who used what stays in the history file on the device.

### How Use Is Counted

An executable's run counts as use only when a person used it:

- The account that ran it is a person's account: a Microsoft Entra ID, domain, or local user account. Runs under SYSTEM or a service account never count as use, only as runs.
- The executable had focus or keyboard and mouse input for at least `$MinFocusSecondsForUse` seconds (1 by default).
- A command-line tool (role `CLI`) counts on any run by a person, even with no focus, because the focus goes to the terminal window. Its last-used date is the end of that run.
- An executable whose mapping rule sets `backgroundUse` counts on any run by a person, even with no focus, as OneDrive does: it works in the background. Runs under SYSTEM or a service account still don't count.

Known limitation: an executable that an earlier run mapped by another PowerStacks rule keeps that saved target, without `backgroundUse`, while the script can't verify the build that runs. Its runs with no focus read `RanNotUsed`, never `NotUsed`, until the next run that verifies the build.

A run with no focus or input, such as a background process, counts as a run, not as use. Use is worked out again from the history on every run, so a new rule, or a role that changes, applies to past usage too.

### Usage Fields on Each Installed App

The App Inventory data keeps one entry for each DisplayName, with the newest version, as before. App Usage adds these fields to each entry, combined across every user on the device:

| Field | Meaning |
|---|---|
| `AppLastUsedDate` | The latest use by any user, in UTC, formatted `yyyy-MM-ddTHH:mm:ss.fffffffZ`. Blank when nobody used it. |
| `AppUsageStatus` | Whether the app is used. See [Usage Status](#usage-status). |
| `AppLastRanDate` | The latest run of any kind, by any account, including background runs. Same format. |
| `AppInFocusSeconds` | Total focus time under people's accounts, in whole seconds. Focus under SYSTEM or a service account isn't counted. |
| `AppUsersWithUse` | How many users used the app. A count, not names. |
| `AppMappedExeCount` | How many of the app's executables App Usage has seen. |
| `AppRunsAsService` | `true` when one of the app's executables is the program of a Windows service, or has the `Service` role. Don't treat these apps as unused only because nobody focused them. |

When App Usage is off, or fails on a run, these fields are blank. An executable that an ignore rule matches doesn't count toward any of them.

### Usage Status

`AppUsageStatus` is one of these values. When more than one applies, the first in the table wins.

| Value | Meaning |
|---|---|
| `Used` | Someone used one of the app's executables since the device's watching-since date, the earliest usage App Usage has for the device. |
| `RanNotUsed` | One of the app's executables ran since then, but nobody used it: for example, it ran only in the background or only under SYSTEM. Not a reclamation candidate on its own. |
| `Ambiguous` | Nothing is credited to the app, but an executable that might be the app's ran: one that could belong to it or to another app (see [When a Rule Matches Several Installed Apps](#when-a-rule-matches-several-installed-apps)), an unmapped executable with the name of one of the app's known executables, for example a build the script couldn't verify, an unmapped executable that someone used (not only a background or SYSTEM run) from inside the app's install folder, its `InstallLocation`, or an unmapped executable someone used whose publisher is the app's publisher and whose product name or description shares a distinctive word with the app's name, such as a renamed copy of the app's executable. A Store or MSIX app's known executables are the ones in its package, so an unmapped executable outside the package that only shares a file name with one of them, such as `msedgewebview2.exe`, doesn't make the app `Ambiguous`. A shared folder never counts as an app's install folder: a drive root, `Program Files`, `Program Files (x86)`, their `Common Files`, `WindowsApps`, `Autodesk`, `Dell`, and `Adobe` folders, `ProgramData`, `Windows` and any folder in it, `Users`, a user profile folder such as `Users\Public`, and a user's `AppData`, `AppData\Local`, `AppData\Local\Programs`, `AppData\Roaming`, and `AppData\LocalLow` folders. An executable mapped to an app that isn't installed counts as unmapped here. Not a reclamation candidate. |
| `Component` | A rule marks the app as a component, such as a runtime, a driver, or part of a larger product, with nothing of its own to run. Not a reclamation candidate. Of the `Ambiguous` cases, only an executable that could belong to it or to another app (`CandidateTargets`) comes first. The others, such as an unmapped executable with one of its known executables' names, don't apply to a component. |
| `NotUsed` | App Usage knows the app's executables, and none of them ran since the watching-since date, whether mapped to the app or not. The only value that marks a reclamation candidate. |
| `NoExeMapped` | App Usage knows no executable for the app (none is mapped to it), so it can't measure its use. |
| Blank | App Usage didn't run or failed on this run, the watching-since date isn't known yet, or the script couldn't read every place the app is installed (the device's apps, or a user's apps). Blank never means `NotUsed`. |

App Usage knows an app's executables when Windows Installer lists them as part of the app, when an identity rule whose target matches the app names them in `when.exeName` (a pattern such as `contoso*.exe` covers every name it matches), or when it has seen one of them run and mapped it to the app. An executable that an ignore rule matches isn't one of the app's known executables, so an app whose only known executable is ignored is `NoExeMapped`. An executable mapped to a different app doesn't count as a run of this one.

Known limitation: the check for a renamed executable compares only words that aren't the publisher's, so it never applies when the app's name or the executable's product name is only the vendor's name, for example `Contoso` from Contoso Ltd.

### Executable Usage

App Usage also sends one entry for each executable build it has seen and each app the build is mapped to, with every user combined. Every executable is listed: mapped or unmapped, installed or not, and the ones ignore rules match.

| Field | Meaning |
|---|---|
| `ExeInfo` | The executable build, as SRUM records it. For a Store or MSIX app, the package, app, and executable. For some executables it's the path the executable ran from, which can include a user's profile folder. |
| `ExeName` | The file name, in lowercase, for Store and MSIX apps too. Blank only when SRUM records a bare package name. |
| `RunPath` | The path the build ran from, when the script found it and confirmed it's the same build. For an app installed in a user's profile, the path includes the profile folder, which often contains the user's name. |
| `LocationClass` | The kind of folder it ran from: `Windows`, `ProgramFiles`, `UserProfile`, `Temp`, `Download`, `ManagementCache`, or `Other`. |
| `FileDescription`, `FileProductName`, `FileCompanyName`, `FileVersion`, `ProductVersion` | The build's file details. Only when the script verified the build (`FactsVerified` is `true`); blank otherwise. |
| `FactsVerified` | `true` when the file on disk is the build that ran. A file outside the Windows and Program Files folders counts only when SYSTEM, Administrators, TrustedInstaller, or the user who ran it owns the file, so one user can't plant a file that gives another user's executable its details. |
| `EvidenceCompanyName`, `EvidenceProductName`, `EvidenceSource` | For a build the script couldn't verify: the company and product names of the file now at the same path, with `EvidenceSource` set to `CurrentFileAtPath`. They can map the executable to an app, but they aren't the build's own details. Blank for a verified build, and blank when the file is outside the Windows and Program Files folders and its owner isn't one of those listed for `FactsVerified`. |
| `Subsystem` | Whether it's a console (command-line) or graphical program, when the script could tell. |
| `Role` | The kind of executable it is. See [Role](#role). |
| `ClassificationRuleId` | The ID of the ignore rule that matched it, or else of the classification rule that set its role. Blank when neither did. |
| `ResolvedAppName` | The DisplayName of the installed app it's mapped to, or of the app it was last mapped to when that app is no longer installed. |
| `TargetPattern`, `Publisher` | The name and publisher patterns of the target it's mapped to. |
| `ProductCode` | The target app's Windows Installer product code, or its package family for a Store or MSIX app. |
| `MappingSection` | `Customer` (one of your rules), `PowerStacks`, `Retained` (a target saved from an earlier run), or `None` (unmapped). |
| `MappingRuleId` | The ID of the rule that mapped it. Blank when it's unmapped. |
| `InstallStatus` | Whether the target app is installed. See [Install Status](#install-status). With several users, it's `Installed` when the app is installed for any of them, else `Unknown` when any of them is unknown, else `NotInstalled`. |
| `FirstSeen` | The first time App Usage saw the build run, in UTC. |
| `LastUsedTime` | The latest use by any user, in UTC. |
| `LastRanTime` | The latest run of any kind, in UTC. |
| `InFocusSeconds` | Total focus time under people's accounts, in whole seconds. Focus under SYSTEM or a service account isn't counted. |
| `UsersWithUse` | How many users used it. A count, not names. |
| `RanAsSystemOnly` | `true` when it ran, and every run was under SYSTEM or a service account. |
| `CandidateTargets` | Only for an executable left unmapped with two or more candidate apps: the DisplayNames of those apps. Absent otherwise. |

### How the Data Is Sent

When App Usage is on, every run gets a run ID, and every App Inventory row it sends carries three more columns:

| Column | Meaning |
|---|---|
| `RunId_g` | A GUID, one per run. Every row of the run has the same one. |
| `RowIndex_d` | This row's position in the run, from 1. |
| `RowCount_d` | How many rows the run sent. |

The installed apps (`InstalledApps1_s` to `InstalledApps10_s`) and the executable list (`ExeUsage1_s` to `ExeUsage10_s`) are each compressed and cut into pieces of 64,512 characters (31,744 with the classic Data Collector API), the way the App Inventory has always cut the installed apps.

- **One row when it fits.** When the whole row is at most 943,718 bytes, the script's upload limit, which is just under the 1 MB the Logs Ingestion API accepts in one call, and each list fits in 10 pieces, the run sends one row, with `RowIndex_d` and `RowCount_d` both `1`. That's nearly every device.
- **A split run when it doesn't.** A large device, such as a shared PC or a multi-session host, sends its run as several rows of the same table, each in its own call. Row 1 has every column the App Inventory sends, the App Usage device columns, and as many pieces as fit. Rows 2 and on have only `ComputerName_s`, `ManagedDeviceID_g`, the three run columns, and the remaining pieces. Pieces fill in order, installed apps first, then executables, and each row numbers its pieces from 1, up to 10 for each list.
- **Row 1 complete, sent last.** Row 1 always has the complete list of installed apps, and only the executable list spills into later rows, unless the installed apps alone don't fit in one row. A split run sends row 1 last, so a report that takes each device's newest row normally still gets the complete app list. Rows 2 and on are sent first, in order, then row 1. When row 1 fails to send, a later row of the run is the newest until the outbox sends row 1, so reports still use each device's latest complete run.

To rebuild a list, take its pieces from every row of the run, ordered by `RowIndex_d` and then by column number, join them, and decode them as before. A run is complete when all `RowCount_d` rows with its `RunId_g` are present. Reports use each device's latest complete run and never show part of a run. Rows 2 and on aren't devices, so a query that takes each device's latest row has to take its latest complete run instead.

Turning App Usage on requires the BI for Intune release that reads split runs. When App Usage is off, the script sends the same App Inventory row as version 19, with no run columns, minus one empty entry: version 19 added an entry with a blank name and the `Win32` type, made from its own log lines. Version 20 also no longer sends the driver inventory entries with every field blank that version 19 made the same way.

### Rows That Fail to Send

This run's rows get the script's usual upload retries. A row that still fails is saved on the device, in `C:\Windows\AppUsage_<Serial>_outbox\`, next to the usage history and with the same `<Serial>`, as `<RunId>-<RowIndex>.json`. The next run sends it first, unchanged.

- Only SYSTEM and administrators can open the folder and its files, because the rows hold usage data. If something else is at that path, such as a link, a folder owned by another account, or a folder other users can open, the script never reads, sends, or deletes anything there, and saves nothing to it. To fix that, delete the folder as an administrator; the next run that needs it creates it again.
- Each run sends the saved rows first, oldest run first, and then its own rows, so the rows arrive in run order. The saved rows of a run are sent with row 1 last, as they are when a run sends its own rows: rows 2 and on in order, then row 1.
- Saved rows get one attempt each, with no retries or waits, so sending them never holds up the run for long. The first saved row that fails stops the sending of saved rows: it and the rest wait for the next run. A saved row that can't be read stops it the same way. A saved row that isn't a valid row is deleted without being sent, and the rest wait for the next run.
- This run's own rows then get the script's usual retries, one round in total. Once a row still fails after its retries, every row left, row 1 included, waits in the folder for the next run. A network or service outage costs one round of retries, not one for each row.
- The folder keeps the rows of the 5 most recent runs. Once every row of a newer run is sent, the saved rows of older runs are deleted, because the newer run replaces them.
- While rows wait, row 1's `AppUsageCollectionStatus_s` includes `PendingRows`. The status is set after the saved rows are sent, so a run that empties the folder doesn't report it.
- The ingestion service can reject a row itself, with HTTP 400 (bad request) or 413 (too large), and a resend of the same row can't succeed. A saved row rejected that way is deleted, and the run goes on to the next saved row. A new row rejected that way is saved like any other, so the next run tries it once more.
- No other failure deletes a row. That includes 401 and 403, for example from an expired client secret or a missing role on the data collection rule, a throttled or timed-out request, a server error, and a failed token request. The row waits for the next run.
- A saved row that was sent but can't be deleted is renamed to `<RunId>-<RowIndex>.json.sent`, so it's never sent again, and a later run deletes it.
- Two inventory runs never use the folder at the same time. They take turns with a lock, `Global\PowerStacksAppUsageOutbox`. A run that waits 60 seconds and still can't get the lock sends its own rows without the folder and reports `OutboxSkipped`; any of its rows that fail may be lost. Usually another inventory run holds the lock, but any process on the device can hold it.
- When App Usage is off, the folder stays on the device and its rows aren't sent.

## Device Columns

Row 1 of every run with App Usage on carries these columns, next to the App Inventory columns:

| Column | Meaning |
|---|---|
| `AppUsageEnabled_b` | `true`: App Usage was on for this run. |
| `WatchingSince_t` | The earliest usage App Usage has for the device, in UTC. Blank until the device has some. |
| `AppUsageScriptVersion_s` | The version of the App Usage code that ran, for example `20.1.0`. With the modular script, that's the version of the module. Earlier builds of version 20 reported `20`. |
| `MappingsVersion_s` | The version of the PowerStacks mapping rules built into the script. Blank when App Usage skipped before it loaded them. |
| `CustomerMappingsHash_s` | The SHA-256 of the customer mapping file the run used. Blank when there's no file or it's invalid. |
| `UnmatchedExeCount_d` | How many executables are unmapped. Executables that ignore rules match aren't counted. |
| `ProfilesFound_d`, `ProfilesRead_d` | How many profiles Windows lists, and how many the script read. The difference is the coverage gap. |
| `AppUsageCollectionStatus_s` | `OK`, or what went wrong. See [Collection Status](#collection-status). |

## Collection Status

`AppUsageCollectionStatus_s` is `OK` when there's nothing to report. Otherwise it lists problems as tokens in the form `Token` or `Token:detail`, separated by `; `, for example `SrumReadFailed:EsentMissing; ProfileUnread:1`. No App Usage problem stops or changes the inventory: when App Usage skips or fails, the App Inventory data is still sent, with its usage fields blank.

| Token | Meaning |
|---|---|
| `OK` | Nothing to report. |
| `UnsupportedOS` | Windows is older than Windows 11 25H2 (build 26200). App Usage skipped. |
| `LanguageMode:<mode>; skipped` | PowerShell isn't in Full Language mode, so App Usage skipped. You won't see this token for Constrained Language Mode: in that mode the inventory script writes no log and uploads nothing. See [Application Control](#application-control). |
| `AppUsageFailed:OsBuild` | The Windows build number couldn't be read. App Usage skipped. |
| `AppUsageFailed:Serial` | The serial number couldn't be read, so the usage history can't be named. App Usage skipped. A device with no serial number uses its computer name instead and isn't affected. |
| `ConfigInvalid:<setting>` | That setting at the top of the script has a wrong value, so the script used its safe default. There's one token for each wrong setting, and the log says what's wrong and how to fix it. `ConfigInvalid:AppUsageModuleSigner` also means the modular script trusts no module. |
| `ModuleUnavailable:NotInstalled` | The modular script only. The `PowerStacks.Intune.AppUsage` module isn't in `C:\Program Files\WindowsPowerShell\Modules`. App Usage didn't run, and the App Inventory was read and sent the way it is when App Usage is off. See [Install the Module on Devices](#install-the-module-on-devices). |
| `ModuleUnavailable:VersionUnsupported` | The modular script only. The module is there, but only in versions this script doesn't accept. Install a version at or above the one the script was built with. |
| `ModuleUnavailable:SignatureInvalid` | The modular script only. The module is there, but no version passed the checks: a file isn't signed by the signer in `$AppUsageModuleSigner`, a signature isn't valid or has no time stamp, or the version folder holds something besides the module's files. The log names the reason for each version. |
| `ModuleUnavailable:LoadFailed` | The modular script only. A module version passed the checks and didn't load. The log has the error. |
| `ModuleUnavailable:InstallFailed` | The modular script only, with `$AppUsageInstallModule = $true`. No module on the device could be used (none is there, or every version there failed the signature or version check), and the script couldn't install one, or an install failed less than 4 hours ago and the script is waiting before it tries again. App Usage didn't run, and the App Inventory was read and sent the way it is when App Usage is off. See [When a Download Fails](#when-a-download-fails). |
| `ModuleUpdateFailed` | The modular script only, with `$AppUsageKeepModuleLatest = $true`. The script couldn't look for a newer module, or couldn't install the one it found. App Usage runs with the version on the device, so this token comes with the run's own result. If that version couldn't be loaded, it comes with `ModuleUnavailable:LoadFailed`, and App Usage didn't run. See [When a Download Fails](#when-a-download-fails). |
| `MappingsUnavailable:Missing` | The PowerStacks mapping rules aren't in the script, which happens when the script that ran is the repository's source file instead of the release build. App Usage skipped. See [Deploy the Release Build](#deploy-the-release-build). |
| `MappingsUnavailable:Invalid` | The PowerStacks mapping rules in the script didn't load. App Usage skipped. |
| `AppUsageBusy` | App Usage couldn't get its lock, `Global\PowerStacksAppUsage`, within 60 seconds (or couldn't open it), so App Usage skipped this run. Usually that's another inventory run, but any process on the device can hold the lock. If a device reports this on every run, look for a process that holds it. |
| `AppUsageFailed` | An unexpected error. The script log has the details. The usage fields are blank for this run. |
| `ShadowCopyFailed` | No shadow copy of the system drive could be taken. App Usage skipped. |
| `LowDiskSpace` | The drive that holds the work folder had less free space than the copies need: at least 2 GB, and at least three times the size of the SRUM database and the signed-out users' hives. Nothing was copied, and App Usage skipped. |
| `SrumReadFailed:WorkDirUntrusted` | The work folder `C:\Windows\PowerStacksAppUsage` isn't a folder that only SYSTEM and administrators control, so the script left it alone and App Usage skipped. A folder an administrator made counts too. App Usage skips on every run until an administrator deletes the folder; the next run creates it again. See [The Work Folder](#the-work-folder). |
| `SrumReadFailed:<reason>` | The SRUM database couldn't be read this run, so no new usage was added. The history on the device is unchanged. The reason is `CopyFailed`, `EsentMissing`, `NoDatabase`, `LiveDatabase`, `HeaderFailed`, `RepairFailed`, `OpenFailed`, `IdMapFailed`, `NoTimeline`, `TimelineFailed`, `ReadFailed`, or `NoRows` (the read worked but held no usage). |
| `LedgerReset` | The usage history on the device couldn't be read. It was renamed and a new one started. |
| `LedgerWriteFailed` | The usage history couldn't be saved. The earlier file is unchanged, and this run's results were still sent. |
| `DiscoveryFailed` | The all-profile app read was incomplete, so the App Inventory used the earlier read: the device's apps and the signed-in user's apps. |
| `ProfileUnread:<count>` | How many profiles couldn't be read. Their apps are never `NotInstalled`. |
| `HiveUnloadFailed:<count>` | How many copied user hives were still loaded at the end of the run, under `HKEY_USERS\AU_<SID>`. They hold copies, not the users' own hives. The next run that reads that user unloads it first; restarting the device also unloads it. |
| `MsiFileMapFailed` | The Windows Installer component records couldn't be read, so they didn't help map executables to apps. |
| `InvalidCustomerMappings` | The customer mapping file isn't valid, so it was ignored this run. With `:TooLarge`, it's over 1 MB. With `:UnsafePath` or `:ReparsePoint`, its path was refused. |
| `PendingRows` | Rows from an earlier run are still waiting to be sent. See [Rows That Fail to Send](#rows-that-fail-to-send). |
| `OutboxSkipped` | The folder for unsent rows couldn't be used this run: something held its lock for 60 seconds, the folder couldn't be read, or it isn't the protected folder the script creates. This run's rows were still sent, but any that failed may be lost. See [Rows That Fail to Send](#rows-that-fail-to-send). |

A device without a customer mapping file reports `OK`; its blank `CustomerMappingsHash_s` shows that it has none.

## Script Output and Exit Code

App Usage writes nothing to the console. The script's only output is still the one-line upload summary that Intune shows in its output column, for example:

```text
InventoryDate: 11-23 02:10 DeviceInventory: OK 204 : Upload payload size is 12.4Kb  AppInventory: OK 204 : Upload payload size is 41.2Kb (1 row)  DriverInventory: OK 204 : Upload payload size is 30.1Kb
```

With App Usage on, the App Inventory part reports `OK` only when every row of the run was sent, with the total size and the number of rows, and `Fail` otherwise. App Usage adds nothing else to the line. Its result is in `AppUsageCollectionStatus_s` and the script log.

App Usage never changes the script's exit code: a run whose inventory succeeds exits the same way whether App Usage worked or not.

## Mapping Rules

App Usage sees executables, not apps. Mapping rules decide which installed app each executable belongs to, and what kind of executable it is. Rules come from two files:

| File | Owner | Where it lives |
|---|---|---|
| `powerstacks-mappings.json` | PowerStacks | Built into the `Intune_Windows_Inventory.ps1` we publish. Each release replaces it. You don't edit it or deploy it. |
| `customer-mappings.json` | You | Optional. You put it on devices yourself, at the path in `$AppUsageCustomerMappingsPath`. |

PowerStacks never reads, writes, or ships a file named `customer-mappings.json`, so a PowerStacks update can't change or break your rules. The script only reads your file. It parses the file as JSON data and never runs anything in it.

Because your rules aren't in the script, changing them doesn't change the script. If you sign the script, you don't need to sign it again after a rule change.

### How Rules Are Applied

Your rules always win. For each executable, the script tries, in this order:

1. Your identity rules.
1. A target that one of your rules matched on an earlier run, if that rule still exists.
1. PowerStacks identity rules.
1. A target that a PowerStacks rule matched on an earlier run, if that rule still exists.
1. Otherwise, the executable is reported as unmapped.

Within each file, the first rule that matches wins, so put narrower rules before broader ones.

PowerStacks rules map an executable by what owns it before they compare names. In order, they check:

1. The Windows Installer product that owns the file.
1. The Store or MSIX package the executable runs from.
1. The install folder it runs from. When the script verified the build, and it runs from inside an installed app's own install folder (the app's `InstallLocation`), the executable is mapped to that app, whatever its name. For example, `KeePass.exe` in `C:\Program Files\KeePass Password Safe 2\` is mapped to KeePass Password Safe, and a `python.exe` that Inkscape bundles in `C:\Program Files\Inkscape\bin\` is mapped to Inkscape, not to an installed Python. When one app's install folder is inside another's, the outer folder is a vendor folder, not an app's own, and never maps an executable. A [component](#component-rules)'s folder doesn't make a vendor folder. A vendor folder still counts for `Ambiguous` (see [Usage Status](#usage-status)), so an unmapped executable someone used from inside it makes the app `Ambiguous`, never `NotUsed`. When two or more apps have the same install folder, the checks in [When a Rule Matches Several Installed Apps](#when-a-rule-matches-several-installed-apps) decide. If they can't, the next checks still apply. For example, Microsoft 365 Apps, Visio, and Project all have the install folder `C:\Program Files\Microsoft Office`, so Word is mapped to Microsoft 365 Apps by the PowerStacks rule for Word. The executable is reported as unmapped, with those apps in `CandidateTargets`, only when no later check maps it. A later rule whose app isn't installed doesn't count as mapping it. For example, when Office LTSC and Visio LTSC share the folder, the PowerStacks rule for Word finds no Microsoft 365 app, so Word is reported as unmapped and both apps as `Ambiguous` when it runs. An app that a [component rule](#component-rules) marks never counts for this check. A shared folder, such as `C:\Program Files` or a user's `AppData\Local`, never counts as an install folder (see `Ambiguous` in [Usage Status](#usage-status) for the full list), and a build the script couldn't verify is never mapped by its folder.
1. The executable's ProductName or FileDescription and publisher, compared with each installed app's name and publisher.
1. PowerStacks rules for specific executables, such as Word in Microsoft 365 Apps, which apply when none of the checks above maps the executable.

The exception is a PowerStacks rule that sets `backgroundUse`, such as the rule for `OneDrive.exe`. It comes before these checks, so that the executable keeps the flag.

The `Autodesk`, `Dell`, and `Adobe` folders in `Program Files` and `Program Files (x86)` never count as an install folder. PowerStacks ignore rules also cover the Autodesk installer and updater (AdODIS), so their runs never count as use of an Autodesk app.

Known limitation: when an installed app's install folder is a vendor-wide folder that the script doesn't recognize, and the vendor's other apps record no install folder below it, the script takes it for the app's own folder. That app can then read `Used` from the vendor's other executables, for example an updater, and another of the vendor's apps whose entry records no install folder can read `NotUsed` while it's in use. For example, when Zoom Rooms records `C:\Program Files\Zoom` and Zoom Workplace records no install folder, `Zoom.exe` in `C:\Program Files\Zoom\bin` is mapped to Zoom Rooms. If it affects your reports, map the executable with an identity rule in your file.

Classification and ignore rules then run on every executable, mapped or not, again with your rules first. For an executable that one of your identity rules matched, PowerStacks classification and ignore rules are skipped, and only yours apply.

One limit applies to every rule: it has to match. A rule with a version range (`versionMin` or `versionMax`) matches only a build whose file facts the script verified. When the script can't verify the build that ran, a version-range rule doesn't match it, and matching moves on to the next rule.

### When a Rule Matches Several Installed Apps

The rule that wins sets the app's name pattern, and the installed apps that pattern matches are the candidates. Usually there's one, and the executable is mapped to it. When there are several, for example a `Contoso*` target on a device with Contoso Alpha and Contoso Beta installed, the script narrows the list with what it knows about the executable. It applies these checks in order and stops as soon as one app is left:

| Check | Keeps the app whose | Rule ID for a PowerStacks match |
|---|---|---|
| Install path | Install folder holds the executable. When several do, the deepest folder wins. | `ps-resolve-path` |
| Windows Installer | Windows Installer product owns the executable. Verified builds only. | `ps-resolve-msi` |
| Publisher | Publisher equals the executable's publisher, ignoring case, spaces, and suffixes such as Inc. and Corporation. | `ps-resolve-publisher` |
| Product name | Name equals the executable's ProductName or FileDescription, ignoring versions and tags such as (64-bit). | `ps-resolve-product` |
| Version | Version shares its first two parts with the executable's FileVersion or ProductVersion. Verified builds only. | `ps-resolve-version` |
| Architecture | Entry is 32-bit, for an executable under `Program Files (x86)`, or 64-bit, for one under `Program Files`. | `ps-resolve-arch` |
| Install scope | Per-user install belongs to the user who ran the executable from their own profile. | `ps-resolve-scope` |

A target pattern also makes the rule's executable one of the known executables of every installed app the pattern matches. In the `Contoso*` example, Contoso Beta knows the rule's executable too, and when that executable runs and is mapped to Contoso Alpha, it isn't a run of Contoso Beta. So when someone uses an unmapped executable from inside Contoso Beta's install folder, Contoso Beta is reported as `Ambiguous`, not `NotUsed`. An unmapped executable that runs only in the background or under SYSTEM, such as an updater, doesn't count. To measure each app, give each one its own rule with a target that matches only that app, for example `Contoso Alpha*` and `Contoso Beta*`.

A check that has nothing to go on, or that would rule out every app, is skipped. When a check leaves one app, the executable is mapped to it. If the candidates came from one of your rules, your rule's ID is reported, so if you delete the rule, the executable is mapped again from the rules that remain. If they came from PowerStacks rules, the check's ID is reported as the rule ID.

When two or more apps are left after every check, the executable is reported as unmapped, and `CandidateTargets` lists the apps it could belong to. Those apps aren't reported as unused because of it: when the executable runs, an app among them with no use or runs of its own is reported as `Ambiguous`. To settle it yourself, give your rule a narrower `target.displayName`.

#### Microsoft 365 Apps in Two or More Languages

When Microsoft 365 Apps is installed in two or more languages, each language has its own entry in **Installed apps**, for example `Microsoft 365 Apps for enterprise - en-us` and `Microsoft 365 Apps for enterprise - de-de`. The languages share one install folder and the same executables, so no check can tell them apart. When an Office executable runs, the script reports it as unmapped, with the language entries in `CandidateTargets`, and every language entry is reported as `Ambiguous`, never `Used`. If no Office executable ran, the entries are reported as `NotUsed`. This is a known limitation. If it affects your reports, contact PowerStacks support.

### Targets From Earlier Runs

When a rule matches an executable, the script saves the target (the installed app, the rule ID, and whose rule it was) with the executable's usage on the device. The saved target keeps the executable mapped after the evidence for the match is gone, for example after the app is uninstalled, so its usage stays credited to the app and the app can be reported as not installed.

- A saved target is used only while its rule exists. If you delete a rule, the executables it mapped are mapped again from the remaining rules on the next run. The `ps-resolve-` rule IDs always exist.
- A saved target from one of your rules wins over every PowerStacks match.
- Your identity rules replace a saved PowerStacks target, even when the script couldn't verify the build that ran.
- A PowerStacks match replaces a saved PowerStacks target only when the script verified the build. A match on the current file at the same path, for a build the script couldn't verify, doesn't replace it, and the conflict is written to the script's log.

### Install Status

Each executable's usage reports an `InstallStatus` for its target:

| Value | Meaning |
|---|---|
| `Installed` | The target app is installed on the device, either for all users or for the user who ran the executable. An updated app still counts. |
| `NotInstalled` | The script read the device's apps and the user's apps on this run, and the target app isn't there. Also used when the user's profile is no longer on the device. |
| `Unknown` | The target is known, but the script couldn't read the device's apps or the user's apps on this run. |
| `Unmapped` | No rule mapped the executable to an app, and it has no target from an earlier run. |

An executable whose app was uninstalled stays mapped to it, and its usage is still recorded. `NotInstalled` says only that the app isn't installed now. It doesn't say when or why the app was removed.

### Role

Each executable's usage reports a `Role`, the kind of executable it is. The first one that applies, in this order, is the role:

| Role | When |
|---|---|
| `Installer` | It ran from a `Temp`, `Download`, or `ManagementCache` location. This beats every classification rule. |
| The rule's role | A classification rule matched it. The role is `Windows`, `Installer`, `Helper`, `Service`, or `CLI`. |
| `Service` | It's the program of a Windows service on the device. |
| `CLI` | It's a console (command-line) program. |
| `App` | It's mapped to an app, and it's the app's main executable. |
| `Helper` | It's mapped to an app, and it isn't the app's main executable. |
| `Unmapped` | It isn't mapped to an app. |

An executable is the app's main executable when an identity rule matched it, through its `exeName`, or when its path is the file in the app's **DisplayIcon** uninstall value and the script verified the build. Every executable in a Store or MSIX app's package is a main executable, because the package is the app, so a mapped one is `App`. That includes host processes such as `RuntimeBroker.exe` that run in the package. Every executable an identity rule matches is a main executable, so with a pattern such as `contoso*.exe`, add a classification rule with the `Helper` role for the ones that aren't.

An executable that's mapped to an app stays `App` or `Helper` after the app is uninstalled. There's no role for SYSTEM: who ran an executable doesn't change its role.

### File Format

```json
{
  "schemaVersion": 1,
  "customer": {
    "identityRules": [],
    "classificationRules": [],
    "componentRules": []
  }
}
```

- `schemaVersion` is `1`.
- `identityRules` holds rules of type `identity`. They map an executable to an installed app.
- `classificationRules` holds rules of type `classification` and `ignore`. They describe the executable itself.
- `componentRules` holds rules of type `component`. They mark an installed app as a component.
- Every rule has an `id` and a `type`, and can have a `description` for your own notes.

#### Rule IDs

- Your rule IDs start with `c-`, for example `c-timesheets-1`. PowerStacks rule IDs start with `ps-`.
- Each ID is used once in the file. Case doesn't count, so `c-App-1` and `c-app-1` are the same ID.
- IDs use only letters, digits, `.`, `_`, and `-`.
- IDs that start with `ps-resolve-` are reserved.

Rule IDs are reported with each executable's usage, so keep an ID when you edit its rule, and use a new ID for a new rule.

#### Patterns

Text conditions are wildcard patterns, the same as the PowerShell `-like` operator, and they ignore case. `*` matches any characters, `?` matches one character, and `[a-c]` matches one character in a range. They aren't regular expressions. For example, `7-Zip*` matches `7-Zip 24.08 (x64)`. Use patterns for app names that include a version, so a rule keeps working after an update.

#### Identity Rules

| Field | Required | Matches |
|---|---|---|
| `when.exeName` | Yes | The executable's file name, for example `contoso*.exe`. |
| `when.publisher` | Yes | The file's publisher (CompanyName in its file info). Use `""` for an executable with no publisher, which is common for in-house apps. |
| `when.productName` | No | The file's ProductName. |
| `when.fileDescription` | No | The file's FileDescription. |
| `when.versionMin`, `when.versionMax` | No | A version range for the build, for example `8.0` to `8.99`. Each bound compares only as many parts as it has, so `8.99` includes 8.99.1 and `8` includes 8.0.0. The build matches when its FileVersion or its ProductVersion is in the range. Matches verified builds only. |
| `target.displayName` | Yes | The installed app's name in **Installed apps** (its uninstall entry DisplayName). |
| `target.publisher` | Yes | The installed app's publisher. `""` is allowed. |
| `backgroundUse` | No | `true` or `false`. When `true`, any run of the executable by a person counts as use, even with no focus. See [How Use Is Counted](#how-use-is-counted). |

A rule matches only when every condition it has matches. An identity rule still matches when the app isn't installed, so usage of an app that was removed stays credited to it.

A rule with `backgroundUse` has to come before broader rules that match the same executable, because the first matching rule wins.

When the script can't verify the build that ran, it uses the publisher and product name of the file at the same path now, and reports the match as unverified. That can satisfy `exeName`, `publisher`, and `productName`, but never `fileDescription`, `versionMin`, or `versionMax`. When the publisher isn't known at all, no identity rule matches, including one with `"publisher": ""`.

For reference, PowerStacks rules also use the `ownership` type, which maps an executable by what owns it and has no conditions or target. Its `source` is one of these values:

| `source` | Maps the executable to |
|---|---|
| `msi` | The installed product whose Windows Installer record owns the file. Verified builds only. |
| `store` | The installed Store or MSIX package it runs from. |
| `folder` | The installed app whose own install folder holds it. Verified builds only. See [How Rules Are Applied](#how-rules-are-applied). |

You don't need these in your file, because the PowerStacks rules already apply them. The validator accepts them if you use them.

#### Classification Rules

| Field | Required | Value |
|---|---|---|
| `when` | Yes | One or more of `exeName`, `companyName`, `fileDescription`, and `locationClass`. Every condition you give must match. |
| `role` | Yes | `Windows`, `Installer`, `Helper`, `Service`, or `CLI`. |

`locationClass` is where the executable ran from: `Windows`, `ProgramFiles`, `UserProfile`, `Temp`, `Download`, `ManagementCache` (the Intune and Configuration Manager cache folders), or `Other`. A `Temp` or `Downloads` folder counts as `Temp` or `Download` wherever it is, including under the Windows folder or a user profile.

`exeName` and `locationClass` always apply. `companyName` and `fileDescription` match only a build whose file facts the script verified.

#### Ignore Rules

An ignore rule has the same `when` conditions as a classification rule and no `role`. It marks an executable that isn't an app, such as a kiosk shell. The executable's usage is still recorded, but it doesn't make an app count as used, it isn't counted as unmapped, and it isn't one of the app's known executables. An app whose only known executable is ignored is reported as `NoExeMapped`, never `NotUsed`.

The validator rejects any field it doesn't know, so a misspelled condition can't quietly make a rule match more than you meant.

#### Component Rules

A component rule marks an installed app that has nothing of its own to run, such as a runtime, a driver, or part of a larger product. It has a `target` and no conditions:

| Field | Required | Matches |
|---|---|---|
| `target.displayName` | Yes | The installed app's name in **Installed apps** (its uninstall entry DisplayName). |
| `target.publisher` | Yes | The installed app's publisher. `""` matches only an app with no publisher. |

An app that any component rule matches is reported as `Component`, unless it's `Used`, `RanNotUsed`, or `Ambiguous` because an executable that could belong to it or to another app ran (see [When a Rule Matches Several Installed Apps](#when-a-rule-matches-several-installed-apps)), so its activity still shows, and it's never reported as `NotUsed`. PowerStacks rules mark common components, such as the Visual C++ and .NET runtimes, SQL Server and Visual Studio parts, vendor drivers, the Teams, Zoom, and Webex add-ins, and the Microsoft 365 Access Runtime.

A component never owns executables by its install folder, and a rule that matches a component and another app maps the executable to the other app. When a check finds only components, the later checks still apply, and the executable is mapped to the component only when none of them maps it. For example, in a python.org install, Windows Installer records `python.exe` as part of the Python Executables component, and the publisher and product name comparison maps it to Python itself. When a component shares its main app's folder, for example the Python core interpreter beside Python itself, an executable in that folder is mapped to the main app. A match from one of your rules applies before PowerStacks rules even when its app is a component.

You can add components in your file. Known limitation: you can't unmark an app that a PowerStacks rule marks as a component.

Known limitation: an add-in or plug-in whose name matches a mapping rule's target pattern, for example Zoom Outlook Plugin under `Zoom*`, is given that rule's executable, so it can be reported as `NotUsed` while its main app is in use. Mark such an app with a component rule. PowerStacks ships component rules for the Zoom and Webex plug-ins.

### Examples

`customer-mappings.example.json`, published with the script, has these examples ready to copy.

An in-house app whose executable has no publisher:

```json
{
  "id": "c-timesheets-1",
  "type": "identity",
  "when": { "exeName": "contosotimesheets.exe", "publisher": "" },
  "target": { "displayName": "Contoso Timesheets*", "publisher": "Contoso*" }
}
```

An app that PowerStacks rules map to the wrong installed app. Your rule wins:

```json
{
  "id": "c-designer-1",
  "type": "identity",
  "when": { "exeName": "designer.exe", "publisher": "Fabrikam*" },
  "target": { "displayName": "Fabrikam Designer*", "publisher": "Fabrikam*" }
}
```

An installed app with nothing of its own to run:

```json
{
  "id": "c-component-contoso-runtime-1",
  "type": "component",
  "target": { "displayName": "Contoso Runtime*", "publisher": "Contoso*" }
}
```

An executable to ignore:

```json
{
  "id": "c-ignore-kiosk-1",
  "type": "ignore",
  "when": { "exeName": "contosokiosk.exe" }
}
```

### Validate the File

Check the file before you deploy it. `Test-AppUsageMappings.ps1` is published with the script. Keep it in the same folder as the `Intune_Windows_Inventory.ps1` you deploy, and run:

```powershell
.\Test-AppUsageMappings.ps1 -Path .\customer-mappings.json
```

The validator reads the file the same way devices do and uses the validation rules from the inventory script next to it. To use an inventory script in another folder, add `-InventoryScriptPath`. The validator only reads; it never changes your file.

| Exit code | Meaning |
|---|---|
| `0` | The file is valid. The validator prints its SHA-256, the value devices report in `CustomerMappingsHash_s`. |
| `1` | The file is missing, larger than 1 MB, isn't valid JSON, or has rule errors. Each error names its rule ID. |
| `2` | The inventory script wasn't found, or it's an older version without App Usage. |

### Deploy the File to Devices

The script looks for your file at `$AppUsageCustomerMappingsPath`, which defaults to `C:\ProgramData\PowerStacks\AppUsage\customer-mappings.json`. To use another path, change that setting in the script.

- The file has no permission requirement. The script uses any valid file of up to 1 MB at that path, whoever owns it. Anyone who can write the file can change how usage on that device is mapped; `CustomerMappingsHash_s` shows any device whose file differs from the one you deployed.
- The path must be a local drive path, and neither the file nor any folder above it can be a junction, symbolic link, or other reparse point; otherwise the script ignores the file as invalid and reports `InvalidCustomerMappings:UnsafePath` or `InvalidCustomerMappings:ReparsePoint`, so no user can redirect what the SYSTEM account opens.
- Save the file as UTF-8. UTF-16 with a byte order mark, which Windows PowerShell `Out-File` writes, also works.
- Devices use a new file on their next inventory run.

You can deliver the file however you like: an Intune Win32 app, an Intune remediation, Configuration Manager, Group Policy, or a file copy. Two Intune examples follow. In both, replace `<SHA-256>` with the value the validator printed.

#### Intune Win32 App

1. Put `customer-mappings.json` and this `Install-CustomerMappings.ps1` in one folder, and package the folder with the Microsoft Win32 Content Prep Tool.

    ```powershell
    $Folder = 'C:\ProgramData\PowerStacks\AppUsage'
    New-Item -ItemType Directory -Path $Folder -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'customer-mappings.json') -Destination (Join-Path $Folder 'customer-mappings.json') -Force
    exit 0
    ```

1. Create the Win32 app with these settings:
    - **Install command:** `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-CustomerMappings.ps1`
    - **Uninstall command:** `powershell.exe -NoProfile -Command "Remove-Item -LiteralPath 'C:\ProgramData\PowerStacks\AppUsage\customer-mappings.json' -Force"`
    - **Install behavior:** System
    - **Detection rules:** a custom detection script:

        ```powershell
        $Path = 'C:\ProgramData\PowerStacks\AppUsage\customer-mappings.json'
        $Expected = '<SHA-256>'
        if ((Test-Path -LiteralPath $Path) -and (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -eq $Expected) { Write-Output 'Installed' }
        exit 0
        ```

1. When you change the file, update the package and the hash in the detection script.

#### Intune Remediation

The remediation script carries the file as Base64, so it writes exactly the bytes you validated. To get the Base64 text, run:

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes('.\customer-mappings.json'))
```

Detection script:

```powershell
$Path = 'C:\ProgramData\PowerStacks\AppUsage\customer-mappings.json'
$Expected = '<SHA-256>'
if (-not (Test-Path -LiteralPath $Path) -or (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ne $Expected)
{
    Write-Output 'Customer mappings missing or out of date'
    exit 1
}
Write-Output 'Customer mappings current'
exit 0
```

Remediation script:

```powershell
$Folder = 'C:\ProgramData\PowerStacks\AppUsage'
$Bytes = [Convert]::FromBase64String('<Base64 text>')
New-Item -ItemType Directory -Path $Folder -Force | Out-Null
[IO.File]::WriteAllBytes((Join-Path $Folder 'customer-mappings.json'), $Bytes)
exit 0
```

Run both scripts in 64-bit PowerShell, and leave **Run this script using the logged-on credentials** set to **No**. A remediation script has a size limit, so for a large file, use a Win32 app.

### When the File Is Absent or Invalid

A missing or invalid file never stops inventory collection.

- **Absent:** the run uses PowerStacks rules only. Executables that your rules mapped before are mapped again from PowerStacks rules on that run. `CustomerMappingsHash_s` is blank, so a delivery that didn't arrive shows in reports. A missing file isn't a problem on its own, so the run's status stays `OK`.
- **Invalid or larger than 1 MB:** the script ignores the whole file for that run; it never uses part of a file. Executables that already have a target keep it, including targets from your rules, so a typo doesn't move apps back to PowerStacks matches. New executables match on PowerStacks rules until a valid file arrives. The run reports `InvalidCustomerMappings`, and `CustomerMappingsHash_s` is blank.

Usage keeps accumulating either way.

### Check Which Rules Reached Devices

Each run reports the SHA-256 of the customer file it used in `CustomerMappingsHash_s` (blank when the file was absent or invalid), and the PowerStacks rules version in `MappingsVersion_s`. Compare the hash with the one the validator printed, or with `(Get-FileHash .\customer-mappings.json).Hash`. To count devices by the file they use:

```kusto
PowerStacksAppInventory_CL
| where TimeGenerated > ago(2d)
| summarize Devices = dcount(ComputerName_s) by CustomerMappingsHash_s
```

### Updating to a New PowerStacks Release

There's nothing to do for your rules. A new release replaces only the PowerStacks rules built into the script; your file stays where it is, and your rules keep winning.

### What a Release Contains

Each release publishes five files. You deploy one of the two scripts; keep the other files with it.

| File | What it is |
|---|---|
| `Intune_Windows_Inventory.ps1` | The built-in script, with all of the App Usage code and the PowerStacks rules built in. |
| `Intune_Windows_Inventory_Modular.ps1` | The modular script: the same inventory without the App Usage collection code. Use this one if you don't plan to collect App Usage. See [Choose Your Script](#choose-your-script). |
| `Set-IntuneRemediationDetectionScript.ps1` | The helper that uploads the built-in script through Microsoft Graph. The modular script doesn't need it. |
| `Test-AppUsageMappings.ps1` | The validator for your rules file. Keep it in the same folder as the script. |
| `customer-mappings.example.json` | An example rules file. Copy it, name the copy `customer-mappings.json`, and replace the examples with your rules. |

A release never contains a file named `customer-mappings.json`, so it can't replace yours.

The `PowerStacks.Intune.AppUsage` module isn't a release file. It's published to the PowerShell Gallery, and it holds the PowerStacks rules of its own version. See [The App Usage Module](#the-app-usage-module).

The `Intune_Windows_Inventory.ps1` in the repository itself is the source, not the file you deploy: it's over Intune's 512 KB limit and has no PowerStacks rules built in. PowerStacks builds the release file from it with `Build-InventoryRelease.ps1`.

The PowerStacks rules are the Base64 value between the `# BEGIN APPUSAGE MAPPINGS` and `# END APPUSAGE MAPPINGS` lines of the script. Don't edit that block by hand. The script checks the rules on every run; if they don't load or don't validate, App Usage skips the run and reports `MappingsUnavailable:Invalid`. To change how executables are mapped, use your own file.

The published script has fewer comments than the source: the comments inside its functions are removed to keep it under the Intune size limit for remediation scripts. The settings at the top keep all their guidance.
