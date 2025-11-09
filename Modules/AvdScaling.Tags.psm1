<#
.SYNOPSIS
    Tag operations module for AVD Scaling Exclusion.

.DESCRIPTION
    Handles tag validation, Scaling Plan queries, and tag application/removal.
#>

Set-StrictMode -Version Latest

# Import dependencies
Import-Module (Join-Path $PSScriptRoot 'AvdScaling.Common.psm1') -Force

# ==================== Tag Validation ====================

function Test-AvdAzureTagName {
    <#
    .SYNOPSIS
        Validate Azure tag name against Azure naming rules.
    
    .PARAMETER TagName
        Tag name to validate.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TagName
    )

    if ([string]::IsNullOrWhiteSpace($TagName)) {
        throw "Tag name cannot be empty"
    }

    if ($TagName.Length -gt 512) {
        throw "Tag name exceeds maximum length of 512 characters"
    }

    # Azure reserved prefixes
    $lowerName = $TagName.ToLowerInvariant()
    $reservedPrefixes = @('microsoft', 'azure', 'windows')
    foreach ($prefix in $reservedPrefixes) {
        if ($lowerName.StartsWith($prefix)) {
            throw "Tag name cannot start with reserved prefix: '$prefix'"
        }
    }

    # Check for invalid characters
    if ($TagName -match '[<>%&\\?/]') {
        throw "Tag name contains invalid characters. Avoid: < > % & \ ? /"
    }

    return $true
}

# ==================== Scaling Plan Operations ====================

function Get-AvdScalingPlanExclusionTag {
    <#
    .SYNOPSIS
        Retrieve exclusion tag name from Scaling Plan configuration.
    
    .PARAMETER ScalingPlanResourceId
        Full resource ID of Scaling Plan.
    
    .PARAMETER ScalingPlanName
        Scaling Plan name.
    
    .PARAMETER ScalingPlanResourceGroup
        Resource group containing the Scaling Plan.
    
    .PARAMETER MaxRetries
        Maximum retry attempts.
    
    .PARAMETER RetryDelaySeconds
        Initial delay between retries.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [string]$ScalingPlanResourceId,
        
        [Parameter(Mandatory = $false)]
        [string]$ScalingPlanName,
        
        [Parameter(Mandatory = $false)]
        [string]$ScalingPlanResourceGroup,
        
        [Parameter(Mandatory = $false)]
        [int]$MaxRetries = 3,
        
        [Parameter(Mandatory = $false)]
        [int]$RetryDelaySeconds = 2
    )

    try {
        $planInfo = $null

        if ($ScalingPlanResourceId) {
            $parsed = ConvertFrom-AvdAzureResourceId -ResourceId $ScalingPlanResourceId
            if (-not $parsed -or $parsed.ResourceType -notlike 'Microsoft.DesktopVirtualization/scalingPlans*') {
                throw "Invalid Scaling Plan resource ID format"
            }
            $planInfo = @{
                Name          = $parsed.ResourceName
                ResourceGroup = $parsed.ResourceGroup
            }
        } elseif ($ScalingPlanName -and $ScalingPlanResourceGroup) {
            $planInfo = @{
                Name          = $ScalingPlanName
                ResourceGroup = $ScalingPlanResourceGroup
            }
        } else {
            return $null
        }

        Write-AvdLog "Reading Scaling Plan: $($planInfo.Name) (RG: $($planInfo.ResourceGroup))" -Level INFO

        $scalingPlan = Invoke-AvdWithRetry `
            -MaxAttempts $MaxRetries `
            -InitialDelaySeconds $RetryDelaySeconds `
            -OperationName "Get-AzWvdScalingPlan" `
            -ScriptBlock {
                Get-AzWvdScalingPlan -Name $planInfo.Name -ResourceGroupName $planInfo.ResourceGroup -ErrorAction Stop
            }

        if ($scalingPlan.ExclusionTag) {
            Write-AvdLog "Exclusion tag from Scaling Plan: '$($scalingPlan.ExclusionTag)'" -Level SUCCESS
            return $scalingPlan.ExclusionTag
        } else {
            Write-AvdLog "No exclusion tag configured in Scaling Plan" -Level WARN
            return $null
        }
    } catch {
        Write-AvdLog "Failed to read Scaling Plan: $($_.Exception.Message)" -Level ERROR
        throw
    }
}

# ==================== Tag Value Operations ====================

function Get-AvdCurrentTagValue {
    <#
    .SYNOPSIS
        Get current tag value for a resource.
    
    .PARAMETER ResourceId
        Azure resource ID.
    
    .PARAMETER TagName
        Tag name to retrieve.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ResourceId,
        
        [Parameter(Mandatory = $true)]
        [string]$TagName
    )

    try {
        $tags = Invoke-AvdWithRetry `
            -MaxAttempts 2 `
            -InitialDelaySeconds 1 `
            -OperationName "Get-AzTag" `
            -ScriptBlock {
                Get-AzTag -ResourceId $ResourceId -ErrorAction SilentlyContinue
            }

        if ($tags -and $tags.Properties -and $tags.Properties.Tags -and $tags.Properties.Tags.ContainsKey($TagName)) {
            return $tags.Properties.Tags[$TagName]
        }
        return $null
    } catch {
        Write-AvdLog "Warning: Could not read current tags for $ResourceId" -Level DEBUG
        return $null
    }
}

# ==================== Tag Application ====================

function Set-AvdVmExclusionTag {
    <#
    .SYNOPSIS
        Add or remove exclusion tag on VM.
    
    .PARAMETER ResourceId
        VM resource ID.
    
    .PARAMETER TagName
        Tag name.
    
    .PARAMETER TagValue
        Tag value (for Add action).
    
    .PARAMETER Action
        'Add' or 'Remove'.
    
    .PARAMETER MaxRetries
        Maximum retry attempts.
    
    .PARAMETER RetryDelaySeconds
        Initial delay between retries.
    
    .PARAMETER WhatIf
        Show what would happen without making changes.
    
    .PARAMETER Confirm
        Prompt for confirmation before making changes.
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ResourceId,
        
        [Parameter(Mandatory = $true)]
        [string]$TagName,
        
        [Parameter(Mandatory = $true)]
        [string]$TagValue,
        
        [Parameter(Mandatory = $true)]
        [ValidateSet('Add', 'Remove')]
        [string]$Action,
        
        [Parameter(Mandatory = $false)]
        [int]$MaxRetries = 3,
        
        [Parameter(Mandatory = $false)]
        [int]$RetryDelaySeconds = 2
    )

    try {
        $currentValue = Get-AvdCurrentTagValue -ResourceId $ResourceId -TagName $TagName

        if ($Action -eq 'Add') {
            # Check if tag already has correct value
            if ($currentValue -eq $TagValue) {
                return [PSCustomObject]@{
                    Changed      = $false
                    OldValue     = $currentValue
                    NewValue     = $TagValue
                    Message      = "Tag already set to desired value"
                    ErrorMessage = $null
                }
            }

            # Apply tag using Merge operation
            if ($PSCmdlet.ShouldProcess($ResourceId, "Set tag $TagName=$TagValue")) {
                Invoke-AvdWithRetry `
                    -MaxAttempts $MaxRetries `
                    -InitialDelaySeconds $RetryDelaySeconds `
                    -OperationName "Update-AzTag (Add)" `
                    -ScriptBlock {
                        Update-AzTag -ResourceId $ResourceId -Tag @{ $TagName = $TagValue } -Operation Merge -ErrorAction Stop | Out-Null
                    }
            }

            return [PSCustomObject]@{
                Changed      = $true
                OldValue     = $currentValue
                NewValue     = $TagValue
                Message      = "Tag added successfully"
                ErrorMessage = $null
            }
        } else {
            # Remove action
            if (-not $currentValue) {
                return [PSCustomObject]@{
                    Changed      = $false
                    OldValue     = $null
                    NewValue     = $null
                    Message      = "Tag not present"
                    ErrorMessage = $null
                }
            }

            # Remove tag using Delete operation
            if ($PSCmdlet.ShouldProcess($ResourceId, "Remove tag $TagName")) {
                Invoke-AvdWithRetry `
                    -MaxAttempts $MaxRetries `
                    -InitialDelaySeconds $RetryDelaySeconds `
                    -OperationName "Update-AzTag (Remove)" `
                    -ScriptBlock {
                        Update-AzTag -ResourceId $ResourceId -Tag @{ $TagName = $null } -Operation Delete -ErrorAction Stop | Out-Null
                    }
            }

            return [PSCustomObject]@{
                Changed      = $true
                OldValue     = $currentValue
                NewValue     = $null
                Message      = "Tag removed successfully"
                ErrorMessage = $null
            }
        }
    } catch {
        return [PSCustomObject]@{
            Changed      = $false
            OldValue     = $currentValue
            NewValue     = $null
            Message      = "Failed to update tag"
            ErrorMessage = $_.Exception.Message
        }
    }
}

# ==================== Module Exports ====================

Export-ModuleMember -Function @(
    'Test-AvdAzureTagName',
    'Get-AvdScalingPlanExclusionTag',
    'Get-AvdCurrentTagValue',
    'Set-AvdVmExclusionTag'
)