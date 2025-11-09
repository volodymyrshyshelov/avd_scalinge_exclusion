<#
.SYNOPSIS
    AVD Host Pool operations module.

.DESCRIPTION
    Handles Host Pool discovery, session host enumeration, and related operations.
#>

Set-StrictMode -Version Latest

# Import dependencies
Import-Module (Join-Path $PSScriptRoot 'AvdScaling.Common.psm1') -Force

# ==================== Host Pool Discovery ====================

function Get-AllAvdHostPools {
    <#
    .SYNOPSIS
        Discover all Host Pools in subscription with optional filters.
    
    .PARAMETER LimitToResourceGroups
        Filter to specific resource groups.
    
    .PARAMETER FilterByTags
        Filter by tags (format: "TagName=Value" or "TagName").
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [string[]]$LimitToResourceGroups,
        
        [Parameter(Mandatory = $false)]
        [string[]]$FilterByTags
    )

    Write-AvdLog "Discovering all Host Pools in subscription..." -Level INFO

    # Build query with optional filters
    $rgFilter = ""
    if ($LimitToResourceGroups -and $LimitToResourceGroups.Count -gt 0) {
        $rgList = ($LimitToResourceGroups | ForEach-Object { "'$_'" }) -join ', '
        $rgFilter = "| where resourceGroup in~ ($rgList)"
    }

    $tagFilter = ""
    if ($FilterByTags -and $FilterByTags.Count -gt 0) {
        $tagConditions = foreach ($tag in $FilterByTags) {
            if ($tag -match '^([^=]+)=(.+)$') {
                $tagName = $matches[1]
                $tagValue = $matches[2]
                "tags['$tagName'] == '$tagValue'"
            } else {
                "isnotnull(tags['$tag'])"
            }
        }
        $tagFilter = "| where " + ($tagConditions -join ' and ')
    }

    $query = @"
resources
| where type =~ 'microsoft.desktopvirtualization/hostpools'
$rgFilter
$tagFilter
| project id, name, resourceGroup, location, subscriptionId, tags
| order by name asc
"@

    try {
        $hostPools = Search-AvdAzGraphAllItems -Query $query -ProgressItemName "Host Pools"
        
        if (-not $hostPools -or $hostPools.Count -eq 0) {
            Write-AvdLog "No Host Pools found matching criteria" -Level WARN
            return @()
        }

        Write-AvdLog "Found $($hostPools.Count) Host Pools:" -Level SUCCESS
        foreach ($hp in $hostPools) {
            Write-AvdLog "  - $($hp.name) (RG: $($hp.resourceGroup), Location: $($hp.location))" -Level INFO
        }

        return $hostPools
    } catch {
        Write-AvdLog "Failed to retrieve Host Pools: $($_.Exception.Message)" -Level ERROR
        throw
    }
}

# ==================== Host Pool Info ====================

function Get-AvdHostPoolInfo {
    <#
    .SYNOPSIS
        Extract Host Pool information from various input formats.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [string]$HostPoolResourceId,
        
        [Parameter(Mandatory = $false)]
        [string]$HostPoolName,
        
        [Parameter(Mandatory = $false)]
        [string]$HostPoolResourceGroup
    )

    if ($HostPoolResourceId) {
        $parsed = ConvertFrom-AvdAzureResourceId -ResourceId $HostPoolResourceId
        return @{
            Name          = $parsed.ResourceName
            ResourceGroup = $parsed.ResourceGroup
        }
    } elseif ($HostPoolName -and $HostPoolResourceGroup) {
        return @{
            Name          = $HostPoolName
            ResourceGroup = $HostPoolResourceGroup
        }
    }

    return $null
}

# ==================== Session Hosts ====================

function Get-AvdSessionHostVmNames {
    <#
    .SYNOPSIS
        Get VM names from Host Pool session hosts.
    
    .PARAMETER HostPoolName
        Host Pool name.
    
    .PARAMETER ResourceGroup
        Resource group containing the Host Pool.
    
    .PARAMETER MaxRetries
        Maximum retry attempts.
    
    .PARAMETER RetryDelaySeconds
        Initial delay between retries.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$HostPoolName,
        
        [Parameter(Mandatory = $true)]
        [string]$ResourceGroup,
        
        [Parameter(Mandatory = $false)]
        [int]$MaxRetries = 3,
        
        [Parameter(Mandatory = $false)]
        [int]$RetryDelaySeconds = 2
    )

    try {
        Write-AvdLog "Querying session hosts in Host Pool: $HostPoolName (RG: $ResourceGroup)" -Level INFO

        $sessionHosts = Invoke-AvdWithRetry `
            -MaxAttempts $MaxRetries `
            -InitialDelaySeconds $RetryDelaySeconds `
            -OperationName "Get-AzWvdSessionHost" `
            -ScriptBlock {
                Get-AzWvdSessionHost -HostPoolName $HostPoolName -ResourceGroupName $ResourceGroup -ErrorAction Stop
            }

        if (-not $sessionHosts -or $sessionHosts.Count -eq 0) {
            Write-AvdLog "No session hosts found in Host Pool: $HostPoolName" -Level WARN
            return @()
        }

        $vmNames = @()
        foreach ($host in $sessionHosts) {
            $vmName = $null

            # Method 1: Extract from resource name (format: hostpool/sessionhosts/vmname.domain)
            if ($host.Name -match '/sessionHosts/([^\.]+)') {
                $vmName = $matches[1]
            }
            # Method 2: Use ResourceId if available
            elseif ($host.ResourceId -match '/virtualMachines/([^/]+)$') {
                $vmName = $matches[1]
            }
            # Method 3: Parse from SessionHostName or FriendlyName
            elseif ($host.SessionHostName) {
                $vmName = ($host.SessionHostName -split '\.')[0]
            } elseif ($host.FriendlyName) {
                $vmName = ($host.FriendlyName -split '\.')[0]
            }

            if ($vmName) {
                $vmNames += $vmName
                Write-AvdLog "  Session Host: $($host.Name) -> VM: $vmName" -Level DEBUG
            } else {
                Write-AvdLog "  Could not extract VM name from session host: $($host.Name)" -Level WARN
            }
        }

        $vmNames = $vmNames | Sort-Object -Unique
        Write-AvdLog "Extracted $($vmNames.Count) unique VM names from session hosts" -Level SUCCESS
        return $vmNames
    } catch {
        Write-AvdLog "Failed to query session hosts: $($_.Exception.Message)" -Level ERROR
        throw
    }
}

# ==================== Module Exports ====================

Export-ModuleMember -Function @(
    'Get-AllAvdHostPools',
    'Get-AvdHostPoolInfo',
    'Get-AvdSessionHostVmNames'
)