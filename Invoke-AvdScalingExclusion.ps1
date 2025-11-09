<#
.SYNOPSIS
    Manage Azure Virtual Desktop Scaling Plan exclusion tags on VMs.

.DESCRIPTION
    Production-ready script to add/remove AVD Scaling Plan exclusion tags.
    Entry point that orchestrates modular components.

.PARAMETER SubscriptionId
    Target Azure subscription ID.

.PARAMETER UseManagedIdentity
    Use Managed Identity for authentication (Azure Automation).

.PARAMETER TenantId
    Azure AD Tenant ID (optional).

.PARAMETER VmList
    Array of VM identifiers (names or resource IDs).

.PARAMETER VmResourceGroups
    Limit VM name resolution to specific resource groups.

.PARAMETER HostPoolResourceId
    Full resource ID of AVD Host Pool.

.PARAMETER HostPoolName
    AVD Host Pool name (requires HostPoolResourceGroup).

.PARAMETER HostPoolResourceGroup
    Resource group containing the Host Pool.

.PARAMETER ProcessAllHostPools
    Automatically discover and process ALL Host Pools in the subscription.

.PARAMETER HostPoolResourceGroups
    When using -ProcessAllHostPools, limit discovery to specific Resource Groups.

.PARAMETER HostPoolTags
    When using -ProcessAllHostPools, filter Host Pools by tags.

.PARAMETER ScalingPlanResourceId
    Full resource ID of Scaling Plan (for auto-detecting exclusion tag).

.PARAMETER ScalingPlanName
    Scaling Plan name (requires ScalingPlanResourceGroup).

.PARAMETER ScalingPlanResourceGroup
    Resource group containing the Scaling Plan.

.PARAMETER ExclusionTagName
    Name of the exclusion tag. Default: 'ExcludeFromScaling'

.PARAMETER ExclusionTagValue
    Value for the exclusion tag. Default: 'true'

.PARAMETER Action
    'Add' to exclude VMs from scaling, 'Remove' to return VMs to scaling scope.

.PARAMETER OutputCsvPath
    Path for CSV report with detailed results.

.PARAMETER IgnoreAmbiguousNames
    When VM name exists in multiple RGs, use first match instead of skipping.

.PARAMETER StopOnError
    Stop execution on first error instead of continuing.

.PARAMETER MaxRetries
    Maximum retry attempts for API calls. Default: 3

.PARAMETER RetryDelaySeconds
    Initial delay between retries (uses exponential backoff). Default: 2

.EXAMPLE
    .\Invoke-AvdScalingExclusion.ps1 -HostPoolName "hp-prod-01" -HostPoolResourceGroup "rg-avd-prod" -Action Add -WhatIf

.EXAMPLE
    .\Invoke-AvdScalingExclusion.ps1 -ProcessAllHostPools -Action Add -OutputCsvPath "C:\Reports\all-pools.csv"

.NOTES
    Author: Azure Automation Senior
    Version: 2.0
    Requires:
        - Az.Accounts (>= 2.10.0)
        - Az.Resources (>= 6.0.0)
        - Az.DesktopVirtualization (>= 4.0.0)
    Optional:
        - Az.ResourceGraph (>= 0.13.0)
#>

#Requires -Modules Az.Accounts, Az.Resources, Az.DesktopVirtualization

[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
    [Parameter(Mandatory = $false)]
    [ValidateNotNullOrEmpty()]
    [string]$SubscriptionId,

    [Parameter(Mandatory = $false)]
    [switch]$UseManagedIdentity,

    [Parameter(Mandatory = $false)]
    [string]$TenantId,

    [Parameter(Mandatory = $false)]
    [ValidateNotNullOrEmpty()]
    [string[]]$VmList,

    [Parameter(Mandatory = $false)]
    [string[]]$VmResourceGroups,

    [Parameter(Mandatory = $false)]
    [ValidatePattern('^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft\.DesktopVirtualization/hostPools/[^/]+$')]
    [string]$HostPoolResourceId,

    [Parameter(Mandatory = $false)]
    [ValidateNotNullOrEmpty()]
    [string]$HostPoolName,

    [Parameter(Mandatory = $false)]
    [ValidateNotNullOrEmpty()]
    [string]$HostPoolResourceGroup,

    [Parameter(Mandatory = $false)]
    [switch]$ProcessAllHostPools,

    [Parameter(Mandatory = $false)]
    [string[]]$HostPoolResourceGroups,

    [Parameter(Mandatory = $false)]
    [string[]]$HostPoolTags,

    [Parameter(Mandatory = $false)]
    [ValidatePattern('^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft\.DesktopVirtualization/scalingPlans/[^/]+$')]
    [string]$ScalingPlanResourceId,

    [Parameter(Mandatory = $false)]
    [ValidateNotNullOrEmpty()]
    [string]$ScalingPlanName,

    [Parameter(Mandatory = $false)]
    [ValidateNotNullOrEmpty()]
    [string]$ScalingPlanResourceGroup,

    [Parameter(Mandatory = $false)]
    [ValidateLength(1, 512)]
    [string]$ExclusionTagName = 'ExcludeFromScaling',

    [Parameter(Mandatory = $false)]
    [ValidateLength(0, 256)]
    [string]$ExclusionTagValue = 'true',

    [Parameter(Mandatory = $false)]
    [ValidateSet('Add', 'Remove')]
    [string]$Action = 'Add',

    [Parameter(Mandatory = $false)]
    [ValidateNotNullOrEmpty()]
    [string]$OutputCsvPath,

    [Parameter(Mandatory = $false)]
    [switch]$IgnoreAmbiguousNames,

    [Parameter(Mandatory = $false)]
    [switch]$StopOnError,

    [Parameter(Mandatory = $false)]
    [ValidateRange(1, 10)]
    [int]$MaxRetries = 3,

    [Parameter(Mandatory = $false)]
    [ValidateRange(1, 60)]
    [int]$RetryDelaySeconds = 2
)

begin {
    Set-StrictMode -Version Latest
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'

    # Определение пути к модулям
    $ModulePath = Join-Path -Path $PSScriptRoot -ChildPath 'Modules'
    
    # Импорт модулей
    $ModulesToImport = @(
        'AvdScaling.Common.psm1',
        'AvdScaling.Azure.psm1',
        'AvdScaling.HostPool.psm1',
        'AvdScaling.VirtualMachine.psm1',
        'AvdScaling.Tags.psm1'
    )

    foreach ($module in $ModulesToImport) {
        $modulePath = Join-Path -Path $ModulePath -ChildPath $module
        if (-not (Test-Path $modulePath)) {
            throw "Required module not found: $modulePath"
        }
        Import-Module $modulePath -Force -ErrorAction Stop
    }

    $script:StartTime = Get-Date
    Write-AvdLog "========================================" -Level INFO
    Write-AvdLog "AVD Scaling Plan Exclusion Tag Manager" -Level INFO
    Write-AvdLog "========================================" -Level INFO
    Write-AvdLog "Script started at: $($script:StartTime.ToString('yyyy-MM-dd HH:mm:ss'))" -Level INFO
}

process {
    try {
        # ==================== Step 1: Initialize Azure Context ====================
        Write-AvdLog "`n[Step 1/6] Initializing Azure context..." -Level INFO
        $context = Initialize-AvdAzureContext `
            -UseManagedIdentity:$UseManagedIdentity `
            -SubscriptionId $SubscriptionId `
            -TenantId $TenantId

        # ==================== Step 2: Determine Exclusion Tag Name ====================
        Write-AvdLog "`n[Step 2/6] Determining exclusion tag name..." -Level INFO

        if (-not $ExclusionTagName) {
            $autoDetectedTag = Get-AvdScalingPlanExclusionTag `
                -ScalingPlanResourceId $ScalingPlanResourceId `
                -ScalingPlanName $ScalingPlanName `
                -ScalingPlanResourceGroup $ScalingPlanResourceGroup `
                -MaxRetries $MaxRetries `
                -RetryDelaySeconds $RetryDelaySeconds

            if ($autoDetectedTag) {
                $ExclusionTagName = $autoDetectedTag
            } else {
                throw "ExclusionTagName not provided and could not be auto-detected from Scaling Plan."
            }
        }

        # Validate tag name
        Test-AvdAzureTagName -TagName $ExclusionTagName | Out-Null
        Write-AvdLog "Using exclusion tag: '$ExclusionTagName' = '$ExclusionTagValue'" -Level SUCCESS

        # ==================== Step 3: Collect Target VMs ====================
        Write-AvdLog "`n[Step 3/6] Collecting target VMs..." -Level INFO

        $targetVms = @()
        $metadata = @()

        # 3a. Process explicit VM list
        if ($VmList -and $VmList.Count -gt 0) {
            Write-AvdLog "Processing explicit VM list ($($VmList.Count) items)..." -Level INFO
            $vmResults = Get-AvdVmsFromList `
                -VmList $VmList `
                -VmResourceGroups $VmResourceGroups `
                -IgnoreAmbiguousNames:$IgnoreAmbiguousNames `
                -MaxRetries $MaxRetries `
                -RetryDelaySeconds $RetryDelaySeconds

            $targetVms += $vmResults.ResourceIds
            $metadata += $vmResults.Metadata
        }

        # 3b. Process Host Pool(s)
        if ($ProcessAllHostPools) {
            Write-AvdLog "Processing ALL Host Pools..." -Level INFO
            $hostPools = Get-AllAvdHostPools `
                -LimitToResourceGroups $HostPoolResourceGroups `
                -FilterByTags $HostPoolTags

            foreach ($hp in $hostPools) {
                $hpResults = Get-AvdVmsFromHostPool `
                    -HostPoolName $hp.name `
                    -HostPoolResourceGroup $hp.resourceGroup `
                    -VmResourceGroups $VmResourceGroups `
                    -IgnoreAmbiguousNames:$IgnoreAmbiguousNames `
                    -MaxRetries $MaxRetries `
                    -RetryDelaySeconds $RetryDelaySeconds

                $targetVms += $hpResults.ResourceIds
                $metadata += $hpResults.Metadata
            }
        } elseif ($HostPoolResourceId -or ($HostPoolName -and $HostPoolResourceGroup)) {
            $hpInfo = Get-AvdHostPoolInfo `
                -HostPoolResourceId $HostPoolResourceId `
                -HostPoolName $HostPoolName `
                -HostPoolResourceGroup $HostPoolResourceGroup

            if ($hpInfo) {
                $hpResults = Get-AvdVmsFromHostPool `
                    -HostPoolName $hpInfo.Name `
                    -HostPoolResourceGroup $hpInfo.ResourceGroup `
                    -VmResourceGroups $VmResourceGroups `
                    -IgnoreAmbiguousNames:$IgnoreAmbiguousNames `
                    -MaxRetries $MaxRetries `
                    -RetryDelaySeconds $RetryDelaySeconds

                $targetVms += $hpResults.ResourceIds
                $metadata += $hpResults.Metadata
            }
        }

        # Deduplicate
        $targetVms = $targetVms | Sort-Object -Unique

        if ($targetVms.Count -eq 0) {
            throw "No target VMs identified. Please provide -VmList and/or Host Pool parameters."
        }

        Write-AvdLog "Total unique VMs to process: $($targetVms.Count)" -Level SUCCESS

        # ==================== Step 4: Validate Target VMs ====================
        Write-AvdLog "`n[Step 4/6] Validating target VMs..." -Level INFO

        # ==================== Step 5: Apply Tag Changes ====================
        Write-AvdLog "`n[Step 5/6] Applying tag changes (Action: $Action)..." -Level INFO

        $results = @()
        $successCount = 0
        $failureCount = 0
        $noChangeCount = 0

        foreach ($vmResourceId in $targetVms) {
            $vmMeta = $metadata | Where-Object { $_.ResourceId -eq $vmResourceId } | Select-Object -First 1

            try {
                $result = Set-AvdVmExclusionTag `
                    -ResourceId $vmResourceId `
                    -TagName $ExclusionTagName `
                    -TagValue $ExclusionTagValue `
                    -Action $Action `
                    -MaxRetries $MaxRetries `
                    -RetryDelaySeconds $RetryDelaySeconds `
                    -WhatIf:$WhatIfPreference `
                    -Confirm:$false

                $resultEntry = [PSCustomObject]@{
                    Timestamp     = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
                    VmName        = $vmMeta.Name
                    ResourceGroup = $vmMeta.ResourceGroup
                    Subscription  = $vmMeta.Subscription
                    ResourceId    = $vmResourceId
                    Source        = $vmMeta.Source
                    Action        = $Action
                    TagName       = $ExclusionTagName
                    TagValue      = if ($Action -eq 'Add') { $ExclusionTagValue } else { '<removed>' }
                    Changed       = $result.Changed
                    OldValue      = $result.OldValue
                    NewValue      = $result.NewValue
                    Status        = if ($result.ErrorMessage) { 'FAILED' } elseif ($result.Changed) { 'CHANGED' } else { 'NO-CHANGE' }
                    Message       = $result.Message
                    ErrorDetails  = $result.ErrorMessage
                }

                $results += $resultEntry

                if ($result.ErrorMessage) {
                    $failureCount++
                    Write-AvdLog "  FAILED: [$($vmMeta.ResourceGroup)/$($vmMeta.Name)] - $($result.ErrorMessage)" -Level ERROR
                    if ($StopOnError) { throw $result.ErrorMessage }
                } elseif ($result.Changed) {
                    $successCount++
                    Write-AvdLog "  CHANGED: [$($vmMeta.ResourceGroup)/$($vmMeta.Name)] - $($result.Message)" -Level SUCCESS
                } else {
                    $noChangeCount++
                    Write-AvdLog "  NO-CHANGE: [$($vmMeta.ResourceGroup)/$($vmMeta.Name)] - $($result.Message)" -Level INFO
                }
            } catch {
                $failureCount++
                $errorMsg = $_.Exception.Message

                $results += [PSCustomObject]@{
                    Timestamp     = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
                    VmName        = $vmMeta.Name
                    ResourceGroup = $vmMeta.ResourceGroup
                    Subscription  = $vmMeta.Subscription
                    ResourceId    = $vmResourceId
                    Source        = $vmMeta.Source
                    Action        = $Action
                    TagName       = $ExclusionTagName
                    TagValue      = if ($Action -eq 'Add') { $ExclusionTagValue } else { '<removed>' }
                    Changed       = $false
                    OldValue      = $null
                    NewValue      = $null
                    Status        = 'FAILED'
                    Message       = 'Exception during tag operation'
                    ErrorDetails  = $errorMsg
                }

                Write-AvdLog "  FAILED: [$($vmMeta.ResourceGroup)/$($vmMeta.Name)] - $errorMsg" -Level ERROR
                if ($StopOnError) { throw }
            }
        }

        # ==================== Step 6: Generate Report ====================
        Write-AvdLog "`n[Step 6/6] Generating report..." -Level INFO

        if ($OutputCsvPath) {
            Export-AvdReport -Results $results -OutputPath $OutputCsvPath
        }

        # ==================== Summary ====================
        Write-AvdLog "`n========================================" -Level INFO
        Write-AvdLog "Execution Summary" -Level INFO
        Write-AvdLog "========================================" -Level INFO
        Write-AvdLog "Total VMs processed:  $($targetVms.Count)" -Level INFO
        Write-AvdLog "  Changed:            $successCount" -Level SUCCESS
        Write-AvdLog "  No change:          $noChangeCount" -Level INFO
        Write-AvdLog "  Failed:             $failureCount" -Level $(if ($failureCount -gt 0) { 'ERROR' } else { 'INFO' })

        $duration = (Get-Date) - $script:StartTime
        Write-AvdLog "Execution time:       $($duration.ToString('mm\:ss'))" -Level INFO
        Write-AvdLog "========================================" -Level INFO

        return $results

    } catch {
        Write-AvdLog "`nCRITICAL ERROR: $($_.Exception.Message)" -Level ERROR
        Write-AvdLog "Stack trace: $($_.ScriptStackTrace)" -Level DEBUG
        throw
    }
}

end {
    $endTime = Get-Date
    $totalDuration = $endTime - $script:StartTime
    Write-AvdLog "`nScript completed at: $($endTime.ToString('yyyy-MM-dd HH:mm:ss'))" -Level INFO
    Write-AvdLog "Total execution time: $($totalDuration.ToString('hh\:mm\:ss'))" -Level INFO
}