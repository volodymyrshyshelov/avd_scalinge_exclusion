<#
.SYNOPSIS
    Common utilities module for AVD Scaling Exclusion operations.

.DESCRIPTION
    Provides logging, retry logic, parsing, and reporting functions.
#>

Set-StrictMode -Version Latest

# ==================== Logging Functions ====================

function Write-AvdLog {
    <#
    .SYNOPSIS
        Centralized logging function with color-coded output.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,
        
        [Parameter(Mandatory = $false)]
        [ValidateSet('INFO', 'WARN', 'ERROR', 'SUCCESS', 'DEBUG')]
        [string]$Level = 'INFO'
    )

    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $color = switch ($Level) {
        'INFO' { 'Cyan' }
        'WARN' { 'Yellow' }
        'ERROR' { 'Red' }
        'SUCCESS' { 'Green' }
        'DEBUG' { 'Gray' }
    }

    $formattedMsg = "[$timestamp] [$Level] $Message"
    Write-Host $formattedMsg -ForegroundColor $color

    # Also write to verbose stream for Azure Automation logs
    if ($Level -eq 'DEBUG' -and $PSCmdlet.MyInvocation.BoundParameters['Verbose']) {
        Write-Verbose $Message
    }
}

# ==================== Retry Logic ====================

function Invoke-AvdWithRetry {
    <#
    .SYNOPSIS
        Execute scriptblock with retry logic and exponential backoff.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [scriptblock]$ScriptBlock,
        
        [Parameter(Mandatory = $false)]
        [int]$MaxAttempts = 3,
        
        [Parameter(Mandatory = $false)]
        [int]$InitialDelaySeconds = 2,
        
        [Parameter(Mandatory = $false)]
        [string]$OperationName = "Operation"
    )

    $attempt = 1
    $delay = $InitialDelaySeconds

    while ($attempt -le $MaxAttempts) {
        try {
            Write-AvdLog "Executing $OperationName (attempt $attempt/$MaxAttempts)" -Level DEBUG
            $result = & $ScriptBlock
            if ($attempt -gt 1) {
                Write-AvdLog "$OperationName succeeded after $attempt attempts" -Level SUCCESS
            }
            return $result
        } catch {
            if ($attempt -ge $MaxAttempts) {
                Write-AvdLog "$OperationName failed after $MaxAttempts attempts: $($_.Exception.Message)" -Level ERROR
                throw
            }

            Write-AvdLog "$OperationName failed (attempt $attempt/$MaxAttempts): $($_.Exception.Message)" -Level WARN
            Write-AvdLog "Retrying in $delay seconds..." -Level WARN
            Start-Sleep -Seconds $delay

            $attempt++
            $delay = [Math]::Min($delay * 2, 60)  # Exponential backoff, max 60s
        }
    }
}

# ==================== Resource ID Parsing ====================

function ConvertFrom-AvdAzureResourceId {
    <#
    .SYNOPSIS
        Parse Azure Resource ID into components.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ResourceId
    )

    if ($ResourceId -notmatch '^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/.+$') {
        return $null
    }

    try {
        $parts = $ResourceId.Trim('/') -split '/'
        $parsed = @{
            SubscriptionId = $parts[1]
            ResourceGroup  = $parts[3]
            Provider       = $parts[5]
            ResourceType   = ($parts[5..($parts.Length - 2)] -join '/')
            ResourceName   = $parts[-1]
            FullPath       = $ResourceId
        }
        return [PSCustomObject]$parsed
    } catch {
        Write-AvdLog "Failed to parse resource ID: $ResourceId" -Level ERROR
        return $null
    }
}

# ==================== Resource Graph Helper ====================

function Search-AvdAzGraphAllItems {
    <#
    .SYNOPSIS
        Execute Azure Resource Graph query with automatic pagination.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Query,
        
        [Parameter(Mandatory = $false)]
        [string]$ProgressItemName = "items"
    )

    try {
        [System.Collections.ArrayList]$data = [System.Collections.ArrayList]::new()
        
        Write-AvdLog "Executing Azure Resource Graph query..." -Level DEBUG
        $result = Search-AzGraph -Query $Query -First 1000 -ErrorAction Stop
        $null = $data.AddRange($result.Data)
        
        # Handle pagination
        while ($null -ne $result.SkipToken) {
            $count = $data.Count
            if ($count % 1000 -eq 0) {
                Write-AvdLog "  Retrieved $count $ProgressItemName..." -Level DEBUG
            }
            $result = Search-AzGraph -Query $Query -First 1000 -SkipToken $result.SkipToken -ErrorAction Stop
            $null = $data.AddRange($result.Data)
        }
        
        $count = $data.Count
        Write-AvdLog "Retrieved total of $count $ProgressItemName" -Level SUCCESS
        return $data
    } catch {
        Write-AvdLog "Azure Resource Graph query failed: $($_.Exception.Message)" -Level ERROR
        throw
    }
}

# ==================== Resource Graph Detection ====================

function Initialize-AvdResourceGraph {
    <#
    .SYNOPSIS
        Detect and initialize Azure Resource Graph module.
    #>
    [CmdletBinding()]
    param()

    try {
        if (Get-Module -ListAvailable -Name Az.ResourceGraph) {
            Import-Module Az.ResourceGraph -ErrorAction Stop
            Write-AvdLog "Az.ResourceGraph module loaded - using fast VM resolution" -Level DEBUG
            return $true
        } else {
            Write-AvdLog "Az.ResourceGraph not available - using Az.Resources fallback" -Level DEBUG
            return $false
        }
    } catch {
        Write-AvdLog "Failed to load Az.ResourceGraph: $($_.Exception.Message)" -Level DEBUG
        return $false
    }
}

# ==================== Reporting ====================

function Export-AvdReport {
    <#
    .SYNOPSIS
        Export results to CSV report.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [object[]]$Results,
        
        [Parameter(Mandatory = $true)]
        [string]$OutputPath
    )

    try {
        $Results | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8 -Force
        Write-AvdLog "CSV report saved to: $OutputPath" -Level SUCCESS
    } catch {
        Write-AvdLog "Failed to save CSV report: $($_.Exception.Message)" -Level ERROR
    }
}

# ==================== Module Exports ====================

Export-ModuleMember -Function @(
    'Write-AvdLog',
    'Invoke-AvdWithRetry',
    'ConvertFrom-AvdAzureResourceId',
    'Search-AvdAzGraphAllItems',
    'Initialize-AvdResourceGraph',
    'Export-AvdReport'
)