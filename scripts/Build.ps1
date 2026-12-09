[CmdletBinding()]
param(
    [ValidateSet('both','x64','x86')][string]$Architecture = 'both',
    [string]$SourceISO
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$env:PSModulePath = "$PSHOME\Modules;" + $env:PSModulePath
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$root = (Get-Item -LiteralPath "$PSScriptRoot\..").FullName
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\Apps.ps1"

function Get-ImageInfo([string]$File) {
    $xml = Join-Path $stage 'images.xml'
    Run $wim @('info',$File,'--extract-xml',$xml)
    [xml][IO.File]::ReadAllText($xml)
}

function Get-LocalPeSource([string]$Iso,[string]$Arch) {
    $file = (Get-Item -LiteralPath $Iso).FullName
    $old = Get-DiskImage -ImagePath $file
    if (!$old.Attached) { $null = Mount-DiskImage -ImagePath $file -Access ReadOnly; $script:ownedIso = $file }
    $vol = Get-DiskImage -ImagePath $file | Get-Volume | Where-Object DriveLetter | Select-Object -First 1
    if (!$vol) { throw "Could not read source ISO $file." }
    $volume = "$($vol.DriveLetter):\"
    $image = Join-Path $volume 'sources\boot.wim'
    $type = if ($Arch -eq 'x64') { '9' } else { '0' }
    $meta = Get-ImageInfo $image
    $pe = @($meta.WIM.IMAGE | Where-Object { $_.WINDOWS.ARCH -eq $type -and $_.WINDOWS.INSTALLATIONTYPE -eq 'WindowsPE' -and $_.NAME -notmatch 'Setup' })
    if ($pe.Count -ne 1) { throw "Expected exactly one $Arch base PE image in sources\boot.wim." }
    foreach ($item in 'boot','efi','bootmgr','bootmgr.efi') {
        Copy-Item -LiteralPath (Join-Path $volume $item) -Destination $media -Recurse -Force
    }
    [ordered]@{ Path=$image; Volume=$volume; Index=$pe[0].INDEX; Kind='ISO'; Id=[IO.Path]::GetFileName($file); Flight='local'; Sha256=(Get-FileHash -LiteralPath $file).Hash }
}

function Add-DesktopLibraries($Source,[string]$Arch,[string]$Version,[string]$Overlay,$Apps) {
    $paths = @()
    $packages = @()
    if ($Apps.FTK) {
        $paths += '/Windows/System32/avifil32.dll','/Windows/System32/msvfw32.dll'
        $packages += 'Microsoft-Windows-Client-Features-Package'
    }
    if ($Apps.WinHexUsesWow64) {
        $paths += "@$PSScriptRoot\winhex-wow64.txt"
        $packages += 'Microsoft-Win4-WOW64-Feature','Microsoft-Windows-Client-Desktop-Required-WOW64-Package',
            'Microsoft-Windows-EditionPack-Professional-Package','Microsoft-Windows-EditionPack-Professional-WOW64-Package'
    }
    if (!$paths.Count) { return }
    if ($Source.Kind -eq 'UUP') {
        $reply = (Get-Catalog "https://api.uupdump.net/get.php?id=$($Source.Id)&lang=en-us&edition=professional").response
        $arguments = @('extract',$Source.Path,'3')
        foreach ($package in $packages) {
            $name = "$package.esd"
            $entry = $reply.files.$name
            if ($entry.sha256 -notmatch '^[0-9a-f]{64}$' -or ([uri]$entry.url).DnsSafeHost -notmatch '(^|\.)delivery\.mp\.microsoft\.com$' -or ([uri]$entry.url).Scheme -notin 'https','http') {
                throw "Matching Windows component unavailable for flight $($Source.Flight): $name"
            }
            $ref = Download $entry.url "$($Source.Id)-$name" $entry.sha256
            $arguments += "--ref=$ref"
        }
    } else {
        $install = @('install.wim','install.esd') | ForEach-Object { Join-Path $Source.Volume "sources\$_" } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        if (!$install) { throw 'Local source must include install.wim or install.esd for matching desktop libraries.' }
        $metadata = Get-ImageInfo $install
        $machine = if ($Arch -eq 'x64') { '9' } else { '0' }
        $os = @($metadata.WIM.IMAGE | Where-Object { $_.WINDOWS.ARCH -eq $machine -and $_.WINDOWS.VERSION.BUILD -eq $Version.Split('.')[0] }) | Select-Object -First 1
        if (!$os) { throw "No matching Windows installation image on source ISO for $Version." }
        $arguments = @('extract',$install,$os.INDEX)
    }
    Run $wim ($arguments + $paths + "--dest-dir=$Overlay" + '--preserve-dir-structure' + '--no-acls')
    if ($Apps.FTK) {
        foreach ($name in 'avifil32.dll','msvfw32.dll') {
            if ((Get-PEMachine "$Overlay\Windows\System32\$name") -ne $Arch) { throw "Wrong architecture for $name." }
        }
    }
    if ($Apps.WinHexUsesWow64) {
        $desktopHive = Make-Directory "$stage\desktop-registry"
        Run $wim ($arguments + '/Windows/System32/config/SOFTWARE' + "--dest-dir=$desktopHive" + '--no-acls')
        $native = Make-Directory "$stage\kernel-version"
        Run $wim @('extract',$Source.Path,$Source.Index,'/Windows/System32/ntdll.dll',"--dest-dir=$native",'--no-acls')
        $x86 = Get-Item -LiteralPath "$Overlay\Windows\SysWOW64\ntdll.dll"
        if ((Get-PEMachine $x86.FullName) -ne 'x86' -or (Get-PEMachine "$Overlay\Windows\System32\wow64.dll") -ne 'x64' -or
            $x86.VersionInfo.FileVersion -ne (Get-Item -LiteralPath "$native\ntdll.dll").VersionInfo.FileVersion) {
            throw 'The WinHex WOW64 runtime does not match the PE kernel libraries.'
        }
    }
}

function Add-Drivers([string]$Arch,[string]$Overlay) {
    $list = @()
    foreach ($kind in 'storage','network') {
        $infs = "$root\inputs\$Arch\drivers\$kind"
        $lines = @('@echo off','setlocal DisableDelayedExpansion')
        if ($kind -eq 'network') {
            $lines += 'call X:\WinFE\allow-adapters.cmd >>X:\WinFE\Session\drivers.log 2>&1'
            $lines += 'if errorlevel 1 exit /b 1'
        }
        if (Test-Path -LiteralPath $infs) {
            $to = "$Overlay\WinFE\Drivers\$kind"
            Copy-Contents $infs $to
            foreach ($inf in Get-ChildItem -LiteralPath $to -Recurse -File -Filter '*.inf' | Sort-Object FullName) {
                $relative = $inf.FullName.Substring($Overlay.Length)
                if ($relative -match '[%"\r\n]' -or $relative -match '[^\x20-\x7E]') { throw "Use an ASCII driver path without percent or quote characters: $relative" }
                $lines += ('drvload.exe "X:' + $relative + '" >>X:\WinFE\Session\drivers.log 2>&1')
                $lines += 'if errorlevel 1 exit /b 1'
                $list += [ordered]@{ Path=$relative; Sha256=(Get-FileHash -LiteralPath $inf.FullName).Hash }
            }
        }
        ($lines + 'exit /b 0') | Set-Content -LiteralPath "$Overlay\WinFE\drivers-$kind.cmd" -Encoding Ascii
    }
    $list
}

function Set-Brand([string]$SystemDir) {
    $logo = "$root\branding\logo.png"
    if (!(Test-Path -LiteralPath $logo)) { return }
    Add-Type -AssemblyName System.Drawing
    $inputImage = [Drawing.Image]::FromFile($logo)
    try {
        if ($inputImage.RawFormat.Guid -ne [Drawing.Imaging.ImageFormat]::Png.Guid -or $inputImage.Width -ne 1920 -or $inputImage.Height -ne 1080) { throw 'branding\logo.png must be a 1920 x 1080 PNG.' }
        $canvas = [Drawing.Bitmap]::new(1920,1080)
        $g = [Drawing.Graphics]::FromImage($canvas)
        try {
            $g.Clear([Drawing.Color]::FromArgb(28,35,40))
            $g.DrawImageUnscaled($inputImage,0,0)
            $canvas.Save("$SystemDir\winfe-wallpaper.bmp",[Drawing.Imaging.ImageFormat]::Bmp)
            $canvas.Save("$SystemDir\winpe.jpg",[Drawing.Imaging.ImageFormat]::Jpeg)
            Copy-Item -LiteralPath "$SystemDir\winpe.jpg" -Destination "$SystemDir\winre.jpg"
        } finally { $g.Dispose(); $canvas.Dispose() }
    } finally { $inputImage.Dispose() }
}

function Build-Image([string]$Arch) {
    $stage = Make-Directory "$job\$Arch"
    $media = Make-Directory "$stage\media"
    $null = Make-Directory "$media\sources"
    $overlay = Make-Directory "$stage\overlay"
    $sys = Make-Directory "$overlay\Windows\System32"
    $null = Make-Directory "$sys\config"
    $wimFile = "$media\sources\boot.wim"
    if ($SourceISO -and ($Architecture -ne 'both' -or $Arch -eq 'x64')) {
        $src = Get-LocalPeSource $SourceISO $Arch
    } else {
        $src = Get-FlightSource $Arch
        $src.Index = 2
        Run $wim @('extract',$src.Path,'1','/boot','/efi','/bootmgr','/bootmgr.efi',"--dest-dir=$media",'--no-acls')
    }
    $meta = Get-ImageInfo $src.Path
    $image = @($meta.WIM.IMAGE | Where-Object INDEX -eq $src.Index)[0]
    $windows = $image.WINDOWS
    $machine = if ($Arch -eq 'x64') { '9' } else { '0' }
    if ($null -eq $windows -or $windows.INSTALLATIONTYPE -ne 'WindowsPE' -or $windows.ARCH -ne $machine) { throw "Unexpected $Arch PE metadata." }
    $version = "$($windows.VERSION.BUILD).$($windows.VERSION.SPBUILD)"
    if ($src.Kind -eq 'UUP' -and $Arch -eq 'x64' -and $version.Split('.')[0] -ne $src.Flight.Split('.')[0]) {
        throw "Recovery base $version does not match flight $($src.Flight)."
    }
    Write-Host "Building $Arch from PE $version (source $($src.Flight))."
    Run $wim @('export',$src.Path,$src.Index,$wimFile,'WinFE','--boot','--compress=LZX','--threads=4')
    Run $wim @('extract',$wimFile,'1','/Windows/System32/config/SYSTEM','/Windows/System32/config/SOFTWARE',"--dest-dir=$stage",'--no-acls')
    [WinFEHive]::Configure("$stage\SYSTEM","$sys\config\SYSTEM")
    $desk = Make-Directory "$overlay\WinFE"
    Copy-Contents "$root\runtime" $desk
    Copy-Item -LiteralPath "$root\bin\$Arch\WinFE.exe" -Destination $desk
    $processArch = if ($Arch -eq 'x64') { 'amd64' } else { 'x86' }
    $answer = '<unattend xmlns="urn:schemas-microsoft-com:unattend"><settings pass="windowsPE"><component name="Microsoft-Windows-Setup" processorArchitecture="' + $processArch + '" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS"><EnableNetwork>false</EnableNetwork><EnableFirewall>true</EnableFirewall></component></settings></unattend>'
    $answer | Set-Content -LiteralPath "$desk\offline.xml" -Encoding Ascii
    @('[LaunchApp]','AppPath = X:\WinFE\WinFE.exe') | Set-Content -LiteralPath "$sys\winpeshl.ini" -Encoding Ascii
    $drivers = @(Add-Drivers $Arch $overlay)
    Set-Brand $sys
    $apps = Install-Apps $Arch $overlay
    Add-DesktopLibraries $src $Arch $version $overlay $apps
    $desktopSoftware = if ($apps.WinHexUsesWow64) { "$stage\desktop-registry\SOFTWARE" } else { '' }
    [WinFEHive]::ConfigureSoftware("$stage\SOFTWARE","$sys\config\SOFTWARE",$desktopSoftware)
    $tools = @('[apps]')
    $available = @('[available]')
    $hashes = [ordered]@{}
    foreach ($key in 'XWays','FTK','Media','Chrome','Firefox','DiskBrowser') {
        $available += "$key=$([int][bool]$apps[$key])"
        if ($apps[$key]) {
            $tools += "$key=$($apps[$key])"
            $exe = Get-Item -LiteralPath "$desk\Apps\$($apps[$key])"
            $hashes[$key] = [ordered]@{ Path=$apps[$key]; Version=$exe.VersionInfo.FileVersion; Sha256=(Get-FileHash -LiteralPath $exe.FullName).Hash }
        }
    }
    $examiner = if ($apps.XWays -like '*winhex*') { 'WinHex' } else { 'X-Ways Forensics' }
    ($tools + $available + '[labels]' + "Examiner=$examiner") | Set-Content -LiteralPath "$desk\tools.ini" -Encoding Ascii
    $report = [ordered]@{
        Architecture=$Arch; RecoveryBuild=$version; Source=$src.Kind; SourceId=$src.Id; OfferedFlight=$src.Flight; SourceSha256=$src.Sha256
        Apps=$hashes; WinHexUsesWow64=[bool]$apps.WinHexUsesWow64; XWaysViewerDetected=[bool]$apps.Viewer; NativeMPlayerDetected=[bool]$apps.MPlayer
        AdditionalDrivers=$drivers; CustomWallpaper=(Test-Path -LiteralPath "$sys\winpe.jpg"); SanPolicy=3; NoAutoMount=1; NetworkAtStartup=$false
    }
    $report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath "$desk\build.json" -Encoding UTF8
    Push-Location -LiteralPath $stage
    try {
        Run $wim @('update',$wimFile,'1','--command=add overlay /','--no-acls','--threads=4')
    } finally { Pop-Location }
    Run $wim @('verify',$wimFile)
    $efi = "$media\efi\microsoft\boot\efisys_noprompt.bin"
    if (!(Test-Path -LiteralPath $efi)) { $efi = "$media\efi\microsoft\boot\efisys.bin" }
    foreach ($needed in $efi,"$media\boot\etfsboot.com","$media\boot\bcd","$media\efi\microsoft\boot\bcd") {
        if (!(Test-Path -LiteralPath $needed)) { throw "Missing boot asset: $needed" }
    }
    $name = "WinFE-$Arch-$version"
    $iso = "$publish\$name.iso"
    Run "$job\oscdimg.exe" @('-u2','-udfver102','-h','-m','-o','-lWINFE',"-bootdata:2#p0,e,b$media\boot\etfsboot.com#pEF,e,b$efi",$media,$iso)
    if ((Get-Item -LiteralPath $iso).Length -le (Get-Item -LiteralPath $wimFile).Length) { throw 'Incomplete ISO.' }
    $report.IsoSha256 = (Get-FileHash -LiteralPath $iso).Hash
    "$($report.IsoSha256)  $name.iso" | Set-Content -LiteralPath "$publish\$name.sha256" -Encoding Ascii
    $report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath "$publish\$name.json" -Encoding UTF8
}

if (![Environment]::Is64BitProcess) { throw 'Run the builder on 64-bit Windows 10/11.' }
$cache = Make-Directory "$root\.cache"
$buildRoot = Make-Directory "$root\.build"
$out = Make-Directory "$root\artifacts"
$tag = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0,6)
$lock = [IO.File]::Open("$buildRoot\build.lock",'OpenOrCreate','ReadWrite','None')
$ownedIso = $null
try {
    $job = Make-Directory "$buildRoot\$tag"
    $publish = Make-Directory "$job\publish"
    Start-Transcript -LiteralPath "$out\$tag.log" | Out-Null
    Get-BuildTools
    Add-Type -Path "$PSScriptRoot\Hive.cs"
    $wim = "$job\wimlib\wimlib-imagex.exe"
    $arches = if ($Architecture -eq 'both') { 'x64','x86' } else { $Architecture }
    foreach ($arch in $arches) { Build-Image $arch }
    [IO.Directory]::Move($publish,"$out\$tag")
    Write-Host "Completed. ISOs, hashes and manifests: $out\$tag"
    $finished = $true
} finally {
    try {
        if ($ownedIso) { Dismount-DiskImage -ImagePath $ownedIso | Out-Null }
        if ($job) { Stop-Transcript -ErrorAction SilentlyContinue | Out-Null }
        if ($finished -and (Split-Path -LiteralPath $job) -eq $buildRoot -and (Split-Path $job -Leaf) -eq $tag) {
            # WinSxS manifest names can take the staged path beyond MAX_PATH in Windows PowerShell 5.1.
            $longPath = if ($job.StartsWith('\\')) { '\\?\UNC\' + $job.Substring(2) } else { '\\?\' + $job }
            Remove-Item -LiteralPath $longPath -Recurse -Force
        }
    } finally { $lock.Dispose() }
}
