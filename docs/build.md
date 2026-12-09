# Build and customize

Use a 64-bit Windows 10 or 11 workstation with Windows PowerShell 5.1, the inbox `curl.exe` and `tar.exe`, internet access, and about 20 GB free on a local NTFS volume. Extract the entire repository first. A short path such as `C:\WinFE` is easiest. Double-click **Create ISO.cmd**. There is no ADK installation, Windows enrollment change, target USB selection, or ISO download dialog.

The default job creates two ISOs in a new `artifacts\<run>` folder, each with a SHA-256 file and JSON manifest. A build transcript sits alongside the run folders. The builder caches verified downloads in `.cache\`, checks for a new x64 flight on every run, and publishes the set only after both images pass WIM verification. A failed run keeps its private staging directory under `.build\` for diagnosis. Retry the same command after a download outage. Prior published runs are preserved.

## Where Windows comes from

The x64 builder asks UUP dump for the current amd64 Canary offer. Microsoft now calls this branch **Experimental (Future Platforms)**. The builder downloads the English recovery image, boot files and required desktop components from Microsoft's Windows Update CDN and creates a forensic ISO locally. This avoids downloading the multi-gigabyte desktop installer. The manifest records the flight ID, offered build, source SHA-256 and actual recovery build. A newer cumulative update may have a higher revision than the recovery binary. An unavailable current flight stops the build. [Flight Hub](https://learn.microsoft.com/en-us/windows-insider/flight-hub/) · [Microsoft's channel changes](https://blogs.windows.com/windows-insider/2026/04/10/improving-your-windows-insider-experience/) · [UUP dump](https://uupdump.net/)

The x86 companion uses fixed Windows 10 22H2 feature media with a 19041 recovery base. Microsoft ended supported x86 WinPE releases with the Windows 10 version 2004 add-on. The x64 and x86 ISOs use the boot loaders shipped with their respective source media. [Microsoft ADK architecture guidance](https://learn.microsoft.com/en-us/windows-hardware/get-started/adk-install)

Advanced builds run from the checkout root:

```powershell
.\scripts\Build.ps1 -Architecture x64
.\scripts\Build.ps1 -Architecture x86
.\scripts\Build.ps1 -Architecture x64 -SourceISO 'C:\Media\WindowsInsider.iso'
```

The local override expects a Microsoft installation ISO of the selected architecture with a base PE index in `sources\boot.wim`, original BIOS and EFI files, and `install.wim` or `install.esd` for matching Windows desktop libraries. When building both, the override applies to x64. The builder temporarily attaches the ISO read-only. Microsoft's prebuilt Insider ISO downloads are also available through the Insider portal. [Microsoft Insider ISOs](https://learn.microsoft.com/en-us/windows-insider/isos/)

## Optional inputs

| Path under the checkout | Contents |
| --- | --- |
| `branding\logo.png` | A **1920 × 1080 PNG** covering the full wallpaper. Both environments use it. |
| `inputs\x64\XWays\` | Optional replacement for the public WinHex evaluation. Supply a clean licensed portable folder with `xwforensics64.exe` or `winhex64.exe` at its root. Preserve all vendor subdirectories. |
| `inputs\x86\XWays\` | Optional portable folder with `xwforensics.exe` or `winhex.exe`. Replaces the public WinHex evaluation. |
| `inputs\<arch>\FTK\` | Optional complete native portable folder containing `FTK Imager.exe`. The x64 default is fetched automatically. |
| `inputs\<arch>\Chrome\` | Optional complete portable Chrome folder with native `chrome.exe`. The x64 default is pinned Chrome for Testing. |
| `inputs\<arch>\drivers\storage\` | Extracted signed OEM storage, RAID/VMD, controller or licensing-device INF packages, including their catalogs and SYS files. |
| `inputs\<arch>\drivers\network\` | Extracted signed Ethernet NIC packages. These load when the examiner enables networking. |

Use `x64` or `x86` for `<arch>`. Include only the drivers for your test fleet. A supplied INF that fails to load stops that stage and records the error in `X:\WinFE\Session\drivers.log`. The loader uses **Drvload** after boot from the RAM image. Drivers requiring an installed service, reboot, or boot-critical preloading need separate integration and validation. [Microsoft Drvload reference](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/drvload-command-line-options)

Use a clean application distribution. Anything inside a supplied folder becomes part of the local ISO, including any saved credentials, license files or existing case material left there. Inputs, downloads and completed ISOs are excluded from Git.

## Tool provenance

FTK Imager 8.3.1.6 is downloaded from Exterro's published package. The builder verifies its pinned ZIP hash and signed installer, performs an administrative extraction, and includes the application folder and matching Windows Video for Windows libraries. WinHex evaluation, 7-Zip, VLC, Firefox ESR, Chrome for Testing, wimlib and Microsoft's Oscdimg cabinet also use pinned SHA-256 hashes. A changed upstream archive fails verification. Update pins after checking the new vendor package and repeating the [acceptance tests](validation.md). [Exterro download](https://www.exterro.com/ftk-downloads/ftk-imager-8-3-1) · [WinHex](https://www.x-ways.net/winhex/) · [VideoLAN](https://www.videolan.org/vlc/download-windows.html) · [Mozilla Firefox ESR](https://www.mozilla.org/en-US/firefox/enterprise/) · [Google Chrome for Testing](https://developer.chrome.com/docs/automation/chrome-for-testing) · [wimlib](https://wimlib.net/) · [Microsoft ADK](https://learn.microsoft.com/en-us/windows-hardware/get-started/adk-install)

The public WinHex executable is 32-bit. For the default x64 build, setup adds the WOW64 runtime, 32-bit Windows libraries, Microsoft signature catalogs and side-by-side assembly registrations from the same Windows source. A supplied native x64 WinHex or X-Ways folder uses the native path. The JSON manifest records this choice in `WinHexUsesWow64`. Microsoft lists cross-architecture applications as a limitation of standard PE. Recheck WinHex on each new Canary flight. [Microsoft WOW64](https://learn.microsoft.com/en-us/windows/win32/winprog64/running-32-bit-applications) · [WinPE limitations](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/winpe-intro) · [7-Zip release](https://github.com/ip7z/7zip/releases/tag/26.06)

The repository contains the native launcher's C source and two small prebuilt executables. To reproduce them with Zig 0.15.2, run `native\Rebuild.ps1 -Zig C:\Tools\zig.exe`. Refer to the Microsoft and application license terms for permitted use and redistribution. Microsoft describes WinPE use in the context of deployment and recovery. [WinPE limitations](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/winpe-intro)
