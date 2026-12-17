@Echo Off
:: Change Log.
:: 18.08.2025: /d option is now really working
:: XX.09.2025: /sh, /f options added with new ScanParm routine. New :RbcMsg handler of rbc rc added
:: 23.09.2026: The `/sh` option has been removed, as system and hidden files are now backed up by default.
:: 23.09.2026: Administrator privileges are now always required.
:: 28.10.2026: /na option added
:: 28.10.2026: Now using sudo For right elevation
:: 18.11.2026: The /Z option is no longer used by default; it is now added automatically only if one of the drives is Google Drive.
:: 18.11.2026: Additionally, if one of the drives is Google Drive, the /J option will now also be added automatically.
:: 06.12.2026: Prefer to use external scripts instead of internal subroutines
:: 06.12.2026: The restore command (restore*.cmd) is now saved in the volume/computer folder, alongside the main task log.
:: ---

If "%~1"==""      Goto :Help
If "%~1"=="/?"    Goto :Help
If /i "%~1"=="-h" Goto :Help

Goto :Main

:Help
Echo %~n0: Backup computer folders to External drive and creates restore script
Echo:
Echo * To view list of folders use command: aFolders.cmd
Echo:
Echo Syntax: %~n0 d: [/d] [/s-] [/h-] [/na] [/f {name of MyF File}]
Echo       where:
Echo              d: External drive letter
Echo             /d  Dry Run / Debug mode: Echo commands but Not run
Echo             /s- Exclude System Files from backup
Echo             /h- Exclude Hidden Files from backup
Echo             /f  Use custom .MyF file to select folders For backup
Echo             /na Use the privileges provided, and Do not attempt to elevate them to the administrator level.
Echo             /nc Do not run Dirty/ChkDsk Check
Echo;
Goto :EoF

:Main
SetLocal EnableDelayedExpansion

Set a$Name=%~0

Set "a$RoboParm=/NP /XJ /TEE /R:2 /W:3 /MT /FFT /DST"
Set a$XD=/XD ".tmp.drivedownload" ".tmp.driveupload" "__pycache__" /XF "desktop.ini"

Set "a$LogsPATT=aBackUp\Logs"
Set "a$FilesPATT=aBackUp\Files"

Set a$WaitDriveCount=3
Set a$WaitDriveTime=30

Set a$Name=%~n0

Set "a$MyF.Opt="
Set "a$MyF.Name="
Set "a$MyF.Suffix="
Set "a$ErrCritical="
Set "a$Elevated="

Set /a a$RCMax=0
Set /a a$RCode=0
Set a$RCList=

Set "a$DBG="
Set "a$SH="
Set "a$NA="
Set "a$NC="
Set "a$B="
Set "a$JZ="

Set "a$REM="

Echo;

:=-=-==-=-=-=-=-=-=-=-=-=-=-=

:ScanParm

Call ScanParm /$e %*
If Not ErrorLevel 1 (
Set a$Elevated=*
Call [by Elevating rights...
Echo;
) Else (
Call [bc * Started: %~nx0 %*
)

Call ScanParm /na %*
If Not ErrorLevel 1 (
Set a$NA=*
Call [c .../NA option recognized. Admin rights elevation disabled
)

:IfAdmin
NET SESSION > NUL 2>&1
If ErrorLevel 1 (
    Set "a$B="
    If not Defined a$NA Goto :Sudo
    ) Else (
    Set "a$B=/B"
    )

:Continue
Call [bc * User "%USERNAME%" on computer "%COMPUTERNAME%" is performing a %~n0 %~d1
          Title * User "%USERNAME%" on computer "%COMPUTERNAME%" is performing a %~n0 %~d1

NET SESSION > NUL 2>&1
If ErrorLevel 1 (
    Set "a$NC=*"
    ) Else (
    Set "a$NC="
    )

If Defined .Logs Goto :Defined
Call :EchoS Environment variable ".logS" is Not Defined
Goto :Error

:Defined
Call [bg ...a$Style Variables - Found
where a$fUse.CMD
if %ERRORLEVEL% EQU 0 Goto :UseFound
Call :EchoS a$fUse.CMD not Found in path
Goto :Error

:UseFound
Call a$fUse GetDate.CMD aFolders.CMD ScanParm.cmd ChkDrives.cmd GetVol.cmd a$IsGoogle.cmd
If ErrorLevel 1 Goto :Error
Call a$fUse [r.cmd [br.cmd [g.cmd [bg.cmd [c.cmd [bc.cmd [y.cmd [by.cmd [m.cmd [bm.cmd [echo.cmd [bw.cmd
If ErrorLevel 1 Goto :Error

:Loaded
Call ScanParm /NC %*
If Not ErrorLevel 1 (
Set "a$NC=*"
Call [c     ...The /NC option has been used, or applied automatically due to insufficient access rights.
Call [bm ...So, The "dirty bit" check and the execution of the ChkDsk utility will not be performed.
)

Call ScanParm /s- %*
If Not ErrorLevel 1 (
Set "a$SH=%a$SH% /XA:S"
Call [c .../S- option recognized. System files will be excluded from the backup.
)

Call ScanParm /h- %*
If Not ErrorLevel 1 (
Set "a$SH=%a$SH% /XA:H"
Call [c .../H- option recognized. Hiddden files will be excluded from the backup.
)

Call ScanParm /d %*
If ErrorLevel 1 (
Set "a$REM="
Set "a$DBG="
) Else (
Set "a$REM=Rem"
Set "a$DBG=/d"
Call [c .../D option recognized. Debug mode will be used.
)

Call ScanParm /f %*
If ErrorLevel 1    Goto :Start
If "%$Scan.Arg%"=="" Goto :Start

Set a$MyF.Opt="%$Scan.Arg%"
Set "a$MyF.Name=%$Scan.N%"
Set a$MyF.Suffix=.%$Scan.N%
Call [y .../F option recognized. MyF file "%a$MyF.Name%" will be processed.

:Start
Echo;
Echo ============
Echo Initializing
Echo ============
Echo;

Vol %1 >NUL 2>&1
If Not ErrorLevel 1 Goto :Ready
Call :EchoS [brDrive "%1" Not ready or Not exists
Goto :Error

:Ready
Call [bg ...Drive  %~d1: Ready

:GetVolume
Call GetVol %1 > NUL
If Defined a$Vol (
Goto :Identified
) Else (
Call :Echos [brUnable to Get Volume name For Backup Drive. Use VOL command to Set Volume Name for this drive, then repeat.
Goto :Error
)
:Identified
Call [bg ...Volume %~d1: "%a$Vol%"

Call :EchoS
Call GetDate /Set
If Not ErrorLevel 1 Goto :Stamped
Goto :Error

:Stamped
Call [bb ...Backup Job: Started
Echo;

::===========>----------------------------
::      Set
::===========>----------------------------
Title [%~n0 %*] -^> Set Variables

:: a$RbcCopyParm is For Copying
Set a$RbcCopyParm=/E %a$RoboParm%

:: a$RbcMirrParm is For Mirroring
Set a$RbcMirrParm=/Mir %a$RoboParm%

Set "a$DstFilesHomeDir=%~d1\%a$FilesPATT%\%COMPUTERNAME%\%USERNAME%"
Call :ChkCreate "%a$DstFilesHomeDir%"

Set "a$SrcLogsHomeDir=%.LogS%\aBackUp\%a$Vol%"
Call :ChkCreate "%a$SrcLogsHomeDir%"

Set "a$DstLogsHomeDir=%1\%a$LogsPATT%\%COMPUTERNAME%"
Call :ChkCreate "%a$DstLogsHomeDir%"

Set "a$SrcTaskLogDir=%a$SrcLogsHomeDir%\%gd$FULL%.%COMPUTERNAME%.%USERNAME%%a$MyF.Suffix%"
Call :ChkCreate "%a$SrcTaskLogDir%"

Set "a$SrcTaskLog=%a$SrcTaskLogDir%\%gd$FULL%.%COMPUTERNAME%.%USERNAME%%a$MyF.Suffix%.log"
Echo;>> "%a$SrcTaskLog%"

Set "a$DstTaskLogDir=%a$DstLogsHomeDir%\%gd$FULL%.%COMPUTERNAME%.%USERNAME%%a$MyF.Suffix%"
Call :ChkCreate "%a$DstTaskLogDir%"

Set "a$SrcRCLog=%a$SrcTaskLogDir%\%gd$FULL%.%COMPUTERNAME%.%USERNAME%%a$MyF.Suffix%.RC.log"
Echo %gd$Stamp% >  "%a$SrcRCLog%"
Echo %CD%^>%0 %*>> "%a$SrcRCLog%"
Echo;>> "%a$SrcRCLog%"

Set "a$RestoreCmd=%a$SrcTaskLogDir%\%gd$FULL%.%COMPUTERNAME%.%USERNAME%%a$MyF.Suffix%.cmd"

::========================================================================================================
::   *Restore.cmd Header
::========================================================================================================

If Exist "%a$RestoreCmd%" Del /F /Q "%a$RestoreCmd%"
If Exist "%%a$RestoreCmd$Cmd%%" Del /F /Q "%%a$RestoreCmd$Cmd%%"

    Echo @Echo Off>"%a$RestoreCmd%"
    Echo SetLocal>>"%a$RestoreCmd%"
    Echo Cls>>"%a$RestoreCmd%"
    Echo;>>"%a$RestoreCmd%"
    Echo Set "a$RestoreCmd$Cmd=%%~f0.cmd">>"%a$RestoreCmd%"
    Echo Set /a a$CmdCount=0 >> "%a$RestoreCmd%"
    Echo;>>"%a$RestoreCmd%"
    Echo Echo :: This is Restore script builder For Backup:>>"%a$RestoreCmd%"
    Echo Echo :: ^> Backup Origin: %COMPUTERNAME%\%USERNAME%%a$MyF.Suffix%>>"%a$RestoreCmd%"
    Echo Echo :: ^> Backup Date:   %gd$Stamp% >>"%a$RestoreCmd%"
    Echo Echo;>>"%a$RestoreCmd%"
    Echo Echo * Syntax: %%~f0 /R >>"%a$RestoreCmd%"
    Echo Echo * ^> Result: Restore script will be saved to restore script: "%%a$RestoreCmd$Cmd%%" >>"%a$RestoreCmd%"
    Echo Echo * ^> HowTo:  You will need to comment out the line "Set a$REM=Echo" in restore script in order to run restore.>>"%a$RestoreCmd%"
    Echo Echo;>>"%a$RestoreCmd%"
    Echo;>>"%a$RestoreCmd%"
    Echo If /i Not "%%1"=="/R" Goto :NoSense>>"%a$RestoreCmd%"
    Echo If Not "%%COMPUTERNAME%%\%%USERNAME%%"=="%COMPUTERNAME%\%USERNAME%" Call :Warning>>"%a$RestoreCmd%"
    Echo;>>"%a$RestoreCmd%"
    Echo Echo = Please select Files/Folders to be restored by "%%a$RestoreCmd$Cmd%%":>>"%a$RestoreCmd%"
    Echo Echo;>>"%a$RestoreCmd%"
    Echo;>>"%a$RestoreCmd%"

        Echo Echo @Echo Off^>"%%a$RestoreCmd$Cmd%%">>"%a$RestoreCmd%"
        Echo Echo;^>^>"%%a$RestoreCmd$Cmd%%">>"%a$RestoreCmd%"
        Echo Echo Set "a$REM="^>^>"%%a$RestoreCmd$Cmd%%">>"%a$RestoreCmd%"
        Echo Echo Set a$REM=Echo^>^>"%%a$RestoreCmd$Cmd%%">>"%a$RestoreCmd%"
        Echo Echo;^>^>"%%a$RestoreCmd$Cmd%%">>"%a$RestoreCmd%"

    Echo;>>"%a$RestoreCmd%"

::========================================================================================================
::                                                  GO!
::========================================================================================================

Echo;
Echo =========================
Echo Get Folder List to BackUp
Echo =========================

Echo;
Echo =-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=>> "%a$SrcTaskLog%"
Echo [ %gd$Stamp% ] %~f0 %* >> "%a$SrcTaskLog%"
Echo =-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=-=>> "%a$SrcTaskLog%"
Echo;>> "%a$SrcTaskLog%"

Call aFolders /f %a$MyF.Opt%>> "%a$SrcTaskLog%"
If ErrorLevel 1 Goto :Error
Echo;>> "%a$SrcTaskLog%"

Call aFolders /f %a$MyF.Opt%
If ErrorLevel 1 Goto :Error

:: Clear a$RCMsg variables
Set a$RCMsg=*
For /f "delims==" %%i in ('Set a$RCMsg') Do Set %%i=> NUL 2>&1

::   Step 1/2 - .myf. Folders =====================================================
Echo;
Echo ===============================================================
Echo Step 1/2 - .myf. Folders
Echo ===============================================================
Echo;

Title [%~n0 %*] -^> 1/2 - .myf. Folders

Set $Defined.U.=
For /f %%x in ('Set .myf.U.') Do Set $Defined.U.=*
Set $Defined.S.=
For /f %%x in ('Set .myf.S.') Do Set $Defined.S.=*

::-
::   Step 1/2 - .myf. Folders =====================================================
Echo;
Call [bg ===============================================================
Call [bg Robocopy Options: %a$RbcMirrParm% %a$B%%a$SH% %a$XD%
Call [bg ===============================================================
Echo;

If Defined $Defined.U. (
    For /f "tokens=1,2* delims==" %%x in ('Set .myf.U.') Do Call :SaveSet "%a$Name%" "%%~x" "%%~y"
    Echo Echo;^>^>"%%a$RestoreCmd$Cmd%%">>"%a$RestoreCmd%"
    )

If Defined $Defined.S. (
    For /f "tokens=1,2* delims==" %%x in ('Set .myf.S.') Do Call :SaveSet "%a$Name%" "%%~x" "%%~y"
    Echo Echo;^>^>"%%a$RestoreCmd$Cmd%%">>"%a$RestoreCmd%"
    )

if Defined a$NC Goto :_NoChkDrives
:: Collect all drive letters For further check by chkdsk
:ChkDrives
    Set "$DriveList="
:__u
    If not Defined $Defined.U. Goto :__s
        For /f "tokens=1,2* delims==" %%x in ('Set .myf.U.') Do Set $DriveList=!$DriveList! %%~dy
        Call :DeDUP %$DriveList%
        Echo Echo;^>^>"%%a$RestoreCmd$Cmd%%">>"%a$RestoreCmd%"
:__s
    If not Defined $Defined.S. Goto :__i
        For /f "tokens=1,2* delims==" %%x in ('Set .myf.S.') Do Set $DriveList=!$DriveList! %%~dy
        Call :DeDUP %$DriveList%
        Echo Echo;^>^>"%%a$RestoreCmd$Cmd%%">>"%a$RestoreCmd%"
:__i
    :: include backup drive
    Call :DeDUP %$DriveList% %1

    Call ChkDrives /se %a$DBG% %$DriveList%
    If ErrorLevel 1 (
    Set a$Err=ChkDrives Returned RC=%ErrorLevel%
    Goto :Error
    )

:_NoChkDrives
::-

If Defined $Defined.U. (
    For /f "tokens=1,2* delims==" %%x in ('Set .myf.U.') Do Call :RunMir "%a$Name%" "%%~x" "%%~y"
    Echo Echo;^>^>"%%a$RestoreCmd$Cmd%%">>"%a$RestoreCmd%"
    )

If Defined $Defined.S. (
    For /f "tokens=1,2* delims==" %%x in ('Set .myf.S.') Do Call :RunMir "%a$Name%" "%%~x" "%%~y"
    Echo Echo;^>^>"%%a$RestoreCmd$Cmd%%">>"%a$RestoreCmd%"
    )

::   Step 2/2 - Browsers ===========================================================

If Defined a$MyF.Opt Goto :Finish

Echo;
Echo =================================
Echo Backup Browsers BookMarks/History
Echo =================================
Echo;

Title [%~n0 %*] -^> Step 2/2 - Browsers

Set a$Dst_Browsers=%a$DstFilesHomeDir%\Browsers
Call :ChkCreate "%a$Dst_Browsers%"

Set a$BookMarksLog=%a$SrcTaskLogDir%\BookMarks.Copy.log
Echo [ %gd$Stamp% ]>>"%a$BookMarksLog%"
Echo;>>"%a$BookMarksLog%"

Call :RunCopy "%LOCALAPPDATA%\Google\Chrome\User Data\Default\Bookmarks."   "%a$Dst_Browsers%\Chrome_Bookmarks."
Call :RunCopy "%LOCALAPPDATA%\Google\Chrome\User Data\Default\History."     "%a$Dst_Browsers%\Chrome_History."
Call :RunCopy "%LOCALAPPDATA%\Microsoft\Edge\User Data\Default\Bookmarks."  "%a$Dst_Browsers%\Edge_Bookmarks."
Call :RunCopy "%LOCALAPPDATA%\Microsoft\Edge\User Data\Default\History."    "%a$Dst_Browsers%\Edge_History."

::ForFiles /p "%a$Dst_Browsers%" /d -30 /c "cmd /c Del @file"

:Finish
Echo;
Echo ============
Echo Finishing...
Echo ============
Echo;

:: Step Down
Title [%~n0 %*] -^> Finishing...

    Echo :Count>>"%a$RestoreCmd%"
    Echo Echo;>>"%a$RestoreCmd%"
    Echo Echo Total %%a$CmdCount%% Commands Saved to Script %a$RestoreCmd%.cmd: >>"%a$RestoreCmd%"
    Echo Echo;>>"%a$RestoreCmd%"
    Echo If Defined a$CmdLine0 (>>"%a$RestoreCmd%"
    Echo For /f "tokens=1* delims==" %%%%f in ('Set a$CmdLine') Do Echo %%%%g >>"%a$RestoreCmd%"
    Echo )>>"%a$RestoreCmd%"
    Echo EndLocal>>"%a$RestoreCmd%"

Echo;>>"%a$SrcRCLog%"
Echo;>>"%a$SrcTaskLog%"

Echo ***  Highest ErrorCode was: %a$RCMax%  *** >>"%a$SrcRCLog%"
Echo      =========================>>"%a$SrcRCLog%"
Echo;>>"%a$SrcRCLog%"
Echo ***  RoboCopy ErrorCodes Legend  *** >>"%a$SrcRCLog%"
Call :RbcMsg>>"%a$SrcRCLog%"
Echo; >>"%a$SrcRCLog%"
Echo ^>^>^> Restore Script is Saved to file:  %a$RestoreCmd%>>"%a$SrcRCLog%"
Echo ^>^>^> Task Log is saved to file:        %a$SrcTaskLog%>>"%a$SrcRCLog%"
Echo ^>^>^> SubTasks Logs are saved to files: %a$SrcTaskLogDir%\*.log>>"%a$SrcRCLog%"
Echo ^>^>^> RC Log is saved to file:          %a$SrcRCLog%>>"%a$SrcRCLog%"

Echo ***  Highest ErrorCode was: %a$RCMax%  *** >>"%a$SrcTaskLog%"
Echo      =========================>>"%a$SrcTaskLog%"
Echo;>>"%a$SrcTaskLog%"
Echo ***  RoboCopy ErrorCodes Legend  *** >>"%a$SrcTaskLog%"
Call :RbcMsg>>"%a$SrcTaskLog%"
Echo; >>"%a$SrcTaskLog%"
Echo ^>^>^> Restore Script is Saved to file:  %a$RestoreCmd% >>"%a$SrcTaskLog%"
Echo ^>^>^> Task Log is saved to file:        %a$SrcTaskLog% >>"%a$SrcTaskLog%"
Echo ^>^>^> SubTasks Logs are saved to files: %a$SrcTaskLogDir%\*.log >>"%a$SrcTaskLog%"
Echo ^>^>^> RC Log is saved to file:          %a$SrcRCLog% >>"%a$SrcTaskLog%"

Echo;>>"%a$SrcRCLog%"
Echo;>>"%a$SrcTaskLog%"
Echo Saving Scripts and Logs: >>"%a$SrcTaskLog%"
Echo;>>"%a$SrcTaskLog%"

Set a$Year3Char=%gd$Year:~1,3%

Call :RunFinCmd Del  "%a$DstFilesHomeDir%\????-??-??_??-??-??.*.log" "" /F /Q
Call :RunFinCmd Del  "%a$DstFilesHomeDir%\????-??-??_??-??-??.*.cmd" "" /F /Q

Call :RunFinCmd Copy "%a$SrcRCLog%"   "%a$DstFilesHomeDir%"  /Y
Call :RunFinCmd Copy "%a$SrcTaskLog%" "%a$DstFilesHomeDir%"  /Y
Call :RunFinCmd Copy "%a$RestoreCmd%" "%a$DstFilesHomeDir%"  /Y

Call :RunFinCmd XCopy "%a$SrcTaskLogDir%"  "%a$DstTaskLogDir%" /Y /S

::Restore
    Echo Goto :END>>"%a$RestoreCmd%"
    Echo :NoSense>>"%a$RestoreCmd%"
    Echo Echo;>>"%a$RestoreCmd%"
    Echo Echo ^! Error: Wrong parameter: "%%*">>"%a$RestoreCmd%"
    Echo Echo ^^^> Use Syntax: ^%%~0 /R>>"%a$RestoreCmd%"
    Echo Goto :END>>"%a$RestoreCmd%"

    Echo :Warning>>"%a$RestoreCmd%"
    Echo Echo;>>"%a$RestoreCmd%"
    Echo Echo *** Warnong: This script was created For %COMPUTERNAME%\%USERNAME% >>"%a$RestoreCmd%"
    Echo Echo ***          And it is Not intended  For %%COMPUTERNAME%%\%%USERNAME%% >>"%a$RestoreCmd%"
    Echo Echo;>>"%a$RestoreCmd%"
    Echo Goto :END>>"%a$RestoreCmd%"

    Echo :End>>"%a$RestoreCmd%"
    Echo EndLocal>>"%a$RestoreCmd%"
    Echo Goto :EoF>>"%a$RestoreCmd%"

Echo;
Echo ^>^>^> Restore Script is Saved to file: %a$RestoreCmd%
Echo ^>^>^> Task Log is saved to file:       %a$SrcTaskLog%
Echo ^>^>^> SubTask Logs are saved to files: %a$SrcTaskLogDir%\*.log
Echo ^>^>^> RC Log is saved to file:         %a$SrcRCLog%
Echo;
Echo ***  Highest ErrorCode was: %a$RCMax%  ***
Echo;
Echo      Other ErrorCodes occured:
Call :RbcMsg

Title
::TimeOut 2 > NUL
::Start /max notepad "%a$SrcRCLog%"
Call :Return %a$RCMax%
EndLocal&&Set "aBackUpLog=%a$SrcRCLog%"
Goto :EoF

:===========>----------------------------
:       END
:===========>----------------------------

:ChkCreate
If Exist %1 Goto :EoF
Md  %1
Echo %1 - Not Found. Created
Goto :EoF

:SetJZ
Set "a$JZ="
Call a$IsGoogle %~d1 %~d2
:: RC=1 if any drive is GoogleDrive
:: Use whitespace before options /J /Z in set command!!!
If ErrorLevel 1 Set "a$JZ=%a$JZ% /J /Z"
Goto :EoF

:EchoS
Echo;
If "%~1"==""  Goto :_Blank
If "%~1"==" " Goto :_Blank
Call [Echo %a$Name%: %*
Echo %[Echo% >> "%a$SrcTaskLog%"
Goto :EoF
:_Blank
Goto :EoF

:DeDUP
    Set "$$DL=%*"
    Set "$DriveList="
    For %%d in (%$$DL%) do Call :_DD_Set %%d
    Call :_DD_Set2 %$$DL%
    Goto :EOF
:_DD_Set
    Set "$$DL=!$$DL:%1=!"
    Set $$DL=%$$DL% %~D1
    Goto :EOF
:_DD_Set2
    If "%~1"=="" Goto :EoF
    Set $DriveList=%1 %$DriveList%
    Shift /1
    Goto :_DD_Set2

:RunMir
:: %1 - Quoted Name of Main script, i.e "aBackUp"
:: %2 - Quoted Folder ID with .MyF.S or MyF.U prefix , i.e ".MyF.S.Personal" or ".MyF.U..Arc"  (.S - For folders got from registry, .U - from .MyF files)
:: %3 - Quoted Folder Path, i.e. "%.DAT%\aClx\CyrusSmith\Documents"

:: Examples:
::          %1="aBackUp" ; %2=".myf.U..ALX" ; %3="%.DAT%\aLX"
::          %1="aBackUp" ; %2=".myf.S.Favorites" ; %3="C:\Users\preva\Favorites"

Title [%~n0 %*] -^> "%~3"

Set a$Dst=%~2
Set a$Dst=%a$Dst:.myf.=%
Set a$Dst=%a$Dst:~2%

Set a$SrcSubTaskLog=%a$SrcTaskLogDir%\%a$Dst%.log

Echo [ %gd$Stamp% ]>"%a$SrcSubTaskLog%"

Echo;>>"%a$SrcSubTaskLog%"

Call :ChkCreate "%a$DstFilesHomeDir%\%a$Dst%"
Call :SetJZ "%~3" "%a$DstFilesHomeDir%\%a$Dst%"

Echo;

If Defined a$JZ Call [bg Options %a$JZ% added for GoogleDrive %a$GDrive%

Echo %a$REM% Robocopy  "%~3" "%a$DstFilesHomeDir%\%a$Dst%" %a$RbcMirrParm% %a$B%%a$SH%%a$JZ% %a$XD% /LOG+:"%a$SrcSubTaskLog%" >> "%a$SrcSubTaskLog%"
Echo %a$REM% Robocopy  "%~3" "%a$DstFilesHomeDir%\%a$Dst%" %a$RbcMirrParm% %a$B%%a$SH%%a$JZ% %a$XD% /LOG+:"%a$SrcSubTaskLog%"
     %a$REM% Robocopy  "%~3" "%a$DstFilesHomeDir%\%a$Dst%" %a$RbcMirrParm% %a$B%%a$SH%%a$JZ% %a$XD% /LOG+:"%a$SrcSubTaskLog%"
Set /A a$RCode=%ErrorLevel%
Call :RbcMsg %a$RCode%

If %a$RCode% GTR %a$RCMax% Set /A a$RCMax=%a$RCode%

Echo        ^>^>^> RC = %a$RCode% ; Log Saved to: %a$SrcSubTaskLog%

::0 Log
Echo    [%a$RCode%] %a$REM% Robocopy    "%~3" "%a$DstFilesHomeDir%\%a$Dst%" %a$RbcMirrParm% %a$B%%a$SH% %a$XD% /LOG+:"%a$SrcSubTaskLog%" >> "%a$SrcTaskLog%"
Echo     ^>^>^> RC = %a$RCode% ; Log Saved to: %a$SrcSubTaskLog%>> "%a$SrcTaskLog%"
Echo;>> "%a$SrcTaskLog%"

:: 1st Log
Echo ^>^>^> RC = %a$RCode% ; Log Saved to: %a$SrcSubTaskLog%>> "%a$SrcSubTaskLog%"
Echo;>> "%a$SrcSubTaskLog%"

:: RC Log
Echo [%a$RCode%] %a$REM% Robocopy "%~3" "%a$DstFilesHomeDir%\%a$Dst%" >> "%a$SrcRCLog%"
Echo;

:: Restore
Set a$MyfKey=%~2
Set a$MyfKey=%a$MyfKey:~7%

Call :SaveReCmd Robocopy "%a$DstFilesHomeDir%\%a$Dst%" "%~3" %a$RbcMirrParm% /LOG:"%a$DstFilesHomeDir%\aRestore.%a$Dst%.log"
Goto :EoF

:SaveReCmd
    Echo;>>"%a$RestoreCmd%"
    Set S14="              "
    Set S14=%S14:~1,-1%
    Set a$MyfKey=%a$MyfKey%%S14%
    Set a$MyfKey=%a$MyfKey:~0,14%

    Echo Choice /C NYQ /M "%a$MyfKey% = %~3" >> "%a$RestoreCmd%"
    Echo If ErrorLevel 3 Goto :Count>>"%a$RestoreCmd%"
    Echo If ErrorLevel 2 (>>"%a$RestoreCmd%"
         Echo Set /a a$CmdCount+=1 >>"%a$RestoreCmd%"
         Echo Echo %%%%a$REM%%%% %*^>^>"%%a$RestoreCmd$Cmd%%">>"%a$RestoreCmd%"
         Echo Set a$CmdLine%%a$CmdCount%%=%*^>^>"%%a$RestoreCmd$Cmd%%">> "%a$RestoreCmd%"
    Echo )>>"%a$RestoreCmd%"
    Set a$MyfKey=....Copy....

    Goto :EoF

:SaveSet
:: %1- "aBackUp" %2=".myf.Personal" %3="%.DAT%\aClx\CyrusSmith\Documents"
:: i.e:
:: %1 - Quoted Name of Main script, i.e "savenew2hd"
:: %2 - Quoted Folder ID (from registry) with .NyFs. prefix , i.e ".myf.Personal"
:: %3 - Quoted Folder Path, i.e. "%.DAT%\aClx\CyrusSmith\Documents"

Set a$Set=%~2
Set a$Set=%a$Set:.myf.=%
Set a$Set=%a$Set:~2%
:: Restore
    Call :SaveReSet Set aRestore.%a$Set%=%~3
Goto :EoF

:SaveReSet
    Echo                %*>>"%a$RestoreCmd%"
    Echo Echo %%%%a$REM%%%% %*^>^>"%%a$RestoreCmd$Cmd%%">>"%a$RestoreCmd%"
    Goto :EoF

:RunCopy
:: %1 - Quoted what
:: %2 - Quoted where

Title [%~n0 %*] -^> "%~1"

Echo %a$REM% Copy /Y "%~1" "%~2" >> "%a$SrcTaskLog%"
Echo %a$REM% Copy /Y "%~1" "%~2" >> "%a$BookMarksLog%"
Echo %a$REM% Copy /Y "%~1" "%~2"
     %a$REM% Copy /Y "%~1" "%~2"

Set /A a$RCode=%ErrorLevel%
If %a$RCode% GTR %a$RCMax% Set /A a$RCMax=%a$RCode%

Echo ^>^>^> RC = %a$RCode% ^<^<^<
Echo;
Echo ^>^>^> RC = %a$RCode% ^<^<^< >> "%a$SrcTaskLog%"
Echo ^>^>^> RC = %a$RCode% ^<^<^< >> "%a$BookMarksLog%"
Echo [%a$RCode%] %a$REM% Copy /Y "%~1" "%~2" >> "%a$SrcRCLog%"
:: Restore
    Call :SaveReCmd Copy "%~2" "%~1" /Y
Goto :EoF

:RunFinCmd
:: %1 Cmd
:: %2 Arg 1 = File/Dir name in Quotes or ""
:: %3 Arg 2 = File/Dir name in Quotes or ""
:: %4-9 Arg 3+ = Parameters

::designed For
:: Copy "%~2" "%~3" %~4
:: Del  "%~2" %~4  (in this case you should pass "%~3" as "" to allow routine recognize %3 should be ommitted

If "%~3"=="" (
Echo %~1 "%~2" %~4 %~5 %~6 %~7 %~8 %9 >> "%a$SrcTaskLog%"
Echo %~1 "%~2" %~4 %~5 %~6 %~7 %~8 %9
%~1 "%~2" %~4
) Else (
Echo %~1 "%~2" "%~3" %~4 %~5 %~6 %~7 %~8 %9 >> "%a$SrcTaskLog%"
Echo %~1 "%~2" "%~3" %~4 %~5 %~6 %~7 %~8 %9
%~1 "%~2" "%~3" %~4 %~5 %~6 %~7 %~8 %9
)

Set /A a$RCode=%ErrorLevel%
If %a$RCode% GTR %a$RCMax% Set /A a$RCMax=%a$RCode%

Echo ^>^>^> RC = %a$RCode% ^<^<^<
Echo;
Echo ^>^>^> RC = %a$RCode% ^<^<^< >> "%a$SrcTaskLog%"

Goto :EoF

:Return
If %1=="" (
Exit /b 0
) Else (
Exit /b %1
)

:Error
Call :EchoS %a$Err%
Call :Return 255
Goto :EoF

:RbcMsg
If "%1"==""   For /f "tokens=1,2* delims==" %%m in ('Set a$RCMsg') Do Echo %%n
If "%1"==""   Goto :EoF
If "%1"=="0"  Set a$RCMsg%1=0: No files were copied. No failure was met. No files were mismatched. The files already exist in the destination directory; so the copy operation was skipped.  & Goto :EoF
If "%1"=="1"  Set a$RCMsg%1=1: All files were copied successfully. & Goto :EoF
If "%1"=="2"  Set a$RCMsg%1=2: There are some additional files in the destination directory that aren't present in the source directory. No files were copied. & Goto :EoF
If "%1"=="3"  Set a$RCMsg%1=3: Some files were copied. Additional files were present. No failure was met. & Goto :EoF
If "%1"=="4"  Set a$RCMsg%1=4: *MISMATCHES* & Goto :EoF
If "%1"=="5"  Set a$RCMsg%1=5: Some files were copied. Some files were mismatched. No failure was met. & Goto :EoF
If "%1"=="6"  Set a$RCMsg%1=6: Additional files and mismatched files exist. No files were copied and no failures were met. Which means that the files already exist in the destination directory. & Goto :EoF
If "%1"=="7"  Set a$RCMsg%1=7: Files were copied, a file mismatch was present, and additional files were present. & Goto :EoF
If "%1"=="8"  Set a$RCMsg%1=8: *FAIL*:  Several files didn't copy. & Goto :EoF
If  %1 GTR 8  Set a$RCMsg%1=%1: *FATAL*: Files didn't copy. & Goto :EoF
              Set a$RCMsg%1=%1: Error: Unknown code: "%1" & Goto :EoF
Goto :EoF

:Sudo
If Defined a$Elevated (
Call [bm Administrator privileges Not granted. Robocopy will not use /B backup mode.
Goto :Continue
)

Where sudo.exe >NUL 2>&1
If ErrorLevel 1 (
Call [bm Sudo not found. Administrator privileges Not granted. Robocopy will not use /B backup mode.
Goto :Continue
)

Sudo %~f0 %* /$e
Goto :EoF
