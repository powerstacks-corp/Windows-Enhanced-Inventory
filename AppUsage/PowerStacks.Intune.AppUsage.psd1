# Module manifest of PowerStacks.Intune.AppUsage (D56). ModuleVersion must equal $script:AUVersion in
# the inventory script's App Usage code; the release build checks it.
@{
    RootModule        = 'PowerStacks.Intune.AppUsage.psm1'
    ModuleVersion     = '20.1.0'
    GUID              = 'd82a37b6-2b95-44a5-a31b-7e606f971b79'
    Author            = 'PowerStacks'
    CompanyName       = 'PowerStacks Corporation'
    Copyright         = 'Copyright (c) 2024-2026 PowerStacks Corporation'
    Description       = 'Software metering for Microsoft Intune. PowerStacks App Usage shows which installed apps are actually used on Intune-managed Windows devices, how recently, and by how many people, the way software metering does in Configuration Manager (SCCM). It reads the usage that Windows already records, so there''s no agent to install. This module is the App Usage part of the PowerStacks Windows inventory script for BI for Intune.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Initialize-AUModule'
        'Invoke-AppUsage'
        'Add-AUAppFields'
        'ConvertTo-AUExeUsageJson'
        'Send-AUInventoryRun'
        'Format-AUInventoryResponse'
        'Test-AUPermanentStatus'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
    PrivateData       = @{
        PSData = @{
            Tags       = @('Intune', 'SoftwareMetering', 'AppUsage', 'ApplicationUsage', 'Metering', 'SRUM', 'Inventory', 'EndpointManagement', 'PowerStacks')
            ProjectUri = 'https://github.com/powerstacks-corp/Windows-Enhanced-Inventory'
            LicenseUri = 'https://github.com/powerstacks-corp/Windows-Enhanced-Inventory/blob/main/LICENSE'
        }
    }
}
