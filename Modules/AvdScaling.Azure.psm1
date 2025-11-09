<#
.SYNOPSIS
    Azure authentication and context management module.

.DESCRIPTION
    Handles Azure authentication, context management, and subscription operations.
#>

Set-StrictMode -Version Latest

# Import dependencies
Import-Module (Join-Path $PSScriptRoot 'AvdScaling.Common.psm1') -Force

# ==================== Azure Authentication ====================

function Initialize-AvdAzureContext {
    <#
    .SYNOPSIS
        Initialize Azure context with appropriate authentication method.
    
    .PARAMETER UseManagedIdentity
        Use Managed Identity for authentication (Azure Automation).
    
    .PARAMETER SubscriptionId
        Target subscription ID.
    
    .PARAMETER TenantId
        Azure AD Tenant ID.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [switch]$UseManagedIdentity,
        
        [Parameter(Mandatory = $false)]
        [string]$SubscriptionId,
        
        [Parameter(Mandatory = $false)]
        [string]$TenantId
    )

    try {
        if ($UseManagedIdentity) {
            Write-AvdLog "Connecting using Managed Identity..." -Level INFO
            if ($TenantId) {
                Connect-AzAccount -Identity -Tenant $TenantId -ErrorAction Stop | Out-Null
            } else {
                Connect-AzAccount -Identity -ErrorAction Stop | Out-Null
            }
        } else {
            $currentContext = Get-AzContext -ErrorAction SilentlyContinue
            if (-not $currentContext) {
                Write-AvdLog "No Azure context found. Initiating interactive login..." -Level INFO
                if ($TenantId) {
                    Connect-AzAccount -Tenant $TenantId -ErrorAction Stop | Out-Null
                } else {
                    Connect-AzAccount -ErrorAction Stop | Out-Null
                }
            }
        }

        if ($SubscriptionId) {
            Write-AvdLog "Setting subscription context to: $SubscriptionId" -Level DEBUG
            Set-AzContext -SubscriptionId $SubscriptionId -ErrorAction Stop | Out-Null
        }

        $context = Get-AzContext -ErrorAction Stop
        Write-AvdLog "Azure context initialized" -Level SUCCESS
        Write-AvdLog "  Account: $($context.Account.Id)" -Level INFO
        Write-AvdLog "  Subscription: $($context.Subscription.Name) [$($context.Subscription.Id)]" -Level INFO
        Write-AvdLog "  Tenant: $($context.Tenant.Id)" -Level DEBUG

        return $context
    } catch {
        Write-AvdLog "Failed to initialize Azure context: $($_.Exception.Message)" -Level ERROR
        throw
    }
}

# ==================== Module Exports ====================

Export-ModuleMember -Function @(
    'Initialize-AvdAzureContext'
)