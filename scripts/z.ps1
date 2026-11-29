# z.lua jump integration for PowerShell, dot-sourced from $PROFILE by install.cmd.
# No-op unless both `lua` and %USERPROFILE%\z.lua exist.
$__leovim_zlua = Join-Path $env:USERPROFILE 'z.lua\z.lua'
if ((Get-Command lua -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath $__leovim_zlua)) {
    Invoke-Expression (& { (lua $__leovim_zlua --init powershell once enhanced) -join "`n" })
}
Remove-Variable __leovim_zlua -ErrorAction SilentlyContinue
