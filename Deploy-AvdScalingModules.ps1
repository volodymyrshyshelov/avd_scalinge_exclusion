<#
.SYNOPSIS
    Deployment and validation script for AVD Scaling Exclusion modular solution.

.DESCRIPTION
    Validates module structure, checks dependencies, and runs basic tests.

.PARAMETER TargetPath
    Path where modules should be deployed/validated. Default: current directory.

.PARAMETER RunTests
    Execute basic validation tests on all modules.

.PARAMETER CheckDependencies
    Verify required PowerShell modules are installed.

.EXAMPLE
    .\Deploy-AvdScalingModules.ps1 -CheckDependencies -RunTests

.EXAMPLE
    .\Deploy-AvdScalingModules.ps1 -TargetPath "C:\Scripts\AvdScaling" -RunTests
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$TargetPath = $PSScriptRoot,
    
    [Parameter(Mandatory = $false)]
    [switch]$RunTests,
    
    [Parameter(Mandatory = $false)]
    [switch]$CheckDependencies
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ==================== Logging ====================

function Write-DeployLog {
    param(
        [string]$Message,
        [ValidateSet('INFO', 'SUCCESS', 'WARN', 'ERROR')]
        [string]$Level = 'INFO'
    )
    
    $color = switch ($Level) {
        'INFO' { 'Cyan' }
        'SUCCESS' { 'Green' }
        'WARN' { 'Yellow' }
        'ERROR' { 'Red' }
    }
    
    $prefix = switch ($Level) {
        'INFO' { '[ℹ]' }
        'SUCCESS' { '[✓]' }
        'WARN' { '[⚠]' }
        'ERROR' { '[✗]' }
    }
    
    Write-Host "$prefix $Message" -ForegroundColor $color
}

# ==================== Structure Validation ====================

function Test-ModuleStructure {
    param([string]$BasePath)
    
    Write-DeployLog "Validating module structure..." -Level INFO
    
    $requiredFiles = @(
        'Invoke-AvdScalingExclusion.ps1',
        'Modules\AvdScaling.Common.psm1',
        'Modules\AvdScaling.Azure.psm1',
        'Modules\AvdScaling.HostPool.psm1',
        'Modules\AvdScaling.VirtualMachine.psm1',
        'Modules\AvdScaling.Tags.psm1'
    )
    
    $allValid = $true
    foreach ($file in $requiredFiles) {
        $fullPath = Join-Path $BasePath $file
        if (Test-Path $fullPath) {
            Write-DeployLog "  Found: $file" -Level SUCCESS
        } else {
            Write-DeployLog "  Missing: $file" -Level ERROR
            $allValid = $false
        }
    }
    
    return $allValid
}

# ==================== Dependency Check ====================

function Test-RequiredModules {
    Write-DeployLog "Checking required PowerShell modules..." -Level INFO
    
    $requiredModules = @(
        @{ Name = 'Az.Accounts'; MinVersion = '2.10.0'; Required = $true },
        @{ Name = 'Az.Resources'; MinVersion = '6.0.0'; Required = $true },
        @{ Name = 'Az.DesktopVirtualization'; MinVersion = '4.0.0'; Required = $true },
        @{ Name = 'Az.ResourceGraph'; MinVersion = '0.13.0'; Required = $false }
    )
    
    $allInstalled = $true
    
    foreach ($module in $requiredModules) {
        $installed = Get-Module -ListAvailable -Name $module.Name | 
            Where-Object { $_.Version -ge [version]$module.MinVersion } |
            Select-Object -First 1
        
        if ($installed) {
            $status = if ($module.Required) { 'SUCCESS' } else { 'SUCCESS' }
            Write-DeployLog "  $($module.Name) v$($installed.Version) installed" -Level $status
        } else {
            if ($module.Required) {
                Write-DeployLog "  $($module.Name) >= v$($module.MinVersion) REQUIRED but not found" -Level ERROR
                $allInstalled = $false
            } else {
                Write-DeployLog "  $($module.Name) >= v$($module.MinVersion) optional (recommended)" -Level WARN
            }
        }
    }
    
    if (-not $allInstalled) {
        Write-DeployLog "`nInstall missing modules with:" -Level INFO
        Write-Host "  Install-Module Az.Accounts -MinimumVersion 2.10.0" -ForegroundColor Gray
        Write-Host "  Install-Module Az.Resources -MinimumVersion 6.0.0" -ForegroundColor Gray
        Write-Host "  Install-Module Az.DesktopVirtualization -MinimumVersion 4.0.0" -ForegroundColor Gray
        Write-Host "  Install-Module Az.ResourceGraph -MinimumVersion 0.13.0  # Optional" -ForegroundColor Gray
    }
    
    return $allInstalled
}

# ==================== Module Import Tests ====================

function Test-ModuleImports {
    param([string]$BasePath)
    
    Write-DeployLog "Testing module imports..." -Level INFO
    
    $modulePath = Join-Path $BasePath 'Modules'
    $modules = @(
        'AvdScaling.Common.psm1',
        'AvdScaling.Azure.psm1',
        'AvdScaling.HostPool.psm1',
        'AvdScaling.VirtualMachine.psm1',
        'AvdScaling.Tags.psm1'
    )
    
    $allValid = $true
    
    foreach ($module in $modules) {
        $fullPath = Join-Path $modulePath $module
        try {
            Import-Module $fullPath -Force -ErrorAction Stop
            
            # Get exported functions
            $exportedFunctions = (Get-Module ($module -replace '\.psm1$', '')).ExportedFunctions.Keys
            $functionCount = $exportedFunctions.Count
            
            Write-DeployLog "  $module imported successfully ($functionCount functions)" -Level SUCCESS
            
            # Remove module after test
            Remove-Module ($module -replace '\.psm1$', '') -ErrorAction SilentlyContinue
        } catch {
            Write-DeployLog "  $module import failed: $($_.Exception.Message)" -Level ERROR
            $allValid = $false
        }
    }
    
    return $allValid
}

# ==================== Function Export Tests ====================

function Test-ModuleExports {
    param([string]$BasePath)
    
    Write-DeployLog "Validating module exports..." -Level INFO
    
    $modulePath = Join-Path $BasePath 'Modules'
    
    $expectedExports = @{
        'AvdScaling.Common.psm1' = @(
            'Write-AvdLog', 'Invoke-AvdWithRetry', 'ConvertFrom-AvdAzureResourceId',
            'Search-AvdAzGraphAllItems', 'Initialize-AvdResourceGraph', 'Export-AvdReport'
        )
        'AvdScaling.Azure.psm1' = @('Initialize-AvdAzureContext')
        'AvdScaling.HostPool.psm1' = @(
            'Get-AllAvdHostPools', 'Get-AvdHostPoolInfo', 'Get-AvdSessionHostVmNames'
        )
        'AvdScaling.VirtualMachine.psm1' = @(
            'Split-AvdVmInput', 'Resolve-AvdVmResourceIds', 'Resolve-AvdAmbiguousVmNames',
            'Get-AvdVmsFromList', 'Get-AvdVmsFromHostPool'
        )
        'AvdScaling.Tags.psm1' = @(
            'Test-AvdAzureTagName', 'Get-AvdScalingPlanExclusionTag',
            'Get-AvdCurrentTagValue', 'Set-AvdVmExclusionTag'
        )
    }
    
    $allValid = $true
    
    foreach ($module in $expectedExports.Keys) {
        $fullPath = Join-Path $modulePath $module
        try {
            Import-Module $fullPath -Force -ErrorAction Stop
            $moduleName = $module -replace '\.psm1$', ''
            $exportedFunctions = (Get-Module $moduleName).ExportedFunctions.Keys
            
            foreach ($expectedFunction in $expectedExports[$module]) {
                if ($exportedFunctions -contains $expectedFunction) {
                    Write-DeployLog "  ✓ $expectedFunction" -Level SUCCESS
                } else {
                    Write-DeployLog "  ✗ $expectedFunction (not exported)" -Level ERROR
                    $allValid = $false
                }
            }
            
            Remove-Module $moduleName -ErrorAction SilentlyContinue
        } catch {
            Write-DeployLog "  Module $module validation failed: $($_.Exception.Message)" -Level ERROR
            $allValid = $false
        }
    }
    
    return $allValid
}

# ==================== Syntax Validation ====================

function Test-ScriptSyntax {
    param([string]$BasePath)
    
    Write-DeployLog "Validating PowerShell syntax..." -Level INFO
    
    $allFiles = @(
        'Invoke-AvdScalingExclusion.ps1',
        'Modules\AvdScaling.Common.psm1',
        'Modules\AvdScaling.Azure.psm1',
        'Modules\AvdScaling.HostPool.psm1',
        'Modules\AvdScaling.VirtualMachine.psm1',
        'Modules\AvdScaling.Tags.psm1'
    )
    
    $allValid = $true
    
    foreach ($file in $allFiles) {
        $fullPath = Join-Path $BasePath $file
        try {
            $null = [System.Management.Automation.PSParser]::Tokenize(
                (Get-Content $fullPath -Raw), 
                [ref]$null
            )
            Write-DeployLog "  $file - syntax OK" -Level SUCCESS
        } catch {
            Write-DeployLog "  $file - syntax error: $($_.Exception.Message)" -Level ERROR
            $allValid = $false
        }
    }
    
    return $allValid
}

# ==================== Main Execution ====================

Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host "AVD Scaling Exclusion - Deployment Check" -ForegroundColor Cyan
Write-Host "========================================`n" -ForegroundColor Cyan

$validationResults = @{
    Structure = $false
    Dependencies = $false
    Imports = $false
    Exports = $false
    Syntax = $false
}

# 1. Validate structure
$validationResults.Structure = Test-ModuleStructure -BasePath $TargetPath

if (-not $validationResults.Structure) {
    Write-DeployLog "`nStructure validation failed. Cannot continue." -Level ERROR
    exit 1
}

Write-Host ""

# 2. Check dependencies (if requested)
if ($CheckDependencies) {
    $validationResults.Dependencies = Test-RequiredModules
    Write-Host ""
}

# 3. Run tests (if requested)
if ($RunTests) {
    $validationResults.Syntax = Test-ScriptSyntax -BasePath $TargetPath
    Write-Host ""
    
    $validationResults.Imports = Test-ModuleImports -BasePath $TargetPath
    Write-Host ""
    
    $validationResults.Exports = Test-ModuleExports -BasePath $TargetPath
    Write-Host ""
}

# ==================== Summary ====================

Write-Host "========================================" -ForegroundColor Cyan
Write-Host "Validation Summary" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan

$results = @(
    @{ Name = "Module Structure"; Result = $validationResults.Structure }
)

if ($CheckDependencies) {
    $results += @{ Name = "Dependencies"; Result = $validationResults.Dependencies }
}

if ($RunTests) {
    $results += @(
        @{ Name = "Syntax Validation"; Result = $validationResults.Syntax },
        @{ Name = "Module Imports"; Result = $validationResults.Imports },
        @{ Name = "Function Exports"; Result = $validationResults.Exports }
    )
}

foreach ($result in $results) {
    $status = if ($result.Result) { "PASS" } else { "FAIL" }
    $color = if ($result.Result) { "Green" } else { "Red" }
    Write-Host "$($result.Name.PadRight(20)): " -NoNewline
    Write-Host $status -ForegroundColor $color
}

Write-Host ""

# Overall result
$allPassed = $results | ForEach-Object { $_.Result } | Where-Object { $_ -eq $false } | Measure-Object | Select-Object -ExpandProperty Count
if ($allPassed -eq 0) {
    Write-DeployLog "All validations passed! ✓" -Level SUCCESS
    Write-Host "`nYou can now run:" -ForegroundColor Cyan
    Write-Host "  .\Invoke-AvdScalingExclusion.ps1 -WhatIf" -ForegroundColor Gray
    exit 0
} else {
    Write-DeployLog "Some validations failed. Review errors above." -Level ERROR
    exit 1
}