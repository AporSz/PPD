#!/usr/bin/env pwsh
# Windows (PowerShell) equivalent of run_all_cuda.sh. Sweeps the sequential
# baseline and the CUDA convolution over the HW7 matrix/kernel sizes, 10 runs
# each, and writes the per-configuration average rows to all_results.csv.
#
#   Usage: .\scripts\run_all_cuda.ps1 [-StartId <int>] [-DryRun]
[CmdletBinding()]
param(
    [int]$StartId = 1,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

$ScriptDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$ProjectDir = Split-Path -Parent $ScriptDir
$Generator  = Join-Path $ScriptDir 'generateMatrixCuda.py'
$Runner     = Join-Path $ScriptDir 'scriptCuda.ps1'

# Each case: n, m, k, and the list of tile sizes B for the CUDA runs. The
# sequential baseline uses block=1 (ignored by 's' but kept for a uniform CSV).
# Sizes cover: tiny (tiles smaller than halo for k=5), non-square, and
# dimensions not divisible by B.
$MatrixCases = @(
    @{ n = 10;    m = 10;    k = 3; blocks = @(8, 16) },
    @{ n = 10;    m = 10;    k = 5; blocks = @(8, 16) },
    @{ n = 10;    m = 10000; k = 3; blocks = @(16, 32) },
    @{ n = 10000; m = 10;    k = 3; blocks = @(16, 32) },
    @{ n = 1000;  m = 1000;  k = 3; blocks = @(16, 32) },
    @{ n = 1000;  m = 1000;  k = 5; blocks = @(16, 32) },
    @{ n = 1024;  m = 1000;  k = 3; blocks = @(16) }
)
$ExecutorTypes = @('s', 'c')

$ConfigurationCount = 0
foreach ($case in $MatrixCases) {
    foreach ($type in $ExecutorTypes) {
        if ($type -eq 's') { $ConfigurationCount++ }
        else { $ConfigurationCount += $case.blocks.Count }
    }
}

if ($StartId -lt 1 -or $StartId -gt $ConfigurationCount) {
    Write-Error "Error: start ID must be between 1 and $ConfigurationCount."; exit 2
}

$RemainingCount = $ConfigurationCount - $StartId + 1
if ($DryRun) {
    Write-Host "Dry run: configurations $StartId-$ConfigurationCount ($RemainingCount total), 10 executions each."
    exit 0
}

$ResultsFile = Join-Path $ProjectDir 'all_results.csv'
$TempDir = Join-Path ([System.IO.Path]::GetTempPath()) ([System.IO.Path]::GetRandomFileName())
New-Item -ItemType Directory -Path $TempDir | Out-Null
$CsvHeader = 'timestamp,type,allocation,n,m,k,block,run,time_ms,kernel_ms'
try {
    if ($StartId -eq 1) {
        $CsvHeader | Out-File -FilePath $ResultsFile -Encoding ascii
    } elseif ((Test-Path $ResultsFile) -and (Get-Item $ResultsFile).Length -gt 0) {
        $existingHeader = Get-Content $ResultsFile -TotalCount 1
        if ($existingHeader -ne $CsvHeader) {
            Write-Error "Error: cannot resume because $ResultsFile has an unexpected CSV header."; exit 1
        }
    } else {
        Write-Error "Error: cannot resume because $ResultsFile does not exist or is empty. Run from configuration 1 first."; exit 1
    }

    $DatePath = Join-Path $ProjectDir 'files/date.txt'
    $ConvPath = Join-Path $ProjectDir 'files/ConvolutionM.txt'

    $configuration = 0
    foreach ($case in $MatrixCases) {
        $n = $case.n; $m = $case.m; $k = $case.k
        $inputsGenerated = $false

        foreach ($type in $ExecutorTypes) {
            if ($type -eq 's') { $blockList = @(1) } else { $blockList = $case.blocks }

            foreach ($block in $blockList) {
                $configuration++
                if ($configuration -lt $StartId) { continue }

                if (-not $inputsGenerated) {
                    $reuseInputs = $false
                    if ($StartId -gt 1 -and (Test-Path $DatePath) -and (Test-Path $ConvPath)) {
                        $d = Get-Content $DatePath -TotalCount 2
                        $c = Get-Content $ConvPath -TotalCount 2
                        if ([int]$d[0] -eq $n -and [int]$d[1] -eq $m -and
                            [int]$c[0] -eq $k -and [int]$c[1] -eq $k) {
                            $reuseInputs = $true
                        }
                    }

                    if ($reuseInputs) {
                        Write-Host "Reusing inputs for ${n}x${m}, kernel ${k}x${k}"
                    } else {
                        Write-Host "Generating inputs for ${n}x${m}, kernel ${k}x${k}"
                        python $Generator $n $m $k
                        if ($LASTEXITCODE -ne 0) { throw "Generator failed for ${n}x${m} k=$k." }
                    }
                    $inputsGenerated = $true
                }

                $csvFile = Join-Path $TempDir "result-$configuration.csv"
                $logFile = Join-Path $TempDir 'run.log'

                Write-Host "[$configuration/$ConfigurationCount] type=$type block=$block matrix=${n}x${m} k=$k"
                & $Runner $type $block $csvFile *> $logFile
                if ($LASTEXITCODE -ne 0) {
                    Get-Content $logFile | Write-Error
                    Write-Error "Error: benchmark failed for type=$type block=$block, matrix=${n}x${m} k=$k."; exit 1
                }

                $averageRows = Get-Content $csvFile | Where-Object { ($_ -split ',')[7] -eq 'average' }
                if (@($averageRows).Count -ne 1) {
                    Get-Content $logFile | Write-Error
                    Write-Error "Error: expected exactly one average row in $csvFile."; exit 1
                }
                $averageRows | Out-File -FilePath $ResultsFile -Append -Encoding ascii
                Get-Content $logFile -Tail 2
            }
        }
    }

    Write-Host "Completed configurations $StartId-$ConfigurationCount ($RemainingCount total, 10 runs each)."
    Write-Host "Average results written to $ResultsFile"
}
finally {
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $TempDir
}
