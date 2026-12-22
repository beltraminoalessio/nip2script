$script:NvDrsCsSource = @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace Nip2Script.Native
{
    public sealed class DisplayAdapterInfo
    {
        public string DeviceDesc;
        public string Manufacturer;
        public string Service;
        public string DriverSubkey;
        public string DeviceInstanceId;
        public string HardwareIds;
        public string LocationInfo;
        public int BusNumber;
        public bool IsStarted;
        public uint ProblemNumber;
    }

    public sealed class PhysicalGpuInfo
    {
        public string FullName;
        public int BusId;
    }

    public sealed class DrsApplicationInfo
    {
        public string AppName;
        public string UserFriendlyName;
        public string Launcher;
        public string FileInFolder;
        public bool IsPredefined;
    }

    public sealed class DrsProfileInfo
    {
        public string ProfileName;
        public bool IsPredefined;
        public uint NumApplications;
        public uint NumSettings;
    }

    public sealed class DrsSettingInfo
    {
        public string SettingName;
        public uint SettingId;
        public int SettingType;
        public int SettingLocation;
        public bool IsPredefined;
        public uint DwordValue;
        public ulong QwordValue;
        public byte[] BinaryValue;
        public string AnsiStringValue;
        public string StringValue;
    }

    public sealed class NvDrsClient : IDisposable
    {
        private const uint DIGCF_PRESENT = 0x00000002;
        private const uint SPDRP_DEVICEDESC = 0x00000000;
        private const uint SPDRP_HARDWAREID = 0x00000001;
        private const uint SPDRP_SERVICE = 0x00000004;
        private const uint SPDRP_DRIVER = 0x00000009;
        private const uint SPDRP_MFG = 0x0000000B;
        private const uint SPDRP_LOCATION_INFORMATION = 0x0000000D;
        private const uint SPDRP_BUSNUMBER = 0x00000015;
        private const uint DN_STARTED = 0x00000008;

        private const uint LOAD_WITH_ALTERED_SEARCH_PATH = 0x00000008;

        private const int NVAPI_MAX_PHYSICAL_GPUS = 64;
        private const int NVAPI_UNICODE_STRING_MAX = 2048;
        private const int NVDRS_BINARY_DATA_MAX = 4096;
        private const int NVDRS_PROFILE_SIZE = 4116;
        private const int NVDRS_APP_V1_SIZE = 12296;
        private const int NVDRS_APP_V2_SIZE = 16392;
        private const int NVDRS_SETTING_SIZE = 12320;

        private const int NVAPI_END_ENUMERATION = -7;
        private const int NVAPI_NVIDIA_DEVICE_NOT_FOUND = -2;
        private const int NVAPI_INCOMPATIBLE_STRUCT_VERSION = -14;

        [StructLayout(LayoutKind.Sequential)]
        private struct SP_DEVINFO_DATA
        {
            public uint cbSize;
            public Guid ClassGuid;
            public uint DevInst;
            public IntPtr Reserved;
        }

        [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr SetupDiGetClassDevs(ref Guid classGuid, string enumerator, IntPtr hwndParent, uint flags);

        [DllImport("setupapi.dll", SetLastError = true)]
        private static extern bool SetupDiEnumDeviceInfo(IntPtr deviceInfoSet, uint memberIndex, ref SP_DEVINFO_DATA deviceInfoData);

        [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool SetupDiGetDeviceRegistryProperty(
            IntPtr deviceInfoSet,
            ref SP_DEVINFO_DATA deviceInfoData,
            uint property,
            out uint propertyRegDataType,
            byte[] propertyBuffer,
            uint propertyBufferSize,
            out uint requiredSize);

        [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool SetupDiGetDeviceInstanceId(
            IntPtr deviceInfoSet,
            ref SP_DEVINFO_DATA deviceInfoData,
            StringBuilder deviceInstanceId,
            uint deviceInstanceIdSize,
            out uint requiredSize);

        [DllImport("setupapi.dll", SetLastError = true)]
        private static extern bool SetupDiDestroyDeviceInfoList(IntPtr deviceInfoSet);

        [DllImport("cfgmgr32.dll")]
        private static extern uint CM_Get_DevNode_Status(out uint status, out uint problemNumber, uint devInst, uint flags);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr LoadLibraryEx(string lpLibFileName, IntPtr hFile, uint dwFlags);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool FreeLibrary(IntPtr hModule);

        [DllImport("kernel32.dll", CharSet = CharSet.Ansi, SetLastError = true, ExactSpelling = true)]
        private static extern IntPtr GetProcAddress(IntPtr hModule, string procName);

        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate IntPtr D_QueryInterface(uint id);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_Init();
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_Unload();
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_GetErrorMessage(int status, [Out] byte[] szDesc);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_EnumPhysicalGPUs([Out] IntPtr[] handles, out uint count);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_GPU_GetFullName(IntPtr hGpu, [Out] byte[] szName);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_GPU_GetBusId(IntPtr hGpu, out uint busId);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_CreateSession(out IntPtr hSession);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_DestroySession(IntPtr hSession);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_LoadSettings(IntPtr hSession);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_SaveSettings(IntPtr hSession);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_GetBaseGlobalProfile(IntPtr hSession, out IntPtr hProfile);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_FindProfileByName(IntPtr hSession, [In] byte[] profileNameW, out IntPtr hProfile);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_CreateProfile(IntPtr hSession, [In] byte[] pProfileInfo, out IntPtr hProfile);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_GetProfileInfo(IntPtr hSession, IntPtr hProfile, [In, Out] byte[] pProfileInfo);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_CreateApplication(IntPtr hSession, IntPtr hProfile, [In] byte[] pApplication);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_EnumApplications(IntPtr hSession, IntPtr hProfile, uint startIndex, ref uint appCount, [In, Out] byte[] pApplication);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_SetSetting(IntPtr hSession, IntPtr hProfile, [In] byte[] pSetting);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_GetSetting(IntPtr hSession, IntPtr hProfile, uint settingId, [In, Out] byte[] pSetting);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_EnumSettings(IntPtr hSession, IntPtr hProfile, uint startIndex, ref uint settingsCount, [In, Out] byte[] pSettings);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_RestoreProfileDefault(IntPtr hSession, IntPtr hProfile);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_DeleteProfileSetting(IntPtr hSession, IntPtr hProfile, uint settingId);

        private IntPtr _hModule = IntPtr.Zero;
        private bool _nvInited;
        private D_QueryInterface _queryInterface;
        private D_Init _init;
        private D_Unload _unload;
        private D_GetErrorMessage _getErr;
        private D_EnumPhysicalGPUs _enumPhysicalGpus;
        private D_GPU_GetFullName _getFullName;
        private D_GPU_GetBusId _getBusId;
        private D_CreateSession _createSess;
        private D_DestroySession _destroySess;
        private D_LoadSettings _loadSettings;
        private D_SaveSettings _saveSettings;
        private D_GetBaseGlobalProfile _getBaseProfile;
        private D_FindProfileByName _findProfile;
        private D_CreateProfile _createProfile;
        private D_GetProfileInfo _getProfileInfo;
        private D_CreateApplication _createApp;
        private D_EnumApplications _enumApps;
        private D_SetSetting _setSetting;
        private D_GetSetting _getSetting;
        private D_EnumSettings _enumSettings;
        private D_RestoreProfileDefault _restoreProfileDefault;
        private D_DeleteProfileSetting _deleteProfileSetting;

        public string LoadedDllPath { get; private set; }

        private static string GetDevPropString(IntPtr hDevInfo, ref SP_DEVINFO_DATA devData, uint prop)
        {
            uint regType = 0;
            uint reqSize = 0;
            SetupDiGetDeviceRegistryProperty(hDevInfo, ref devData, prop, out regType, null, 0, out reqSize);
            if (reqSize == 0) return string.Empty;
            byte[] buf = new byte[reqSize];
            if (!SetupDiGetDeviceRegistryProperty(hDevInfo, ref devData, prop, out regType, buf, reqSize, out reqSize))
                return string.Empty;
            string raw = Encoding.Unicode.GetString(buf).TrimEnd('\0');
            return raw.Replace('\0', ';');
        }

        private static int GetDevPropInt32(IntPtr hDevInfo, ref SP_DEVINFO_DATA devData, uint prop, int fallback)
        {
            uint regType = 0;
            uint reqSize = 0;
            byte[] buf = new byte[4];
            if (!SetupDiGetDeviceRegistryProperty(hDevInfo, ref devData, prop, out regType, buf, 4, out reqSize))
                return fallback;
            if (reqSize < 4) return fallback;
            return BitConverter.ToInt32(buf, 0);
        }

        public static DisplayAdapterInfo[] EnumeratePresentDisplayAdapters()
        {
            List<DisplayAdapterInfo> results = new List<DisplayAdapterInfo>();
            Guid dispGuid = new Guid("4d36e968-e325-11ce-bfc1-08002be10318");
            IntPtr hDevInfo = SetupDiGetClassDevs(ref dispGuid, null, IntPtr.Zero, DIGCF_PRESENT);
            if (hDevInfo == IntPtr.Zero || hDevInfo == new IntPtr(-1))
                return results.ToArray();

            try
            {
                uint index = 0;
                while (true)
                {
                    SP_DEVINFO_DATA devData = new SP_DEVINFO_DATA();
                    devData.cbSize = (uint)Marshal.SizeOf(typeof(SP_DEVINFO_DATA));
                    if (!SetupDiEnumDeviceInfo(hDevInfo, index++, ref devData))
                        break;

                    uint status = 0;
                    uint prob = 0;
                    uint cm = CM_Get_DevNode_Status(out status, out prob, devData.DevInst, 0);

                    StringBuilder idBuf = new StringBuilder(512);
                    uint req = 0;
                    SetupDiGetDeviceInstanceId(hDevInfo, ref devData, idBuf, (uint)idBuf.Capacity, out req);

                    DisplayAdapterInfo info = new DisplayAdapterInfo();
                    info.DeviceDesc = GetDevPropString(hDevInfo, ref devData, SPDRP_DEVICEDESC);
                    info.Manufacturer = GetDevPropString(hDevInfo, ref devData, SPDRP_MFG);
                    info.Service = GetDevPropString(hDevInfo, ref devData, SPDRP_SERVICE);
                    info.DriverSubkey = GetDevPropString(hDevInfo, ref devData, SPDRP_DRIVER);
                    info.HardwareIds = GetDevPropString(hDevInfo, ref devData, SPDRP_HARDWAREID);
                    info.LocationInfo = GetDevPropString(hDevInfo, ref devData, SPDRP_LOCATION_INFORMATION);
                    info.DeviceInstanceId = idBuf.ToString();
                    info.BusNumber = GetDevPropInt32(hDevInfo, ref devData, SPDRP_BUSNUMBER, -1);
                    info.IsStarted = (cm == 0) && ((status & DN_STARTED) != 0);
                    info.ProblemNumber = (cm == 0) ? prob : uint.MaxValue;
                    results.Add(info);
                }
            }
            finally
            {
                SetupDiDestroyDeviceInfoList(hDevInfo);
            }

            return results.ToArray();
        }

        private T GetFn<T>(uint id, bool required) where T : class
        {
            IntPtr p = _queryInterface(id);
            if (p == IntPtr.Zero)
            {
                if (required)
                    throw new InvalidOperationException("nvapi_QueryInterface failed for 0x" + id.ToString("X8"));
                return null;
            }
            return Marshal.GetDelegateForFunctionPointer(p, typeof(T)) as T;
        }

        private static void WriteInt32(byte[] buf, int offset, int value)
        {
            byte[] b = BitConverter.GetBytes(value);
            Buffer.BlockCopy(b, 0, buf, offset, 4);
        }

        private static void WriteUInt64(byte[] buf, int offset, ulong value)
        {
            byte[] b = BitConverter.GetBytes(value);
            Buffer.BlockCopy(b, 0, buf, offset, 8);
        }

        private static string ReadAsciiZ(byte[] buf, int offset, int maxBytes)
        {
            if (buf == null || maxBytes <= 0 || offset < 0 || offset >= buf.Length)
                return string.Empty;
            int limit = Math.Min(maxBytes, buf.Length - offset);
            int nul = Array.IndexOf(buf, (byte)0, offset, limit);
            int len = (nul >= 0) ? (nul - offset) : limit;
            if (len <= 0) return string.Empty;
            return Encoding.ASCII.GetString(buf, offset, len);
        }

        private static void WriteAsciiZ(byte[] dst, int offset, string text, int maxBytes)
        {
            if (string.IsNullOrEmpty(text) || maxBytes <= 1) return;
            byte[] bytes = Encoding.ASCII.GetBytes(text);
            int copyLen = Math.Min(bytes.Length, maxBytes - 1);
            if (copyLen > 0)
                Buffer.BlockCopy(bytes, 0, dst, offset, copyLen);
        }

        private static string ReadUnicodeZ(byte[] buf, int offset, int maxChars)
        {
            if (buf == null || maxChars <= 0 || offset < 0 || offset + (maxChars * 2) > buf.Length)
                return string.Empty;
            string raw = Encoding.Unicode.GetString(buf, offset, maxChars * 2);
            int nul = raw.IndexOf('\0');
            return (nul >= 0) ? raw.Substring(0, nul) : raw;
        }

        private static void WriteUnicodeZ(byte[] dst, int offset, string text)
        {
            if (string.IsNullOrEmpty(text)) return;
            byte[] bytes = Encoding.Unicode.GetBytes(text);
            int maxBytes = (NVAPI_UNICODE_STRING_MAX - 1) * 2;
            int copyLen = Math.Min(bytes.Length, maxBytes);
            if (copyLen > 0)
                Buffer.BlockCopy(bytes, 0, dst, offset, copyLen);
        }

        // NVDRS_SETTING layout: +0 version, +4 settingName, +4100 settingId, +4104 settingType,
        // +4108 settingLocation, +4112 isCurrentPredefined, +4116 isPredefinedValid, +8220 currentValue.
        private static DrsSettingInfo ParseSettingStruct(byte[] buf, int baseOffset)
        {
            DrsSettingInfo info = new DrsSettingInfo();
            info.SettingName = ReadUnicodeZ(buf, baseOffset + 4, NVAPI_UNICODE_STRING_MAX);
            info.SettingId = BitConverter.ToUInt32(buf, baseOffset + 4100);
            info.SettingType = BitConverter.ToInt32(buf, baseOffset + 4104);
            info.SettingLocation = BitConverter.ToInt32(buf, baseOffset + 4108);
            info.IsPredefined = (BitConverter.ToUInt32(buf, baseOffset + 4112) != 0);

            if (info.SettingType == 0)
            {
                info.DwordValue = BitConverter.ToUInt32(buf, baseOffset + 8220);
            }
            else if (info.SettingType == 1)
            {
                int len = BitConverter.ToInt32(buf, baseOffset + 8220);
                if (len < 0) len = 0;
                if (len > NVDRS_BINARY_DATA_MAX) len = NVDRS_BINARY_DATA_MAX;
                info.BinaryValue = new byte[len];
                if (len > 0)
                    Buffer.BlockCopy(buf, baseOffset + 8224, info.BinaryValue, 0, len);
            }
            else if (info.SettingType == 2)
            {
                info.AnsiStringValue = ReadAsciiZ(buf, baseOffset + 8220, NVAPI_UNICODE_STRING_MAX);
            }
            else if (info.SettingType == 3)
            {
                info.StringValue = ReadUnicodeZ(buf, baseOffset + 8220, NVAPI_UNICODE_STRING_MAX);
            }
            else if (info.SettingType == 4)
            {
                info.QwordValue = BitConverter.ToUInt64(buf, baseOffset + 8220);
            }
            return info;
        }

        public int OpenAndInit(string dllPath, bool retryIfNotFound)
        {
            Dispose();

            if (string.IsNullOrWhiteSpace(dllPath) || !File.Exists(dllPath))
                return -101;

            string fullPath = Path.GetFullPath(dllPath);
            // Altered search path lets each DriverStore nvapi64.dll resolve sibling DLLs without mutating SetDllDirectory.
            _hModule = LoadLibraryEx(fullPath, IntPtr.Zero, LOAD_WITH_ALTERED_SEARCH_PATH);
            if (_hModule == IntPtr.Zero)
                _hModule = LoadLibraryEx(fullPath, IntPtr.Zero, 0);
            if (_hModule == IntPtr.Zero)
                return -101;

            try
            {
                IntPtr pQuery = GetProcAddress(_hModule, "nvapi_QueryInterface");
                if (pQuery == IntPtr.Zero)
                {
                    Dispose();
                    return -101;
                }
                _queryInterface = Marshal.GetDelegateForFunctionPointer(pQuery, typeof(D_QueryInterface)) as D_QueryInterface;
                if (_queryInterface == null)
                {
                    Dispose();
                    return -101;
                }

                _init = GetFn<D_Init>(0x0150E828, true);
                _unload = GetFn<D_Unload>(0xD22BDD7E, false);
                _getErr = GetFn<D_GetErrorMessage>(0x6C2D048C, false);
                _enumPhysicalGpus = GetFn<D_EnumPhysicalGPUs>(0xE5AC921F, false);
                _getFullName = GetFn<D_GPU_GetFullName>(0xCEEE8E9F, false);
                _getBusId = GetFn<D_GPU_GetBusId>(0x1BE0B8E5, false);
                _createSess = GetFn<D_CreateSession>(0x0694D52E, true);
                _destroySess = GetFn<D_DestroySession>(0xDAD9CFF8, true);
                _loadSettings = GetFn<D_LoadSettings>(0x375DBD6B, true);
                _saveSettings = GetFn<D_SaveSettings>(0xFCBC7E14, true);
                _getBaseProfile = GetFn<D_GetBaseGlobalProfile>(0xDA8466A0, true);
                _findProfile = GetFn<D_FindProfileByName>(0x7E4A9A0B, true);
                _createProfile = GetFn<D_CreateProfile>(0xCC176068, true);
                _getProfileInfo = GetFn<D_GetProfileInfo>(0x61CD6FD6, false);
                _createApp = GetFn<D_CreateApplication>(0x4347A9DE, true);
                _enumApps = GetFn<D_EnumApplications>(0x7FA2173A, false);
                _setSetting = GetFn<D_SetSetting>(0x577DD202, true);
                _getSetting = GetFn<D_GetSetting>(0x73BF8338, false);
                _enumSettings = GetFn<D_EnumSettings>(0xAE3039DA, false);
                _restoreProfileDefault = GetFn<D_RestoreProfileDefault>(0xFA5F6134, false);
                _deleteProfileSetting = GetFn<D_DeleteProfileSetting>(0xE4A26362, false);

                int st = _init();
                if (st == NVAPI_NVIDIA_DEVICE_NOT_FOUND && retryIfNotFound)
                {
                    Thread.Sleep(250);
                    st = _init();
                }

                if (st != 0)
                {
                    Dispose();
                    return st;
                }

                _nvInited = true;
                LoadedDllPath = fullPath;
                return 0;
            }
            catch
            {
                Dispose();
                return -1;
            }
        }

        public PhysicalGpuInfo[] EnumeratePhysicalGpus()
        {
            List<PhysicalGpuInfo> list = new List<PhysicalGpuInfo>();
            if (!_nvInited || _enumPhysicalGpus == null)
                return list.ToArray();

            IntPtr[] handles = new IntPtr[NVAPI_MAX_PHYSICAL_GPUS];
            uint count = 0;
            int st = _enumPhysicalGpus(handles, out count);
            if (st == NVAPI_NVIDIA_DEVICE_NOT_FOUND)
            {
                Thread.Sleep(250);
                st = _enumPhysicalGpus(handles, out count);
            }
            if (st != 0 || count == 0)
                return list.ToArray();

            if (count > NVAPI_MAX_PHYSICAL_GPUS)
                count = NVAPI_MAX_PHYSICAL_GPUS;

            for (uint i = 0; i < count; i++)
            {
                PhysicalGpuInfo gpu = new PhysicalGpuInfo();
                gpu.FullName = "NVIDIA GPU #" + i;
                gpu.BusId = -1;

                if (_getFullName != null)
                {
                    byte[] nameBuf = new byte[128];
                    if (_getFullName(handles[i], nameBuf) == 0)
                    {
                        string parsed = ReadAsciiZ(nameBuf, 0, nameBuf.Length).Trim();
                        if (!string.IsNullOrEmpty(parsed))
                            gpu.FullName = parsed;
                    }
                }

                if (_getBusId != null)
                {
                    uint bus = 0;
                    if (_getBusId(handles[i], out bus) == 0)
                        gpu.BusId = unchecked((int)bus);
                }

                list.Add(gpu);
            }

            return list.ToArray();
        }

        public string GetErrorString(int status)
        {
            try
            {
                if (_getErr != null)
                {
                    byte[] buf = new byte[128];
                    if (_getErr(status, buf) == 0)
                    {
                        string msg = ReadAsciiZ(buf, 0, buf.Length).Trim();
                        if (!string.IsNullOrEmpty(msg))
                            return msg;
                    }
                }
            }
            catch { }
            return "Status=" + status;
        }

        public int CreateSession(out IntPtr hSess) { return _createSess(out hSess); }
        public int DestroySession(IntPtr hSess) { return _destroySess(hSess); }
        public int LoadSettings(IntPtr hSess) { return _loadSettings(hSess); }
        public int SaveSettings(IntPtr hSess) { return _saveSettings(hSess); }

        public int GetProfileInfo(IntPtr hSess, IntPtr hProf, out DrsProfileInfo info)
        {
            info = null;
            if (_getProfileInfo == null) return -1;
            byte[] pBuf = new byte[NVDRS_PROFILE_SIZE];
            WriteInt32(pBuf, 0, NVDRS_PROFILE_SIZE | (1 << 16));
            int st = _getProfileInfo(hSess, hProf, pBuf);
            if (st == 0)
            {
                info = new DrsProfileInfo();
                info.ProfileName = ReadUnicodeZ(pBuf, 4, NVAPI_UNICODE_STRING_MAX);
                info.IsPredefined = (BitConverter.ToUInt32(pBuf, 4104) != 0);
                info.NumApplications = BitConverter.ToUInt32(pBuf, 4108);
                info.NumSettings = BitConverter.ToUInt32(pBuf, 4112);
            }
            return st;
        }

        public int RestoreProfileDefault(IntPtr hSess, IntPtr hProf)
        {
            if (_restoreProfileDefault == null) return -1;
            return _restoreProfileDefault(hSess, hProf);
        }

        public int DeleteProfileSetting(IntPtr hSess, IntPtr hProf, uint settingId)
        {
            if (_deleteProfileSetting == null) return -1;
            return _deleteProfileSetting(hSess, hProf, settingId);
        }

        public int GetSetting(IntPtr hSess, IntPtr hProf, uint settingId, out DrsSettingInfo info)
        {
            info = null;
            if (_getSetting == null) return -1;
            byte[] pSet = new byte[NVDRS_SETTING_SIZE];
            WriteInt32(pSet, 0, NVDRS_SETTING_SIZE | (1 << 16));
            int st = _getSetting(hSess, hProf, settingId, pSet);
            if (st == 0) info = ParseSettingStruct(pSet, 0);
            return st;
        }

        public DrsSettingInfo[] EnumProfileSettings(IntPtr hSess, IntPtr hProf, out int lastStatus)
        {
            lastStatus = 0;
            List<DrsSettingInfo> list = new List<DrsSettingInfo>();
            if (_enumSettings == null) { lastStatus = -1; return list.ToArray(); }

            const int batch = 64;
            byte[] pBuf = new byte[NVDRS_SETTING_SIZE * batch];
            uint start = 0;
            while (true)
            {
                Array.Clear(pBuf, 0, pBuf.Length);
                uint cnt = batch;
                for (int k = 0; k < batch; k++)
                    WriteInt32(pBuf, k * NVDRS_SETTING_SIZE, NVDRS_SETTING_SIZE | (1 << 16));

                int st = _enumSettings(hSess, hProf, start, ref cnt, pBuf);
                lastStatus = st;
                if (st == NVAPI_END_ENUMERATION || cnt == 0) break;
                if (st != 0) break;
                for (uint k = 0; k < cnt; k++)
                    list.Add(ParseSettingStruct(pBuf, (int)k * NVDRS_SETTING_SIZE));
                start += cnt;
            }
            return list.ToArray();
        }

        public DrsApplicationInfo[] EnumProfileApplications(IntPtr hSess, IntPtr hProf, out int lastStatus)
        {
            lastStatus = 0;
            List<DrsApplicationInfo> list = new List<DrsApplicationInfo>();
            if (_enumApps == null) { lastStatus = -1; return list.ToArray(); }

            bool useV2 = true;
            const int batch = 32;
            uint start = 0;
            while (true)
            {
                int structSize = useV2 ? NVDRS_APP_V2_SIZE : NVDRS_APP_V1_SIZE;
                int structVer = structSize | ((useV2 ? 2 : 1) << 16);
                byte[] pBuf = new byte[structSize * batch];
                for (int k = 0; k < batch; k++)
                    WriteInt32(pBuf, k * structSize, structVer);

                uint cnt = batch;
                int st = _enumApps(hSess, hProf, start, ref cnt, pBuf);
                if (st == NVAPI_INCOMPATIBLE_STRUCT_VERSION && useV2 && start == 0)
                {
                    useV2 = false;
                    continue;
                }
                lastStatus = st;
                if (st == NVAPI_END_ENUMERATION || cnt == 0) break;
                if (st != 0) break;
                for (uint k = 0; k < cnt; k++)
                {
                    int off = (int)k * structSize;
                    DrsApplicationInfo app = new DrsApplicationInfo();
                    app.IsPredefined = (BitConverter.ToUInt32(pBuf, off + 4) != 0);
                    app.AppName = ReadUnicodeZ(pBuf, off + 8, NVAPI_UNICODE_STRING_MAX);
                    app.UserFriendlyName = ReadUnicodeZ(pBuf, off + 4104, NVAPI_UNICODE_STRING_MAX);
                    app.Launcher = ReadUnicodeZ(pBuf, off + 8200, NVAPI_UNICODE_STRING_MAX);
                    app.FileInFolder = useV2 ? ReadUnicodeZ(pBuf, off + 12296, NVAPI_UNICODE_STRING_MAX) : string.Empty;
                    list.Add(app);
                }
                start += cnt;
            }
            return list.ToArray();
        }

        public int FindOrCreateProfile(IntPtr hSess, string profileName, out IntPtr hProf, out bool created)
        {
            created = false;
            hProf = IntPtr.Zero;

            if (string.IsNullOrWhiteSpace(profileName) ||
                string.Equals(profileName.Trim(), "Base Profile", StringComparison.OrdinalIgnoreCase))
            {
                return _getBaseProfile(hSess, out hProf);
            }

            byte[] nameBuf = new byte[NVAPI_UNICODE_STRING_MAX * 2];
            WriteUnicodeZ(nameBuf, 0, profileName.Trim());
            int st = _findProfile(hSess, nameBuf, out hProf);
            if (st == 0 && hProf != IntPtr.Zero) return 0;

            byte[] profBuf = new byte[NVDRS_PROFILE_SIZE];
            WriteInt32(profBuf, 0, NVDRS_PROFILE_SIZE | (1 << 16));
            WriteUnicodeZ(profBuf, 4, profileName.Trim());
            st = _createProfile(hSess, profBuf, out hProf);
            if (st == 0) created = true;
            return st;
        }

        public int FindProfile(IntPtr hSess, string profileName, out IntPtr hProf)
        {
            hProf = IntPtr.Zero;
            if (string.IsNullOrWhiteSpace(profileName) ||
                string.Equals(profileName.Trim(), "Base Profile", StringComparison.OrdinalIgnoreCase))
            {
                return _getBaseProfile(hSess, out hProf);
            }
            byte[] nameBuf = new byte[NVAPI_UNICODE_STRING_MAX * 2];
            WriteUnicodeZ(nameBuf, 0, profileName.Trim());
            return _findProfile(hSess, nameBuf, out hProf);
        }

        public int AddApplication(IntPtr hSess, IntPtr hProf, string exeName, string fileInFolder)
        {
            if (string.IsNullOrWhiteSpace(exeName)) return 0;
            bool useV2 = !string.IsNullOrWhiteSpace(fileInFolder);
            int structSize = useV2 ? NVDRS_APP_V2_SIZE : NVDRS_APP_V1_SIZE;
            byte[] appBuf = new byte[structSize];
            WriteInt32(appBuf, 0, structSize | ((useV2 ? 2 : 1) << 16));
            WriteInt32(appBuf, 4, 0);
            WriteUnicodeZ(appBuf, 8, exeName.Trim());
            if (useV2)
                WriteUnicodeZ(appBuf, 12296, fileInFolder.Trim());
            int st = _createApp(hSess, hProf, appBuf);
            if (st == NVAPI_INCOMPATIBLE_STRUCT_VERSION && useV2)
            {
                byte[] v1Buf = new byte[NVDRS_APP_V1_SIZE];
                WriteInt32(v1Buf, 0, NVDRS_APP_V1_SIZE | (1 << 16));
                WriteUnicodeZ(v1Buf, 8, exeName.Trim());
                st = _createApp(hSess, hProf, v1Buf);
            }
            return st;
        }

        public int SetSetting(IntPtr hSess, IntPtr hProf, uint settingId, int settingType, uint dwordVal, ulong qwordVal, byte[] binVal, string strVal)
        {
            byte[] pSet = new byte[NVDRS_SETTING_SIZE];
            WriteInt32(pSet, 0, NVDRS_SETTING_SIZE | (1 << 16));
            WriteInt32(pSet, 4100, unchecked((int)settingId));
            WriteInt32(pSet, 4104, settingType);

            if (settingType == 0)
            {
                WriteInt32(pSet, 8220, unchecked((int)dwordVal));
            }
            else if (settingType == 1)
            {
                int len = Math.Min(binVal != null ? binVal.Length : 0, NVDRS_BINARY_DATA_MAX);
                WriteInt32(pSet, 8220, len);
                if (len > 0)
                    Buffer.BlockCopy(binVal, 0, pSet, 8224, len);
            }
            else if (settingType == 2)
            {
                WriteAsciiZ(pSet, 8220, strVal, NVAPI_UNICODE_STRING_MAX);
            }
            else if (settingType == 3)
            {
                WriteUnicodeZ(pSet, 8220, strVal);
            }
            else if (settingType == 4)
            {
                WriteUInt64(pSet, 8220, qwordVal);
            }
            else
            {
                return -3;
            }

            return _setSetting(hSess, hProf, pSet);
        }

        public void Dispose()
        {
            if (_nvInited)
            {
                try { if (_unload != null) _unload(); } catch { }
                _nvInited = false;
            }

            _queryInterface = null;
            _init = null;
            _unload = null;
            _getErr = null;
            _enumPhysicalGpus = null;
            _getFullName = null;
            _getBusId = null;
            _createSess = null;
            _destroySess = null;
            _loadSettings = null;
            _saveSettings = null;
            _getBaseProfile = null;
            _findProfile = null;
            _createProfile = null;
            _getProfileInfo = null;
            _createApp = null;
            _enumApps = null;
            _setSetting = null;
            _getSetting = null;
            _enumSettings = null;
            _restoreProfileDefault = null;
            _deleteProfileSetting = null;
            LoadedDllPath = null;

            if (_hModule != IntPtr.Zero)
            {
                try { FreeLibrary(_hModule); } catch { }
                _hModule = IntPtr.Zero;
            }
        }
    }
}
'@

function ConvertTo-NvUInt32 {
    param([Parameter(Mandatory = $true)][string]$Text)
    $t = $Text.Trim()
    if ([string]::IsNullOrEmpty($t)) { throw 'Empty integer value.' }
    if ($t -match '^0[xX][0-9a-fA-F]+$') { return [Convert]::ToUInt32($t.Substring(2), 16) }
    [uint32]$uv = 0
    if ([uint32]::TryParse($t, [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$uv)) { return $uv }
    # Inspector stores negative signed values (such as LOD bias -10) as signed decimals.
    [int64]$sv = 0
    if ([int64]::TryParse($t, [System.Globalization.NumberStyles]::AllowLeadingSign, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$sv)) {
        if ($sv -ge [int32]::MinValue -and $sv -le [uint32]::MaxValue) {
            return [BitConverter]::ToUInt32([BitConverter]::GetBytes($sv), 0)
        }
    }
    throw "Invalid uint32 value: '$Text'."
}

function ConvertTo-NvUInt64 {
    param([Parameter(Mandatory = $true)][string]$Text)
    $t = $Text.Trim()
    if ([string]::IsNullOrEmpty($t)) { throw 'Empty uint64 value.' }
    if ($t -match '^0[xX][0-9a-fA-F]+$') { return [Convert]::ToUInt64($t.Substring(2), 16) }
    [uint64]$uv = 0
    if ([uint64]::TryParse($t, [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$uv)) { return $uv }
    [int64]$sv = 0
    if ([int64]::TryParse($t, [System.Globalization.NumberStyles]::AllowLeadingSign, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$sv)) {
        return [BitConverter]::ToUInt64([BitConverter]::GetBytes($sv), 0)
    }
    throw "Invalid uint64 value: '$Text'."
}

function ConvertTo-NvBinaryBytes {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return ,([byte[]]@()) }
    $t = $Text.Trim()
    # Explicit 0x prefix or byte delimiters indicate hex; Inspector natively writes plain Base64.
    if ($t -match '^(?i)0x[0-9a-f\s,-]+$' -or $t -match '^[0-9a-fA-F]{2}([\s,-]+[0-9a-fA-F]{2})+$') {
        $hex = ($t -replace '^(?i)0x', '') -replace '[\s,-]', ''
        if (($hex.Length % 2) -ne 0) { $hex = '0' + $hex }
        $out = New-Object byte[] ($hex.Length / 2)
        for ($i = 0; $i -lt $out.Length; $i++) { $out[$i] = [Convert]::ToByte($hex.Substring($i * 2, 2), 16) }
        return ,$out
    }
    try {
        [byte[]]$decoded = [Convert]::FromBase64String($t)
        return ,$decoded
    } catch {
        throw "Invalid Binary value (expected Base64 or delimited hex): '$Text'."
    }
}

function Resolve-NvValueType {
    param([string]$RawType)
    switch (([string]$RawType).Trim().ToLowerInvariant()) {
        'dword'      { return @{ Name = 'Dword';      Code = 0 } }
        'binary'     { return @{ Name = 'Binary';     Code = 1 } }
        'ansistring' { return @{ Name = 'AnsiString'; Code = 2 } }
        'string'     { return @{ Name = 'String';     Code = 3 } }
        'wstring'    { return @{ Name = 'String';     Code = 3 } }
        'qword'      { return @{ Name = 'Qword';      Code = 4 } }
        default      { throw "Unsupported ValueType: '$RawType'." }
    }
}

function Resolve-UserPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    $clean = $Path.Trim().Trim('"').Trim("'")
    if ([string]::IsNullOrWhiteSpace($clean)) { return '' }
    try {
        return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($clean)
    } catch {
        return [System.IO.Path]::GetFullPath($clean)
    }
}

function Read-NipFile {
    param([Parameter(Mandatory = $true)][string]$Path)
    $fullPath = Resolve-UserPath $Path
    if ([string]::IsNullOrWhiteSpace($fullPath) -or -not [System.IO.File]::Exists($fullPath)) { throw "File not found: '$Path'." }

    [byte[]]$rawBytes = [System.IO.File]::ReadAllBytes($fullPath)
    if ($rawBytes.Length -eq 0) { throw "File is empty: '$fullPath'." }
    if ($rawBytes.Length -ge 2 -and $rawBytes[0] -eq 0xFF -and $rawBytes[1] -eq 0xFE) {
        $xmlText = [System.Text.Encoding]::Unicode.GetString($rawBytes, 2, $rawBytes.Length - 2)
    } elseif ($rawBytes.Length -ge 2 -and $rawBytes[0] -eq 0xFE -and $rawBytes[1] -eq 0xFF) {
        $xmlText = [System.Text.Encoding]::BigEndianUnicode.GetString($rawBytes, 2, $rawBytes.Length - 2)
    } elseif ($rawBytes.Length -ge 3 -and $rawBytes[0] -eq 0xEF -and $rawBytes[1] -eq 0xBB -and $rawBytes[2] -eq 0xBF) {
        $xmlText = [System.Text.Encoding]::UTF8.GetString($rawBytes, 3, $rawBytes.Length - 3)
    } else {
        $xmlText = [System.Text.Encoding]::UTF8.GetString($rawBytes)
    }
    # Normalize encoding declaration for StringReader so UTF-8 .nip files declaring utf-16 still load.
    $xmlText = [regex]::Replace($xmlText, '^\s*<\?xml([^?]*?)encoding\s*=\s*["''][^"'']*["'']', '<?xml$1encoding="utf-16"', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)

    $doc = New-Object System.Xml.XmlDocument
    $doc.XmlResolver = $null
    $rs = New-Object System.Xml.XmlReaderSettings
    $rs.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
    $rs.XmlResolver = $null
    $rs.IgnoreComments = $true

    $sr = New-Object System.IO.StringReader ($xmlText)
    $xr = $null
    try {
        $xr = [System.Xml.XmlReader]::Create($sr, $rs)
        $doc.Load($xr)
    } finally {
        if ($null -ne $xr) { $xr.Dispose() }
        $sr.Dispose()
    }

    if ($null -eq $doc.DocumentElement -or $doc.DocumentElement.Name -ne 'ArrayOfProfile') {
        throw "Invalid .nip format: expected <ArrayOfProfile> root in '$fullPath'."
    }
    $profileNodes = @($doc.SelectNodes('/ArrayOfProfile/Profile') | Where-Object { $null -ne $_ })
    if ($profileNodes.Count -eq 0) {
        throw "Invalid .nip format: no <Profile> elements found in '$fullPath'."
    }

    $profiles = New-Object System.Collections.Generic.List[object]
    $totalSettings = 0

    foreach ($pn in $profileNodes) {
        $nameNode = $pn.SelectSingleNode('ProfileName')
        $profName = if ($null -ne $nameNode -and -not [string]::IsNullOrWhiteSpace($nameNode.InnerText)) { $nameNode.InnerText.Trim() } else { 'Base Profile' }

        $exes = New-Object System.Collections.Generic.List[string]
        foreach ($en in @($pn.SelectNodes('Executeables/string') | Where-Object { $null -ne $_ })) {
            if (-not [string]::IsNullOrWhiteSpace([string]$en.InnerText)) { $exes.Add(([string]$en.InnerText).Trim()) }
        }

        $findFiles = New-Object System.Collections.Generic.List[object]
        foreach ($ff in @($pn.SelectNodes('ExecutableFindFiles/ExecutableFindFile') | Where-Object { $null -ne $_ })) {
            $xn = $ff.SelectSingleNode('Executable')
            $fn = $ff.SelectSingleNode('FindFile')
            $exeStr = if ($null -ne $xn) { ([string]$xn.InnerText).Trim() } else { '' }
            $fileStr = if ($null -ne $fn) { ([string]$fn.InnerText).Trim() } else { '' }
            if (-not [string]::IsNullOrEmpty($exeStr)) {
                $findFiles.Add([pscustomobject]@{ Executable = $exeStr; FindFile = $fileStr })
            }
        }

        $settings = New-Object System.Collections.Generic.List[object]
        $settingNodes = @($pn.SelectNodes('Settings/ProfileSetting') | Where-Object { $null -ne $_ })
        for ($si = 0; $si -lt $settingNodes.Count; $si++) {
            $sn = $settingNodes[$si]
            $idNode = $sn.SelectSingleNode('SettingID')
            $typeNode = $sn.SelectSingleNode('ValueType')
            $valNode = $sn.SelectSingleNode('SettingValue')
            $sNameNode = $sn.SelectSingleNode('SettingNameInfo')
            if ($null -eq $idNode -or $null -eq $typeNode) {
                throw "Profile '$profName' setting #$($si + 1): missing <SettingID> or <ValueType>."
            }
            $sid = ConvertTo-NvUInt32 ([string]$idNode.InnerText)
            $vt = Resolve-NvValueType ([string]$typeNode.InnerText)
            $rawVal = if ($null -ne $valNode) { [string]$valNode.InnerText } else { '' }
            $sName = if ($null -ne $sNameNode) { ([string]$sNameNode.InnerText).Trim() } else { '' }

            [uint32]$dw = 0; [uint64]$qw = 0; [byte[]]$bin = [byte[]]@(); $strVal = ''; $canonVal = $rawVal
            switch ($vt.Code) {
                0 { $dw = ConvertTo-NvUInt32 $rawVal; $canonVal = $dw.ToString([System.Globalization.CultureInfo]::InvariantCulture) }
                1 { $bin = ConvertTo-NvBinaryBytes $rawVal; $canonVal = [Convert]::ToBase64String($bin) }
                2 { $strVal = $rawVal; $canonVal = $rawVal }
                3 { $strVal = $rawVal; $canonVal = $rawVal }
                4 { $qw = ConvertTo-NvUInt64 $rawVal; $canonVal = $qw.ToString([System.Globalization.CultureInfo]::InvariantCulture) }
            }
            $totalSettings++
            $settings.Add([pscustomobject]@{
                SettingNameInfo = $sName
                SettingId       = $sid
                ValueType       = $vt.Name
                TypeCode        = $vt.Code
                CanonicalValue  = $canonVal
                DwordValue      = $dw
                QwordValue      = $qw
                BinaryValue     = $bin
                StringValue     = $strVal
            })
        }

        $profiles.Add([pscustomobject]@{
            ProfileName         = $profName
            Executables         = $exes.ToArray()
            ExecutableFindFiles = $findFiles.ToArray()
            Settings            = $settings.ToArray()
        })
    }

    return [pscustomobject]@{
        SourcePath   = $fullPath
        ProfileCount = $profiles.Count
        SettingCount = $totalSettings
        Profiles     = $profiles.ToArray()
    }
}

function ConvertTo-AsciiSafeXmlText {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $sb = New-Object System.Text.StringBuilder ($Text.Length)
    foreach ($ch in $Text.ToCharArray()) {
        $c = [int]$ch
        switch ($c) {
            0x26 { [void]$sb.Append('&amp;') }
            0x3C { [void]$sb.Append('&lt;') }
            0x3E { [void]$sb.Append('&gt;') }
            0x22 { [void]$sb.Append('&quot;') }
            # Escape apostrophes so embedded XML cannot terminate a single-quoted here-string.
            0x27 { [void]$sb.Append('&#39;') }
            default {
                if ($c -gt 0x7E) {
                    [void]$sb.Append(('&#x{0:X};' -f $c))
                } elseif ($c -eq 0x09 -or $c -eq 0x0A -or $c -eq 0x0D -or $c -ge 0x20) {
                    [void]$sb.Append($ch)
                }
            }
        }
    }
    return $sb.ToString()
}

function ConvertTo-CanonicalNipXml {
    param([Parameter(Mandatory = $true)]$ParsedNip)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<ArrayOfProfile>')
    foreach ($prof in @($ParsedNip.Profiles)) {
        [void]$sb.AppendLine('  <Profile>')
        $isBase = [string]::Equals([string]$prof.ProfileName, 'Base Profile', [System.StringComparison]::OrdinalIgnoreCase)
        if (-not $isBase -and -not [string]::IsNullOrWhiteSpace([string]$prof.ProfileName)) {
            [void]$sb.AppendLine('    <ProfileName>' + (ConvertTo-AsciiSafeXmlText ([string]$prof.ProfileName)) + '</ProfileName>')
        }
        $exes = @($prof.Executables)
        if ($exes.Count -eq 0) {
            [void]$sb.AppendLine('    <Executeables />')
        } else {
            [void]$sb.AppendLine('    <Executeables>')
            foreach ($e in $exes) { [void]$sb.AppendLine('      <string>' + (ConvertTo-AsciiSafeXmlText ([string]$e)) + '</string>') }
            [void]$sb.AppendLine('    </Executeables>')
        }
        $sets = @($prof.Settings)
        if ($sets.Count -eq 0) {
            [void]$sb.AppendLine('    <Settings />')
        } else {
            [void]$sb.AppendLine('    <Settings>')
            foreach ($s in $sets) {
                [void]$sb.AppendLine('      <ProfileSetting>')
                if ([string]::IsNullOrEmpty([string]$s.SettingNameInfo)) {
                    [void]$sb.AppendLine('        <SettingNameInfo />')
                } else {
                    [void]$sb.AppendLine('        <SettingNameInfo>' + (ConvertTo-AsciiSafeXmlText ([string]$s.SettingNameInfo)) + '</SettingNameInfo>')
                }
                [void]$sb.AppendLine('        <SettingID>' + ([string]$s.SettingId) + '</SettingID>')
                [void]$sb.AppendLine('        <SettingValue>' + (ConvertTo-AsciiSafeXmlText ([string]$s.CanonicalValue)) + '</SettingValue>')
                [void]$sb.AppendLine('        <ValueType>' + (ConvertTo-AsciiSafeXmlText ([string]$s.ValueType)) + '</ValueType>')
                [void]$sb.AppendLine('      </ProfileSetting>')
            }
            [void]$sb.AppendLine('    </Settings>')
        }
        $ffs = @($prof.ExecutableFindFiles)
        if ($ffs.Count -eq 0) {
            [void]$sb.AppendLine('    <ExecutableFindFiles />')
        } else {
            [void]$sb.AppendLine('    <ExecutableFindFiles>')
            foreach ($ff in $ffs) {
                [void]$sb.AppendLine('      <ExecutableFindFile>')
                [void]$sb.AppendLine('        <Executable>' + (ConvertTo-AsciiSafeXmlText ([string]$ff.Executable)) + '</Executable>')
                [void]$sb.AppendLine('        <FindFile>' + (ConvertTo-AsciiSafeXmlText ([string]$ff.FindFile)) + '</FindFile>')
                [void]$sb.AppendLine('      </ExecutableFindFile>')
            }
            [void]$sb.AppendLine('    </ExecutableFindFiles>')
        }
        [void]$sb.AppendLine('  </Profile>')
    }
    [void]$sb.Append('</ArrayOfProfile>')
    return $sb.ToString()
}

function Get-ShortHashId {
    param([Parameter(Mandatory = $true)][string]$Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $h = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text)) } finally { $sha.Dispose() }
    return ([BitConverter]::ToString($h).Replace('-', '').Substring(0, 6))
}

function Assert-PureAscii {
    param([Parameter(Mandatory = $true)][string]$Text, [Parameter(Mandatory = $true)][string]$Label)
    foreach ($ch in $Text.ToCharArray()) {
        if ([int]$ch -gt 0x7E) { throw "$Label contains non-ASCII character U+$(([int]$ch).ToString('X4'))." }
    }
}

function Write-AsciiFile {
    param([Parameter(Mandatory = $true)][string]$Path, [Parameter(Mandatory = $true)][string]$Content)
    Assert-PureAscii -Text $Content -Label 'Generated script'
    $full = Resolve-UserPath $Path
    $dir = [System.IO.Path]::GetDirectoryName($full)
    if (-not [string]::IsNullOrEmpty($dir) -and -not [System.IO.Directory]::Exists($dir)) {
        $null = New-Item -ItemType Directory -Path $dir -Force
    }
    $enc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($full, (($Content -replace "\r\n|\n|\r", "`r`n").TrimEnd() + "`r`n"), $enc)
    return $full
}

function Get-SharedDiscoveryPs {
    return @'
function Stop-N2S {
    param([int]$Code)
    if ($script:UsePsPause -and -not $NoPause -and -not $Silent -and -not [Console]::IsInputRedirected) {
        Write-Host ''
        try {
            Write-Host -NoNewline 'Press any key to exit . . . '
            $null = [Console]::ReadKey($true)
            Write-Host ''
        } catch {
            [void](Read-Host 'Press Enter to exit')
        }
    }
    exit $Code
}

if (-not [Environment]::Is64BitProcess) {
    Write-Host '[ERROR] 64-bit PowerShell is required for nvapi64.dll.'
    Stop-N2S 4
}

$hasNvClass = $false
$dispRoot = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
if (Test-Path -LiteralPath $dispRoot) {
    foreach ($sk in @(Get-ChildItem -LiteralPath $dispRoot -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' })) {
        $sp = Get-ItemProperty -LiteralPath $sk.PSPath -ErrorAction SilentlyContinue
        if ($null -eq $sp) { continue }
        if ("$([string]$sp.MatchingDeviceId) $([string]$sp.ProviderName) $([string]$sp.DriverDesc)" -match '(?i)VEN_10DE|NVIDIA') {
            $hasNvClass = $true; break
        }
    }
}
if (-not $hasNvClass) {
    Write-Host '[ERROR] No NVIDIA GPU or driver detected. Nothing was changed.'
    Stop-N2S 2
}

if (-not ('Nip2Script.Native.NvDrsClient' -as [type])) {
    try {
        $null = Add-Type -TypeDefinition $nvCsSource -Language CSharp -ErrorAction Stop
    } catch {
        Write-Host ("[ERROR] Failed to initialize native helper: {0}" -f $_.Exception.Message)
        Stop-N2S 3
    }
}

$adapters = @([Nip2Script.Native.NvDrsClient]::EnumeratePresentDisplayAdapters())
$gpus = New-Object System.Collections.Generic.List[object]
foreach ($adp in $adapters) {
    if (-not $adp.IsStarted -or $adp.ProblemNumber -ne 0) { continue }
    if ([string]$adp.Service -match '^BasicDisplay$') { continue }
    $isNvHw = ([string]$adp.HardwareIds -match '(?i)VEN_10DE') -or ([string]$adp.DeviceInstanceId -match '(?i)VEN_10DE')
    $isNvMfg = ([string]$adp.Manufacturer -match '(?i)NVIDIA')
    if (-not $isNvHw -and -not $isNvMfg) { continue }
    $regProps = $null
    if (-not [string]::IsNullOrWhiteSpace([string]$adp.DriverSubkey)) {
        $rp = 'Registry::HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Class\' + $adp.DriverSubkey
        if (Test-Path -LiteralPath $rp) { $regProps = Get-ItemProperty -LiteralPath $rp -ErrorAction SilentlyContinue }
    }
    $prov = if ($regProps) { [string]$regProps.ProviderName } else { '' }
    if ($prov -match '^Microsoft$' -and [string]$adp.Service -notmatch '^nv') { continue }
    $nvCand = $null
    foreach ($pn in @('UserModeDriverName', 'OpenGLDriverName', 'OpenCLDriverName', 'VulkanDriverName', 'UserModeDListDriverName', 'InstalledDisplayDrivers')) {
        if ($null -eq $regProps) { break }
        $prop = $regProps.PSObject.Properties[$pn]
        if ($null -eq $prop -or $null -eq $prop.Value) { continue }
        $entries = @()
        if ($prop.Value -is [System.Array]) { foreach ($it in $prop.Value) { if ($null -ne $it) { $entries += ([string]$it).Split(',') } } } else { $entries += ([string]$prop.Value).Split(',') }
        foreach ($en in $entries) {
            $cl = ([string]$en).Trim().Trim('"')
            if ([string]::IsNullOrWhiteSpace($cl) -or -not [System.IO.Path]::IsPathRooted($cl)) { continue }
            $dp = [System.IO.Path]::GetDirectoryName($cl)
            if ([string]::IsNullOrWhiteSpace($dp) -or -not [System.IO.Directory]::Exists($dp)) { continue }
            $tryDll = Join-Path $dp 'nvapi64.dll'
            if ([System.IO.File]::Exists($tryDll)) { $nvCand = $tryDll; break }
        }
        if ($nvCand) { break }
    }
    $isNvDrv = ([string]$adp.Service -match '^nv') -or ($prov -match '(?i)NVIDIA') -or ($isNvMfg -and $nvCand)
    if (-not $isNvDrv) { continue }
    $gName = if ($regProps -and $regProps.DriverDesc) { [string]$regProps.DriverDesc } elseif ($adp.DeviceDesc) { [string]$adp.DeviceDesc } else { 'NVIDIA GPU' }
    $gVer = if ($regProps -and $regProps.DriverVersion) { [string]$regProps.DriverVersion } else { 'n/a' }
    $gpus.Add([pscustomobject]@{ Name = $gName; DriverVersion = $gVer; NvApiDllPath = $nvCand })
}
if ($gpus.Count -eq 0) {
    Write-Host '[ERROR] No active NVIDIA display driver detected. Please install NVIDIA drivers and try again.'
    Stop-N2S 2
}

$seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$candDlls = New-Object System.Collections.Generic.List[string]
$sysDll = Join-Path $env:SystemRoot 'System32\nvapi64.dll'
if ([System.IO.File]::Exists($sysDll) -and $seen.Add([System.IO.Path]::GetFullPath($sysDll))) { $candDlls.Add([System.IO.Path]::GetFullPath($sysDll)) }
foreach ($g in $gpus) {
    if ($g.NvApiDllPath -and [System.IO.File]::Exists($g.NvApiDllPath)) {
        $fd = [System.IO.Path]::GetFullPath($g.NvApiDllPath)
        if ($seen.Add($fd)) { $candDlls.Add($fd) }
    }
}

$selected = New-Object System.Collections.Generic.List[object]
$covered = New-Object 'System.Collections.Generic.HashSet[int]'
$best = $null
foreach ($dp in $candDlls) {
    $pr = New-Object Nip2Script.Native.NvDrsClient
    try {
        if ($pr.OpenAndInit($dp, $true) -ne 0) { continue }
        $pg = @($pr.EnumeratePhysicalGpus())
        if ($pg.Count -eq 0) { continue }
        $en = [pscustomobject]@{ DllPath = $dp; PhysGpus = $pg; BusIds = @($pg | Where-Object { $_.BusId -ge 0 } | ForEach-Object { [int]$_.BusId } | Select-Object -Unique) }
        if ($null -eq $best -or $pg.Count -gt $best.PhysGpus.Count) { $best = $en }
        if ($pg.Count -ge $gpus.Count) { $selected.Clear(); $selected.Add($en); break }
        $added = $false
        foreach ($b in $en.BusIds) { if ($covered.Add($b)) { $added = $true } }
        if ($added -or $selected.Count -eq 0) { $selected.Add($en) }
    } finally { $pr.Dispose() }
}
if ($selected.Count -eq 0) {
    if ($null -ne $best) { $selected.Add($best) } else {
        Write-Host '[ERROR] NVIDIA driver detected, but nvapi64.dll could not be initialized.'
        Stop-N2S 2
    }
}
'@
}

function New-NipApplyScript {
    param(
        [Parameter(Mandatory = $true)]$ParsedNip,
        [string]$CsSource = $script:NvDrsCsSource,
        [Parameter(Mandatory = $true)][ValidateSet('cmd', 'ps1')][string]$Format,
        [Parameter(Mandatory = $true)][string]$OutputPath,
        [bool]$CreateBackup = $true,
        [bool]$ShowFailLog = $true
    )
    if ([string]::IsNullOrWhiteSpace($CsSource)) { throw 'Embedded native C# source is empty.' }
    $fullOut = Resolve-UserPath $OutputPath
    if ([string]::Equals($fullOut, [System.IO.Path]::GetFullPath($ParsedNip.SourcePath), [System.StringComparison]::OrdinalIgnoreCase)) {
        throw 'Output path must differ from input .nip path.'
    }

    $csSource = ($CsSource -replace "\r\n|\n|\r", "`r`n").TrimEnd()
    $canonXml = ((ConvertTo-CanonicalNipXml -ParsedNip $ParsedNip) -replace "\r\n|\n|\r", "`r`n").TrimEnd()
    if ($csSource -match "(?m)^'@" -or $canonXml -match "(?m)^'@") {
        throw 'Embedded content contains a line starting with here-string terminator.'
    }
    Assert-PureAscii -Text $csSource -Label 'NvDrsEngine.cs'
    Assert-PureAscii -Text $canonXml -Label 'Canonical .nip XML'

    $id = Get-ShortHashId -Text $canonXml
    $srcName = [System.IO.Path]::GetFileName($ParsedNip.SourcePath)
    $closeHs = "`r`n" + "'" + '@' + "`r`n`r`n"
    $discovery = Get-SharedDiscoveryPs

    $noBakDefault = if ($CreateBackup) { '$false' } else { '$true' }
    $showLogDefault = if ($ShowFailLog) { '$true' } else { '$false' }
    $header = if ($Format -eq 'ps1') {
@"
# Generated by nip2script (https://github.com/beltraminoalessio/nip2script)
# Author: Alessio Beltramino (@aledect)
# Source: $srcName | Profiles: $($ParsedNip.ProfileCount) | Settings: $($ParsedNip.SettingCount)
param([switch]`$CleanBaseFirst, [switch]`$NoBackup = $noBakDefault, [switch]`$ShowFailLog = $showLogDefault, [switch]`$DryRun, [switch]`$Silent, [switch]`$NoPause)
`$script:UsePsPause = `$true
"@
    } else {
@"
param([string]`$RawArgs = '')
`$CleanBaseFirst = `$false
`$NoBackup = $noBakDefault
`$ShowFailLog = $showLogDefault
`$DryRun = `$false
`$Silent = `$false
`$NoPause = `$false
`$script:UsePsPause = `$false
foreach (`$tok in (`$RawArgs -split '\s+' | Where-Object { `$_ -ne '' })) {
    switch (`$tok.ToLowerInvariant()) {
        '--clean'       { `$CleanBaseFirst = `$true }
        '--backup'      { `$NoBackup = `$false }
        '--no-backup'   { `$NoBackup = `$true }
        '--fail-log'    { `$ShowFailLog = `$true }
        '--no-fail-log' { `$ShowFailLog = `$false }
        '--dry-run'     { `$DryRun = `$true }
        '--silent'      { `$Silent = `$true }
        '--no-pause'    { `$NoPause = `$true }
        default         { Write-Host "[ERROR] Unknown option: `$tok"; exit 1 }
    }
}
"@
    }

    $applyBody = @'
function Write-N2S { param([string]$Lvl, [string]$Msg); if (-not $Silent) { Write-Host "[$Lvl] $Msg" } }
function To-U32 {
    param([string]$T)
    $x = $T.Trim()
    if ($x -match '^0[xX][0-9a-fA-F]+$') { return [Convert]::ToUInt32($x.Substring(2), 16) }
    [uint32]$u = 0; if ([uint32]::TryParse($x, [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$u)) { return $u }
    [int64]$s = 0; [void][int64]::TryParse($x, [System.Globalization.NumberStyles]::AllowLeadingSign, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$s)
    return [BitConverter]::ToUInt32([BitConverter]::GetBytes($s), 0)
}
function To-U64 {
    param([string]$T)
    $x = $T.Trim()
    if ($x -match '^0[xX][0-9a-fA-F]+$') { return [Convert]::ToUInt64($x.Substring(2), 16) }
    [uint64]$u = 0; if ([uint64]::TryParse($x, [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$u)) { return $u }
    [int64]$s = 0; [void][int64]::TryParse($x, [System.Globalization.NumberStyles]::AllowLeadingSign, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$s)
    return [BitConverter]::ToUInt64([BitConverter]::GetBytes($s), 0)
}
function To-Bin {
    param([string]$T)
    if ([string]::IsNullOrWhiteSpace($T)) { return ,([byte[]]@()) }
    $x = $T.Trim()
    if ($x -match '^(?i)0x[0-9a-f\s,-]+$' -or $x -match '^[0-9a-fA-F]{2}([\s,-]+[0-9a-fA-F]{2})+$') {
        $h = ($x -replace '^(?i)0x', '') -replace '[\s,-]', ''
        if (($h.Length % 2) -ne 0) { $h = '0' + $h }
        $o = New-Object byte[] ($h.Length / 2)
        for ($i = 0; $i -lt $o.Length; $i++) { $o[$i] = [Convert]::ToByte($h.Substring($i * 2, 2), 16) }
        return ,$o
    }
    return ,([Convert]::FromBase64String($x))
}

try {
    [xml]$nipDoc = $nipXml
    $profiles = @($nipDoc.SelectNodes('/ArrayOfProfile/Profile') | Where-Object { $null -ne $_ })
    if ($profiles.Count -eq 0) { throw 'No <Profile> elements found.' }
} catch {
    Write-N2S 'ERROR' ("Invalid embedded XML: {0}" -f $_.Exception.Message)
    Stop-N2S 3
}

if ($DryRun) {
    $dc = 0
    foreach ($g in $gpus) { Write-N2S 'INFO' ("GPU: {0} (Driver {1})" -f $g.Name, $g.DriverVersion) }
    foreach ($prof in $profiles) {
        $pnn = $prof.SelectSingleNode('ProfileName')
        $pName = if ($pnn -and -not [string]::IsNullOrWhiteSpace($pnn.InnerText)) { $pnn.InnerText.Trim() } else { 'Base Profile' }
        $sNodes = @($prof.SelectNodes('Settings/ProfileSetting') | Where-Object { $null -ne $_ })
        Write-N2S 'INFO' ("Profile: {0} ({1} setting(s))" -f $pName, $sNodes.Count)
        $dc += $sNodes.Count
    }
    Write-N2S 'OK' ("Dry run complete: {0} profile(s), {1} setting(s)." -f $profiles.Count, $dc)
    Stop-N2S 0
}

$commonData = [Environment]::GetFolderPath([Environment+SpecialFolder]::CommonApplicationData)
if ([string]::IsNullOrWhiteSpace($commonData)) { $commonData = $env:ProgramData }
$drsDir = Join-Path $commonData 'NVIDIA Corporation\Drs'
$backupDir = ''
if (-not $NoBackup) {
    try {
        if (-not (Test-Path -LiteralPath $drsDir)) { $null = New-Item -ItemType Directory -Path $drsDir -Force }
        $bfs = @(Get-ChildItem -LiteralPath $drsDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'nvdrsdb*.bin' -or $_.Name -ieq 'nvdrssel.bin' })
        if ($bfs.Count -gt 0) {
            $backupDir = Join-Path $commonData ('NVIDIA Corporation\Drs_Backup\nip2script_' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
            $null = New-Item -ItemType Directory -Path $backupDir -Force
            foreach ($bf in $bfs) { Copy-Item -LiteralPath $bf.FullName -Destination (Join-Path $backupDir $bf.Name) -Force -ErrorAction Stop }
            Write-N2S 'INFO' "Backup saved: $backupDir"
        }
    } catch {
        Write-N2S 'ERROR' ("Backup failed: {0}" -f $_.Exception.Message)
        Stop-N2S 3
    }
}

$ok = 0; $skip = 0; $fail = 0; $saveAttempted = $false; $rolledBack = $false
$skipLogs = New-Object System.Collections.Generic.List[string]
$failLogs = New-Object System.Collections.Generic.List[string]
try {
    foreach ($td in $selected) {
        $client = New-Object Nip2Script.Native.NvDrsClient
        $hSess = [IntPtr]::Zero
        try {
            $st = $client.OpenAndInit($td.DllPath, $true)
            if ($st -ne 0) { throw "NvAPI_Initialize failed: $st ($($client.GetErrorString($st)))" }
            $st = $client.CreateSession([ref]$hSess)
            if ($st -ne 0) { throw "NvAPI_DRS_CreateSession failed: $st ($($client.GetErrorString($st)))" }
            $st = $client.LoadSettings($hSess)
            if ($st -ne 0) { throw "NvAPI_DRS_LoadSettings failed: $st ($($client.GetErrorString($st)))" }

            foreach ($prof in $profiles) {
                $pnn = $prof.SelectSingleNode('ProfileName')
                $pName = if ($pnn -and -not [string]::IsNullOrWhiteSpace($pnn.InnerText)) { $pnn.InnerText.Trim() } else { 'Base Profile' }
                $hProf = [IntPtr]::Zero; $created = $false
                $sNodes = @($prof.SelectNodes('Settings/ProfileSetting') | Where-Object { $null -ne $_ })
                $st = $client.FindOrCreateProfile($hSess, $pName, [ref]$hProf, [ref]$created)
                if ($st -ne 0 -or $hProf -eq [IntPtr]::Zero) {
                    $fail += $sNodes.Count
                    $failLogs.Add("[$pName] Profile open/create failed: $st ($($client.GetErrorString($st)))")
                    continue
                }
                if ($CleanBaseFirst -and [string]::Equals($pName, 'Base Profile', [System.StringComparison]::OrdinalIgnoreCase)) {
                    [void]$client.RestoreProfileDefault($hSess, $hProf)
                }
                foreach ($en in @($prof.SelectNodes('Executeables/string') | Where-Object { $null -ne $_ })) {
                    if (-not [string]::IsNullOrWhiteSpace($en.InnerText)) {
                        $exeStr = $en.InnerText.Trim()
                        $ast = $client.AddApplication($hSess, $hProf, $exeStr, $null)
                        if ($ast -ne 0 -and $ast -ne -161) {
                            $failLogs.Add("[$pName] App '$exeStr' failed: $ast ($($client.GetErrorString($ast)))")
                        }
                    }
                }
                foreach ($ff in @($prof.SelectNodes('ExecutableFindFiles/ExecutableFindFile') | Where-Object { $null -ne $_ })) {
                    $xn = $ff.SelectSingleNode('Executable'); $fn = $ff.SelectSingleNode('FindFile')
                    if ($xn -and -not [string]::IsNullOrWhiteSpace($xn.InnerText)) {
                        $exeStr = $xn.InnerText.Trim()
                        $fStr = if ($fn) { $fn.InnerText.Trim() } else { '' }
                        $ast = $client.AddApplication($hSess, $hProf, $exeStr, $fStr)
                        if ($ast -ne 0 -and $ast -ne -161) {
                            $failLogs.Add("[$pName] App '$exeStr' failed: $ast ($($client.GetErrorString($ast)))")
                        }
                    }
                }
                foreach ($s in $sNodes) {
                    $idn = $s.SelectSingleNode('SettingID'); $tn = $s.SelectSingleNode('ValueType'); $vn = $s.SelectSingleNode('SettingValue'); $nn = $s.SelectSingleNode('SettingNameInfo')
                    if ($null -eq $idn -or $null -eq $tn) {
                        $fail++
                        $failLogs.Add("[$pName] Incomplete <ProfileSetting> node (missing SettingID or ValueType)")
                        continue
                    }
                    $sid = To-U32 ([string]$idn.InnerText)
                    $sidHex = ('0x{0:X8}' -f $sid)
                    $lbl = if ($nn -and -not [string]::IsNullOrWhiteSpace($nn.InnerText)) { "$($nn.InnerText.Trim()) ($sidHex)" } else { $sidHex }
                    $vt = ([string]$tn.InnerText).Trim().ToLowerInvariant()
                    $sv = if ($vn) { [string]$vn.InnerText } else { '' }
                    $r = -1
                    switch ($vt) {
                        'dword'      { $r = $client.SetSetting($hSess, $hProf, $sid, 0, (To-U32 $sv), 0, $null, $null) }
                        'binary'     { $r = $client.SetSetting($hSess, $hProf, $sid, 1, 0, 0, (To-Bin $sv), $null) }
                        'ansistring' { $r = $client.SetSetting($hSess, $hProf, $sid, 2, 0, 0, $null, $sv) }
                        'string'     { $r = $client.SetSetting($hSess, $hProf, $sid, 3, 0, 0, $null, $sv) }
                        'wstring'    { $r = $client.SetSetting($hSess, $hProf, $sid, 3, 0, 0, $null, $sv) }
                        'qword'      { $r = $client.SetSetting($hSess, $hProf, $sid, 4, 0, (To-U64 $sv), $null, $null) }
                        default      { $fail++; $failLogs.Add("[$pName] $lbl - unsupported ValueType '$vt'"); continue }
                    }
                    if ($r -eq 0) {
                        $ok++
                    } elseif ($r -eq -104) {
                        $skip++
                        $skipLogs.Add("[$pName] $lbl = $sv - Not supported by driver ($r)")
                    } else {
                        $fail++
                        $failLogs.Add("[$pName] $lbl = $sv - $r ($($client.GetErrorString($r)))")
                    }
                }
            }

            $saveAttempted = $true
            $st = $client.SaveSettings($hSess)
            if ($st -ne 0) { throw "NvAPI_DRS_SaveSettings failed: $st ($($client.GetErrorString($st)))" }
        } finally {
            if ($hSess -ne [IntPtr]::Zero) { try { [void]$client.DestroySession($hSess) } catch {} }
            $client.Dispose()
        }
    }
    if ($ShowFailLog -and ($skipLogs.Count -gt 0 -or $failLogs.Count -gt 0)) {
        Write-N2S 'INFO' 'Not applied settings log:'
        foreach ($line in $skipLogs) { Write-N2S 'SKIP' $line }
        foreach ($line in $failLogs) { Write-N2S 'FAIL' $line }
    }
    if ($fail -eq 0) {
        Write-N2S 'INFO' ("GPU: {0} (Driver {1})" -f $gpus[0].Name, $gpus[0].DriverVersion)
        Write-N2S 'OK' "NVIDIA profile applied successfully ($ok applied, $skip skipped, 0 failed)."
        Stop-N2S 0
    }
    Write-N2S 'INFO' ("GPU: {0} (Driver {1})" -f $gpus[0].Name, $gpus[0].DriverVersion)
    Write-N2S 'WARN' "NVIDIA profile partially applied ($ok applied, $skip skipped, $fail failed)."
    Stop-N2S 1
} catch {
    $em = $_.Exception.Message
    if ($saveAttempted -and -not [string]::IsNullOrEmpty($backupDir) -and (Test-Path -LiteralPath $backupDir)) {
        try {
            Get-ChildItem -LiteralPath $backupDir -File -ErrorAction Stop | ForEach-Object {
                Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $drsDir $_.Name) -Force -ErrorAction Stop
            }
            $rolledBack = $true
        } catch { $em = "$em | Rollback failed: $($_.Exception.Message)" }
    }
    Write-N2S 'ERROR' ("NVAPI error: {0}{1}" -f $em, $(if ($rolledBack) { ' (backup restored)' } else { '' }))
    Stop-N2S 3
}
'@

    $payload = $header.TrimEnd() + "`r`n`r`n" +
               "`$nvCsSource = @'`r`n" + $csSource + $closeHs +
               "`$nipXml = @'`r`n" + $canonXml + $closeHs +
               $discovery.TrimEnd() + "`r`n`r`n" +
               $applyBody.TrimEnd()

    if ($Format -eq 'ps1') {
        $written = Write-AsciiFile -Path $fullOut -Content $payload
    } else {
        $cmdLine = "`"%_N2S_PS%`" -NoProfile -ExecutionPolicy Bypass -Command `"`$t=[IO.File]::ReadAllText(`$env:_N2S_SELF);`$m=[regex]::Match(`$t,'(?ms)^::#N2S'+'_BEGIN_$id\r?\n(.*?)\r?\n::#N2S'+'_END_$id\r?`$');if(-not `$m.Success){exit 3};& ([scriptblock]::Create(`$m.Groups[1].Value)) `$env:_N2S_ARGS`""
        $wrapper = @"
@echo off
:: Generated by nip2script (https://github.com/beltraminoalessio/nip2script)
:: Author: Alessio Beltramino (@aledect)
:: Source: $srcName | Profiles: $($ParsedNip.ProfileCount) | Settings: $($ParsedNip.SettingCount)
setlocal DisableDelayedExpansion
set "_N2S_SELF=%~f0"
set "_N2S_ARGS="
set "_N2S_NOPAUSE="
:_n2s_a_$id
if "%~1"=="" goto :_n2s_r_$id
if /i "%~1"=="--no-pause" set "_N2S_NOPAUSE=1"
if /i "%~1"=="--silent" set "_N2S_NOPAUSE=1"
set "_N2S_ARGS=%_N2S_ARGS% %~1"
shift
goto :_n2s_a_$id
:_n2s_r_$id
set "_N2S_PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if defined PROCESSOR_ARCHITEW6432 set "_N2S_PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
$cmdLine
set "_N2S_EC=%ERRORLEVEL%"
if not defined _N2S_NOPAUSE (
  echo.
  pause
)
endlocal & exit /b %_N2S_EC%
::#N2S_BEGIN_$id
$payload
::#N2S_END_$id
"@
        $written = Write-AsciiFile -Path $fullOut -Content $wrapper
    }

    return [pscustomobject]@{
        OutputPath   = $written
        Format       = $Format
        CreateBackup = $CreateBackup
        ShowFailLog  = $ShowFailLog
        Bytes        = ([System.IO.FileInfo]$written).Length
        ProfileCount = $ParsedNip.ProfileCount
        SettingCount = $ParsedNip.SettingCount
    }
}

function New-NipResetScript {
    param(
        [string]$CsSource = $script:NvDrsCsSource,
        [Parameter(Mandatory = $true)][string]$OutputPath,
        [bool]$CreateBackup = $true
    )
    if ([string]::IsNullOrWhiteSpace($CsSource)) { throw 'Embedded native C# source is empty.' }
    $csSource = ($CsSource -replace "\r\n|\n|\r", "`r`n").TrimEnd()
    if ($csSource -match "(?m)^'@") { throw 'Embedded content contains a line starting with here-string terminator.' }
    Assert-PureAscii -Text $csSource -Label 'NvDrsEngine.cs'

    $closeHs = "`r`n" + "'" + '@' + "`r`n`r`n"
    $discovery = Get-SharedDiscoveryPs
    $noBakDefault = if ($CreateBackup) { '$false' } else { '$true' }

    $head = @"
# Generated by nip2script (https://github.com/beltraminoalessio/nip2script)
# Author: Alessio Beltramino (@aledect)
# Resets an NVIDIA DRS profile (default: Base Profile) to factory defaults.
param([string]`$Profile = 'Base Profile', [switch]`$NoBackup = $noBakDefault, [switch]`$DryRun, [switch]`$Silent, [switch]`$NoPause)
`$script:UsePsPause = `$true
"@

    $resetBody = @'
function Write-N2S { param([string]$Lvl, [string]$Msg); if (-not $Silent) { Write-Host "[$Lvl] $Msg" } }
if ([string]::IsNullOrWhiteSpace($Profile)) { $Profile = 'Base Profile' }

$commonData = [Environment]::GetFolderPath([Environment+SpecialFolder]::CommonApplicationData)
if ([string]::IsNullOrWhiteSpace($commonData)) { $commonData = $env:ProgramData }
$drsDir = Join-Path $commonData 'NVIDIA Corporation\Drs'
$backupDir = ''
if (-not $DryRun -and -not $NoBackup) {
    try {
        if (-not (Test-Path -LiteralPath $drsDir)) { $null = New-Item -ItemType Directory -Path $drsDir -Force }
        $bfs = @(Get-ChildItem -LiteralPath $drsDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'nvdrsdb*.bin' -or $_.Name -ieq 'nvdrssel.bin' })
        if ($bfs.Count -gt 0) {
            $backupDir = Join-Path $commonData ('NVIDIA Corporation\Drs_Backup\nip2script_reset_' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
            $null = New-Item -ItemType Directory -Path $backupDir -Force
            foreach ($bf in $bfs) { Copy-Item -LiteralPath $bf.FullName -Destination (Join-Path $backupDir $bf.Name) -Force -ErrorAction Stop }
            Write-N2S 'INFO' "Backup saved: $backupDir"
        }
    } catch {
        Write-N2S 'ERROR' ("Backup failed: {0}" -f $_.Exception.Message)
        Stop-N2S 3
    }
}

$cleared = 0; $saveAttempted = $false; $rolledBack = $false
try {
    foreach ($td in $selected) {
        $client = New-Object Nip2Script.Native.NvDrsClient
        $hSess = [IntPtr]::Zero
        try {
            $st = $client.OpenAndInit($td.DllPath, $true)
            if ($st -ne 0) { throw "NvAPI_Initialize failed: $st ($($client.GetErrorString($st)))" }
            $st = $client.CreateSession([ref]$hSess)
            if ($st -ne 0) { throw "NvAPI_DRS_CreateSession failed: $st ($($client.GetErrorString($st)))" }
            $st = $client.LoadSettings($hSess)
            if ($st -ne 0) { throw "NvAPI_DRS_LoadSettings failed: $st ($($client.GetErrorString($st)))" }

            $hProf = [IntPtr]::Zero
            $st = $client.FindProfile($hSess, $Profile, [ref]$hProf)
            if ($st -ne 0 -or $hProf -eq [IntPtr]::Zero) {
                Write-N2S 'WARN' "Profile not found: '$Profile'."
                Stop-N2S 1
            }

            $eSt = 0
            $prev = @($client.EnumProfileSettings($hSess, $hProf, [ref]$eSt) | Where-Object { -not $_.IsPredefined })
            $cleared += $prev.Count
            if ($DryRun) { continue }

            $st = $client.RestoreProfileDefault($hSess, $hProf)
            if ($st -ne 0) { throw "NvAPI_DRS_RestoreProfileDefault failed: $st ($($client.GetErrorString($st)))" }

            $saveAttempted = $true
            $st = $client.SaveSettings($hSess)
            if ($st -ne 0) { throw "NvAPI_DRS_SaveSettings failed: $st ($($client.GetErrorString($st)))" }
        } finally {
            if ($hSess -ne [IntPtr]::Zero) { try { [void]$client.DestroySession($hSess) } catch {} }
            $client.Dispose()
        }
    }
    if ($DryRun) {
        Write-N2S 'OK' "Dry run complete: '$Profile' has $cleared active override(s) that would be cleared."
        Stop-N2S 0
    }
    Write-N2S 'OK' "Reset '$Profile' to NVIDIA defaults successfully ($cleared override(s) cleared)."
    Stop-N2S 0
} catch {
    $em = $_.Exception.Message
    if ($saveAttempted -and -not [string]::IsNullOrEmpty($backupDir) -and (Test-Path -LiteralPath $backupDir)) {
        try {
            Get-ChildItem -LiteralPath $backupDir -File -ErrorAction Stop | ForEach-Object {
                Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $drsDir $_.Name) -Force -ErrorAction Stop
            }
            $rolledBack = $true
        } catch { $em = "$em | Rollback failed: $($_.Exception.Message)" }
    }
    Write-N2S 'ERROR' ("NVAPI error: {0}{1}" -f $em, $(if ($rolledBack) { ' (backup restored)' } else { '' }))
    Stop-N2S 3
}
'@

    $content = $head.TrimEnd() + "`r`n`r`n" +
               "`$nvCsSource = @'`r`n" + $csSource + $closeHs +
               $discovery.TrimEnd() + "`r`n`r`n" +
               $resetBody.TrimEnd()

    $written = Write-AsciiFile -Path $OutputPath -Content $content
    return [pscustomobject]@{
        OutputPath = $written
        Format     = 'reset-ps1'
        Bytes      = ([System.IO.FileInfo]$written).Length
    }
}

$script:Version = 'v1.0'
$script:CardInner = 62
$script:Esc = [char]27
$script:UseVt = $false
$script:UseUnicode = $false

$script:Banner = @(
    '        _         ____                  _         _   '
    ' _ __  (_) _ __  |___ \  ___  ___ _ __ (_) _ __  | |_ '
    '| ''_ \ | || ''_ \   __) |/ __|/ __| ''__|| || ''_ \ | __|'
    '| | | || || |_) | / __/ \__ \ (__| |   | || |_) || |_ '
    '|_| |_||_|| .__/ |_____||___/\___|_|   |_|| .__/  \__|'
    '          |_|                             |_|         '
)

function Initialize-ConsoleStyle {
    param([switch]$ResizeWindow)
    if ([Console]::IsOutputRedirected) { return }
    $cs = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

namespace Nip2Script
{
    public static class TermHelper
    {
        private const int STD_OUTPUT_HANDLE = -11;
        private const uint ENABLE_VIRTUAL_TERMINAL_PROCESSING = 0x0004;

        private const int MONITOR_DEFAULTTONEAREST = 2;
        private const uint SWP_NOSIZE = 0x0001;
        private const uint SWP_NOMOVE = 0x0002;
        private const uint SWP_NOZORDER = 0x0004;
        private const uint SWP_NOACTIVATE = 0x0010;
        private const uint GA_ROOTOWNER = 3;
        private const uint GW_OWNER = 4;
        private const uint TH32CS_SNAPPROCESS = 0x00000002;
        private static readonly IntPtr INVALID_HANDLE_VALUE = new IntPtr(-1);

        [StructLayout(LayoutKind.Sequential)]
        private struct COORD { public short X; public short Y; }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct CONSOLE_FONT_INFOEX
        {
            public uint cbSize;
            public uint nFont;
            public COORD dwFontSize;
            public int FontFamily;
            public int FontWeight;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
            public string FaceName;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

        [StructLayout(LayoutKind.Sequential)]
        private struct MONITORINFO
        {
            public int cbSize;
            public RECT rcMonitor;
            public RECT rcWork;
            public int dwFlags;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct PROCESSENTRY32
        {
            public uint dwSize;
            public uint cntUsage;
            public uint th32ProcessID;
            public IntPtr th32DefaultHeapID;
            public uint th32ModuleID;
            public uint cntThreads;
            public uint th32ParentProcessID;
            public int pcPriClassBase;
            public uint dwFlags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
            public string szExeFile;
        }

        private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr GetStdHandle(int nStdHandle);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool GetCurrentConsoleFontEx(IntPtr hConsoleOutput, bool bMaximumWindow, ref CONSOLE_FONT_INFOEX lpConsoleCurrentFontEx);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr CreateToolhelp32Snapshot(uint dwFlags, uint th32ProcessID);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool Process32First(IntPtr hSnapshot, ref PROCESSENTRY32 lppe);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool Process32Next(IntPtr hSnapshot, ref PROCESSENTRY32 lppe);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool CloseHandle(IntPtr hObject);

        [DllImport("kernel32.dll")]
        private static extern uint GetCurrentProcessId();

        [DllImport("kernel32.dll")]
        private static extern IntPtr GetConsoleWindow();

        [DllImport("user32.dll")]
        private static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        private static extern IntPtr GetAncestor(IntPtr hWnd, uint gaFlags);

        [DllImport("user32.dll")]
        private static extern IntPtr GetParent(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern IntPtr GetWindow(IntPtr hWnd, uint uCmd);

        [DllImport("user32.dll")]
        private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);

        [DllImport("user32.dll")]
        private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

        [DllImport("user32.dll")]
        private static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool IsZoomed(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

        [DllImport("user32.dll")]
        private static extern bool GetClientRect(IntPtr hWnd, out RECT lpRect);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

        [DllImport("user32.dll")]
        private static extern IntPtr MonitorFromWindow(IntPtr hwnd, int dwFlags);

        [DllImport("user32.dll")]
        private static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFO lpmi);

        [DllImport("user32.dll")]
        private static extern uint GetDpiForWindow(IntPtr hwnd);

        private static string GetWindowClass(IntPtr hWnd)
        {
            if (hWnd == IntPtr.Zero) return string.Empty;
            StringBuilder sb = new StringBuilder(64);
            if (GetClassName(hWnd, sb, sb.Capacity) <= 0) return string.Empty;
            return sb.ToString();
        }

        private static bool IsWtWindow(IntPtr hWnd)
        {
            return string.Equals(GetWindowClass(hWnd), "CASCADIA_HOSTING_WINDOW_CLASS", StringComparison.OrdinalIgnoreCase);
        }

        private static bool IsPseudoConsoleWindow(IntPtr hWnd)
        {
            return string.Equals(GetWindowClass(hWnd), "PseudoConsoleWindow", StringComparison.OrdinalIgnoreCase);
        }

        private static uint FindAncestorPidByName(string targetExe)
        {
            IntPtr snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
            if (snap == INVALID_HANDLE_VALUE || snap == IntPtr.Zero) return 0;
            try
            {
                Dictionary<uint, uint> parents = new Dictionary<uint, uint>();
                Dictionary<uint, string> names = new Dictionary<uint, string>();
                PROCESSENTRY32 pe = new PROCESSENTRY32();
                pe.dwSize = (uint)Marshal.SizeOf(typeof(PROCESSENTRY32));
                if (Process32First(snap, ref pe))
                {
                    do
                    {
                        parents[pe.th32ProcessID] = pe.th32ParentProcessID;
                        names[pe.th32ProcessID] = pe.szExeFile ?? string.Empty;
                    } while (Process32Next(snap, ref pe));
                }
                uint cur = GetCurrentProcessId();
                for (int i = 0; i < 16; i++)
                {
                    uint ppid;
                    if (!parents.TryGetValue(cur, out ppid) || ppid == 0 || ppid == cur) break;
                    string pname;
                    if (names.TryGetValue(ppid, out pname) && string.Equals(pname, targetExe, StringComparison.OrdinalIgnoreCase))
                        return ppid;
                    cur = ppid;
                }
                return 0;
            }
            finally
            {
                CloseHandle(snap);
            }
        }

        public static IntPtr GetWindowsTerminalWindow()
        {
            try
            {
                // Primary: ConPTY PseudoConsoleWindow is owned/parented directly by its exact WT window
                // (works for wt.exe, DefTerm handoff from Explorer/.cmd/Run-with-PS, and multi-window WT).
                IntPtr cw = GetConsoleWindow();
                if (cw != IntPtr.Zero)
                {
                    IntPtr rootOwner = GetAncestor(cw, GA_ROOTOWNER);
                    if (rootOwner != IntPtr.Zero && IsWtWindow(rootOwner)) return rootOwner;
                    IntPtr parent = GetParent(cw);
                    if (parent != IntPtr.Zero && IsWtWindow(parent)) return parent;
                    IntPtr owner = GetWindow(cw, GW_OWNER);
                    if (owner != IntPtr.Zero && IsWtWindow(owner)) return owner;
                }

                // Fallback for older WT builds where PseudoConsoleWindow is not owned by WT.
                bool hasWtEnv = !string.IsNullOrEmpty(Environment.GetEnvironmentVariable("WT_SESSION"));
                uint wtPid = FindAncestorPidByName("WindowsTerminal.exe");
                if (!hasWtEnv && wtPid == 0) return IntPtr.Zero;

                IntPtr fg = GetForegroundWindow();
                if (fg != IntPtr.Zero && IsWindowVisible(fg) && IsWtWindow(fg))
                {
                    if (wtPid == 0) return fg;
                    uint fgPid;
                    GetWindowThreadProcessId(fg, out fgPid);
                    if (fgPid == wtPid) return fg;
                }

                if (wtPid != 0)
                {
                    IntPtr matched = IntPtr.Zero;
                    EnumWindows(delegate(IntPtr hWnd, IntPtr lp)
                    {
                        if (IsWindowVisible(hWnd) && IsWtWindow(hWnd))
                        {
                            uint pid;
                            GetWindowThreadProcessId(hWnd, out pid);
                            if (pid == wtPid)
                            {
                                matched = hWnd;
                                return false;
                            }
                        }
                        return true;
                    }, IntPtr.Zero);
                    if (matched != IntPtr.Zero) return matched;
                }
            }
            catch { }
            return IntPtr.Zero;
        }

        public static bool IsWindowsTerminalHost()
        {
            try
            {
                if (GetWindowsTerminalWindow() != IntPtr.Zero) return true;
                if (!string.IsNullOrEmpty(Environment.GetEnvironmentVariable("WT_SESSION"))) return true;
                IntPtr cw = GetConsoleWindow();
                if (cw != IntPtr.Zero && IsPseudoConsoleWindow(cw)) return true;
                if (FindAncestorPidByName("WindowsTerminal.exe") != 0) return true;
                return false;
            }
            catch { return false; }
        }

        public static IntPtr GetHostWindow()
        {
            try
            {
                IntPtr wt = GetWindowsTerminalWindow();
                if (wt != IntPtr.Zero) return wt;
                return GetConsoleWindow();
            }
            catch { return IntPtr.Zero; }
        }

        public static bool IsWindowReady(IntPtr hWnd)
        {
            try
            {
                if (hWnd == IntPtr.Zero || !IsWindowVisible(hWnd)) return false;
                RECT cr;
                if (!GetClientRect(hWnd, out cr)) return false;
                return (cr.Right - cr.Left) > 50 && (cr.Bottom - cr.Top) > 50;
            }
            catch { return false; }
        }

        public static bool IsWindowMaximized(IntPtr hWnd)
        {
            try { return hWnd != IntPtr.Zero && IsZoomed(hWnd); }
            catch { return false; }
        }

        private static double TryGetDpiScale(IntPtr hWnd)
        {
            try
            {
                uint dpi = GetDpiForWindow(hWnd);
                if (dpi >= 96) return dpi / 96.0;
            }
            catch { }
            return 1.0;
        }

        public static void ClampWindowToWorkArea(IntPtr hWnd)
        {
            try
            {
                if (hWnd == IntPtr.Zero || IsZoomed(hWnd)) return;
                RECT wr;
                if (!GetWindowRect(hWnd, out wr)) return;
                IntPtr mon = MonitorFromWindow(hWnd, MONITOR_DEFAULTTONEAREST);
                if (mon == IntPtr.Zero) return;
                MONITORINFO mi = new MONITORINFO();
                mi.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
                if (!GetMonitorInfo(mon, ref mi)) return;

                int w = wr.Right - wr.Left;
                int h = wr.Bottom - wr.Top;
                int x = wr.Left;
                int y = wr.Top;
                if (x + w > mi.rcWork.Right) x = Math.Max(mi.rcWork.Left, mi.rcWork.Right - w);
                if (y + h > mi.rcWork.Bottom) y = Math.Max(mi.rcWork.Top, mi.rcWork.Bottom - h);
                if (x < mi.rcWork.Left) x = mi.rcWork.Left;
                if (y < mi.rcWork.Top) y = mi.rcWork.Top;
                if (x != wr.Left || y != wr.Top)
                {
                    SetWindowPos(hWnd, IntPtr.Zero, x, y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
                }
            }
            catch { }
        }

        public static bool ResizeWtWindow(IntPtr hWnd, int curCols, int curRows, int targetCols, int targetRows, bool useExactDelta)
        {
            try
            {
                if (hWnd == IntPtr.Zero || curCols <= 0 || curRows <= 0 || targetCols <= 0 || targetRows <= 0) return false;
                RECT wr, cr;
                if (!GetWindowRect(hWnd, out wr) || !GetClientRect(hWnd, out cr)) return false;
                int winW = wr.Right - wr.Left;
                int winH = wr.Bottom - wr.Top;
                int clientW = cr.Right - cr.Left;
                int clientH = cr.Bottom - cr.Top;
                if (clientW <= 50 || clientH <= 50) return false;

                int frameW = Math.Max(0, winW - clientW);
                int frameH = Math.Max(0, winH - clientH);
                double scale = TryGetDpiScale(hWnd);

                int chromeH = (int)Math.Round(40.0 * scale);
                int padW = (int)Math.Round(16.0 * scale);
                int padH = (int)Math.Round(16.0 * scale);
                int sbW = (int)Math.Round(17.0 * scale);
                double cellW = Math.Max(4.0, (clientW - padW - sbW) / (double)curCols);
                double cellH = Math.Max(8.0, (clientH - chromeH - padH) / (double)curRows);

                int newW = (curCols == targetCols)
                    ? winW
                    : (useExactDelta
                        ? winW + (int)Math.Round((targetCols - curCols) * cellW)
                        : frameW + padW + sbW + (int)Math.Round(targetCols * cellW));
                int newH = (curRows == targetRows)
                    ? winH
                    : (useExactDelta
                        ? winH + (int)Math.Round((targetRows - curRows) * cellH)
                        : frameH + chromeH + padH + (int)Math.Round(targetRows * cellH));

                int newX = wr.Left;
                int newY = wr.Top;
                IntPtr mon = MonitorFromWindow(hWnd, MONITOR_DEFAULTTONEAREST);
                if (mon != IntPtr.Zero)
                {
                    MONITORINFO mi = new MONITORINFO();
                    mi.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
                    if (GetMonitorInfo(mon, ref mi))
                    {
                        int maxW = mi.rcWork.Right - mi.rcWork.Left;
                        int maxH = mi.rcWork.Bottom - mi.rcWork.Top;
                        if (maxW > 200 && newW > maxW) newW = maxW;
                        if (maxH > 200 && newH > maxH) newH = maxH;
                        if (newX + newW > mi.rcWork.Right) newX = Math.Max(mi.rcWork.Left, mi.rcWork.Right - newW);
                        if (newY + newH > mi.rcWork.Bottom) newY = Math.Max(mi.rcWork.Top, mi.rcWork.Bottom - newH);
                        if (newX < mi.rcWork.Left) newX = mi.rcWork.Left;
                        if (newY < mi.rcWork.Top) newY = mi.rcWork.Top;
                    }
                }

                bool moved = (newX != wr.Left || newY != wr.Top);
                if (!moved && Math.Abs(newW - winW) <= 2 && Math.Abs(newH - winH) <= 2) return true;
                uint flags = SWP_NOZORDER | SWP_NOACTIVATE | (moved ? 0u : SWP_NOMOVE);
                return SetWindowPos(hWnd, IntPtr.Zero, newX, newY, newW, newH, flags);
            }
            catch { return false; }
        }

        public static bool EnableVt()
        {
            try
            {
                IntPtr hOut = GetStdHandle(STD_OUTPUT_HANDLE);
                uint mode = 0;
                if (!GetConsoleMode(hOut, out mode)) return false;
                if ((mode & ENABLE_VIRTUAL_TERMINAL_PROCESSING) != 0) return true;
                return SetConsoleMode(hOut, mode | ENABLE_VIRTUAL_TERMINAL_PROCESSING);
            }
            catch { return false; }
        }

        public static bool HasRoundedGlyphSupport()
        {
            try
            {
                if (IsWindowsTerminalHost()) return true;
                IntPtr hOut = GetStdHandle(STD_OUTPUT_HANDLE);
                CONSOLE_FONT_INFOEX info = new CONSOLE_FONT_INFOEX();
                info.cbSize = (uint)Marshal.SizeOf(typeof(CONSOLE_FONT_INFOEX));
                if (!GetCurrentConsoleFontEx(hOut, false, ref info)) return false;
                string face = (info.FaceName ?? string.Empty).Trim();
                // Raster "Terminal" font lacks rounded box-drawing glyphs on Win10 conhost.
                if (string.IsNullOrEmpty(face) || string.Equals(face, "Terminal", StringComparison.OrdinalIgnoreCase)) return false;
                return true;
            }
            catch { return false; }
        }
    }
}
'@
    try {
        if (-not ('Nip2Script.TermHelper' -as [type])) {
            $null = Add-Type -TypeDefinition $cs -Language CSharp -ErrorAction Stop
        }
        $script:UseVt = [Nip2Script.TermHelper]::EnableVt()
        $script:UseUnicode = [Nip2Script.TermHelper]::HasRoundedGlyphSupport()
        if ($script:UseUnicode) {
            [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
        }
        if ($ResizeWindow) {
            Resize-ConsoleWindow
        }
    } catch {
        $script:UseVt = $false
        $script:UseUnicode = $false
    }
}

function Wait-ConsoleSizeChange {
    param([int]$PrevW, [int]$PrevH, [int]$TimeoutMs = 350)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
        try {
            $w = [int]$Host.UI.RawUI.WindowSize.Width
            $h = [int]$Host.UI.RawUI.WindowSize.Height
            if ($w -ne $PrevW -or $h -ne $PrevH) { return }
        } catch { return }
        Start-Sleep -Milliseconds 20
    }
}

function Resize-ConsoleWindow {
    if ([Console]::IsOutputRedirected) { return }
    if (-not ('Nip2Script.TermHelper' -as [type])) { return }
    try {
        $rawUi = $Host.UI.RawUI
        $targetW = 120
        $targetH = 42
        if ([Nip2Script.TermHelper]::IsWindowsTerminalHost()) {
            $wtHwnd = [IntPtr]::Zero
            for ($try = 0; $try -lt 30; $try++) {
                $cand = [Nip2Script.TermHelper]::GetWindowsTerminalWindow()
                if ($cand -ne [IntPtr]::Zero -and [Nip2Script.TermHelper]::IsWindowReady($cand)) {
                    $wtHwnd = $cand
                    break
                }
                Start-Sleep -Milliseconds 40
            }
            if ($wtHwnd -ne [IntPtr]::Zero -and -not [Nip2Script.TermHelper]::IsWindowMaximized($wtHwnd)) {
                $curW = [int]$rawUi.WindowSize.Width
                $curH = [int]$rawUi.WindowSize.Height
                if ($curW -ne $targetW -or $curH -ne $targetH) {
                    if ([Nip2Script.TermHelper]::ResizeWtWindow($wtHwnd, $curW, $curH, $targetW, $targetH, $false)) {
                        Wait-ConsoleSizeChange -PrevW $curW -PrevH $curH -TimeoutMs 350
                    }
                    $newW = [int]$rawUi.WindowSize.Width
                    $newH = [int]$rawUi.WindowSize.Height
                    if (($newW -ne $targetW -or $newH -ne $targetH) -and ($newW -ne $curW -or $newH -ne $curH)) {
                        if ([Nip2Script.TermHelper]::ResizeWtWindow($wtHwnd, $newW, $newH, $targetW, $targetH, $true)) {
                            Wait-ConsoleSizeChange -PrevW $newW -PrevH $newH -TimeoutMs 250
                        }
                    }
                }
            }
        } else {
            $cw = [Nip2Script.TermHelper]::GetHostWindow()
            if ([Nip2Script.TermHelper]::IsWindowMaximized($cw)) { return }
            $curW = [int]$rawUi.WindowSize.Width
            $curH = [int]$rawUi.WindowSize.Height
            $maxW = [int]$rawUi.MaxPhysicalWindowSize.Width
            $maxH = [int]$rawUi.MaxPhysicalWindowSize.Height
            $wantW = [Math]::Min($maxW, $targetW)
            $wantH = [Math]::Min($maxH, $targetH)
            if ($wantW -ge 50 -and $wantH -ge 20 -and ($wantW -ne $curW -or $wantH -ne $curH)) {
                $pos = $rawUi.WindowPosition
                if ($pos.X -ne 0) {
                    $rawUi.WindowPosition = New-Object System.Management.Automation.Host.Coordinates (0, $pos.Y)
                    $pos = $rawUi.WindowPosition
                }
                $needBufH = [Math]::Max($wantH, $pos.Y + $wantH)
                $buf = $rawUi.BufferSize
                if ($buf.Width -lt $wantW -or $buf.Height -lt $needBufH) {
                    if ($buf.Width -lt $wantW) { $buf.Width = $wantW }
                    if ($buf.Height -lt $needBufH) { $buf.Height = $needBufH }
                    $rawUi.BufferSize = $buf
                }
                $rawUi.WindowSize = New-Object System.Management.Automation.Host.Size ($wantW, $wantH)
                $buf = $rawUi.BufferSize
                if ($buf.Width -gt $wantW) {
                    $buf.Width = $wantW
                    $rawUi.BufferSize = $buf
                }
                [Nip2Script.TermHelper]::ClampWindowToWorkArea($cw)
            }
        }
    } catch {}
}

function Get-BoxChars {
    if ($script:UseUnicode) {
        return @{
            TL = [string][char]0x256D
            TR = [string][char]0x256E
            BL = [string][char]0x2570
            BR = [string][char]0x256F
            H  = [string][char]0x2500
            V  = [string][char]0x2502
            LM = [string][char]0x251C
            RM = [string][char]0x2524
        }
    }
    return @{ TL = '+'; TR = '+'; BL = '+'; BR = '+'; H = '-'; V = '|'; LM = '+'; RM = '+' }
}

function Get-ConsoleWidth {
    try {
        $w = [int]$Host.UI.RawUI.WindowSize.Width
        if ($w -ge 50) { return $w }
    } catch {}
    return 80
}

function Get-ConsoleHeight {
    try {
        $h = [int]$Host.UI.RawUI.WindowSize.Height
        if ($h -ge 20) { return $h }
    } catch {}
    return 30
}

function Get-TopPad {
    param([int]$ContentHeight)
    $diff = (Get-ConsoleHeight) - $ContentHeight
    if ($diff -le 0) { return 0 }
    return [int][Math]::Floor($diff / 2)
}

function Get-CenterPad {
    param([int]$ContentWidth)
    $diff = (Get-ConsoleWidth) - $ContentWidth
    if ($diff -le 0) { return '' }
    return (' ' * [int][Math]::Floor($diff / 2))
}

function Format-Ansi {
    param([string]$Text, [string]$Style = 'Text')
    if (-not $script:UseVt) { return $Text }
    $e = $script:Esc
    switch ($Style) {
        'NvGreen' { return "$e[38;2;118;185;0m$Text$e[0m" }
        'Badge'   { return "$e[48;2;24;38;6m$e[38;2;118;185;0m$Text$e[0m" }
        'Border'  { return "$e[38;2;74;74;82m$Text$e[0m" }
        'Rule'    { return "$e[38;2;50;50;56m$Text$e[0m" }
        'Title'   { return "$e[1m$e[38;2;242;242;245m$Text$e[0m" }
        'White'   { return "$e[38;2;232;232;236m$Text$e[0m" }
        'Sub'     { return "$e[38;2;122;122;132m$Text$e[0m" }
        'Dim'     { return "$e[38;2;92;92;100m$Text$e[0m" }
        'Ok'      { return "$e[38;2;118;185;0m$Text$e[0m" }
        'Warn'    { return "$e[38;2;212;160;72m$Text$e[0m" }
        'Err'     { return "$e[38;2;218;96;96m$Text$e[0m" }
        default   { return $Text }
    }
}

function Write-StyledLine {
    param([string]$RawText, [string]$AnsiText = '', [string]$FallbackColor = 'Gray', [int]$BlockWidth = 0)
    $w = if ($BlockWidth -gt 0) { $BlockWidth } else { $RawText.Length }
    $pad = Get-CenterPad -ContentWidth $w
    if ($script:UseVt -and $AnsiText) {
        [Console]::WriteLine($pad + $AnsiText)
    } else {
        Write-Host ($pad + $RawText) -ForegroundColor $FallbackColor
    }
}

function Write-CardRow {
    param([string]$PlainInside, [string]$AnsiInside = '', [string]$FallbackColor = 'Gray')
    $b = Get-BoxChars
    $iw = $script:CardInner
    $fillLen = [Math]::Max(0, $iw - $PlainInside.Length)
    $fill = ' ' * $fillLen
    $outerW = $iw + 2
    $pad = Get-CenterPad -ContentWidth $outerW
    if ($script:UseVt) {
        $bv = Format-Ansi $b.V 'Border'
        $body = if ($AnsiInside) { $AnsiInside + $fill } else { (Format-Ansi $PlainInside $FallbackColor) + $fill }
        [Console]::WriteLine($pad + $bv + $body + $bv)
    } else {
        Write-Host ($pad + $b.V + $PlainInside + $fill + $b.V) -ForegroundColor $FallbackColor
    }
}

function Show-HeaderAndCard {
    param([string]$Mode = 'main', [string]$FileName = '', [string]$Subtitle = '')
    Clear-Host
    $contentH = switch ($Mode) {
        'main' { 28 }
        default { 24 }
    }
    $topPad = Get-TopPad -ContentHeight $contentH
    for ($p = 0; $p -lt $topPad; $p++) { Write-Host '' }
    foreach ($line in $script:Banner) {
        Write-StyledLine -RawText $line -AnsiText (Format-Ansi $line 'NvGreen') -FallbackColor 'Green' -BlockWidth 54
    }
    Write-StyledLine -RawText 'By Alessio Beltramino (@Aledect)' -AnsiText (Format-Ansi 'By Alessio Beltramino (@Aledect)' 'Sub') -FallbackColor 'DarkGray'
    Write-Host ''

    $b = Get-BoxChars
    $iw = $script:CardInner
    $outerW = $iw + 2
    $topRaw = $b.TL + ($b.H * $iw) + $b.TR
    $midRaw = $b.LM + ($b.H * $iw) + $b.RM
    $botRaw = $b.BL + ($b.H * $iw) + $b.BR

    Write-StyledLine -RawText $topRaw -AnsiText (Format-Ansi $topRaw 'Border') -FallbackColor 'DarkGray' -BlockWidth $outerW

    $badgeRaw = " $($script:Version) "
    $hdrSub = if ($Subtitle) { $Subtitle } else { 'NVIDIA .nip to .cmd / .ps1' }
    $hdrLeftPlain = "   nip2script  $badgeRaw    $hdrSub"
    $hdrLeftAnsi = (Format-Ansi '   nip2script  ' 'Title') + (Format-Ansi $badgeRaw 'Badge') + (Format-Ansi "    $hdrSub" 'Sub')
    Write-CardRow -PlainInside $hdrLeftPlain -AnsiInside $hdrLeftAnsi -FallbackColor 'White'

    Write-StyledLine -RawText $midRaw -AnsiText (Format-Ansi $midRaw 'Border') -FallbackColor 'DarkGray' -BlockWidth $outerW

    if ($Mode -eq 'main') {
        Write-CardRow -PlainInside ''
        $items = @(
            @{ Key = '[1]'; Title = 'Generate .cmd from .nip'; Desc = 'Standalone batch script' }
            @{ Key = '[2]'; Title = 'Generate .ps1 from .nip'; Desc = 'Standalone PowerShell script with -DryRun' }
            @{ Key = '[3]'; Title = 'Generate reset .ps1';     Desc = 'Restores Base Profile to NVIDIA defaults' }
        )
        foreach ($it in $items) {
            $p1 = "   $($it.Key)  $($it.Title)"
            $a1 = '   ' + (Format-Ansi $it.Key 'NvGreen') + '  ' + (Format-Ansi $it.Title 'White')
            Write-CardRow -PlainInside $p1 -AnsiInside $a1 -FallbackColor 'White'
            $p2 = "        $($it.Desc)"
            $a2 = Format-Ansi $p2 'Sub'
            Write-CardRow -PlainInside $p2 -AnsiInside $a2 -FallbackColor 'DarkGray'
            Write-CardRow -PlainInside ''
        }
        $innerRule = '   ' + ($b.H * ($iw - 6))
        Write-CardRow -PlainInside $innerRule -AnsiInside (Format-Ansi $innerRule 'Rule') -FallbackColor 'DarkGray'
        Write-CardRow -PlainInside ''
        $qPlain = '   [0]  Exit'
        $qAnsi = '   ' + (Format-Ansi '[0]' 'Dim') + '  ' + (Format-Ansi 'Exit' 'Sub')
        Write-CardRow -PlainInside $qPlain -AnsiInside $qAnsi -FallbackColor 'DarkGray'
        Write-CardRow -PlainInside ''
        Write-StyledLine -RawText $botRaw -AnsiText (Format-Ansi $botRaw 'Border') -FallbackColor 'DarkGray' -BlockWidth $outerW
        Write-Host ''
    } else {
        Write-CardRow -PlainInside ''
        if ($FileName) {
            $fLabel = if ($FileName.Length -gt ($iw - 12)) { $FileName.Substring(0, $iw - 15) + '...' } else { $FileName }
            $fp = "   Loaded: $fLabel"
            $fa = '   ' + (Format-Ansi 'Loaded: ' 'Sub') + (Format-Ansi $fLabel 'Ok')
            Write-CardRow -PlainInside $fp -AnsiInside $fa -FallbackColor 'Green'
        } else {
            $tp = '   Target: Base Profile (NVIDIA defaults)'
            $ta = '   ' + (Format-Ansi 'Target: ' 'Sub') + (Format-Ansi 'Base Profile (NVIDIA defaults)' 'White')
            Write-CardRow -PlainInside $tp -AnsiInside $ta -FallbackColor 'White'
        }
        Write-CardRow -PlainInside ''
        Write-StyledLine -RawText $botRaw -AnsiText (Format-Ansi $botRaw 'Border') -FallbackColor 'DarkGray' -BlockWidth $outerW
        Write-Host ''
    }
}

function Read-CenteredPrompt {
    param([string]$Label)
    $pad = Get-CenterPad -ContentWidth ($script:CardInner + 2)
    Write-Host -NoNewline ($pad + '  ' + (Format-Ansi $Label 'Sub'))
    $ans = Read-Host
    if ($null -eq $ans) { return '' }
    return $ans.Trim()
}

function Write-CenterStatus {
    param([string]$Text, [string]$Style = 'Ok')
    $fb = switch ($Style) {
        'Ok'   { 'Green' }
        'Warn' { 'Yellow' }
        'Err'  { 'Red' }
        default { 'DarkGray' }
    }
    Write-StyledLine -RawText $Text -AnsiText (Format-Ansi $Text $Style) -FallbackColor $fb
}

function Wait-KeyPress {
    if (-not [Console]::IsInputRedirected) {
        Write-Host ''
        $msg = 'Press any key to continue . . . '
        $pad = Get-CenterPad -ContentWidth $msg.Length
        try {
            while ([Console]::KeyAvailable) { $null = [Console]::ReadKey($true) }
            Write-Host -NoNewline ($pad + (Format-Ansi $msg 'Dim'))
            $null = [Console]::ReadKey($true)
            Write-Host ''
        } catch {
            [void](Read-Host ($pad + 'Press Enter to continue'))
        }
    }
}

function Show-Usage {
    Write-Host ''
    Write-Host "nip2script $($script:Version) - NVIDIA .nip to standalone .cmd / .ps1" -ForegroundColor White
    Write-Host 'Author: Alessio Beltramino (@aledect)' -ForegroundColor DarkGray
    Write-Host ''
    Write-Host 'Usage:'
    Write-Host '  nip2script.cmd                                         Interactive menu'
    Write-Host '  .\nip2script.ps1 -cmd   [-in a.nip] [-out a.cmd] [-nobackup] [-nofaillog]'
    Write-Host '  .\nip2script.ps1 -ps1   [-in a.nip] [-out a.ps1] [-nobackup] [-nofaillog]'
    Write-Host '  .\nip2script.ps1 -reset [-out reset_nvidia.ps1]  [-nobackup]'
    Write-Host '  .\nip2script.ps1 -help'
    Write-Host ''
    Write-Host 'Generated script flags:'
    Write-Host '  .cmd:      --dry-run  --clean  --backup  --no-backup  --fail-log  --no-fail-log  --silent  --no-pause'
    Write-Host '  .ps1:      -DryRun    -CleanBaseFirst  -NoBackup  -ShowFailLog  -Silent  -NoPause'
    Write-Host '  reset.ps1: -DryRun    -Profile <name>  -NoBackup  -Silent  -NoPause'
    Write-Host ''
    Write-Host 'Exit codes: 0=OK  1=Partial/BadArgs  2=No NVIDIA driver  3=Error  4=32-bit PS'
    Write-Host ''
}

function Initialize-FileDialog {
    if ('Nip2Script.SimplePicker' -as [type]) { return $true }
    # Pure Win32 COM IFileDialog (works identically on Windows PowerShell 5.1 and PowerShell 7+ without WinForms).
    $cs = @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;

namespace Nip2Script
{
    public static class SimplePicker
    {
        private static readonly Guid CLSID_FileOpenDialog = new Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7");
        private static readonly Guid CLSID_FileSaveDialog = new Guid("C0B4E2F3-BA21-4773-8DBA-335EC946EB8B");
        private static readonly Guid IID_IFileDialog = new Guid("42f85136-db7e-439c-85f1-e4075d135fc8");
        private static readonly Guid IID_IShellItem = new Guid("43826d1e-e718-42ee-bc55-a1e261c37bfe");

        private const uint CLSCTX_INPROC_SERVER = 1;
        private const uint SIGDN_FILESYSPATH = 0x80058000;
        private const uint FOS_OVERWRITEPROMPT = 0x00000002;
        private const uint FOS_NOCHANGEDIR = 0x00000008;
        private const uint FOS_FORCEFILESYSTEM = 0x00000040;
        private const uint FOS_PATHMUSTEXIST = 0x00000800;
        private const uint FOS_FILEMUSTEXIST = 0x00001000;
        private const int HRESULT_CANCELLED = unchecked((int)0x800704C7);

        private const uint WS_POPUP = 0x80000000;
        private const uint WS_EX_TOPMOST = 0x00000008;
        private const uint WS_EX_TOOLWINDOW = 0x00000080;
        private const uint WS_EX_LAYERED = 0x00080000;
        private const uint LWA_ALPHA = 0x00000002;
        private const int SW_SHOW = 5;

        public static string LastError { get; private set; }

        [StructLayout(LayoutKind.Sequential)]
        private struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct COMDLG_FILTERSPEC
        {
            [MarshalAs(UnmanagedType.LPWStr)] public string pszName;
            [MarshalAs(UnmanagedType.LPWStr)] public string pszSpec;
        }

        [ComImport]
        [Guid("43826d1e-e718-42ee-bc55-a1e261c37bfe")]
        [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IShellItem
        {
            void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
            void GetParent(out IShellItem ppsi);
            void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
            void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
            void Compare(IShellItem psi, uint hint, out int piOrder);
        }

        [ComImport]
        [Guid("42f85136-db7e-439c-85f1-e4075d135fc8")]
        [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IFileDialog
        {
            [PreserveSig] int Show(IntPtr parent);
            void SetFileTypes(uint cFileTypes, [In, MarshalAs(UnmanagedType.LPArray, SizeParamIndex = 0)] COMDLG_FILTERSPEC[] rgFilterSpec);
            void SetFileTypeIndex(uint iFileType);
            void GetFileTypeIndex(out uint piFileType);
            void Advise(IntPtr pfde, out uint pdwCookie);
            void Unadvise(uint dwCookie);
            void SetOptions(uint fos);
            void GetOptions(out uint pfos);
            void SetDefaultFolder(IShellItem psi);
            void SetFolder(IShellItem psi);
            void GetFolder(out IShellItem ppsi);
            void GetCurrentSelection(out IShellItem ppsi);
            void SetFileName([In, MarshalAs(UnmanagedType.LPWStr)] string pszName);
            void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
            void SetTitle([In, MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
            void SetOkButtonLabel([In, MarshalAs(UnmanagedType.LPWStr)] string pszText);
            void SetFileNameLabel([In, MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
            void GetResult(out IShellItem ppsi);
            void AddPlace(IShellItem psi, int alignment);
            void SetDefaultExtension([In, MarshalAs(UnmanagedType.LPWStr)] string pszDefaultExtension);
            void Close(int hr);
            void SetClientGuid(ref Guid guid);
            void ClearClientData();
            void SetFilter(IntPtr pFilter);
        }

        [DllImport("ole32.dll")]
        private static extern int CoCreateInstance(
            ref Guid rclsid,
            IntPtr pUnkOuter,
            uint dwClsContext,
            ref Guid riid,
            [MarshalAs(UnmanagedType.IUnknown)] out object ppv);

        [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
        private static extern int SHCreateItemFromParsingName(
            string pszPath,
            IntPtr pbc,
            ref Guid riid,
            out IShellItem ppv);

        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr CreateWindowEx(
            uint dwExStyle, string lpClassName, string lpWindowName, uint dwStyle,
            int x, int y, int nWidth, int nHeight,
            IntPtr hWndParent, IntPtr hMenu, IntPtr hInstance, IntPtr lpParam);

        [DllImport("user32.dll")]
        private static extern bool SetLayeredWindowAttributes(IntPtr hwnd, uint crKey, byte bAlpha, uint dwFlags);

        [DllImport("user32.dll")]
        private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        private static extern bool DestroyWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool SetForegroundWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

        private static COMDLG_FILTERSPEC[] ParseFilters(string filter)
        {
            List<COMDLG_FILTERSPEC> list = new List<COMDLG_FILTERSPEC>();
            if (!string.IsNullOrEmpty(filter))
            {
                string[] parts = filter.Split('|');
                for (int i = 0; i + 1 < parts.Length; i += 2)
                {
                    if (!string.IsNullOrWhiteSpace(parts[i]) && !string.IsNullOrWhiteSpace(parts[i + 1]))
                    {
                        list.Add(new COMDLG_FILTERSPEC { pszName = parts[i].Trim(), pszSpec = parts[i + 1].Trim() });
                    }
                }
            }
            if (list.Count == 0)
            {
                list.Add(new COMDLG_FILTERSPEC { pszName = "All Files (*.*)", pszSpec = "*.*" });
            }
            return list.ToArray();
        }

        private static IntPtr CreateTopOwner(IntPtr hostHwnd)
        {
            try
            {
                int x = 0, y = 0;
                RECT r;
                if (hostHwnd != IntPtr.Zero && GetWindowRect(hostHwnd, out r) && (r.Right - r.Left) > 50 && (r.Bottom - r.Top) > 50)
                {
                    x = r.Left + ((r.Right - r.Left) / 2);
                    y = r.Top + ((r.Bottom - r.Top) / 2);
                }
                IntPtr h = CreateWindowEx(
                    WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED,
                    "STATIC",
                    string.Empty,
                    WS_POPUP,
                    x, y, 1, 1,
                    IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
                if (h != IntPtr.Zero)
                {
                    SetLayeredWindowAttributes(h, 0, 0, LWA_ALPHA);
                    ShowWindow(h, SW_SHOW);
                    SetForegroundWindow(h);
                }
                return h;
            }
            catch { return IntPtr.Zero; }
        }

        private static string RunDialog(bool isSave, string initialDir, string defaultFileName, string defaultExt, string filter, string title, IntPtr hostHwnd)
        {
            LastError = null;
            string result = string.Empty;
            string err = null;

            Thread t = new Thread(delegate()
            {
                IntPtr owner = IntPtr.Zero;
                IFileDialog dlg = null;
                try
                {
                    Guid clsid = isSave ? CLSID_FileSaveDialog : CLSID_FileOpenDialog;
                    Guid iid = IID_IFileDialog;
                    object obj;
                    int hr = CoCreateInstance(ref clsid, IntPtr.Zero, CLSCTX_INPROC_SERVER, ref iid, out obj);
                    if (hr != 0 || obj == null)
                    {
                        err = "CoCreateInstance failed (0x" + hr.ToString("X8") + ")";
                        result = null;
                        return;
                    }
                    dlg = (IFileDialog)obj;

                    uint opts;
                    dlg.GetOptions(out opts);
                    opts |= FOS_FORCEFILESYSTEM | FOS_NOCHANGEDIR | FOS_PATHMUSTEXIST;
                    opts |= isSave ? FOS_OVERWRITEPROMPT : FOS_FILEMUSTEXIST;
                    dlg.SetOptions(opts);

                    if (!string.IsNullOrEmpty(title)) dlg.SetTitle(title);

                    COMDLG_FILTERSPEC[] specs = ParseFilters(filter);
                    dlg.SetFileTypes((uint)specs.Length, specs);
                    dlg.SetFileTypeIndex(1);

                    if (!string.IsNullOrEmpty(defaultExt)) dlg.SetDefaultExtension(defaultExt.TrimStart('.'));
                    if (!string.IsNullOrEmpty(defaultFileName)) dlg.SetFileName(defaultFileName);

                    if (!string.IsNullOrWhiteSpace(initialDir) && Directory.Exists(initialDir))
                    {
                        Guid siid = IID_IShellItem;
                        IShellItem folder;
                        if (SHCreateItemFromParsingName(initialDir, IntPtr.Zero, ref siid, out folder) == 0 && folder != null)
                        {
                            try { dlg.SetFolder(folder); }
                            finally { Marshal.ReleaseComObject(folder); }
                        }
                    }

                    owner = CreateTopOwner(hostHwnd);
                    int showHr = dlg.Show(owner);
                    if (showHr == 0)
                    {
                        IShellItem item = null;
                        try
                        {
                            dlg.GetResult(out item);
                            if (item != null)
                            {
                                string picked;
                                item.GetDisplayName(SIGDN_FILESYSPATH, out picked);
                                result = picked ?? string.Empty;
                            }
                        }
                        finally
                        {
                            if (item != null) Marshal.ReleaseComObject(item);
                        }
                    }
                    else if (showHr == HRESULT_CANCELLED)
                    {
                        result = string.Empty;
                    }
                    else
                    {
                        err = "Dialog failed (0x" + showHr.ToString("X8") + ")";
                        result = null;
                    }
                }
                catch (Exception ex)
                {
                    err = ex.Message;
                    result = null;
                }
                finally
                {
                    if (dlg != null) { try { Marshal.ReleaseComObject(dlg); } catch { } }
                    if (owner != IntPtr.Zero) { try { DestroyWindow(owner); } catch { } }
                    if (hostHwnd != IntPtr.Zero) { try { SetForegroundWindow(hostHwnd); } catch { } }
                }
            });

            t.SetApartmentState(ApartmentState.STA);
            t.Start();
            t.Join();
            LastError = err;
            return result;
        }

        public static string OpenNip(IntPtr hostHwnd)
        {
            string desk = Environment.GetFolderPath(Environment.SpecialFolder.Desktop);
            return RunDialog(
                false,
                desk,
                string.Empty,
                "nip",
                "NVIDIA Profile (*.nip)|*.nip|All Files (*.*)|*.*",
                "Select NVIDIA .nip file",
                hostHwnd);
        }

        public static string SaveFile(string defaultPath, string filter, string title, IntPtr hostHwnd)
        {
            string dir = Environment.GetFolderPath(Environment.SpecialFolder.Desktop);
            string fileName = string.Empty;
            string ext = string.Empty;
            if (!string.IsNullOrWhiteSpace(defaultPath))
            {
                string full = Path.GetFullPath(defaultPath);
                string d = Path.GetDirectoryName(full);
                if (!string.IsNullOrWhiteSpace(d) && Directory.Exists(d)) dir = d;
                fileName = Path.GetFileName(full);
                ext = Path.GetExtension(full);
            }
            return RunDialog(true, dir, fileName, ext, filter, title, hostHwnd);
        }
    }
}
'@
    try {
        $null = Add-Type -TypeDefinition $cs -Language CSharp -ErrorAction Stop
        return $true
    } catch {
        return $false
    }
}

function Get-HostWindowHandle {
    if ('Nip2Script.TermHelper' -as [type]) {
        return [Nip2Script.TermHelper]::GetHostWindow()
    }
    return [IntPtr]::Zero
}

function ConvertFrom-UserPath {
    param([string]$Raw)
    if ($null -eq $Raw) { return '' }
    return $Raw.Trim().Trim('"').Trim("'")
}

function Get-DefaultOut {
    param([string]$InPath, [string]$Ext)
    $full = Resolve-UserPath $InPath
    return (Join-Path ([System.IO.Path]::GetDirectoryName($full)) ([System.IO.Path]::GetFileNameWithoutExtension($full) + $Ext))
}

function Clear-ConsoleFromRow {
    param([int]$StartRow)
    if ([Console]::IsOutputRedirected) { return }
    try {
        $bufH = [Console]::BufferHeight
        if ($StartRow -lt 0 -or $StartRow -ge $bufH) { return }
        [Console]::SetCursorPosition(0, $StartRow)
        if ($script:UseVt) {
            [Console]::Write("$($script:Esc)[J")
        } else {
            $w = [Math]::Max(1, [Console]::WindowWidth - 1)
            $blank = ' ' * $w
            $endRow = [Math]::Min($bufH - 1, [Console]::WindowTop + [Console]::WindowHeight - 1)
            for ($r = $StartRow; $r -le $endRow; $r++) {
                [Console]::SetCursorPosition(0, $r)
                [Console]::Write($blank)
            }
            [Console]::SetCursorPosition(0, $StartRow)
        }
    } catch {}
}

function Read-YesNoOption {
    param([string]$Question)
    $label = $Question + ' [Y/n]: '
    $pad = Get-CenterPad -ContentWidth ($script:CardInner + 2)
    $canReposition = (-not [Console]::IsOutputRedirected -and -not [Console]::IsInputRedirected)
    $promptTop = -1
    if ($canReposition) {
        try { $promptTop = [Console]::CursorTop } catch { $canReposition = $false }
    }
    $invalid = $false
    while ($true) {
        if ($canReposition) {
            Clear-ConsoleFromRow -StartRow $promptTop
            if ($script:UseVt) {
                [Console]::Write($pad + '  ' + (Format-Ansi $label 'Sub'))
            } else {
                Write-Host -NoNewline ($pad + '  ' + $label) -ForegroundColor DarkGray
            }
            $inputLeft = [Console]::CursorLeft
            $inputTop = [Console]::CursorTop
            if ($invalid) {
                $warnText = 'Invalid choice. Enter Y (yes) or N (no).'
                [Console]::WriteLine('')
                if ($script:UseVt) {
                    [Console]::Write($pad + '  ' + (Format-Ansi $warnText 'Warn'))
                } else {
                    Write-Host -NoNewline ($pad + '  ' + $warnText) -ForegroundColor Yellow
                }
                [Console]::SetCursorPosition($inputLeft, $inputTop)
            }
            $rawAns = Read-Host
            $ans = if ($null -eq $rawAns) { '' } else { $rawAns.Trim().ToLowerInvariant() }
        } else {
            $ans = (Read-CenteredPrompt $label).ToLowerInvariant()
        }

        $result = $null
        if ($ans -eq '' -or $ans -eq 'y' -or $ans -eq 'yes' -or $ans -eq 's' -or $ans -eq 'si') { $result = $true }
        elseif ($ans -eq 'n' -or $ans -eq 'no') { $result = $false }

        if ($null -ne $result) {
            if ($canReposition) {
                Clear-ConsoleFromRow -StartRow $promptTop
                $valText = if ($result) { 'Yes' } else { 'No' }
                $valStyle = if ($result) { 'Ok' } else { 'White' }
                $valFb = if ($result) { 'Green' } else { 'White' }
                if ($script:UseVt) {
                    [Console]::WriteLine($pad + '  ' + (Format-Ansi $label 'Sub') + (Format-Ansi $valText $valStyle))
                } else {
                    Write-Host -NoNewline ($pad + '  ' + $label) -ForegroundColor DarkGray
                    Write-Host $valText -ForegroundColor $valFb
                }
            }
            return $result
        }

        $invalid = $true
        if (-not $canReposition) {
            Write-CenterStatus 'Invalid choice. Enter Y (yes) or N (no).' 'Warn'
        }
    }
}

function Invoke-BuildInteractive {
    param([string]$Format)
    $inPath = ''
    $usedDialog = $false
    if (-not [Console]::IsInputRedirected -and (Initialize-FileDialog)) {
        $pickedIn = [Nip2Script.SimplePicker]::OpenNip((Get-HostWindowHandle))
        if ($null -ne $pickedIn) {
            $usedDialog = $true
            $inPath = $pickedIn
        }
    }
    if (-not $usedDialog -and -not [Console]::IsInputRedirected) {
        $inPath = ConvertFrom-UserPath (Read-CenteredPrompt 'Path to .nip file (blank to cancel): ')
    }
    if ([string]::IsNullOrWhiteSpace($inPath)) {
        Write-CenterStatus 'Cancelled.' 'Dim'
        return 0
    }

    try {
        $parsed = Read-NipFile -Path $inPath
    } catch {
        Write-CenterStatus ("[ERROR] " + $_.Exception.Message) 'Err'
        return 3
    }

    $fileOnly = [System.IO.Path]::GetFileName($parsed.SourcePath)
    $fmtSub = if ($Format -eq 'ps1') { 'Generate standalone .ps1' } else { 'Generate standalone .cmd' }
    Show-HeaderAndCard -Mode 'options' -FileName $fileOnly -Subtitle $fmtSub
    Write-CenteredOptionTitle 'Options inside the generated script:'
    Write-Host ''
    $createBackup = Read-YesNoOption '1. Make the script save a DRS backup when run?'
    $showFailLog = Read-YesNoOption '2. Make the script log failed/skipped settings?'

    $ext = if ($Format -eq 'ps1') { '.ps1' } else { '.cmd' }
    $defOut = Get-DefaultOut -InPath $parsed.SourcePath -Ext $ext
    $outPath = $defOut
    if (-not [Console]::IsInputRedirected) {
        $usedSaveDialog = $false
        if (Initialize-FileDialog) {
            $filter = if ($Format -eq 'ps1') { 'PowerShell Script (*.ps1)|*.ps1|All Files (*.*)|*.*' } else { 'Command Script (*.cmd)|*.cmd|All Files (*.*)|*.*' }
            $picked = [Nip2Script.SimplePicker]::SaveFile($defOut, $filter, "Save generated $ext script", (Get-HostWindowHandle))
            if ($null -ne $picked) {
                $usedSaveDialog = $true
                if ([string]::IsNullOrWhiteSpace($picked)) {
                    Write-CenterStatus 'Cancelled.' 'Dim'
                    return 0
                }
                $outPath = $picked
            }
        }
        if (-not $usedSaveDialog) {
            $manual = ConvertFrom-UserPath (Read-CenteredPrompt "Save path (Enter for default): ")
            if (-not [string]::IsNullOrWhiteSpace($manual)) { $outPath = $manual }
        }
    }

    try {
        $res = New-NipApplyScript -ParsedNip $parsed -CsSource $script:NvDrsCsSource -Format $Format -OutputPath $outPath -CreateBackup $createBackup -ShowFailLog $showFailLog
        $bakTag = if ($createBackup) { 'Backup: Yes' } else { 'Backup: No' }
        $logTag = if ($showFailLog) { 'Fail log: Yes' } else { 'Fail log: No' }
        Write-Host ''
        Write-CenterStatus ("[OK] Saved: {0}" -f $res.OutputPath) 'Ok'
        Write-CenterStatus ("{0:N0} bytes  |  {1}  |  {2}" -f $res.Bytes, $bakTag, $logTag) 'Sub'
        return 0
    } catch {
        Write-CenterStatus ("[ERROR] " + $_.Exception.Message) 'Err'
        return 3
    }
}

function Write-CenteredOptionTitle {
    param([string]$Text)
    $pad = Get-CenterPad -ContentWidth ($script:CardInner + 2)
    $line = $pad + '  ' + $Text
    if ($script:UseVt) {
        [Console]::WriteLine($pad + '  ' + (Format-Ansi $Text 'White'))
    } else {
        Write-Host $line -ForegroundColor White
    }
}

function Invoke-ResetInteractive {
    Show-HeaderAndCard -Mode 'options' -Subtitle 'Generate standalone reset .ps1'
    Write-CenteredOptionTitle 'Options inside the generated reset script:'
    Write-Host ''
    $createBackup = Read-YesNoOption '1. Make the script save a DRS backup before reset?'
    $baseDir = [Environment]::GetFolderPath('Desktop')
    if ([string]::IsNullOrWhiteSpace($baseDir)) { $baseDir = $PWD.Path }
    $defOut = Join-Path $baseDir 'reset_nvidia.ps1'
    $outPath = $defOut
    if (-not [Console]::IsInputRedirected) {
        $usedSaveDialog = $false
        if (Initialize-FileDialog) {
            $picked = [Nip2Script.SimplePicker]::SaveFile($defOut, 'PowerShell Script (*.ps1)|*.ps1|All Files (*.*)|*.*', 'Save reset script', (Get-HostWindowHandle))
            if ($null -ne $picked) {
                $usedSaveDialog = $true
                if ([string]::IsNullOrWhiteSpace($picked)) {
                    Write-CenterStatus 'Cancelled.' 'Dim'
                    return 0
                }
                $outPath = $picked
            }
        }
        if (-not $usedSaveDialog) {
            $manual = ConvertFrom-UserPath (Read-CenteredPrompt "Save path (Enter for default): ")
            if (-not [string]::IsNullOrWhiteSpace($manual)) { $outPath = $manual }
        }
    }
    try {
        $res = New-NipResetScript -CsSource $script:NvDrsCsSource -OutputPath $outPath -CreateBackup $createBackup
        $bakTag = if ($createBackup) { 'Backup: Yes' } else { 'Backup: No' }
        Write-Host ''
        Write-CenterStatus ("[OK] Saved: {0}" -f $res.OutputPath) 'Ok'
        Write-CenterStatus ("{0:N0} bytes  |  {1}" -f $res.Bytes, $bakTag) 'Sub'
        return 0
    } catch {
        Write-CenterStatus ("[ERROR] " + $_.Exception.Message) 'Err'
        return 3
    }
}

function Start-Menu {
    while ($true) {
        Show-HeaderAndCard -Mode 'main'
        $c = Read-CenteredPrompt 'Select [0-3]: '
        Write-Host ''
        switch ($c) {
            '1' { [void](Invoke-BuildInteractive -Format 'cmd'); Wait-KeyPress }
            '2' { [void](Invoke-BuildInteractive -Format 'ps1'); Wait-KeyPress }
            '3' { [void](Invoke-ResetInteractive); Wait-KeyPress }
            '0' { Clear-Host; return }
            default {
                Write-CenterStatus 'Enter 1, 2, 3, or 0.' 'Warn'
                Wait-KeyPress
            }
        }
    }
}

$raw = @($args)
if ($raw.Count -eq 0) {
    if ([Console]::IsInputRedirected) {
        Show-Usage
        exit 1
    }
    Initialize-ConsoleStyle -ResizeWindow
    Start-Menu
    exit 0
}

Initialize-ConsoleStyle

$mode = $raw[0].Trim().ToLowerInvariant()
$inFile = ''
$outFile = ''
$createBackup = $true
$showFailLog = $true
$i = 1
while ($i -lt $raw.Count) {
    $k = $raw[$i].Trim().ToLowerInvariant()
    switch -Regex ($k) {
        '^(-in|--in|-input|--input|-i)$' {
            if ($i + 1 -ge $raw.Count) { Write-Host '[ERROR] Missing value for -in.' -ForegroundColor Red; exit 1 }
            $inFile = ConvertFrom-UserPath $raw[++$i]
        }
        '^(-out|--out|-output|--output|-o)$' {
            if ($i + 1 -ge $raw.Count) { Write-Host '[ERROR] Missing value for -out.' -ForegroundColor Red; exit 1 }
            $outFile = ConvertFrom-UserPath $raw[++$i]
        }
        '^(-nobackup|--no-backup|-no-backup)$' {
            $createBackup = $false
        }
        '^(-nofaillog|--no-fail-log|-no-fail-log)$' {
            $showFailLog = $false
        }
        default {
            Write-Host "[ERROR] Unknown argument: '$($raw[$i])'." -ForegroundColor Red
            Show-Usage
            exit 1
        }
    }
    $i++
}

switch -Regex ($mode) {
    '^(-help|--help|-h|/\?|help)$' {
        Show-Usage
        exit 0
    }
    '^(-cmd|--cmd|cmd)$' {
        if ([string]::IsNullOrWhiteSpace($inFile)) {
            Resize-ConsoleWindow
            $rc = Invoke-BuildInteractive -Format 'cmd'
            exit $rc
        }
        try {
            $p = Read-NipFile -Path $inFile
            $dest = if ($outFile) { Resolve-UserPath $outFile } else { Get-DefaultOut -InPath $p.SourcePath -Ext '.cmd' }
            $res = New-NipApplyScript -ParsedNip $p -CsSource $script:NvDrsCsSource -Format 'cmd' -OutputPath $dest -CreateBackup $createBackup -ShowFailLog $showFailLog
            Write-Host ("[OK] Saved: {0} ({1:N0} bytes, backup={2}, faillog={3})" -f $res.OutputPath, $res.Bytes, $createBackup, $showFailLog) -ForegroundColor Green
            exit 0
        } catch {
            Write-Host ("[ERROR] {0}" -f $_.Exception.Message) -ForegroundColor Red
            exit 3
        }
    }
    '^(-ps1|--ps1|ps1)$' {
        if ([string]::IsNullOrWhiteSpace($inFile)) {
            Resize-ConsoleWindow
            $rc = Invoke-BuildInteractive -Format 'ps1'
            exit $rc
        }
        try {
            $p = Read-NipFile -Path $inFile
            $dest = if ($outFile) { Resolve-UserPath $outFile } else { Get-DefaultOut -InPath $p.SourcePath -Ext '.ps1' }
            $res = New-NipApplyScript -ParsedNip $p -CsSource $script:NvDrsCsSource -Format 'ps1' -OutputPath $dest -CreateBackup $createBackup -ShowFailLog $showFailLog
            Write-Host ("[OK] Saved: {0} ({1:N0} bytes, backup={2}, faillog={3})" -f $res.OutputPath, $res.Bytes, $createBackup, $showFailLog) -ForegroundColor Green
            exit 0
        } catch {
            Write-Host ("[ERROR] {0}" -f $_.Exception.Message) -ForegroundColor Red
            exit 3
        }
    }
    '^(-reset|--reset|reset)$' {
        if ([string]::IsNullOrWhiteSpace($outFile)) {
            Resize-ConsoleWindow
            $rc = Invoke-ResetInteractive
            exit $rc
        }
        try {
            $res = New-NipResetScript -CsSource $script:NvDrsCsSource -OutputPath (Resolve-UserPath $outFile) -CreateBackup $createBackup
            Write-Host ("[OK] Saved: {0} ({1:N0} bytes, backup={2})" -f $res.OutputPath, $res.Bytes, $createBackup) -ForegroundColor Green
            exit 0
        } catch {
            Write-Host ("[ERROR] {0}" -f $_.Exception.Message) -ForegroundColor Red
            exit 3
        }
    }
    default {
        Write-Host "[ERROR] Unknown option '$($raw[0])'." -ForegroundColor Red
        Show-Usage
        exit 1
    }
}
