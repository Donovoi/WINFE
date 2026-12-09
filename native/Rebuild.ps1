param([string]$Zig = 'zig.exe')
$ErrorActionPreference='Stop'
foreach ($pair in @(@('x64','x86_64-windows-gnu'),@('x86','x86-windows-gnu'))) {
    & $Zig cc -target $pair[1] -Os -s -Wall -Wextra -Werror -Wno-missing-field-initializers -municode '-Wl,--subsystem,windows' "$PSScriptRoot\desk.c" -lbcrypt -lcomdlg32 -lgdi32 -ladvapi32 -o "$PSScriptRoot\..\bin\$($pair[0])\WinFE.exe"
    if ($LASTEXITCODE) { throw "Compilation failed for $($pair[0])" }
}
