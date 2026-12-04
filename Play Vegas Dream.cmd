@echo off
setlocal DisableDelayedExpansion
set "vegasSetupTried="
pushd "%~dp0" || goto folder_error
for %%F in (play.py reader.lua reader\menus.lua reader\blackjack.lua reader\endings.lua reader\keno.lua reader\roulette.lua reader\slots.lua reader\story_games.lua reader\story_scenes.lua) do (
    if not exist "%%F" (
        echo Missing %%F. Extract the whole Vegas Access ZIP into one folder and try again.
        goto invalid
    )
)
:check
set "vegasPython=.tools\reader-runtime\python.exe"
if not exist "%vegasPython%" set "vegasPython=.tools\reader-runtime\Scripts\python.exe"
if not exist "%vegasPython%" goto setup
if not exist ".tools\reader-runtime\runtime.json" goto setup
if not exist ".tools\mesen-ce\Mesen.exe" goto setup
if not exist ".tools\mesen-ce\settings.json" goto setup
"%vegasPython%" -I -c "import prism" >nul 2>&1
if errorlevel 1 goto setup
"%vegasPython%" -I -u play.py %*
set "vegasExit=%errorlevel%"
if "%vegasExit%"=="0" goto done
goto failed

:setup
if defined vegasSetupTried (
    echo Setup finished, but the reader still cannot start. Re-extract the ZIP and try again.
    goto invalid
)
set "vegasSetupTried=1"
set "vegasRom=Vegas Dream.nes"
if not exist "%vegasRom%" if exist "Vegas_dreams.nes" set "vegasRom=Vegas_dreams.nes"
if not exist "%vegasRom%" if exist "private\Vegas Dream.nes" set "vegasRom=private\Vegas Dream.nes"
:scan
if "%~1"=="" goto preflight
if "%~1"=="--help" goto help
if "%~1"=="-h" goto help
if not "%~1"=="--text-only" if not "%~1"=="--" set "vegasRom=%~1"
shift /1
goto scan
:preflight
if not exist "%vegasRom%" (
    echo Could not find the game at "%vegasRom%".
    echo Put your US cartridge dump beside this launcher as Vegas Dream.nes, or drag your .nes file onto the launcher.
    goto invalid
)
if not exist "setup.ps1" goto missing_setup
if not exist "tools\install-runtime.ps1" goto missing_setup
echo Preparing Vegas Access. First-time setup needs an internet connection.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup.ps1"
set "vegasExit=%errorlevel%"
if not "%vegasExit%"=="0" goto failed
goto check

:help
echo Usage: "Play Vegas Dream.cmd" [--text-only] [path to your US Vegas Dream .nes file]
echo Open the launcher to play. Add --text-only to print announcements to the console.
popd
exit /b 0
:missing_setup
echo The setup files are missing. Extract the whole Vegas Access ZIP and try again.
:invalid
set "vegasExit=2"
:failed
pause
:done
popd
exit /b %vegasExit%
:folder_error
echo Could not open the game folder. Extract the ZIP to a folder in Documents and try again.
pause
exit /b 1
