@echo off
diskpart /s X:\WinFE\disks.txt > X:\WinFE\Session\disks.txt 2>&1
type X:\WinFE\Session\disks.txt
