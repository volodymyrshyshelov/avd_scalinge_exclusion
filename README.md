# AVD Scaling Exclusion Manager - Modular Structure

Production-ready PowerShell solution for managing Azure Virtual Desktop Scaling Plan exclusion tags with modular architecture.

## 📁 Project Structure

```
AvdScalingExclusion/
├── Invoke-AvdScalingExclusion.ps1    # Main entry point
├── README.md                          # This file
└── Modules/
    ├── AvdScaling.Common.psm1         # Common utilities (logging, retry, parsing)
    ├── AvdScaling.Azure.psm1          # Azure authentication & context
    ├── AvdScaling.HostPool.psm1       # Host Pool operations
    ├── AvdScaling.VirtualMachine.psm1 # VM discovery & resolution
    └── AvdScaling.Tags.psm1           # Tag validation & operations
```

## 🎯 Key Benefits of Modular Design

1. **Maintainability**: Each module has a single responsibility
2. **Testability**: Modules can be tested independently
3. **Reusability**: Functions can be imported and used in other scripts
4. **Readability**: Smaller, focused files are easier to understand
5. **Version Control**: Changes isolated to specific modules

## 📦 Module Descriptions

### AvdScaling.Common.psm1
Core utilities used across all modules:
- `Write-AvdLog` - Centralized logging with color-coded output
- `Invoke-AvdWithRetry` - Retry logic with exponential backoff
- `ConvertFrom-AvdAzureResourceId` - Azure Resource ID parser
- `Search-AvdAzGraphAllItems` - Azure Resource Graph query with pagination
- `Initialize-AvdResourceGraph` - Resource Graph module detection
- `Export-AvdReport` - CSV report generation

### AvdScaling.Azure.psm1
Azure authentication and context management:
- `Initialize-AvdAzureContext` - Managed Identity or interactive authentication
- Subscription and tenant context handling

### AvdScaling.HostPool.psm1
AVD Host Pool operations:
- `Get-AllAvdHostPools` - Discover all Host Pools with filters
- `Get-AvdHostPoolInfo` - Extract Host Pool info from various inputs
- `Get-AvdSessionHostVmNames` - Extract VM names from session hosts

### AvdScaling.VirtualMachine.psm1
VM discovery and resolution:
- `Split-AvdVmInput` - Separate resource IDs from names
- `Resolve-AvdVmResourceIds` - Resolve VM names to resource IDs
- `Resolve-AvdAmbiguousVmNames` - Handle duplicate VM names
- `Get-AvdVmsFromList` - Process explicit VM list
- `Get-AvdVmsFromHostPool` - Get VMs from Host Pool

### AvdScaling.Tags.psm1
Tag validation and operations:
- `Test-AvdAzureTagName` - Validate tag name against Azure rules
- `Get-AvdScalingPlanExclusionTag` - Auto-detect tag from Scaling Plan
- `Get-AvdCurrentTagValue` - Read current tag value
- `Set-AvdVmExclusionTag` - Add or remove exclusion tag

## 🚀 Usage Examples

### Basic Usage - Single Host Pool

```powershell
.\Invoke-AvdScalingExclusion.ps1 `
    -HostPoolName "hp-prod-01" `
    -HostPoolResourceGroup "rg-avd-prod" `
    -ScalingPlanName "sp-prod-01" `
    -ScalingPlanResourceGroup "rg-avd-prod" `
    -Action Add `
    -WhatIf
```

### Process All Host Pools

```powershell
.\Invoke-AvdScalingExclusion.ps1 `
    -ProcessAllHostPools `
    -Action Add `
    -OutputCsvPath "C:\Reports\all-pools.csv" `
    -Verbose
```

### Filter Host Pools by Tags

```powershell
.\Invoke-AvdScalingExclusion.ps1 `
    -ProcessAllHostPools `
    -HostPoolResourceGroups "rg-avd-prod-eastus","rg-avd-prod-westus" `
    -HostPoolTags "Environment=Production","BU=Finance" `
    -Action Add
```

### Specific VM List

```powershell
.\Invoke-AvdScalingExclusion.ps1 `
    -VmList "avd-vm-01","avd-vm-02" `
    -VmResourceGroups "rg-avd-prod" `
    -ExclusionTagName "avd-maintenance" `
    -Action Add
```

### Azure Automation with Managed Identity

```powershell
.\Invoke-AvdScalingExclusion.ps1 `
    -UseManagedIdentity `
    -SubscriptionId "00000000-0000-0000-0000-000000000000" `
    -ProcessAllHostPools `
    -Action Add
```

### Remove Exclusion Tags

```powershell
.\Invoke-AvdScalingExclusion.ps1 `
    -HostPoolName "hp-prod-01" `
    -HostPoolResourceGroup "rg-avd-prod" `
    -Action Remove
```

## 📋 Requirements

### PowerShell Modules (Required)
```powershell
Install-Module Az.Accounts -MinimumVersion 2.10.0
Install-Module Az.Resources -MinimumVersion 6.0.0
Install-Module Az.DesktopVirtualization -MinimumVersion 4.0.0
```

### Optional (Recommended)
```powershell
Install-Module Az.ResourceGraph -MinimumVersion 0.13.0
```

### Azure RBAC Permissions
- **Desktop Virtualization Reader** (on Host Pool/Scaling Plan)
- **Tag Contributor** (on VMs or subscription)
- **Reader** (on subscription for VM discovery)

## 🔧 Installation

1. **Clone or download** all files maintaining the directory structure
2. **Verify module paths** are correct
3. **Test with WhatIf** before applying changes

```powershell
# Test structure
.\Invoke-AvdScalingExclusion.ps1 -HostPoolName "test-hp" -HostPoolResourceGroup "test-rg" -Action Add -WhatIf
```

## 🧪 Testing Individual Modules

You can import and test modules independently:

```powershell
# Import a specific module
Import-Module .\Modules\AvdScaling.Common.psm1

# Test logging
Write-AvdLog "Test message" -Level INFO

# Test retry logic
Invoke-AvdWithRetry -ScriptBlock { Get-Date } -MaxAttempts 3
```

## 📊 Output and Reporting

The script provides:
- **Console output** with color-coded logging
- **CSV reports** (optional) with detailed results
- **Return objects** for pipeline integration

### CSV Report Columns
- Timestamp
- VmName
- ResourceGroup
- Subscription
- ResourceId
- Source
- Action
- TagName
- TagValue
- Changed
- OldValue
- NewValue
- Status
- Message
- ErrorDetails

## 🛡️ Error Handling

Each module includes:
- **Retry logic** with exponential backoff
- **Comprehensive error messages**
- **StopOnError** parameter for fail-fast behavior
- **WhatIf** support for safe testing

## 🔄 Extending the Solution

### Adding New Modules

1. Create new `.psm1` file in `Modules/` folder
2. Import dependencies at the top
3. Export functions at the bottom
4. Import in main script

Example:
```powershell
# In new module
Import-Module (Join-Path $PSScriptRoot 'AvdScaling.Common.psm1') -Force

function New-CustomFunction { ... }

Export-ModuleMember -Function 'New-CustomFunction'
```

### Adding New Parameters

1. Add parameter to main script
2. Pass to appropriate module function
3. Update documentation

## 🐛 Troubleshooting

### Module Not Found
Ensure all `.psm1` files are in the `Modules/` subfolder relative to the main script.

### Permission Errors
Verify Azure RBAC assignments. Use `Get-AzRoleAssignment` to check current permissions.

### VM Resolution Fails
- Install `Az.ResourceGraph` for faster resolution
- Use `-VmResourceGroups` to narrow search scope
- Check VM names are correct

### Scaling Plan Not Found
Verify Scaling Plan name and resource group are correct using:
```powershell
Get-AzWvdScalingPlan -ResourceGroupName "rg-name"
```

## 📝 Version History

**Version 2.0** - Modular architecture
- Split monolithic script into 5 focused modules
- Improved testability and maintainability
- Added comprehensive documentation

**Version 1.0** - Initial release
- Single-file implementation
- Basic functionality

## 🤝 Contributing

When contributing:
1. Follow existing naming conventions (`*-Avd*`)
2. Add proper comment-based help
3. Include error handling with retry logic
4. Update README with new features
5. Test all changes with `-WhatIf`

## 📄 License

This solution is provided as-is for use in Azure Virtual Desktop environments.

## 🔗 Related Resources

- [Azure Virtual Desktop Documentation](https://docs.microsoft.com/azure/virtual-desktop/)
- [Scaling Plans Overview](https://docs.microsoft.com/azure/virtual-desktop/autoscale-scaling-plan)
- [Azure PowerShell Documentation](https://docs.microsoft.com/powershell/azure/)