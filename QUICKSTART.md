# Quick Start Guide

Get started with AVD Scaling Exclusion Manager in 5 minutes.

## ⚡ Quick Setup

### 1. Install Required Modules

```powershell
# Install required PowerShell modules
Install-Module Az.Accounts -MinimumVersion 2.10.0 -Scope CurrentUser
Install-Module Az.Resources -MinimumVersion 6.0.0 -Scope CurrentUser
Install-Module Az.DesktopVirtualization -MinimumVersion 4.0.0 -Scope CurrentUser

# Optional but recommended for better performance
Install-Module Az.ResourceGraph -MinimumVersion 0.13.0 -Scope CurrentUser
```

### 2. Download and Extract

Download all files maintaining the folder structure:

```
AvdScalingExclusion/
├── Invoke-AvdScalingExclusion.ps1
├── Deploy-AvdScalingModules.ps1
└── Modules/
    ├── AvdScaling.Common.psm1
    ├── AvdScaling.Azure.psm1
    ├── AvdScaling.HostPool.psm1
    ├── AvdScaling.VirtualMachine.psm1
    └── AvdScaling.Tags.psm1
```

### 3. Validate Installation

```powershell
# Navigate to the script directory
cd C:\Path\To\AvdScalingExclusion

# Run validation
.\Deploy-AvdScalingModules.ps1 -CheckDependencies -RunTests
```

Expected output:
```
========================================
Validation Summary
========================================
Module Structure    : PASS
Dependencies        : PASS
Syntax Validation   : PASS
Module Imports      : PASS
Function Exports    : PASS

[✓] All validations passed! ✓
```

### 4. Connect to Azure

```powershell
# Interactive login
Connect-AzAccount

# Select subscription
Set-AzContext -Subscription "Your-Subscription-Name"
```

## 🎯 Common Usage Scenarios

### Scenario 1: Exclude Single Host Pool VMs (Test First)

```powershell
# Test what would happen (WhatIf)
.\Invoke-AvdScalingExclusion.ps1 `
    -HostPoolName "hp-prod-01" `
    -HostPoolResourceGroup "rg-avd-prod" `
    -Action Add `
    -WhatIf

# If looks good, apply changes
.\Invoke-AvdScalingExclusion.ps1 `
    -HostPoolName "hp-prod-01" `
    -HostPoolResourceGroup "rg-avd-prod" `
    -Action Add `
    -OutputCsvPath ".\exclusion-report.csv"
```

### Scenario 2: Exclude All Host Pools

```powershell
# Process all Host Pools in subscription
.\Invoke-AvdScalingExclusion.ps1 `
    -ProcessAllHostPools `
    -Action Add `
    -OutputCsvPath ".\all-pools-excluded.csv" `
    -Verbose
```

### Scenario 3: Exclude Specific VMs Only

```powershell
# Exclude specific VMs by name
.\Invoke-AvdScalingExclusion.ps1 `
    -VmList "avd-vm-01","avd-vm-02","avd-vm-03" `
    -VmResourceGroups "rg-avd-prod" `
    -ExclusionTagName "Maintenance" `
    -ExclusionTagValue "scheduled" `
    -Action Add
```

### Scenario 4: Remove Exclusions (Return to Scaling)

```powershell
# Remove exclusion tags to return VMs to scaling scope
.\Invoke-AvdScalingExclusion.ps1 `
    -HostPoolName "hp-prod-01" `
    -HostPoolResourceGroup "rg-avd-prod" `
    -Action Remove
```

### Scenario 5: Filter Host Pools by Tags

```powershell
# Only process Production Host Pools in East US
.\Invoke-AvdScalingExclusion.ps1 `
    -ProcessAllHostPools `
    -HostPoolResourceGroups "rg-avd-prod-eastus" `
    -HostPoolTags "Environment=Production","Region=EastUS" `
    -Action Add
```

## 🔍 Understanding the Output

### Console Output

```
[2025-01-15 10:30:45] [INFO] ========================================
[2025-01-15 10:30:45] [INFO] AVD Scaling Plan Exclusion Tag Manager
[2025-01-15 10:30:45] [INFO] ========================================
[2025-01-15 10:30:46] [INFO] [Step 1/6] Initializing Azure context...
[2025-01-15 10:30:47] [SUCCESS] Azure context initialized
[2025-01-15 10:30:47] [INFO]   Account: user@domain.com
[2025-01-15 10:30:47] [INFO]   Subscription: Production (abc-123-def)
[2025-01-15 10:30:48] [INFO] [Step 2/6] Determining exclusion tag name...
[2025-01-15 10:30:49] [SUCCESS] Using exclusion tag: 'ExcludeFromScaling' = 'true'
[2025-01-15 10:30:50] [INFO] [Step 3/6] Collecting target VMs...
[2025-01-15 10:30:51] [SUCCESS] Total unique VMs to process: 15
[2025-01-15 10:30:52] [INFO] [Step 5/6] Applying tag changes (Action: Add)...
[2025-01-15 10:30:53] [SUCCESS]   CHANGED: [rg-avd-prod/avd-vm-01] - Tag added successfully
[2025-01-15 10:30:54] [INFO]   NO-CHANGE: [rg-avd-prod/avd-vm-02] - Tag already set
...
[2025-01-15 10:31:15] [INFO] ========================================
[2025-01-15 10:31:15] [INFO] Execution Summary
[2025-01-15 10:31:15] [INFO] ========================================
[2025-01-15 10:31:15] [INFO] Total VMs processed:  15
[2025-01-15 10:31:15] [SUCCESS]   Changed:            12
[2025-01-15 10:31:15] [INFO]   No change:          3
[2025-01-15 10:31:15] [INFO]   Failed:             0
```

### CSV Report

When using `-OutputCsvPath`, you get a detailed CSV with:

| Column | Description |
|--------|-------------|
| Timestamp | When the operation was performed |
| VmName | Virtual machine name |
| ResourceGroup | Resource group containing the VM |
| ResourceId | Full Azure resource ID |
| Action | Add or Remove |
| TagName | Name of the exclusion tag |
| TagValue | Value of the tag (or `<removed>`) |
| Changed | True if tag was modified |
| OldValue | Previous tag value |
| NewValue | New tag value |
| Status | CHANGED, NO-CHANGE, or FAILED |
| Message | Human-readable result |
| ErrorDetails | Error message if failed |

## 🚨 Troubleshooting

### "Module not found" Error

**Problem**: `Import-Module : The specified module '...' was not loaded...`

**Solution**:
1. Verify all files are in correct locations
2. Run validation: `.\Deploy-AvdScalingModules.ps1 -RunTests`
3. Check folder structure matches exactly

### "Access Denied" Errors

**Problem**: `Update-AzTag : The client 'user@domain.com' does not have permission...`

**Solution**: Verify you have required Azure RBAC permissions:
```powershell
# Check your current role assignments
Get-AzRoleAssignment -SignInName (Get-AzContext).Account.Id | 
    Where-Object { $_.Scope -match 'subscriptions' } |
    Select-Object RoleDefinitionName, Scope
```

Required roles:
- **Tag Contributor** (on subscription or resource group)
- **Desktop Virtualization Reader** (for Host Pool operations)
- **Reader** (for VM discovery)

### VMs Not Found

**Problem**: "Total unique VMs to process: 0"

**Solution**:
1. Verify Host Pool name and resource group:
   ```powershell
   Get-AzWvdHostPool -ResourceGroupName "rg-name" | Select-Object Name
   ```
2. Check session hosts exist:
   ```powershell
   Get-AzWvdSessionHost -HostPoolName "hp-name" -ResourceGroupName "rg-name"
   ```
3. Use `-Verbose` to see detailed resolution process

### Scaling Plan Not Found

**Problem**: "Failed to read Scaling Plan"

**Solution**:
1. Verify Scaling Plan exists:
   ```powershell
   Get-AzWvdScalingPlan -ResourceGroupName "rg-name" | Select-Object Name
   ```
2. Use explicit `-ExclusionTagName` parameter instead of auto-detection

## 💡 Pro Tips

### 1. Always Test First
```powershell
# Use -WhatIf before making changes
-WhatIf
```

### 2. Save Reports
```powershell
# Always generate CSV reports for audit trail
-OutputCsvPath ".\reports\exclusion-$(Get-Date -Format 'yyyy-MM-dd-HHmm').csv"
```

### 3. Use Verbose Logging
```powershell
# Enable detailed logging for troubleshooting
-Verbose
```

### 4. Filter Carefully
```powershell
# Use -VmResourceGroups to speed up resolution and avoid ambiguity
-VmResourceGroups "rg-avd-prod"
```

### 5. Batch Operations
```powershell
# Process multiple Host Pools efficiently with filters
-ProcessAllHostPools -HostPoolTags "Environment=Production"
```

## 📚 Next Steps

- Read the full [README.md](README.md) for detailed documentation
- Explore individual module functions for custom automation
- Set up scheduled Azure Automation runbooks
- Integrate with your existing AVD management workflows

## 🆘 Getting Help

If you encounter issues:

1. Run validation: `.\Deploy-AvdScalingModules.ps1 -CheckDependencies -RunTests`
2. Check Azure RBAC permissions
3. Review error messages with `-Verbose`
4. Verify Azure resources exist and are accessible

## 📝 Quick Reference

| Action | Command |
|--------|---------|
| Validate installation | `.\Deploy-AvdScalingModules.ps1 -CheckDependencies -RunTests` |
| Test changes | Add `-WhatIf` to any command |
| Exclude Host Pool | `-HostPoolName "name" -HostPoolResourceGroup "rg" -Action Add` |
| Exclude all pools | `-ProcessAllHostPools -Action Add` |
| Remove exclusions | Same command with `-Action Remove` |
| Generate report | Add `-OutputCsvPath "path.csv"` |
| Detailed logging | Add `-Verbose` |

---

**Ready to go!** Start with `-WhatIf` to see what would happen before making actual changes.