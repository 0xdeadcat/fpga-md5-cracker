@echo off
REM Build and flash MD5 Cracker to Zybo Z7-20 QSPI
REM Runs: Vivado synth/impl -> HWH gen -> FSBL build -> BOOT.BIN -> QSPI flash
REM
REM Prerequisites:
REM   - Xilinx Vivado 2019.1 installed at C:\Xilinx\Vivado\2019.1
REM   - Xilinx SDK 2019.1 installed at C:\Xilinx\SDK\2019.1
REM   - Zybo Z7-20 connected via USB-JTAG

setlocal enabledelayedexpansion

set VIVADO=C:\Xilinx\Vivado\2019.1\bin\vivado.bat
set XSCT=C:\Xilinx\SDK\2019.1\bin\xsct.bat
set BOOTGEN=C:\Xilinx\SDK\2019.1\bin\bootgen.bat
set PROG_FLASH=C:\Xilinx\SDK\2019.1\bin\program_flash.bat
set PROJ=%~dp0
REM Remove trailing backslash
set PROJ=%PROJ:~0,-1%

echo =============================================
echo  Zybo Z7-20 QSPI Build and Flash
echo  Project: %PROJ%
echo =============================================
echo.

REM ---- Step 1: Vivado Synthesis + Implementation ----
echo [1/5] Running Vivado synthesis and implementation...
echo       This may take 10-30 minutes.
echo.
call "%VIVADO%" -mode batch -source "%PROJ%\build_vivado.tcl" -tclargs "%PROJ%"
if errorlevel 1 (
    echo.
    echo ERROR: Vivado build failed!
    goto :error
)

if not exist "%PROJ%\build\vivado\md5_cracker_top.bit" (
    echo ERROR: Bitstream not found!
    goto :error
)
echo [1/5] Bitstream generated successfully.
echo.

REM ---- Step 2: Generate HWH ----
echo [2/5] Generating hardware handoff...
call "%VIVADO%" -mode batch -source "%PROJ%\gen_hdf.tcl"
if errorlevel 1 (
    echo.
    echo ERROR: HWH generation failed!
    goto :error
)

if not exist "%PROJ%\build\ps7_system.hwh" (
    REM build_vivado.tcl may have already copied it
    echo WARNING: HWH not found from gen_hdf, checking if build_vivado copied it...
    if not exist "%PROJ%\build\*.hwh" (
        echo ERROR: No HWH file found!
        goto :error
    )
    REM Rename whatever hwh exists
    for %%f in ("%PROJ%\build\*.hwh") do (
        copy "%%f" "%PROJ%\build\ps7_system.hwh" >nul
        goto :hwh_done
    )
)
:hwh_done
echo [2/5] HWH generated successfully.
echo.

REM ---- Step 3: Build FSBL ----
echo [3/5] Building FSBL...
call "%XSCT%" "%PROJ%\build_fsbl.tcl"
if errorlevel 1 (
    echo.
    echo ERROR: FSBL build failed!
    goto :error
)

if not exist "%PROJ%\build\fsbl\executable.elf" (
    echo ERROR: FSBL executable not found!
    goto :error
)
echo [3/5] FSBL built successfully.
echo.

REM ---- Step 4: Create BOOT.BIN ----
echo [4/5] Creating BOOT.BIN...
call "%BOOTGEN%" -arch zynq -image "%PROJ%\boot.bif" -o "%PROJ%\build\BOOT.BIN" -w
if errorlevel 1 (
    echo.
    echo ERROR: BOOT.BIN creation failed!
    goto :error
)

if not exist "%PROJ%\build\BOOT.BIN" (
    echo ERROR: BOOT.BIN not found!
    goto :error
)
echo [4/5] BOOT.BIN created successfully.
echo.

REM ---- Step 5: Flash QSPI ----
echo [5/5] Programming QSPI flash...
echo       This may take 1-2 minutes.
echo.
call "%PROG_FLASH%" -f "%PROJ%\build\BOOT.BIN" -offset 0 -flash_type qspi-x4-single -fsbl "%PROJ%\build\fsbl\executable.elf"
if errorlevel 1 (
    echo.
    echo ERROR: QSPI flash programming failed!
    goto :error
)

echo.
echo =============================================
echo  BUILD AND FLASH COMPLETE!
echo.
echo  Set JP5 jumper to QSPI position (pins 2-3)
echo  and power cycle the Zybo Z7-20.
echo.
echo  Connect to COM9 at 115200 8N1 to monitor.
echo =============================================
goto :done

:error
echo.
echo =============================================
echo  BUILD FAILED - See errors above.
echo =============================================
exit /b 1

:done
endlocal
exit /b 0
