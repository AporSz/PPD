#!/usr/bin/env pwsh
# Windows (PowerShell) equivalent of scriptCuda.sh. Builds the CUDA target,
# runs one <s|c> configuration RUNS times, verifies each CUDA run against the
# sequential reference, and appends per-run plus average rows to a CSV.
#
#   nvcc must be on PATH (installed with the CUDA Toolkit, alongside MSVC).
#   Usage: .\scripts\scriptCuda.ps1 <s|c> <block> [csv-file]
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)][string]$Type,
    [Parameter(Mandatory = $true, Position = 1)][int]$Block,
    [Parameter(Position = 2)][string]$CsvFile
)

$ErrorActionPreference = 'Stop'

function Show-Usage {
    @'
Usage: scriptCuda.ps1 <s|c> <block> [csv-file]

  s        sequential CPU baseline (writes files/sequential.txt)
  c        CUDA run (verified against files/sequential.txt)
  block    tile side B for the CUDA kernel; ignored but required for 's'

Examples:
  .\scripts\scriptCuda.ps1 s 16
  .\scripts\scriptCuda.ps1 c 16 results.csv

Run generateMatrixCuda.py first to create files/date.txt and
files/ConvolutionM.txt with an odd k x k convolution matrix. The same inputs
are used for every repetition. The CUDA input uses dynamic (flat row-major)
matrix allocation.
'@ | Write-Error
    exit 2
}

$ScriptDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$ProjectDir = Split-Path -Parent $ScriptDir
$FilesDir   = Join-Path $ProjectDir 'files'
$BuildDir   = Join-Path $ProjectDir 'build'

$Type = $Type.ToLower()
$Runs = 10
if (-not $CsvFile) { $CsvFile = Join-Path $ScriptDir 'results.csv' }

if ($Type -ne 's' -and $Type -ne 'c') {
    Write-Error "Error: type must be 's' (sequential) or 'c' (CUDA)."; exit 2
}
if ($Block -le 0) { Write-Error 'Error: block must be a positive integer.'; exit 2 }

$Allocation = 'dynamic'

$DatePath = Join-Path $FilesDir 'date.txt'
$ConvPath = Join-Path $FilesDir 'ConvolutionM.txt'
if (-not (Test-Path $DatePath) -or -not (Test-Path $ConvPath)) {
    Write-Error 'Error: input matrices are missing. Run scripts/generateMatrixCuda.py first.'; exit 1
}

$dateLines = Get-Content $DatePath -TotalCount 2
$convLines = Get-Content $ConvPath -TotalCount 2
$N = [int]$dateLines[0]; $M = [int]$dateLines[1]
$KRows = [int]$convLines[0]; $KCols = [int]$convLines[1]
foreach ($d in @($N, $M, $KRows, $KCols)) {
    if ($d -le 0) { Write-Error 'Error: invalid matrix dimensions in input files.'; exit 1 }
}
if ($KRows -ne $KCols) {
    Write-Error 'Error: HW7 requires a square k x k convolution matrix.'; exit 1
}
if ($KRows % 2 -ne 1) {
    Write-Error 'Error: HW7 requires an odd convolution size k.'; exit 1
}

# Build (CMake picks up nvcc + MSVC from the environment). Release config.
cmake -S $ProjectDir -B $BuildDir -DCMAKE_BUILD_TYPE=Release
if ($LASTEXITCODE -ne 0) { throw 'CMake configure failed.' }
cmake --build $BuildDir --config Release --parallel
if ($LASTEXITCODE -ne 0) { throw 'CMake build failed.' }

# MSVC multi-config generators place the binary under a config subfolder;
# single-config generators put it directly in the build dir. Handle both.
$ProgramPath = Join-Path $BuildDir 'hw7_ppd_cuda.exe'
if (-not (Test-Path $ProgramPath)) {
    $ProgramPath = Join-Path $BuildDir 'Release/hw7_ppd_cuda.exe'
}
if (-not (Test-Path $ProgramPath)) {
    Write-Error "Error: built executable not found under $BuildDir."; exit 1
}

if (-not [System.IO.Path]::IsPathRooted($CsvFile)) {
    $CsvFile = Join-Path (Get-Location) $CsvFile
}
$csvDir = Split-Path -Parent $CsvFile
if ($csvDir -and -not (Test-Path $csvDir)) { New-Item -ItemType Directory -Path $csvDir | Out-Null }
if (-not (Test-Path $CsvFile) -or (Get-Item $CsvFile).Length -eq 0) {
    'timestamp,type,allocation,n,m,k,block,run,time_ms,kernel_ms' | Out-File -FilePath $CsvFile -Encoding ascii
}

$SeqPath = Join-Path $FilesDir 'sequential.txt'
$OutPath = Join-Path $FilesDir 'output.txt'
if ($Type -eq 's') {
    Remove-Item -Force -ErrorAction SilentlyContinue $SeqPath, $OutPath
} else {
    Remove-Item -Force -ErrorAction SilentlyContinue $OutPath
}

# Run from the build directory so the program's ../files/ resolution points at
# the project-level files/ directory, matching the Linux runner.
$WorkDir = $BuildDir

# The program prints one numeric value for sequential, and
# "total_gpu_ms <x>  kernel_ms <y>" for CUDA.
function Get-Time([string]$line) {
    if ($line -like 'total_gpu_ms*') { return ($line -split '\s+')[1] }
    return $line
}
function Get-Kernel([string]$line) {
    if ($line -like 'total_gpu_ms*') { return ($line -split '\s+')[3] }
    return $line
}
function Test-Number([string]$s) {
    return $s -match '^([0-9]+([.][0-9]*)?|[.][0-9]+)([eE][+-]?[0-9]+)?$'
}
function Test-SameFile([string]$a, [string]$b) {
    if (-not (Test-Path $a) -or -not (Test-Path $b)) { return $false }
    $ha = (Get-FileHash $a -Algorithm SHA256).Hash
    $hb = (Get-FileHash $b -Algorithm SHA256).Hash
    return $ha -eq $hb
}
function Invoke-Program([string]$t, [int]$b) {
    Push-Location $WorkDir
    try { return (& $ProgramPath $t $b 2>&1 | Select-Object -Last 1 | Out-String).Trim() }
    finally { Pop-Location }
}

if ($Type -ne 's' -and (-not (Test-Path $SeqPath) -or (Get-Item $SeqPath).Length -eq 0)) {
    Write-Host 'Generating sequential reference before timing CUDA runs.'
    $baselineLine = Invoke-Program 's' $Block
    $baselineResult = Get-Time $baselineLine
    if (-not (Test-Number $baselineResult) -or
        -not (Test-Path $SeqPath) -or (Get-Item $SeqPath).Length -eq 0 -or
        -not (Test-Path $OutPath) -or (Get-Item $OutPath).Length -eq 0 -or
        -not (Test-SameFile $SeqPath $OutPath)) {
        Write-Error 'Error: could not generate a valid sequential reference.'; exit 1
    }
}

$Times = @()
$KernelTimes = @()
for ($run = 1; $run -le $Runs; $run++) {
    Write-Host "Run $run/$Runs`: type=$Type block=$Block allocation=$Allocation"
    $line = Invoke-Program $Type $Block
    $result = Get-Time $line
    $kernel = Get-Kernel $line
    if (-not (Test-Number $result)) {
        Write-Error "Error: program did not return a valid execution-time value: $line"; exit 1
    }
    if ($Type -eq 's') {
        if (-not (Test-Path $SeqPath) -or (Get-Item $SeqPath).Length -eq 0) {
            Write-Error "Error: sequential execution did not produce a reference on run $run."; exit 1
        }
    } else {
        if (-not (Test-Path $SeqPath) -or (Get-Item $SeqPath).Length -eq 0 -or
            -not (Test-Path $OutPath) -or (Get-Item $OutPath).Length -eq 0) {
            Write-Error "Error: missing output or sequential reference on run $run."; exit 1
        }
    }
    if (-not (Test-SameFile $SeqPath $OutPath)) {
        Write-Error "Error: output differs from the sequential reference on run $run."; exit 1
    }

    $Times += [double]$result
    $KernelTimes += [double]$kernel
    $ts = Get-Date -Format o
    "$ts,$Type,$Allocation,$N,$M,$KRows,$Block,$run,$result,$kernel" |
        Out-File -FilePath $CsvFile -Append -Encoding ascii
}

$Average = ($Times | Measure-Object -Average).Average
$KernelAverage = ($KernelTimes | Measure-Object -Average).Average
$avgStr = '{0:F6}' -f $Average
$kavgStr = '{0:F6}' -f $KernelAverage
$ts = Get-Date -Format o
"$ts,$Type,$Allocation,$N,$M,$KRows,$Block,average,$avgStr,$kavgStr" |
    Out-File -FilePath $CsvFile -Append -Encoding ascii
Write-Host "Average execution time: $avgStr ms"
Write-Host "Results appended to $CsvFile"
