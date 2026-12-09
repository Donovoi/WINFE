# Validation and compatibility

Each build records the exact source and application versions, verifies the customized WIM, and calculates the final ISO's SHA-256. On the build PC, use `Get-FileHash .\WinFE-x64-*.iso` in the run folder to check a copied ISO against its `.sha256` file.

## December 2026 VM checks

| Check | Observation |
| --- | --- |
| Source selection | The live amd64 Canary query offered **29716.1013**. Its recovery image identified itself as **29716.1001**. Windows 10 x86 media supplied recovery build **19041.1**. |
| Firmware | x64 reached the examiner launcher on OVMF UEFI. x86 reached it on SeaBIOS with 3 GB RAM. |
| Ventoy | Booted x64 in normal mode from a virtual Ventoy **1.1.19** USB drive under both legacy BIOS and OVMF UEFI. The UEFI display was garbled at the Ventoy default. Selecting its **Highest** Windows/WinPE resolution produced a readable launcher. |
| Evidence visibility | FTK Imager **8.3.1.6** opened a disposable physical disk without assigning a letter. It displayed its FAT16 volume and the known file in the root directory. |
| Legacy examiner | WinHex **21.9** opened in the x86 environment. |
| Media and hash | In x86 PE, VLC displayed the known JPEG and played a synthetic H.264 MP4 from optical media. The file-hash tool returned the host's SHA-256 for the JPEG. |
| Storage defaults | DiskPart reported **Offline All**, automount disabled, and the writable test disk offline. The disposable disk's SHA-256 matched its pre-boot hash after both x86 inspection and the x64 Ventoy/FTK inspection. |
| Wired network | With an emulated Intel 82574L connected, packet captures on both images contained zero frames from power-on until operator opt-in. Both received a DHCP address after opt-in. On x86 the first status screen showed the link still starting. Running `ipconfig` again showed the lease. The older QEMU e1000 adapter reported a driver load error on Canary. |
| Browser | Firefox ESR opened on both x64 and x86 after network opt-in. Chrome for Testing 160's GPU process failed with the QEMU display. |

These results cover the named virtual configurations. Licensed X-Ways rendering, OEM controllers, physical Ventoy USB drives, Secure Boot, and IA32 UEFI still require device-specific validation. The x86 recovery base is old. Keep its network isolated unless needed. Windows 11 Canary requires a sufficiently recent CPU, and flight builds can expire. Record the actual PE build used for each case.

## Before field use

1. Boot on the target firmware, including its actual Secure Boot state. Confirm the launcher, offline storage policy and network startup state.
2. Attach a disposable representative disk through the same write blocker and controller used in the field. Compare its **whole-device** SHA-256 before and after boot, inspection, shutdown and reconnect. Include your GPT, MBR and removable-media cases.
3. Open a known image in FTK or licensed X-Ways. Verify expected partitions and paths, JPEG/PNG previews and the actual video containers/codecs in use. In X-Ways, check Gallery thumbnails and MPlayer frame extraction separately. Try a known encrypted sample with the appropriate key.
4. Use a separate destination to test acquisition, image verification, export and log persistence. Compare an exported test file's digest with the reference.
5. Capture traffic at the virtual NIC or switch port from before boot. Leave the cable attached, wait for the launcher, and open a local sample. Inspect guest-originated ARP, IPv6 discovery and DHCP before and after selecting **Enable wired network**. Check that the expected address appears, open a trusted page, and reboot to test the initial state again.
