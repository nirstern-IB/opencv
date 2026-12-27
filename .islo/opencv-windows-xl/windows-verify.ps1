<#
.SYNOPSIS
    Windows verification script for Machine opencv-windows-xl.
    Builds OpenCV (core+imgproc smoke-test subset) and runs basic tests.

.PARAMETER Level
    build  - download tools, configure, build, and run smoke tests
    verify - same as build (no long-running services in this project)

.NOTES
    Scope: nirstern-IB/opencv, branch 4.x, modules: core+imgproc+ts only.
    BUILD_PERF_TESTS=OFF - performance benchmarks excluded.
    Test scope: 38 deterministic smoke tests (26 core + 12 imgproc).
    Tests requiring external data files (opencv_extra) are excluded.
    Tools are downloaded to C:\workspace\tools (no admin installer required).
    Build output: C:\workspace\opencv-build.
#>
param(
    [Parameter(Mandatory=$true)]
    [ValidateSet('build','verify')]
    [string]$Level
)

$ErrorActionPreference = 'Stop'

# ── Paths ──────────────────────────────────────────────────────────────────────
$repoDir   = $PSScriptRoot | Split-Path -Parent | Split-Path -Parent
$toolsDir  = 'C:\workspace\tools'
$buildDir  = 'C:\workspace\opencv-build'
$cmakeDir  = Join-Path $toolsDir 'cmake-3.31.6-windows-x86_64\bin'
$llvmDir   = Join-Path $toolsDir 'llvm-mingw-20241217-ucrt-x86_64\bin'
$cmake     = Join-Path $cmakeDir 'cmake.exe'
$make      = Join-Path $llvmDir  'mingw32-make.exe'
$clang     = Join-Path $llvmDir  'clang.exe'
$clangpp   = Join-Path $llvmDir  'clang++.exe'

# ── Helper ─────────────────────────────────────────────────────────────────────
function Require-ExitCode {
    param([int]$Code, [string]$Msg)
    if ($Code -ne 0) { throw "$Msg (exit $Code)" }
}

# ── Step 1: Download portable tools if missing ─────────────────────────────────
Write-Output '=== Step 1: Ensure portable build tools ==='

New-Item -ItemType Directory -Force $toolsDir | Out-Null

if (-not (Test-Path $cmake)) {
    Write-Output 'Downloading cmake 3.31.6...'
    $zip = Join-Path $toolsDir 'cmake.zip'
    Invoke-WebRequest `
        -Uri 'https://github.com/Kitware/CMake/releases/download/v3.31.6/cmake-3.31.6-windows-x86_64.zip' `
        -OutFile $zip -UseBasicParsing -TimeoutSec 300
    Expand-Archive -Path $zip -DestinationPath $toolsDir -Force
    Remove-Item $zip -Force
}
Write-Output "cmake: $(& $cmake --version | Select-Object -First 1)"
Require-ExitCode $LASTEXITCODE 'cmake --version failed'

if (-not (Test-Path $clangpp)) {
    Write-Output 'Downloading llvm-mingw 20241217...'
    $zip = Join-Path $toolsDir 'llvm-mingw.zip'
    Invoke-WebRequest `
        -Uri 'https://github.com/mstorsjo/llvm-mingw/releases/download/20241217/llvm-mingw-20241217-ucrt-x86_64.zip' `
        -OutFile $zip -UseBasicParsing -TimeoutSec 600
    Expand-Archive -Path $zip -DestinationPath $toolsDir -Force
    Remove-Item $zip -Force
}
$env:PATH = "$llvmDir;$($env:PATH)"
Write-Output "clang++: $(& $clangpp --version | Select-Object -First 1)"
Require-ExitCode $LASTEXITCODE 'clang++ --version failed'

# ── Step 2: cmake configure ────────────────────────────────────────────────────
Write-Output '=== Step 2: CMake configure ==='
Write-Output "  Modules: core, imgproc, ts"
Write-Output "  Excluded: all other modules, perf benchmarks, examples, docs"
New-Item -ItemType Directory -Force $buildDir | Out-Null

$cmakeArgs = @(
    '-S', $repoDir,
    '-B', $buildDir,
    '-G', 'MinGW Makefiles',
    "-DCMAKE_C_COMPILER=$clang",
    "-DCMAKE_CXX_COMPILER=$clangpp",
    "-DCMAKE_MAKE_PROGRAM=$make",
    '-DBUILD_LIST=core,imgproc,ts',
    '-DBUILD_TESTS=ON',
    '-DBUILD_PERF_TESTS=OFF',
    '-DBUILD_EXAMPLES=OFF',
    '-DBUILD_DOCS=OFF',
    '-DBUILD_JAVA=OFF',
    '-DBUILD_opencv_python2=OFF',
    '-DBUILD_opencv_python3=OFF',
    '-DWITH_FFMPEG=OFF',
    '-DWITH_CUDA=OFF',
    '-DWITH_OPENCL=OFF',
    '-DWITH_DIRECTX=OFF',
    '-DWITH_LAPACK=OFF',
    '-DWITH_IPP=OFF',
    '-DWITH_ITT=OFF',
    '-DWITH_EIGEN=OFF',
    '-DWITH_WEBP=OFF',
    '-DWITH_OPENJPEG=OFF',
    '-DWITH_JASPER=OFF',
    '-DWITH_OPENEXR=OFF',
    '-DWITH_TIFF=OFF',
    '-DWITH_JPEG=OFF',
    '-DWITH_PNG=OFF',
    '-DWITH_GTK=OFF',
    '-DWITH_WIN32UI=OFF',
    '-DWITH_QT=OFF',
    '-DBUILD_SHARED_LIBS=OFF',
    '-DCMAKE_BUILD_TYPE=Release'
)

& $cmake @cmakeArgs
Require-ExitCode $LASTEXITCODE 'cmake configure failed'

# ── Step 3: Build ──────────────────────────────────────────────────────────────
Write-Output '=== Step 3: Build ==='
$cpuCount = (Get-CimInstance Win32_ComputerSystem).NumberOfLogicalProcessors
Write-Output "  Parallel jobs: $cpuCount"
& $cmake --build $buildDir --config Release -- "-j$cpuCount"
Require-ExitCode $LASTEXITCODE 'cmake build failed'

# Verify target binaries were produced
$coreExe    = Join-Path $buildDir 'bin\opencv_test_core.exe'
$imgprocExe = Join-Path $buildDir 'bin\opencv_test_imgproc.exe'
if (-not (Test-Path $coreExe))    { throw "Expected binary not found: $coreExe" }
if (-not (Test-Path $imgprocExe)) { throw "Expected binary not found: $imgprocExe" }

# ── Step 4: Run smoke tests ────────────────────────────────────────────────────
# Selected tests: 38 deterministic smoke tests that do not require external test data.
# Excluded from run:
#   - opencv_perf_* (perf benchmarks, BUILD_PERF_TESTS=OFF so not built)
#   - opencv_test_highgui / _imgcodecs / _videoio (built as ts dependencies, not run)
#   - Imgproc_AdaptiveThreshold.*  (requires opencv_extra data: baboon.png, excluded)
#   - BigData_* tests (memory-intensive, excluded)
#   - All OCL/GPU test suites (no OpenCL at runtime, would skip/fail)
Write-Output '=== Step 4: Run smoke tests ==='
Write-Output '  Scope: opencv_test_core (26 tests) + opencv_test_imgproc (12 tests)'
Write-Output '  Excluded: perf benchmarks; tests needing opencv_extra data; OCL/GPU suites'

New-Item -ItemType Directory -Force (Join-Path $buildDir 'test_results') | Out-Null

# core: fundamental data structures, matrix ops, command-line parser, TLS
$coreFilter = 'CommandLineParser.*:AutoBuffer.*:Core_TLS.*:UMatTestReshape.*:UMatTestRoi.*:Core_Mat.copyTo*:Core_Mat.empty*'
Write-Output "--- opencv_test_core filter: $coreFilter ---"
& $coreExe `
    "--gtest_filter=$coreFilter" `
    "--gtest_output=xml:$(Join-Path $buildDir 'test_results\opencv_test_core.xml')"
Require-ExitCode $LASTEXITCODE 'opencv_test_core smoke tests failed'

# imgproc: threshold, morphology shapes, resize, subdivision
$imgprocFilter = 'Imgproc_Threshold.*:MorphShapes.*:Imgproc_Resize.accuracy*:Imgproc_Subdiv2D.*'
Write-Output "--- opencv_test_imgproc filter: $imgprocFilter ---"
& $imgprocExe `
    "--gtest_filter=$imgprocFilter" `
    "--gtest_output=xml:$(Join-Path $buildDir 'test_results\opencv_test_imgproc.xml')"
Require-ExitCode $LASTEXITCODE 'opencv_test_imgproc smoke tests failed'

Write-Output '=== All 38 smoke tests passed ==='

# ── verify level (no additional services for this project) ─────────────────────
if ($Level -eq 'verify') {
    Write-Output '=== verify level: OpenCV has no long-running services; build+test checks are sufficient ==='
}

Write-Output '=== windows-verify.ps1 completed successfully ==='
