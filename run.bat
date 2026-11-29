@echo off
rem ---------------------------------------------------------------
rem  Double click this file to play SUPER MARIO ENGINE in DOSBox.
rem  If DOSBox is installed in another folder, write its path in
rem  the first "set" line below.
rem ---------------------------------------------------------------
set "DOSBOX=C:\Program Files (x86)\DOSBox-0.74-3\DOSBox.exe"
if not exist "%DOSBOX%" set "DOSBOX=C:\Program Files\DOSBox-0.74-3\DOSBox.exe"
if not exist "%DOSBOX%" set "DOSBOX=C:\Program Files (x86)\DOSBox-0.74\DOSBox.exe"
if not exist "%DOSBOX%" set "DOSBOX=C:\Program Files\DOSBox-0.74\DOSBox.exe"
if not exist "%DOSBOX%" goto nodosbox
start "" "%DOSBOX%" "%~dp0mario.com" -conf "%~dp0dosbox.conf" -noconsole -exit
exit /b
:nodosbox
echo DOSBox was not found.
echo Install DOSBox 0.74-3, or write its path in run.bat.
pause
