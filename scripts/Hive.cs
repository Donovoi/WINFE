using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

// Offline Registry Library can edit a private, extracted hive without loading HKLM or elevating.
public static class WinFEHive {
    [DllImport("offreg.dll", CharSet=CharSet.Unicode)] static extern int OROpenHive(string path, out IntPtr hive);
    [DllImport("offreg.dll", CharSet=CharSet.Unicode)] static extern int ORSaveHive(IntPtr hive, string path, uint major, uint minor);
    [DllImport("offreg.dll")] static extern int ORCloseHive(IntPtr hive);
    [DllImport("offreg.dll", CharSet=CharSet.Unicode)] static extern int ORCreateKey(IntPtr parent, string name, string cls, uint options, IntPtr sd, out IntPtr key, out uint disposition);
    [DllImport("offreg.dll", CharSet=CharSet.Unicode)] static extern int ORSetValue(IntPtr key, string name, uint type, byte[] data, uint size);
    [DllImport("offreg.dll")] static extern int ORCloseKey(IntPtr key);
    [DllImport("offreg.dll", CharSet=CharSet.Unicode)] static extern int OREnumKey(IntPtr parent, uint index, StringBuilder name, ref uint length, IntPtr cls, IntPtr clsLength, IntPtr time);
    static void Check(int rc) { if (rc != 0) throw new Win32Exception(rc); }

    static void Set(IntPtr hive, string path, string name, uint type, byte[] value) {
        IntPtr key = hive;
        try {
            foreach (string component in path.Split('\\')) {
                IntPtr child; uint disposition;
                Check(ORCreateKey(key,component,null,0,IntPtr.Zero,out child,out disposition));
                if (key != hive) ORCloseKey(key);
                key = child;
            }
            Check(ORSetValue(key,name,type,value,(uint)value.Length));
        } finally { if (key != hive) ORCloseKey(key); }
    }
    public static void Configure(string source, string destination) {
        IntPtr hive;
        Check(OROpenHive(source,out hive));
        try {
            int count = 0;
            for (uint i=0; ; i++) {
                uint length = 256;
                var buf = new StringBuilder((int)length);
                int rc = OREnumKey(hive,i,buf,ref length,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero);
                if (rc == 259) break;
                Check(rc);
                string cs = buf.ToString();
                if (!System.Text.RegularExpressions.Regex.IsMatch(cs,@"^ControlSet[0-9]{3}$")) continue;
                Set(hive,cs+@"\Services\partmgr\Parameters","SanPolicy",4,BitConverter.GetBytes(3));
                Set(hive,cs+@"\Services\mountmgr","NoAutoMount",4,BitConverter.GetBytes(1));
                count++;
            }
            if (count == 0) throw new InvalidDataException("Missing PE control set.");
            Set(hive,"Setup","CmdLine",1,Encoding.Unicode.GetBytes("winpeshl.exe\0"));
            Check(ORSaveHive(hive,destination,6,1));
        } finally { ORCloseHive(hive); }
    }

    public static void BlockNetworkAdapters(string source, string destination) {
        const string policy = @"Policies\Microsoft\Windows\DeviceInstall\Restrictions";
        IntPtr hive;
        Check(OROpenHive(source,out hive));
        try {
            Set(hive,policy,"DenyDeviceClasses",4,BitConverter.GetBytes(1));
            Set(hive,policy,"DenyDeviceClassesRetroactive",4,BitConverter.GetBytes(1));
            Set(hive,policy+@"\DenyDeviceClasses","1",1,
                Encoding.Unicode.GetBytes("{4d36e972-e325-11ce-bfc1-08002be10318}\0"));
            Check(ORSaveHive(hive,destination,6,1));
        } finally { ORCloseHive(hive); }
    }
}
