# WinFE

Windows forensic triage media for examining disks and images. On a 64-bit Windows 10/11 PC, extract the repository and **double-click [Create ISO.cmd](Create%20ISO.cmd)**. Setup fetches the dependencies and writes two bootable ISOs, SHA-256 hashes and manifests to `artifacts\<run>\`.

| ISO | Use it for | Included tools |
| --- | --- | --- |
| **x64 · Windows 11 Insider** | Use WinHex and FTK Imager in the same boot. Each build checks the current Canary / Future Platforms offer. | WinHex evaluation, FTK Imager, 7-Zip disk browser, VLC, Firefox ESR and experimental Chrome. Accepts licensed x64 X-Ways. |
| **x86 · Windows 10 PE** | IA32 UEFI or legacy BIOS on older PCs. | WinHex evaluation, VLC and Firefox ESR. |

To preview a photo or video on x64, choose **Browse evidence disk**, select the file and press **F3**. Both images start with disks offline and automount disabled. Networking is opt-in. Copy the ISOs onto an existing Ventoy drive. For a custom wallpaper, place a **1920 × 1080 PNG** at `branding\logo.png` before building.

[Build, drivers and branding](docs/build.md) · [Examining files, photos and videos](docs/field.md) · [Test results and compatibility](docs/validation.md)
