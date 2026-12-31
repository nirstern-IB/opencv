<#
.SYNOPSIS
    Windows verification script for Machine opencv-windows-xl.
    Builds OpenCV (core+flann+imgproc+geometry smoke subset) using MSVC and runs basic tests.

.PARAMETER Level
    build  - verify VS/MSVC, configure, build, and run smoke tests
    verify - same as build (OpenCV is a library; no long-running services exist)

.NOTES
    Scope: nirstern-IB/opencv, branch 5.x, modules: core,flann,imgproc,geometry,ts.
    Compiler: MSVC x64 (Visual Studio 2022, Microsoft.VisualStudio.Component.VC.Tools.x86.x64).
    BUILD_PERF_TESTS=OFF - performance benchmarks excluded.
    Test scope: smoke tests across opencv_test_core, opencv_test_imgproc,
      and opencv_test_geometry.
    Tests requiring external data files (opencv_extra) are excluded via filter.
    CMake: VS-bundled preferred (Microsoft.VisualStudio.Component.VC.CMake.Project);
      portable cmake-3.31.6 downloaded to C:\workspace\tools if VS-bundled absent.
    Build output: C:\workspace\opencv-build.
#>
param(
    [Parameter(Mandatory=$true)]
    [ValidateSet('build','verify')]
    [string]$Level
)

$ErrorActionPreference = 'Stop'

# ── Source root ────────────────────────────────────────────────────────────────
# Finalize sets cwd to the source checkout; $PSScriptRoot points to the extracted setup.
$repoDir = (Get-Location).Path
if (-not (Test-Path -LiteralPath (Join-Path $repoDir 'CMakeLists.txt') -PathType Leaf)) {
    throw "CMakeLists.txt not found in '$repoDir'. Run this script from the OpenCV source checkout."
}

$buildDir  = 'C:\workspace\opencv-build'
$toolsDir  = 'C:\workspace\tools'

# ── Step 1: Verify Visual Studio via vswhere ───────────────────────────────────
Write-Output '=== Step 1: Verify Visual Studio installation (vswhere) ==='

$vswhere = 'C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe'
if (-not (Test-Path -LiteralPath $vswhere)) {
    throw "vswhere.exe not found at '$vswhere'. Visual Studio Installer is required."
}

$vsInfoRaw = & $vswhere -latest -products '*' -requires 'Microsoft.VisualStudio.Component.VC.Tools.x86.x64' -format json 2>&1
if ($LASTEXITCODE -ne 0) { throw "vswhere query failed (exit $LASTEXITCODE)" }
$vsInstalls = $vsInfoRaw | ConvertFrom-Json
if (-not $vsInstalls -or $vsInstalls.Count -eq 0) {
    throw "vswhere: no VS installation found with workload Microsoft.VisualStudio.Component.VC.Tools.x86.x64."
}
$vs = $vsInstalls[0]
Write-Output "  Edition    : $($vs.displayName)"
Write-Output "  Version    : $($vs.installationVersion)"
Write-Output "  Install    : $($vs.installationPath)"
$vsInstallPath = $vs.installationPath

# ── Step 2: Locate MSVC compiler and vcvarsall ────────────────────────────────
Write-Output '=== Step 2: Locate MSVC cl.exe and vcvarsall ==='

$vcToolsVersionFile = Join-Path $vsInstallPath 'VC\Auxiliary\Build\Microsoft.VCToolsVersion.default.txt'
if (-not (Test-Path -LiteralPath $vcToolsVersionFile)) {
    throw "MSVC tools version file not found: $vcToolsVersionFile"
}
$vcToolsVersion = (Get-Content -LiteralPath $vcToolsVersionFile).Trim()
Write-Output "  MSVC tools : $vcToolsVersion"

$clExe = Join-Path $vsInstallPath "VC\Tools\MSVC\$vcToolsVersion\bin\Hostx64\x64\cl.exe"
if (-not (Test-Path -LiteralPath $clExe)) {
    throw "cl.exe not found at '$clExe'"
}
Write-Output "  cl.exe     : $clExe"

$vcvarsAll = Join-Path $vsInstallPath 'VC\Auxiliary\Build\vcvarsall.bat'
if (-not (Test-Path -LiteralPath $vcvarsAll)) {
    throw "vcvarsall.bat not found at '$vcvarsAll'"
}
Write-Output "  vcvarsall  : $vcvarsAll"

# ── Step 3: Locate CMake (VS-bundled preferred, portable fallback) ─────────────
Write-Output '=== Step 3: Locate CMake ==='

$cmake = Join-Path $vsInstallPath 'Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe'
if (-not (Test-Path -LiteralPath $cmake)) {
    Write-Output '  VS-bundled CMake not found; using portable cmake-3.31.6'
    $cmakeBin = Join-Path $toolsDir 'cmake-3.31.6-windows-x86_64\bin'
    $cmake = Join-Path $cmakeBin 'cmake.exe'
    if (-not (Test-Path -LiteralPath $cmake)) {
        Write-Output '  Downloading cmake 3.31.6...'
        New-Item -ItemType Directory -Force -Path $toolsDir | Out-Null
        $zip = Join-Path $toolsDir 'cmake.zip'
        Invoke-WebRequest `
            -Uri 'https://github.com/Kitware/CMake/releases/download/v3.31.6/cmake-3.31.6-windows-x86_64.zip' `
            -OutFile $zip -UseBasicParsing -TimeoutSec 300
        if ($LASTEXITCODE -ne 0) { throw "CMake download failed" }
        Expand-Archive -Path $zip -DestinationPath $toolsDir -Force
        Remove-Item $zip -Force -ErrorAction SilentlyContinue
    }
} else {
    Write-Output '  Using VS-bundled CMake'
}

$cmakeVer = & $cmake --version 2>&1
if ($LASTEXITCODE -ne 0) { throw "cmake --version failed (exit $LASTEXITCODE)" }
Write-Output "  CMake      : $($cmakeVer[0])"

# ── Step 4: MSVC C++ smoke test ────────────────────────────────────────────────
Write-Output '=== Step 4: MSVC C++ smoke test ==='

$smokeDir = 'C:\islo-msvc-smoke'
New-Item -ItemType Directory -Force -Path $smokeDir | Out-Null

$smokeSrc = Join-Path $smokeDir 'smoke.cpp'
$smokeExe = Join-Path $smokeDir 'smoke.exe'
$smokeBat = Join-Path $smokeDir 'smoke.bat'

$cppCode = @"
#include <cstdio>
int main() {
    int arr[4] = {1, 2, 3, 4};
    int sum = 0;
    for (int x : arr) sum += x;
    std::printf("MSVC smoke ok sum=%d\n", sum);
    return (sum == 10) ? 0 : 1;
}
"@
[System.IO.File]::WriteAllText($smokeSrc, $cppCode, [System.Text.Encoding]::UTF8)

# Write bat file; vcvarsall.bat needs vswhere.exe which lives in the VS Installer dir
$batLines = @(
    "@echo off",
    "set PATH=C:\Program Files (x86)\Microsoft Visual Studio\Installer;%PATH%",
    "call `"$vcvarsAll`" x64",
    "if errorlevel 1 ( echo vcvarsall failed & exit /b 1 )",
    "cl.exe /nologo /EHsc /W4 `"$smokeSrc`" /Fe:`"$smokeExe`"",
    "if errorlevel 1 ( echo cl.exe compilation failed & exit /b 1 )",
    "`"$smokeExe`"",
    "exit /b %errorlevel%"
)
[System.IO.File]::WriteAllLines($smokeBat, $batLines, [System.Text.Encoding]::ASCII)

$smokeOutput = cmd.exe /c "`"$smokeBat`"" 2>&1
$smokeExit = $LASTEXITCODE
Write-Output "  Smoke output: $smokeOutput"
if ($smokeExit -ne 0) { throw "MSVC smoke test failed (exit $smokeExit)" }
Write-Output '  MSVC smoke test PASSED'

Remove-Item -Recurse -Force -LiteralPath $smokeDir -ErrorAction SilentlyContinue

# ── Step 5: CMake configure (VS 2022, x64) ────────────────────────────────────
Write-Output '=== Step 5: CMake configure (Visual Studio 17 2022, x64) ==='
Write-Output '  Modules: core, flann, imgproc, geometry, ts'
New-Item -ItemType Directory -Force -Path $buildDir | Out-Null

$cmakeConfigArgs = @(
    '-S', $repoDir,
    '-B', $buildDir,
    '-G', 'Visual Studio 17 2022',
    '-A', 'x64',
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
    '-DBUILD_SHARED_LIBS=OFF'
)

& $cmake @cmakeConfigArgs
if ($LASTEXITCODE -ne 0) { throw "cmake configure failed (exit $LASTEXITCODE)" }

# ── Step 6: Build ─────────────────────────────────────────────────────────────
Write-Output '=== Step 6: Build ==='
$cpuCount = (Get-CimInstance Win32_ComputerSystem).NumberOfLogicalProcessors
Write-Output "  Parallel jobs: $cpuCount"

& $cmake --build $buildDir --config Release -- "/maxcpucount:$cpuCount" /nologo /verbosity:minimal
if ($LASTEXITCODE -ne 0) { throw "cmake build failed (exit $LASTEXITCODE)" }

# Verify target binaries were produced
$coreExe     = Join-Path $buildDir 'bin\Release\opencv_test_core.exe'
$imgprocExe  = Join-Path $buildDir 'bin\Release\opencv_test_imgproc.exe'
$geometryExe = Join-Path $buildDir 'bin\Release\opencv_test_geometry.exe'
foreach ($exe in @($coreExe, $imgprocExe, $geometryExe)) {
    if (-not (Test-Path -LiteralPath $exe)) { throw "Expected binary not found: $exe" }
    Write-Output "  Built: $(Split-Path $exe -Leaf)"
}

# ── Step 7: Run smoke tests ───────────────────────────────────────────────────
# Selected tests: deterministic, no external data files required.
# Excluded:
#   - opencv_perf_* (BUILD_PERF_TESTS=OFF, not built)
#   - Imgproc_AdaptiveThreshold.*  (requires opencv_extra baboon.png)
#   - BigData_* (memory-intensive, registered as DISABLED_ in ts_ext.hpp)
#   - OCL/GPU parametrized variants (require OpenCL at runtime)
Write-Output '=== Step 7: Run smoke tests ==='
New-Item -ItemType Directory -Force -Path (Join-Path $buildDir 'test_results') | Out-Null

$coreFilter = 'CommandLineParser.*:AutoBuffer.*:Core_TLS.*:UMatTestReshape.reshape_ndims*:UMatTestRoi.adjustRoiOverflow:Core_Mat.empty:Core_Mat.copyTo*'
Write-Output "--- opencv_test_core: $coreFilter ---"
& $coreExe "--gtest_filter=$coreFilter" "--gtest_output=xml:$(Join-Path $buildDir 'test_results\opencv_test_core.xml')"
if ($LASTEXITCODE -ne 0) { throw "opencv_test_core smoke tests failed (exit $LASTEXITCODE)" }

$imgprocFilter = 'Imgproc_Threshold.*:MorphShapes.*:Imgproc_Resize_Test.accuracy'
Write-Output "--- opencv_test_imgproc: $imgprocFilter ---"
& $imgprocExe "--gtest_filter=$imgprocFilter" "--gtest_output=xml:$(Join-Path $buildDir 'test_results\opencv_test_imgproc.xml')"
if ($LASTEXITCODE -ne 0) { throw "opencv_test_imgproc smoke tests failed (exit $LASTEXITCODE)" }

$geometryFilter = 'Imgproc_Subdiv2D.*:Imgproc_Subdiv2D_getTriangleList.*'
Write-Output "--- opencv_test_geometry: $geometryFilter ---"
& $geometryExe "--gtest_filter=$geometryFilter" "--gtest_output=xml:$(Join-Path $buildDir 'test_results\opencv_test_geometry.xml')"
if ($LASTEXITCODE -ne 0) { throw "opencv_test_geometry smoke tests failed (exit $LASTEXITCODE)" }

Write-Output '=== All smoke tests passed ==='

# ── verify level ──────────────────────────────────────────────────────────────
# OpenCV is a C++ computer-vision library; it ships no long-running network
# services, daemons, or HTTP endpoints.  The build + smoke-test pass above is
# the complete verification for this project.
if ($Level -eq 'verify') {
    Write-Output '=== verify level: OpenCV has no long-running services; build+test checks are the full verification ==='
}

Write-Output '=== windows-verify.ps1 completed successfully ==='
