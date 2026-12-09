# All inputs and outputs are rooted in the checkout. Run under 64-bit Windows PowerShell.
function Make-Directory([string]$Path) {
    [IO.Directory]::CreateDirectory($Path).FullName
}

function Run([string]$Exe, [string[]]$Arguments) {
    & $Exe @Arguments | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "$([IO.Path]::GetFileName($Exe)) failed ($LASTEXITCODE): $($Arguments -join ' ')" }
}

function Download([string]$Url, [string]$Name, [string]$Hash) {
    $dest = Join-Path $cache $Name
    if ((Test-Path -LiteralPath $dest) -and $Hash -and (Get-FileHash -LiteralPath $dest).Hash -eq $Hash) { return $dest }
    $part = "$dest.part"
    Write-Host "Downloading $Name"
    # UUP's content CDN can return HTTP links. Its expected SHA-256 comes from the HTTPS API.
    & curl.exe --fail --silent --show-error --location --retry 3 --connect-timeout 25 --output $part $Url
    if ($LASTEXITCODE) { throw "Download failed for $Name (curl $LASTEXITCODE)." }
    if ($Hash -and (Get-FileHash -LiteralPath $part).Hash -ne $Hash) { throw "SHA-256 mismatch for $Name." }
    Move-Item -LiteralPath $part -Destination $dest -Force
    return $dest
}

function Unzip([string]$File, [string]$Dest) {
    $null = Make-Directory $Dest
    Run "$env:SystemRoot\System32\tar.exe" @('-xf',$File,'-C',$Dest)
}

function Get-PEMachine([string]$File) {
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($File))
    try {
        if ($reader.ReadUInt16() -ne 0x5a4d) { throw "Invalid EXE or DLL: $File" }
        $reader.BaseStream.Position = 60
        $reader.BaseStream.Position = $reader.ReadInt32()
        if ($reader.ReadUInt32() -ne 0x4550) { throw "Invalid PE header: $File" }
        switch ($reader.ReadUInt16()) { 0x14c { 'x86' } 0x8664 { 'x64' } default { 'other' } }
    } finally { $reader.Dispose() }
}

function Check-Signer([string]$Path, [string]$Publisher) {
    $sig = Get-AuthenticodeSignature -LiteralPath $Path
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch $Publisher) {
        throw "Unexpected signature ($($sig.Status)): $Path"
    }
}

function Get-Catalog([string]$Url) {
    $json = & curl.exe --fail --silent --show-error --location --retry 4 --retry-max-time 180 --connect-timeout 20 --max-time 120 $Url
    if ($LASTEXITCODE) { throw "Catalog request failed (curl $LASTEXITCODE): $Url" }
    ($json -join "`n") | ConvertFrom-Json
}

function Get-BuildTools {
    $zip = Download 'https://wimlib.net/downloads/wimlib-1.14.5-windows-x86_64-bin.zip' 'wimlib-1.14.5.zip' '2F446D6FA3866582175F1A22A7BE198EEEE0AEC7ABA5B4E04AD25C99EAE2D265'
    Unzip $zip "$job\wimlib"
    $cab = Download 'https://download.microsoft.com/download/8e0c0f5a-abb5-4358-a51b-168eb40b1590/adk/Installers/bbf55224a0290f00676ddc410f004498.cab' 'oscdimg-26100.cab' '4F6351FE31FF58AA5EF81E407EF74071B149F0B42E200B4C036398C1068D687B'
    $id = 'fild40c79d789d460e48dc1cbd485d6fc2e'
    Run "$env:SystemRoot\System32\expand.exe" @($cab,"-F:$id",$job)
    Move-Item -LiteralPath "$job\$id" -Destination "$job\oscdimg.exe"
}

function Get-FlightSource([string]$Arch) {
    $api = 'https://api.uupdump.net'
    if ($Arch -eq 'x64') {
        $flight = (Get-Catalog "$api/fetchupd.php?arch=amd64&ring=Canary&flight=Active").response
        if ($flight.arch -ne 'amd64' -or $flight.foundBuild -notmatch '^\d{5}\.\d+$' -or $flight.updateTitle -notmatch 'Windows 11') {
            throw 'No current x64 Canary / Future Platforms flight returned. Retry when the flight service is available.'
        }
        $id = $flight.updateId
        $label = $flight.foundBuild
    } else {
        # Windows 10 22H2 x86 feature media; its recovery base reports 19041.
        $id = '869e4dc6-a459-4e66-ac91-5df3f06ee526'
        $label = '19045.2006'
    }
    $null = [guid]::Parse($id)
    $receipt = "$cache\$Arch-$id.sha256"
    $existing = "$cache\$Arch-$id.esd"
    if ((Test-Path -LiteralPath $receipt) -and (Test-Path -LiteralPath $existing)) {
        $prior = (Get-Content -Raw -LiteralPath $receipt).Trim()
        if ($prior -match '^[0-9a-f]{64}$' -and (Get-FileHash -LiteralPath $existing).Hash -eq $prior) {
            return [ordered]@{ Path=$existing; Flight=$label; Id=$id; Sha256=$prior; Kind='UUP' }
        }
    }
    $reply = (Get-Catalog "$api/get.php?id=$id&lang=en-us&edition=professional").response
    $file = $reply.files.'professional_en-us.esd'
    if (!$file -or $file.sha256 -notmatch '^[0-9a-f]{64}$' -or ([uri]$file.url).DnsSafeHost -notmatch '(^|\.)delivery\.mp\.microsoft\.com$' -or ([uri]$file.url).Scheme -notin 'https','http') {
        throw "Missing verified Microsoft recovery media for $Arch flight $label ($id)."
    }
    $path = Download $file.url "$Arch-$id.esd" $file.sha256
    $file.sha256 | Set-Content -LiteralPath $receipt -Encoding Ascii
    [ordered]@{ Path=$path; Flight=$label; Id=$id; Sha256=$file.sha256; Kind='UUP' }
}

function Copy-Contents([string]$Source, [string]$Dest) {
    $null = Make-Directory $Dest
    Get-ChildItem -Force -LiteralPath $Source | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $Dest -Recurse -Force }
}
