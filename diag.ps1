$src = @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public class Diag {
 [StructLayout(LayoutKind.Sequential)] public struct ATTR { public uint Size; public ushort VID; public ushort PID; public ushort Ver; }
 [StructLayout(LayoutKind.Sequential)] public struct CAPS {
   public ushort Usage, UsagePage, InputLen, OutputLen, FeatureLen;
   [MarshalAs(UnmanagedType.ByValArray, SizeConst=17)] public ushort[] Res;
   public ushort N1,N2,N3,N4,N5,N6,N7,N8,N9,N10,N11;
 }
 [StructLayout(LayoutKind.Sequential)] public struct IFD { public uint cbSize; public Guid Guid; public uint Flags; public UIntPtr Reserved; }
 [DllImport("hid.dll",SetLastError=true)] public static extern bool HidD_GetAttributes(IntPtr h, out ATTR a);
 [DllImport("hid.dll",SetLastError=true)] public static extern bool HidD_GetPreparsedData(IntPtr h, out IntPtr p);
 [DllImport("hid.dll",SetLastError=true)] public static extern bool HidD_FreePreparsedData(IntPtr p);
 [DllImport("hid.dll",SetLastError=true)] public static extern int HidP_GetCaps(IntPtr p, out CAPS c);
 [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] public static extern IntPtr CreateFile(string p,uint a,uint s,IntPtr sec,uint d,uint f,IntPtr t);
 [DllImport("kernel32.dll",SetLastError=true)] public static extern bool CloseHandle(IntPtr h);
 [DllImport("setupapi.dll",CharSet=CharSet.Unicode,SetLastError=true)] public static extern IntPtr SetupDiGetClassDevs(ref Guid g,string e,IntPtr p,uint f);
 [DllImport("setupapi.dll",SetLastError=true)] public static extern bool SetupDiEnumDeviceInterfaces(IntPtr s,IntPtr d,ref Guid g,uint i,ref IFD x);
 [DllImport("setupapi.dll",CharSet=CharSet.Unicode,SetLastError=true)] public static extern bool SetupDiGetDeviceInterfaceDetail(IntPtr s,ref IFD x,IntPtr det,int size,out int req,IntPtr d);
 [DllImport("setupapi.dll",SetLastError=true)] public static extern bool SetupDiDestroyDeviceInfoList(IntPtr s);
 public static string Run(){
  var sb=new StringBuilder();
  Guid g=new Guid("4d1e55b2-f16f-11cf-88cb-001111000030");
  IntPtr set=SetupDiGetClassDevs(ref g,null,IntPtr.Zero,2|16);
  sb.AppendLine("set="+set);
  for(uint i=0;;i++){
   var x=new IFD(); x.cbSize=(uint)Marshal.SizeOf(typeof(IFD));
   if(!SetupDiEnumDeviceInterfaces(set,IntPtr.Zero,ref g,i,ref x)) break;
   int req=0; SetupDiGetDeviceInterfaceDetail(set,ref x,IntPtr.Zero,0,out req,IntPtr.Zero);
   if(req<=4){sb.AppendLine(i+": req="+req);continue;}
   IntPtr d=Marshal.AllocHGlobal(req);
   string path="";
   try{ Marshal.WriteInt32(d,0,IntPtr.Size==8?8:6);
        if(!SetupDiGetDeviceInterfaceDetail(set,ref x,d,req,out req,IntPtr.Zero)){sb.AppendLine(i+": detail failed "+Marshal.GetLastWin32Error());continue;}
        path=Marshal.PtrToStringUni(new IntPtr(d.ToInt64()+4));
   } finally { Marshal.FreeHGlobal(d); }
   IntPtr h=CreateFile(path,0x80000000|0x40000000,1|2,IntPtr.Zero,3,0,IntPtr.Zero);
   string line=i+": h="+h+" err="+(h==IntPtr.Zero?Marshal.GetLastWin32Error().ToString():"")+" path="+path;
   if(h!=IntPtr.Zero&&h!=new IntPtr(-1)){
     ATTR a; ATTR aa=new ATTR(); aa.Size=(uint)Marshal.SizeOf(typeof(ATTR));
     bool ar=HidD_GetAttributes(h,out a);
     line+=" attr="+ar;
     if(ar) line+=" vid="+a.VID.ToString("X4")+" pid="+a.PID.ToString("X4")+" ver="+a.Ver.ToString("X4");
     IntPtr prep;
     if(HidD_GetPreparsedData(h,out prep)){
       CAPS c; int st=HidP_GetCaps(prep,out c);
       line+=" capsStat="+st+" usage="+c.Usage.ToString("X4")+" pg="+c.UsagePage.ToString("X4")+" in="+c.InputLen+" out="+c.OutputLen+" feat="+c.FeatureLen;
       HidD_FreePreparsedData(prep);
     } else line+=" prepFailed="+Marshal.GetLastWin32Error();
     CloseHandle(h);
   }
   sb.AppendLine(line);
  }
  SetupDiDestroyDeviceInfoList(set);
  return sb.ToString();
 }
}
'@
Add-Type -TypeDefinition $src -Language CSharp
[Diag]::Run()
