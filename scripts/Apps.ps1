function Install-Apps([string]$Arch,[string]$Overlay) {
    $dest = Make-Directory "$Overlay\WinFE\Apps"
    $inputDir = "$root\inputs\$Arch"
    $apps = [ordered]@{}
    if (Test-Path -LiteralPath "$inputDir\XWays") {
        $folder = "$inputDir\XWays"
        $name = if ($Arch -eq 'x64') { 'xwforensics64.exe','winhex64.exe' } else { 'xwforensics.exe','winhex.exe' }
        $exe = $name | Where-Object { Test-Path -LiteralPath "$folder\$_" } | Select-Object -First 1
        if (!$exe -or (Get-PEMachine "$folder\$exe") -ne $Arch) { throw "Expected a native $Arch X-Ways or WinHex executable under $folder." }
        Copy-Contents $folder "$dest\XWays"
        $apps.XWays = "XWays\$exe"
    } else {
        $zip = Download 'https://www.x-ways.net/winhex.zip' 'winhex.zip' '3A157CD957309FF89087AA8FD0C7B3D16F1B249A0AAA96A4434499722190B707'
        Unzip $zip "$dest\XWays"
        $apps.XWays = 'XWays\winhex.exe'
        $apps.WinHexUsesWow64 = $Arch -eq 'x64'
    }
    if ($apps.XWays) {
        $viewer = if ($Arch -eq 'x64') { 'x64\viewer' } else { 'viewer' }
        $viewerDll = Get-ChildItem "$dest\XWays\$viewer" -Filter 'sccvw.dll' -Recurse -File -ErrorAction SilentlyContinue | Select-Object -First 1
        $apps.Viewer = [bool]($viewerDll -and (Get-PEMachine $viewerDll.FullName) -eq $Arch)
        $player = "$dest\XWays\MPlayer\mplayer.exe"
        $apps.MPlayer = (Test-Path -LiteralPath $player) -and (Get-PEMachine $player) -eq $Arch
    }
    if (Test-Path -LiteralPath "$inputDir\FTK") {
        Copy-Contents "$inputDir\FTK" "$dest\FTK"
        $apps.FTK = 'FTK\FTK Imager.exe'
    } elseif ($Arch -eq 'x64') {
        $zip = Download 'https://d1kpmuwb7gvu1i.cloudfront.net/8.3/Imager/Exterro_FTK_Imager_8.3.1.6.zip' 'ftk-8.3.1.6.zip' '32A465DF6CDA35D4D44E1985ED6B9BBD2F956116B3F365909D1A86931B3AA729'
        $stage = Make-Directory "$job\ftk-setup"
        Unzip $zip $stage
        $setup = "$stage\Exterro_FTK_Imager_(x64).exe"
        Check-Signer $setup 'O="?(ACCESSDATA GROUP, INC\.|Exterro,? Inc\.?)'
        $admin = Make-Directory "$job\ftk-admin"
        $argsLine = '/s /a /v"/qn TARGETDIR=\"' + $admin + '\" /l*v \"' + $job + '\ftk-msi.log\""'
        $p = Start-Process $setup -ArgumentList $argsLine -WorkingDirectory $stage -WindowStyle Hidden -Wait -PassThru
        if ($p.ExitCode) { throw "FTK administrative extraction failed ($($p.ExitCode)). See $job\ftk-msi.log." }
        $exe = @(Get-ChildItem -LiteralPath $admin -Recurse -Filter 'FTK Imager.exe' -File)
        if ($exe.Count -ne 1) { throw 'Unexpected FTK installer layout.' }
        Copy-Contents $exe[0].DirectoryName "$dest\FTK"
        $apps.FTK = 'FTK\FTK Imager.exe'
    }
    if ($Arch -eq 'x64') {
        $sevenZip = Download 'https://github.com/ip7z/7zip/releases/download/26.06/7z2606-x64.exe' '7z2606-x64.exe' '9B697F65ECC2D9B0152F5EE96D72DDE522A7827690349D9307935DACF40F42EC'
        Unzip $sevenZip "$dest\7-Zip"
        $apps.DiskBrowser = '7-Zip\7zFM.exe'
    }
    $platform = if ($Arch -eq 'x64') { 'win64' } else { 'win32' }
    $hash = if ($Arch -eq 'x64') { '992d19dbd0b8a7cde9167d2f7780b1ef6f92acc8a71acfa736101a21f35181e1' } else { '8a12a33416ecb319ee06569fd7b5319af7362dfb6ef680df74b4a2c49af6515a' }
    $zip = Download "https://download.videolan.org/pub/videolan/vlc/3.0.23/$platform/vlc-3.0.23-$platform.zip" "vlc-$platform.zip" $hash
    Unzip $zip "$job\vlc-$Arch"
    Copy-Contents "$job\vlc-$Arch\vlc-3.0.23" "$dest\VLC"
    $apps.Media = 'VLC\vlc.exe'
    $ffHash = if ($Arch -eq 'x64') { '7D63BD167A5BD61FB3A2B3CE2E49F56C6F56A1A28472BB4284D63BFBEFA002C0' } else { 'EA9DA84C5D36074ABDDBBA61E5449E5BDF46D9ADFBC6FF016D0C92886F0E303D' }
    $ff = Download "https://download-installer.cdn.mozilla.net/pub/firefox/releases/153.9.0esr/$platform/en-US/Firefox%20Setup%20153.9.0esr.exe" "firefox-153.9.0esr-$platform.exe" $ffHash
    Check-Signer $ff 'O="?Mozilla Corporation'
    Unzip $ff "$job\firefox-$Arch"
    Copy-Contents "$job\firefox-$Arch\core" "$dest\Firefox"
    $policies = Make-Directory "$dest\Firefox\distribution"
    '{"policies":{"DisableTelemetry":true,"DontCheckDefaultBrowser":true}}' | Set-Content -LiteralPath "$policies\policies.json" -Encoding Ascii
    $apps.Firefox = 'Firefox\firefox.exe'
    # Keep the legacy RAM image small. A matching private portable Chrome is also supported.
    if (Test-Path -LiteralPath "$inputDir\Chrome") {
        Copy-Contents "$inputDir\Chrome" "$dest\Chrome"
        $apps.Chrome = 'Chrome\chrome.exe'
    } elseif ($Arch -eq 'x64') {
        $build = '160.0.8195.19'
        $url = "https://storage.googleapis.com/chrome-for-testing-public/$build/win64/chrome-win64.zip"
        $zip = Download $url "chrome-$build.zip" '577F8245ED6D21399E7E45B3A0B1C1175CB908520497587F12C5D18BEF00D68E'
        Unzip $zip "$job\chrome"
        Copy-Contents "$job\chrome\chrome-win64" "$dest\Chrome"
        $apps.Chrome = 'Chrome\chrome.exe'
    }
    foreach ($key in 'FTK','XWays','Media','Chrome','Firefox','DiskBrowser') {
        $expected = if ($key -eq 'XWays' -and $apps.WinHexUsesWow64) { 'x86' } else { $Arch }
        if ($apps[$key] -and (Get-PEMachine "$dest\$($apps[$key])") -ne $expected) { throw "Expected a $expected executable for $key." }
    }
    return $apps
}
