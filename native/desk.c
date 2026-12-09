#ifndef UNICODE
#define UNICODE 1
#endif
#define _UNICODE
#include <windows.h>
#include <commdlg.h>
#include <bcrypt.h>
#include <stdio.h>
#include <wchar.h>
#include <strsafe.h>

#define BASE L"X:\\WinFE\\"
#define SESSION BASE L"Session\\"
#define APP BASE L"Apps\\"
#define CONFIG BASE L"tools.ini"
#define DONE (WM_APP + 1)
enum { XWAYS=101, FTK, MEDIA, HASH, DISKS, LOG, NETWORK, FIREFOX, CHROME, SHELL, POWER, BROWSE };
static HWND mainWindow, statusText, buttons[BROWSE-XWAYS+1];
static WCHAR hashPath[32768];
static BOOL networkStarted, hashing;

static void note(const WCHAR *message) {
    SYSTEMTIME utc;
    GetSystemTime(&utc);
    FILE *file = _wfopen(SESSION L"session.log", L"a, ccs=UTF-8");
    if (file) {
        fwprintf(file,L"%04u-%02u-%02uT%02u:%02u:%02uZ  %ls\n",utc.wYear,utc.wMonth,utc.wDay,
                 utc.wHour,utc.wMinute,utc.wSecond,message);
        fclose(file);
    }
    if (statusText) SetWindowTextW(statusText,message);
}
static void problem(const WCHAR *text) {
    note(text);
    MessageBoxW(mainWindow,text,L"WinFE",MB_ICONWARNING);
}
static DWORD run(const WCHAR *exe,const WCHAR *args,const WCHAR *dir,BOOL wait) {
    WCHAR cmd[32768];
    if (FAILED(StringCchPrintfW(cmd,ARRAYSIZE(cmd),L"\"%ls\" %ls",exe,args))) return ERROR_BUFFER_OVERFLOW;
    STARTUPINFOW si = { sizeof(si) };
    PROCESS_INFORMATION pi = {0};
    if (!CreateProcessW(exe,cmd,NULL,NULL,FALSE,wait ? CREATE_NO_WINDOW : 0,NULL,dir,&si,&pi)) return GetLastError();
    DWORD code = 0;
    if (wait) {
        WaitForSingleObject(pi.hProcess,INFINITE);
        GetExitCodeProcess(pi.hProcess,&code);
    }
    CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
    return code;
}
static BOOL policy(const WCHAR *path,const WCHAR *value,DWORD expected) {
    DWORD actual=0, size=sizeof(actual);
    return RegGetValueW(HKEY_LOCAL_MACHINE,path,value,RRF_RT_REG_DWORD,NULL,&actual,&size)==ERROR_SUCCESS && actual==expected;
}
static void appPath(const WCHAR *name,WCHAR *path,size_t count) {
    WCHAR relative[MAX_PATH];
    GetPrivateProfileStringW(L"apps",name,L"",relative,ARRAYSIZE(relative),CONFIG);
    path[0]=0;
    if (relative[0]) StringCchPrintfW(path,count,L"%ls%ls",APP,relative);
}
static void launch(const WCHAR *key,const WCHAR *args) {
    WCHAR path[MAX_PATH],dir[MAX_PATH],msg[450];
    appPath(key,path,ARRAYSIZE(path));
    if (!path[0]) return;
    StringCchCopyW(dir,ARRAYSIZE(dir),path);
    WCHAR *end=wcsrchr(dir,L'\\');
    if (end) *end=0;
    DWORD rc=run(path,args,dir,FALSE);
    if (rc) {
        StringCchPrintfW(msg,ARRAYSIZE(msg),L"%ls launch failed (Windows error %lu).",key,rc);
        problem(msg);
    } else {
        StringCchPrintfW(msg,ARRAYSIZE(msg),L"Started %ls.",key);
        note(msg);
    }
}
static BOOL pick(WCHAR *path,DWORD size) {
    OPENFILENAMEW dialog={sizeof(dialog)};
    dialog.hwndOwner=mainWindow; dialog.lpstrFile=path; dialog.nMaxFile=size;
    dialog.lpstrFilter=L"All files\0*.*\0"; dialog.lpstrInitialDir=SESSION;
    dialog.Flags=OFN_FILEMUSTEXIST|OFN_PATHMUSTEXIST|OFN_NOCHANGEDIR|OFN_EXPLORER;
    return GetOpenFileNameW(&dialog);
}
static DWORD WINAPI hashFile(void *unused) {
    (void)unused;
    BCRYPT_ALG_HANDLE alg=NULL; BCRYPT_HASH_HANDLE hash=NULL;
    DWORD got=0; BYTE buffer[65536], digest[32];
    HANDLE file=CreateFileW(hashPath,GENERIC_READ,FILE_SHARE_READ,NULL,OPEN_EXISTING,FILE_FLAG_SEQUENTIAL_SCAN,NULL);
    BOOL ok=file!=INVALID_HANDLE_VALUE && BCryptOpenAlgorithmProvider(&alg,BCRYPT_SHA256_ALGORITHM,NULL,0)==0 &&
            BCryptCreateHash(alg,&hash,NULL,0,NULL,0,0)==0;
    while (ok) {
        ok=ReadFile(file,buffer,sizeof(buffer),&got,NULL);
        if (!ok || !got) break;
        ok=BCryptHashData(hash,buffer,got,0)==0;
    }
    if (ok) ok=BCryptFinishHash(hash,digest,sizeof(digest),0)==0;
    if (hash) BCryptDestroyHash(hash);
    if (alg) BCryptCloseAlgorithmProvider(alg,0);
    if (file!=INVALID_HANDLE_VALUE) CloseHandle(file);
    WCHAR hex[65]=L"";
    if (ok) for (int i=0;i<32;i++) swprintf(hex+i*2,3,L"%02x",digest[i]);
    size_t count=wcslen(hashPath)+100;
    WCHAR *message=calloc(count,sizeof(WCHAR));
    if (message) StringCchPrintfW(message,count,L"%ls  %ls",ok ? hex : L"Hash failed",hashPath);
    PostMessageW(mainWindow,DONE,ok,(LPARAM)message);
    return 0;
}
static void showNetwork(void) {
    if (!networkStarted) {
        if (MessageBoxW(mainWindow,L"Initialize wired networking for this session?",L"Enable network",MB_YESNO|MB_ICONQUESTION)!=IDYES) return;
        if (run(L"X:\\Windows\\System32\\cmd.exe",L"/d /c X:\\WinFE\\drivers-network.cmd",BASE,TRUE) ||
            run(L"X:\\Windows\\System32\\wpeutil.exe",L"InitializeNetwork /NoWait",BASE,TRUE)) {
            problem(L"Network initialization failed. Check the adapter driver."); return;
        }
        networkStarted=TRUE;
        EnableWindow(buttons[FIREFOX-XWAYS],TRUE);
        EnableWindow(buttons[CHROME-XWAYS],GetPrivateProfileIntW(L"available",L"Chrome",0,CONFIG));
        SetWindowTextW(buttons[NETWORK-XWAYS],L"Network status");
        note(L"Network initialized by operator. Reboot to return to offline startup.");
    }
    run(L"X:\\Windows\\System32\\cmd.exe",L"/d /k X:\\WinFE\\network.cmd",BASE,FALSE);
}
static void action(int id) {
    WCHAR path[32768]=L"",args[32768];
    switch (id) {
    case XWAYS: launch(L"XWays",L""); break;
    case FTK: launch(L"FTK",L""); break;
    case BROWSE: {
        static const WCHAR viewer[] = L"\"" APP L"VLC\\vlc.exe\" --no-one-instance --no-qt-privacy-ask --no-media-library --image-duration=-1 --";
        if (RegSetKeyValueW(HKEY_CURRENT_USER,L"Software\\7-Zip\\FM",L"Viewer",REG_SZ,viewer,sizeof(viewer)) != ERROR_SUCCESS) {
            problem(L"Could not configure VLC for preview."); break;
        }
        launch(L"DiskBrowser",L"\\\\.\\");
        break;
    }
    case MEDIA:
        if (pick(path,ARRAYSIZE(path)) && SUCCEEDED(StringCchPrintfW(args,ARRAYSIZE(args),L"--no-qt-privacy-ask --no-media-library --image-duration=-1 -- \"%ls\"",path)))
            launch(L"Media",args);
        break;
    case HASH:
        if (!hashing && pick(path,ARRAYSIZE(path))) {
            StringCchCopyW(hashPath,ARRAYSIZE(hashPath),path);
            hashing=TRUE; EnableWindow(buttons[HASH-XWAYS],FALSE); note(L"Computing SHA-256...");
            HANDLE thread=CreateThread(NULL,0,hashFile,NULL,0,NULL);
            if (thread) CloseHandle(thread);
            else { hashing=FALSE; EnableWindow(buttons[HASH-XWAYS],TRUE); problem(L"Could not start hash worker."); }
        }
        break;
    case DISKS: run(L"X:\\Windows\\System32\\cmd.exe",L"/d /k X:\\WinFE\\inventory.cmd",BASE,FALSE); break;
    case LOG: run(L"X:\\Windows\\System32\\notepad.exe",SESSION L"session.log",BASE,FALSE); break;
    case NETWORK: showNetwork(); break;
    case FIREFOX:
        if (networkStarted) {
            CreateDirectoryW(SESSION L"Firefox",NULL);
            launch(L"Firefox",L"-no-remote -profile X:\\WinFE\\Session\\Firefox about:blank");
        }
        break;
    case CHROME: if (networkStarted) launch(L"Chrome",L"--user-data-dir=X:\\WinFE\\Session\\Chrome --no-first-run --no-default-browser-check --disable-sync --disable-background-networking about:blank"); break;
    case SHELL: run(L"X:\\Windows\\System32\\cmd.exe",L"/d",SESSION,FALSE); break;
    case POWER:
        if (MessageBoxW(mainWindow,L"Shut down and discard the RAM session? Save case data and logs first.",L"Shut down",MB_YESNO|MB_ICONQUESTION)==IDYES)
            run(L"X:\\Windows\\System32\\wpeutil.exe",L"Shutdown",BASE,TRUE);
        break;
    }
}
static LRESULT CALLBACK windowProc(HWND window,UINT msg,WPARAM w,LPARAM l) {
    switch (msg) {
    case WM_COMMAND: if (HIWORD(w)==BN_CLICKED) action(LOWORD(w)); return 0;
    case DONE:
        hashing=FALSE; EnableWindow(buttons[HASH-XWAYS],TRUE);
        if (l) { note((WCHAR*)l); MessageBoxW(window,(WCHAR*)l,L"SHA-256",MB_OK); free((void*)l); }
        else problem(L"Unable to record the hash.");
        return 0;
    case WM_CLOSE: action(POWER); return 0;
    }
    return DefWindowProcW(window,msg,w,l);
}
int WINAPI wWinMain(HINSTANCE instance,HINSTANCE previous,PWSTR args,int show) {
    (void)previous; (void)args; (void)show;
    CreateDirectoryW(SESSION,NULL);
    if (!policy(L"SYSTEM\\CurrentControlSet\\Services\\partmgr\\Parameters",L"SanPolicy",3) ||
        !policy(L"SYSTEM\\CurrentControlSet\\Services\\mountmgr",L"NoAutoMount",1)) {
        problem(L"Startup stopped. Offline-all and disabled automount could not be verified."); return 1;
    }
    note(L"Verified storage policy. Starting plug and play with networking disabled.");
    if (run(L"X:\\Windows\\System32\\wpeinit.exe",L"-unattend:X:\\WinFE\\offline.xml",BASE,TRUE) ||
        run(L"X:\\Windows\\System32\\cmd.exe",L"/d /c X:\\WinFE\\drivers-storage.cmd",BASE,TRUE)) {
        problem(L"Startup stopped. Inspect the PE initialization and driver logs."); return 1;
    }
    WCHAR wallpaper[]=L"X:\\Windows\\System32\\winfe-wallpaper.bmp";
    if (GetFileAttributesW(wallpaper)!=INVALID_FILE_ATTRIBUTES)
        SystemParametersInfoW(SPI_SETDESKWALLPAPER,0,wallpaper,SPIF_SENDCHANGE);
    WNDCLASSW cls={0};
    cls.lpfnWndProc=windowProc; cls.hInstance=instance; cls.hCursor=LoadCursor(NULL,IDC_ARROW);
    cls.hbrBackground=(HBRUSH)(COLOR_BTNFACE+1); cls.lpszClassName=L"WinFE_Desk";
    if (!RegisterClassW(&cls)) return 1;
    mainWindow=CreateWindowW(cls.lpszClassName,L"WinFE  |  Forensic triage",WS_OVERLAPPED|WS_CAPTION|WS_SYSMENU|WS_MINIMIZEBOX,
        CW_USEDEFAULT,CW_USEDEFAULT,575,408,NULL,NULL,instance,NULL);
    if (!mainWindow) return 1;
    WCHAR examiner[64]=L"X-Ways / WinHex";
    GetPrivateProfileStringW(L"labels",L"Examiner",L"X-Ways / WinHex",examiner,ARRAYSIZE(examiner),CONFIG);
    const WCHAR *labels[]={examiner,L"FTK Imager",L"Open photo or video",L"Hash a file (SHA-256)",L"List disks and volumes",L"Session log",L"Enable wired network",L"Firefox ESR",L"Chrome (experimental)",L"Command prompt",L"Shut down",L"Browse evidence disk (F3 previews media)"};
    HFONT font=(HFONT)GetStockObject(DEFAULT_GUI_FONT);
    for (int i=0;i<(int)ARRAYSIZE(labels);i++) {
        if (XWAYS+i==BROWSE && !GetPrivateProfileIntW(L"available",L"DiskBrowser",0,CONFIG)) continue;
        buttons[i]=CreateWindowW(L"BUTTON",labels[i],WS_VISIBLE|WS_CHILD|WS_TABSTOP|BS_PUSHBUTTON,
            18+(i%2)*267,14+(i/2)*45,255,36,mainWindow,(HMENU)(INT_PTR)(XWAYS+i),instance,NULL);
        SendMessageW(buttons[i],WM_SETFONT,(WPARAM)font,TRUE);
    }
    EnableWindow(buttons[0],GetPrivateProfileIntW(L"available",L"XWays",0,CONFIG));
    EnableWindow(buttons[1],GetPrivateProfileIntW(L"available",L"FTK",0,CONFIG));
    EnableWindow(buttons[CHROME-XWAYS],FALSE);
    EnableWindow(buttons[FIREFOX-XWAYS],FALSE);
    statusText=CreateWindowW(L"STATIC",L"",WS_VISIBLE|WS_CHILD|SS_LEFT,20,295,518,53,mainWindow,NULL,instance,NULL);
    SendMessageW(statusText,WM_SETFONT,(WPARAM)font,TRUE);
    note(L"Offline startup verified. Working files and session log are on X: (RAM).");
    ShowWindow(mainWindow,SW_SHOW); UpdateWindow(mainWindow);
    MSG msg;
    while (GetMessageW(&msg,NULL,0,0)>0) {
        if (!IsDialogMessageW(mainWindow,&msg)) { TranslateMessage(&msg); DispatchMessageW(&msg); }
    }
    return 0;
}
