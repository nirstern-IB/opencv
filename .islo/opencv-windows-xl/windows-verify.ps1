<#
.SYNOPSIS
    Windows verification script for Machine opencv-windows-xl.
    Builds OpenCV (core+flann+imgproc+geometry smoke subset) and runs basic tests.

.PARAMETER Level
    build  - download tools, configure, build, and run smoke tests
    verify - same as build (OpenCV is a library; no long-running services exist)

.NOTES
    Scope: nirstern-IB/opencv, branch 5.x, modules: core,flann,imgproc,geometry,ts.
    BUILD_PERF_TESTS=OFF - performance benchmarks excluded.
    Test scope: smoke tests across opencv_test_core, opencv_test_imgproc,
      and opencv_test_geometry.
    Tests requiring external data files (opencv_extra) are excluded via filter.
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
# Finalize sets cwd to the source checkout; $PSScriptRoot points to the extracted setup.
# Resolve the source root from the working directory, never from $PSScriptRoot.
$repoDir = (Get-Location).Path
if (-not (Test-Path -LiteralPath (Join-Path $repoDir 'CMakeLists.txt') -PathType Leaf)) {
    throw "CMakeLists.txt not found in '$repoDir'. Run this script from the OpenCV source checkout."
}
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
$cmakeVer = & $cmake --version 2>&1
Require-ExitCode $LASTEXITCODE 'cmake --version failed'
Write-Output "cmake: $($cmakeVer[0])"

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
$clangppVer = & $clangpp --version 2>&1
Require-ExitCode $LASTEXITCODE 'clang++ --version failed'
Write-Output "clang++: $($clangppVer[0])"

# ── Step 2: cmake configure ────────────────────────────────────────────────────
Write-Output '=== Step 2: CMake configure ==='
Write-Output '  Modules: core, flann, imgproc, geometry, ts'
Write-Output '  Excluded: all other modules, perf benchmarks, examples, docs'
New-Item -ItemType Directory -Force $buildDir | Out-Null

$cmakeArgs = @(
    '-S', $repoDir,
    '-B', $buildDir,
    '-G', 'MinGW Makefiles',
    "-DCMAKE_C_COMPILER=$clang",
    "-DCMAKE_CXX_COMPILER=$clangpp",
    "-DCMAKE_MAKE_PROGRAM=$make",
    '-DBUILD_LIST=core,flann,imgproc,geometry,ts',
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
$coreExe     = Join-Path $buildDir 'bin\opencv_test_core.exe'
$imgprocExe  = Join-Path $buildDir 'bin\opencv_test_imgproc.exe'
$geometryExe = Join-Path $buildDir 'bin\opencv_test_geometry.exe'
if (-not (Test-Path $coreExe))     { throw "Expected binary not found: $coreExe" }
if (-not (Test-Path $imgprocExe))  { throw "Expected binary not found: $imgprocExe" }
if (-not (Test-Path $geometryExe)) { throw "Expected binary not found: $geometryExe" }

# ── Step 4: Run smoke tests ────────────────────────────────────────────────────
# Selected tests: deterministic smoke tests that do not require external test data.
# Excluded from run:
#   - opencv_perf_* (perf benchmarks, BUILD_PERF_TESTS=OFF so not built)
#   - Imgproc_AdaptiveThreshold.*  (requires opencv_extra data: baboon.png)
#   - BigData_* tests (memory-intensive, registered as DISABLED_ by ts_ext.hpp)
#   - All OCL/GPU parametrized test variants (require OpenCL at runtime; skip cleanly)
Write-Output '=== Step 4: Run smoke tests ==='
New-Item -ItemType Directory -Force (Join-Path $buildDir 'test_results') | Out-Null

# -- opencv_test_core --
# CommandLineParser.*       : pure string/CLI-parsing logic
# AutoBuffer.*              : template buffer auto-alloc
# Core_TLS.*                : thread-local storage
# UMatTestReshape.reshape_ndims* : non-OCL ndim reshape tests
# UMatTestRoi.adjustRoiOverflow  : non-OCL ROI edge case
# Core_Mat.empty            : empty-mat invariants
# Core_Mat.copyTo*          : copyTo correctness (copyToConvertTo_Empty, copyNx1ToVector, etc.)
$coreFilter = 'CommandLineParser.*:AutoBuffer.*:Core_TLS.*:UMatTestReshape.reshape_ndims*:UMatTestRoi.adjustRoiOverflow:Core_Mat.empty:Core_Mat.copyTo*'
Write-Output "--- opencv_test_core filter: $coreFilter ---"
& $coreExe `
    "--gtest_filter=$coreFilter" `
    "--gtest_output=xml:$(Join-Path $buildDir 'test_results\opencv_test_core.xml')"
Require-ExitCode $LASTEXITCODE 'opencv_test_core smoke tests failed'

# -- opencv_test_imgproc --
# Imgproc_Threshold.*           : threshold variants (no data files; excludes AdaptiveThreshold)
# MorphShapes.*                 : structuring element shapes
# Imgproc_Resize_Test.accuracy  : strict resize accuracy (no data files)
$imgprocFilter = 'Imgproc_Threshold.*:MorphShapes.*:Imgproc_Resize_Test.accuracy'
Write-Output "--- opencv_test_imgproc filter: $imgprocFilter ---"
& $imgprocExe `
    "--gtest_filter=$imgprocFilter" `
    "--gtest_output=xml:$(Join-Path $buildDir 'test_results\opencv_test_imgproc.xml')"
Require-ExitCode $LASTEXITCODE 'opencv_test_imgproc smoke tests failed'

# -- opencv_test_geometry --
# Imgproc_Subdiv2D.*                       : Delaunay subdivision (self-contained)
# Imgproc_Subdiv2D_getTriangleList.*       : triangle list regression
$geometryFilter = 'Imgproc_Subdiv2D.*:Imgproc_Subdiv2D_getTriangleList.*'
Write-Output "--- opencv_test_geometry filter: $geometryFilter ---"
& $geometryExe `
    "--gtest_filter=$geometryFilter" `
    "--gtest_output=xml:$(Join-Path $buildDir 'test_results\opencv_test_geometry.xml')"
Require-ExitCode $LASTEXITCODE 'opencv_test_geometry smoke tests failed'

Write-Output '=== All smoke tests passed ==='

# ── verify level ───────────────────────────────────────────────────────────────
# OpenCV is a C++ computer-vision library; it ships no long-running network
# services, daemons, or HTTP endpoints.  The build + smoke-test pass above is
# the complete verification for this project.
if ($Level -eq 'verify') {
    Write-Output '=== verify level: OpenCV has no long-running services; build+test checks are the full verification ==='
}

Write-Output '=== windows-verify.ps1 completed successfully ==='
