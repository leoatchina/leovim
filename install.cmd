@if not exist "%HOME%" @set HOME=%USERPROFILE%
@set PWD=%~dp0
@set APP_PATH=%PWD:~0,-1%

REM mkdir necesarry
call md "%HOME%\AppData\local\nvim"
call md "%HOME%\AppData\Roaming\Zed"

REM mklink of conf.d dir
IF "%APP_PATH%" == "%HOME%\.leovim" (
    echo "leovim is already installed in %HOME%\.leovim"
) ELSE (
    echo "leovim is going to be linked to %HOME%\.leovim"
    call rmdir "%HOME%\.leovim"
    call mklink /d "%HOME%\.leovim" "%APP_PATH%"
)
echo

REM create vimrc if not exists
IF NOT EXIST "%HOME%\.vimrc" (
    copy "%HOME%\.leovim\scripts\vimrc" "%HOME%\.vimrc"
)

REM cp vimrc if not exists
IF NOT EXIST "%HOME%\AppData\local\nvim\init.vim" (
    copy "%HOME%\.leovim\scripts\vimrc" "%HOME%\AppData\local\nvim\init.vim"
)

REM mklink keymap for zed
call del "%HOME%\AppData\Roaming\Zed\keymap.json"
call mklink "%HOME%\AppData\Roaming\Zed\keymap.json" "%APP_PATH%\scripts\keymap.json"

REM create gvimrc
IF NOT EXIST "%HOME%\.gvimrc" (
    copy "%HOME%\.leovim\scripts\gvimrc" "%HOME%\.gvimrc"
)

REM mklink
call del    "%HOME%\_leovim.clean.cmd"
call mklink "%HOME%\_leovim.clean.cmd" "%APP_PATH%\clean.cmd"
call del    "%HOME%\.ideavimrc"
call mklink "%HOME%\.ideavimrc" "%APP_PATH%\ideavimrc"

REM mkdir for install
IF NOT EXIST "%HOME%\.leovim.d" (
    call md "%HOME%\.leovim.d"
)

REM copy local
IF NOT EXIST "%HOME%\.vimrc.opt" (
    call copy "%APP_PATH%\conf.d\init\opt.vim" "%HOME%\.vimrc.opt"
)

REM setup vim tools for windows
IF NOT EXIST "%HOME%\.leovim.windows" (
    call git clone --depth=1 https://github.com/leoatchina/leovim-windows.git "%HOME%\.leovim.windows"
) ELSE (
    call cd "%HOME%\.leovim.windows"
    call git pull
)

REM setup z.lua
IF NOT EXIST "%HOME%\z.lua" (
    call git clone https://github.com/skywind3000/z.lua "%HOME%\z.lua"
) ELSE (
    call cd "%HOME%\z.lua"
    call git pull
)

REM hook z.lua into powershell profiles (Windows PowerShell and pwsh if present)
for /f "usebackq delims=" %%P in (`powershell -NoProfile -Command "$PROFILE.CurrentUserAllHosts"`) do call :install_ps_profile "%%P"
for /f "usebackq delims=" %%P in (`powershell -NoProfile -Command "if (Get-Command pwsh -ErrorAction SilentlyContinue) { pwsh -NoProfile -Command '$PROFILE.CurrentUserAllHosts' }"`) do call :install_ps_profile "%%P"
goto :eof

:install_ps_profile
if not exist "%~1" call md "%~dp1"
findstr /c:"leovim\scripts\z.ps1" "%~1" >nul 2>&1
if errorlevel 1 echo if (Test-Path "$env:USERPROFILE\.leovim\scripts\z.ps1") { . "$env:USERPROFILE\.leovim\scripts\z.ps1" }>>"%~1"
goto :eof
