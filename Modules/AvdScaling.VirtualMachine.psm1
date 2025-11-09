<#
.SYNOPSIS
    Virtual Machine operations module.

.DESCRIPTION
    Handles VM discovery, resolution, and retrieval operations.
#>

Set-StrictMode -Version Latest

# Import dependencies
Import-Module (Join-Path $PSScriptRoot 'AvdScaling.Common.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'AvdScaling.HostPool.psm1') -Force

# Initialize Resource Graph availability
$script:UseResourceGraph = Initialize-AvdResourceGraph

# ==================== VM Input Processing ====================

function Split-AvdVmInput {
    <#
    .SYNOPSIS
        Separate VM input into resource IDs and names.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$VmInput
    )

    $resourceIds = @()
    $vmNames = @()

    foreach ($item in $VmInput) {
        $trimmed = $item.Trim()
        if ([string]::IsNullOrWhiteSpace($trimmed)) { continue }

        if ($trimmed.StartsWith('/subscriptions/')) {
            $resourceIds += $trimmed
        } else {
            $vmNames += $trimmed
        }
    }

    return @{
        ResourceIds = $resourceIds | Sort-Object -Unique
        VmNames     = $vmNames | Sort-Object -Unique
    }
}

# ==================== VM Resolution ====================

function Resolve-AvdVmResourceIds {
    <#
    .SYNOPSIS
        Resolve VM names to resource IDs using Azure Resource Graph or Az.Resources.
    
    .PARAMETER VmNames
        Array of VM names to resolve.
    
    .PARAMETER LimitToResourceGroups
        Limit resolution to specific resource groups.
    
    .PARAMETER MaxRetries
        Maximum retry attempts.
    
    .PARAMETER RetryDelaySeconds
        Initial delay between retries.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$VmNames,
        
        [Parameter(Mandatory = $false)]
        [string[]]$LimitToResourceGroups,
        
        [Parameter(Mandatory = $false)]
        [int]$MaxRetries = 3,
        
        [Parameter(Mandatory = $false)]
        [int]$RetryDelaySeconds = 2
    )

    if (-not $VmNames -or $VmNames.Count -eq 0) {
        return @()
    }

    $results = @()

    try {
        if ($script:UseResourceGraph) {
            Write-AvdLog "Resolving $($VmNames.Count) VM names using Azure Resource Graph..." -Level INFO

            $nameList = ($VmNames | ForEach-Object { "'$_'" }) -join ', '
            $rgFilter = ""
            if ($LimitToResourceGroups -and $LimitToResourceGroups.Count -gt 0) {
                $rgList = ($LimitToResourceGroups | ForEach-Object { "'$_'" }) -join ', '
                $rgFilter = "| where resourceGroup in~ ($rgList)"
            }

            $query = @"
Resources
| where type =~ 'microsoft.compute/virtualmachines'
| where name in~ ($nameList)
$rgFilter
| project id, name, resourceGroup, subscriptionId, location
"@

            $queryResults = Invoke-AvdWithRetry `
                -MaxAttempts $MaxRetries `
                -InitialDelaySeconds $RetryDelaySeconds `
                -OperationName "Search-AzGraph" `
                -ScriptBlock {
                    Search-AzGraph -Query $query -UseTenantScope:$false -First 5000 -ErrorAction Stop
                }

            foreach ($row in $queryResults) {
                $results += [PSCustomObject]@{
                    Name          = $row.name
                    ResourceId    = $row.id
                    ResourceGroup = $row.resourceGroup
                    Subscription  = $row.subscriptionId
                    Location      = $row.location
                }
            }

            Write-AvdLog "Resolved $($results.Count) VMs via Resource Graph" -Level SUCCESS
        } else {
            Write-AvdLog "Resolving $($VmNames.Count) VM names using Az.Resources (slower)..." -Level INFO

            $allVms = @()
            if ($LimitToResourceGroups -and $LimitToResourceGroups.Count -gt 0) {
                foreach ($rg in $LimitToResourceGroups) {
                    $rgVms = Invoke-AvdWithRetry `
                        -MaxAttempts $MaxRetries `
                        -InitialDelaySeconds $RetryDelaySeconds `
                        -OperationName "Get-AzResource (RG: $rg)" `
                        -ScriptBlock {
                            Get-AzResource -ResourceGroupName $rg -ResourceType 'Microsoft.Compute/virtualMachines' -ErrorAction SilentlyContinue
                        }
                    if ($rgVms) { $allVms += $rgVms }
                }
            } else {
                $allVms = Invoke-AvdWithRetry `
                    -MaxAttempts $MaxRetries `
                    -InitialDelaySeconds $RetryDelaySeconds `
                    -OperationName "Get-AzResource (All VMs)" `
                    -ScriptBlock {
                        Get-AzResource -ResourceType 'Microsoft.Compute/virtualMachines' -ErrorAction SilentlyContinue
                    }
            }

            foreach ($vmName in $VmNames) {
                $matches = $allVms | Where-Object { $_.Name -eq $vmName }
                foreach ($match in $matches) {
                    $parsed = ConvertFrom-AvdAzureResourceId -ResourceId $match.ResourceId
                    $results += [PSCustomObject]@{
                        Name          = $match.Name
                        ResourceId    = $match.ResourceId
                        ResourceGroup = $match.ResourceGroupName
                        Subscription  = $parsed.SubscriptionId
                        Location      = $match.Location
                    }
                }
            }

            Write-AvdLog "Resolved $($results.Count) VMs via Az.Resources" -Level SUCCESS
        }

        return $results
    } catch {
        Write-AvdLog "VM resolution failed: $($_.Exception.Message)" -Level ERROR
        throw
    }
}

# ==================== Ambiguous Name Resolution ====================

function Resolve-AvdAmbiguousVmNames {
    <#
    .SYNOPSIS
        Handle VMs with names appearing in multiple resource groups.
    
    .PARAMETER ResolvedVms
        Array of resolved VM objects.
    
    .PARAMETER IgnoreAmbiguity
        Use first match for ambiguous names instead of skipping.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [object[]]$ResolvedVms,
        
        [Parameter(Mandatory = $false)]
        [switch]$IgnoreAmbiguity
    )

    $final = @()
    $grouped = $ResolvedVms | Group-Object Name

    foreach ($group in $grouped) {
        if ($group.Count -eq 1) {
            $final += $group.Group
        } else {
            $rgList = ($group.Group | ForEach-Object { "$($_.ResourceGroup)/$($_.Name)" }) -join ', '
            if ($IgnoreAmbiguity) {
                Write-AvdLog "Ambiguous VM name '$($group.Name)' found in: $rgList. Using first match." -Level WARN
                $final += $group.Group[0]
            } else {
                Write-AvdLog "Ambiguous VM name '$($group.Name)' found in: $rgList. Skipping. Use -VmResourceGroups or -IgnoreAmbiguousNames." -Level WARN
            }
        }
    }

    return $final
}

# ==================== Get VMs from List ====================

function Get-AvdVmsFromList {
    <#
    .SYNOPSIS
        Process explicit VM list and return resolved VMs with metadata.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$VmList,
        
        [Parameter(Mandatory = $false)]
        [string[]]$VmResourceGroups,
        
        [Parameter(Mandatory = $false)]
        [switch]$IgnoreAmbiguousNames,
        
        [Parameter(Mandatory = $false)]
        [int]$MaxRetries = 3,
        
        [Parameter(Mandatory = $false)]
        [int]$RetryDelaySeconds = 2
    )

    $resourceIds = @()
    $metadata = @()

    $split = Split-AvdVmInput -VmInput $VmList

    # Add VMs specified by resource ID
    foreach ($resId in $split.ResourceIds) {
        $parsed = ConvertFrom-AvdAzureResourceId -ResourceId $resId
        if ($parsed) {
            $resourceIds += $resId
            $metadata += [PSCustomObject]@{
                Name          = $parsed.ResourceName
                ResourceId    = $resId
                ResourceGroup = $parsed.ResourceGroup
                Subscription  = $parsed.SubscriptionId
                Source        = 'VmList(ResourceId)'
            }
            Write-AvdLog "  Added: $($parsed.ResourceGroup)/$($parsed.ResourceName)" -Level DEBUG
        }
    }

    # Resolve VMs specified by name
    if ($split.VmNames.Count -gt 0) {
        $resolved = Resolve-AvdVmResourceIds `
            -VmNames $split.VmNames `
            -LimitToResourceGroups $VmResourceGroups `
            -MaxRetries $MaxRetries `
            -RetryDelaySeconds $RetryDelaySeconds
        
        $resolved = Resolve-AvdAmbiguousVmNames `
            -ResolvedVms $resolved `
            -IgnoreAmbiguity:$IgnoreAmbiguousNames

        foreach ($vm in $resolved) {
            $resourceIds += $vm.ResourceId
            $metadata += [PSCustomObject]@{
                Name          = $vm.Name
                ResourceId    = $vm.ResourceId
                ResourceGroup = $vm.ResourceGroup
                Subscription  = $vm.Subscription
                Source        = 'VmList(Name)'
            }
            Write-AvdLog "  Added: $($vm.ResourceGroup)/$($vm.Name)" -Level DEBUG
        }
    }

    return @{
        ResourceIds = $resourceIds
        Metadata    = $metadata
    }
}

# ==================== Get VMs from Host Pool ====================

function Get-AvdVmsFromHostPool {
    <#
    .SYNOPSIS
        Get VMs from Host Pool session hosts with metadata.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$HostPoolName,
        
        [Parameter(Mandatory = $true)]
        [string]$HostPoolResourceGroup,
        
        [Parameter(Mandatory = $false)]
        [string[]]$VmResourceGroups,
        
        [Parameter(Mandatory = $false)]
        [switch]$IgnoreAmbiguousNames,
        
        [Parameter(Mandatory = $false)]
        [int]$MaxRetries = 3,
        
        [Parameter(Mandatory = $false)]
        [int]$RetryDelaySeconds = 2
    )

    Write-AvdLog "Processing Host Pool: $HostPoolName (RG: $HostPoolResourceGroup)..." -Level INFO
    
    $sessionHostVmNames = Get-AvdSessionHostVmNames `
        -HostPoolName $HostPoolName `
        -ResourceGroup $HostPoolResourceGroup `
        -MaxRetries $MaxRetries `
        -RetryDelaySeconds $RetryDelaySeconds

    $resourceIds = @()
    $metadata = @()

    if ($sessionHostVmNames.Count -gt 0) {
        $resolved = Resolve-AvdVmResourceIds `
            -VmNames $sessionHostVmNames `
            -LimitToResourceGroups $VmResourceGroups `
            -MaxRetries $MaxRetries `
            -RetryDelaySeconds $RetryDelaySeconds
        
        $resolved = Resolve-AvdAmbiguousVmNames `
            -ResolvedVms $resolved `
            -IgnoreAmbiguity:$IgnoreAmbiguousNames

        foreach ($vm in $resolved) {
            $resourceIds += $vm.ResourceId
            $metadata += [PSCustomObject]@{
                Name          = $vm.Name
                ResourceId    = $vm.ResourceId
                ResourceGroup = $vm.ResourceGroup
                Subscription  = $vm.Subscription
                Source        = "HostPool:$HostPoolName"
            }
            Write-AvdLog "  Added: $($vm.ResourceGroup)/$($vm.Name)" -Level DEBUG
        }
    }

    return @{
        ResourceIds = $resourceIds
        Metadata    = $metadata
    }
}

# ==================== Module Exports ====================

Export-ModuleMember -Function @(
    'Split-AvdVmInput',
    'Resolve-AvdVmResourceIds',
    'Resolve-AvdAmbiguousVmNames',
    'Get-AvdVmsFromList',
    'Get-AvdVmsFromHostPool'
)