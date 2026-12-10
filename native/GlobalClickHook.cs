using System;
using System.Collections.Concurrent;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using Microsoft.Win32;

namespace VrmDesktopPet
{
    internal static class GlobalClickHook
    {
        private const int WH_KEYBOARD_LL = 13;
        private const int WH_MOUSE_LL = 14;
        private const int WM_QUIT = 0x0012;
        private const int WM_KEYDOWN = 0x0100;
        private const int WM_KEYUP = 0x0101;
        private const int WM_SYSKEYDOWN = 0x0104;
        private const int WM_SYSKEYUP = 0x0105;
        private const int WM_LBUTTONDOWN = 0x0201;
        private const int WM_RBUTTONDOWN = 0x0204;
        private const int WM_MBUTTONDOWN = 0x0207;
        private const uint PM_NOREMOVE = 0x0000;
        private const uint SYNCHRONIZE = 0x00100000;
        private const uint PROCESS_DUP_HANDLE = 0x0040;
        private const uint DUPLICATE_SAME_ACCESS = 0x00000002;
        private const uint MOVEFILE_REPLACE_EXISTING = 0x00000001;
        private const uint MOVEFILE_WRITE_THROUGH = 0x00000008;
        private const int GWL_EXSTYLE = -20;
        private const int WS_EX_TOOLWINDOW = 0x00000080;
        private const int WS_EX_APPWINDOW = 0x00040000;
        private const int TrayStyleCheckMsec = 100;
        private const uint INFINITE = 0xFFFFFFFF;
        private const int ERROR_INVALID_PARAMETER = 87;
        private const string RunKeyPath = @"Software\Microsoft\Windows\CurrentVersion\Run";
        private const string RunValueName = "DeskGhost";

        private delegate IntPtr LowLevelHookProc(int nCode, IntPtr wParam, IntPtr lParam);

        [ComImport, Guid("56FDF342-FD6D-11d0-958A-006097C9A090")]
        [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface ITaskbarList
        {
            void HrInit();
            void AddTab(IntPtr hwnd);
            void DeleteTab(IntPtr hwnd);
        }

        // Keep delegates rooted in static fields for the lifetime of both hooks.
        private static readonly LowLevelHookProc _mouseHookProc = MouseHookCallback;
        private static readonly LowLevelHookProc _keyboardHookProc = KeyboardHookCallback;
        private static readonly ulong[] _keysDown = new ulong[4];
        private static readonly BlockingCollection<char> _queue =
            new BlockingCollection<char>(new ConcurrentQueue<char>(), 4096);

        private static IntPtr _mouseHookId = IntPtr.Zero;
        private static IntPtr _keyboardHookId = IntPtr.Zero;
        private static uint _mainThreadId;
        private static int _quitPosted;

        [StructLayout(LayoutKind.Sequential)]
        private struct POINT
        {
            public int x;
            public int y;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct MSG
        {
            public IntPtr hwnd;
            public uint message;
            public UIntPtr wParam;
            public IntPtr lParam;
            public uint time;
            public POINT pt;
        }

        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr SetWindowsHookExW(
            int idHook,
            LowLevelHookProc lpfn,
            IntPtr hMod,
            uint dwThreadId);

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool UnhookWindowsHookEx(IntPtr hhk);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern IntPtr CallNextHookEx(
            IntPtr hhk,
            int nCode,
            IntPtr wParam,
            IntPtr lParam);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetMessageW(
            out MSG lpMsg,
            IntPtr hWnd,
            uint wMsgFilterMin,
            uint wMsgFilterMax);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool PeekMessageW(
            out MSG lpMsg,
            IntPtr hWnd,
            uint wMsgFilterMin,
            uint wMsgFilterMax,
            uint wRemoveMsg);

        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool PostThreadMessageW(
            uint idThread,
            uint msg,
            UIntPtr wParam,
            IntPtr lParam);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr GetModuleHandleW(string lpModuleName);

        [DllImport("kernel32.dll")]
        private static extern uint GetCurrentThreadId();

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr OpenProcess(
            uint dwDesiredAccess,
            [MarshalAs(UnmanagedType.Bool)] bool bInheritHandle,
            int dwProcessId);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern uint WaitForSingleObject(IntPtr hHandle, uint dwMilliseconds);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool CloseHandle(IntPtr hObject);

        [DllImport("kernel32.dll")]
        private static extern IntPtr GetCurrentProcess();

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool DuplicateHandle(IntPtr sourceProcess, IntPtr source,
            IntPtr targetProcess, out IntPtr target, uint access, bool inherit, uint options);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool MoveFileExW(string source, string destination, uint flags);

        [DllImport("user32.dll")]
        private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint processId);

        [DllImport("user32.dll", EntryPoint = "GetWindowLongW")]
        private static extern int GetWindowStyle(IntPtr hwnd, int index);

        [DllImport("user32.dll", EntryPoint = "SetWindowLongW")]
        private static extern int SetWindowStyle(IntPtr hwnd, int index, int style);

        private static int Main(string[] args)
        {
            if (args.Length == 3 && args[0] == "--replace-state")
            {
                return MoveFileExW(args[1], args[2], MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)
                    ? 0 : Marshal.GetLastWin32Error();
            }
            if (args.Length == 1 && args[0] == "--get-autostart")
            {
                return PrintAutoStart();
            }
            if (args.Length == 2 && args[0] == "--set-autostart")
            {
                return SetAutoStart(args[1]);
            }
            if (args.Length == 1 && args[0] == "--clear-autostart")
            {
                return ClearAutoStart();
            }

            int parentPid;
            long hwnd;
            if (args.Length != 3 || !int.TryParse(args[0], out parentPid) || parentPid <= 0
                || !long.TryParse(args[2], out hwnd))
                return 1;

            bool created;
            using (var activation = new EventWaitHandle(false, EventResetMode.AutoReset,
                @"Global\DeskGhost." + args[1], out created))
            {
                if (!created)
                {
                    activation.Set();
                    Console.Out.WriteLine("DUPLICATE");
                    return 0;
                }

                if (!KeepInstanceEventInParent(activation, parentPid))
                    return 1;

                UseTrayWindowStyle(new IntPtr(hwnd), parentPid);
                Console.Out.WriteLine("OWNER");
                Console.Out.Flush();
                var registration = ThreadPool.RegisterWaitForSingleObject(activation,
                    delegate { NotifyShowRequested(); }, null, Timeout.Infinite, false);
                try
                {
                    return RunHooks(parentPid, new IntPtr(hwnd));
                }
                finally
                {
                    registration.Unregister(null);
                }
            }
        }

        private static int PrintAutoStart()
        {
            try
            {
                using (RegistryKey key = Registry.CurrentUser.OpenSubKey(RunKeyPath, false))
                {
                    string value = key == null ? null : key.GetValue(RunValueName) as string;
                    if (!string.IsNullOrEmpty(value) && value.Trim().Length > 0)
                    {
                        Console.Out.WriteLine("1");
                    }
                    return 0;
                }
            }
            catch (Exception)
            {
                return 1;
            }
        }

        private static int SetAutoStart(string command)
        {
            string trimmed = command == null ? string.Empty : command.Trim();
            if (trimmed.Length == 0)
            {
                return 1;
            }
            try
            {
                using (RegistryKey key = Registry.CurrentUser.CreateSubKey(RunKeyPath))
                {
                    if (key == null)
                    {
                        return 1;
                    }
                    key.SetValue(RunValueName, trimmed, RegistryValueKind.String);
                    return 0;
                }
            }
            catch (Exception)
            {
                return 1;
            }
        }

        private static int ClearAutoStart()
        {
            try
            {
                using (RegistryKey key = Registry.CurrentUser.OpenSubKey(RunKeyPath, true))
                {
                    if (key != null)
                    {
                        key.DeleteValue(RunValueName, false);
                    }
                    return 0;
                }
            }
            catch (Exception)
            {
                return 1;
            }
        }

        private static void UseTrayWindowStyle(IntPtr hwnd, int parentPid)
        {
            uint windowPid;
            if (hwnd == IntPtr.Zero || GetWindowThreadProcessId(hwnd, out windowPid) == 0
                || windowPid != (uint)parentPid)
                return;

            int oldStyle = GetWindowStyle(hwnd, GWL_EXSTYLE);
            int style = (oldStyle & ~WS_EX_APPWINDOW) | WS_EX_TOOLWINDOW;
            if (style == oldStyle)
                return;

            SetWindowStyle(hwnd, GWL_EXSTYLE, style);
            // Explorer may already have created a taskbar button for the old style.
            ITaskbarList taskbar = null;
            try
            {
                var shellType = Type.GetTypeFromCLSID(new Guid("56FDF344-FD6D-11d0-958A-006097C9A090"));
                taskbar = (ITaskbarList)Activator.CreateInstance(shellType);
                taskbar.HrInit();
                taskbar.DeleteTab(hwnd);
            }
            catch (COMException)
            {
                // The window style also prevents registration when Explorer is restarted.
            }
            catch (NotImplementedException)
            {
                // .NET projects COM E_NOTIMPL from ITaskbarList.HrInit() to NotImplementedException.
            }
            finally
            {
                if (taskbar != null)
                    Marshal.ReleaseComObject(taskbar);
            }
        }

        private static bool KeepInstanceEventInParent(EventWaitHandle activation, int parentPid)
        {
            // The Windows object must outlive the helper if it fails before Godot saves and exits.
            IntPtr parent = OpenProcess(PROCESS_DUP_HANDLE, false, parentPid);
            if (parent == IntPtr.Zero)
                return false;

            IntPtr parentEvent;
            bool copied = DuplicateHandle(GetCurrentProcess(), activation.SafeWaitHandle.DangerousGetHandle(),
                parent, out parentEvent, 0, false, DUPLICATE_SAME_ACCESS);
            CloseHandle(parent);
            return copied;
        }

        private static void NotifyShowRequested()
        {
            try
            {
                Console.Out.WriteLine("SHOW");
                Console.Out.Flush();
            }
            catch (IOException)
            {
                RequestQuit();
            }
        }

        private static int RunHooks(int parentPid, IntPtr trayWindow)
        {
            _mainThreadId = GetCurrentThreadId();

            // Force creation of this thread's message queue before starting watcher threads.
            MSG initMsg;
            PeekMessageW(out initMsg, IntPtr.Zero, 0, 0, PM_NOREMOVE);

            Console.CancelKeyPress += delegate(object sender, ConsoleCancelEventArgs e)
            {
                e.Cancel = true;
                RequestQuit();
            };

            Thread watcher = new Thread(delegate() { WatchParent(parentPid); });
            watcher.IsBackground = true;
            watcher.Start();

            Thread writer = new Thread(DrainQueueToStdout);
            writer.IsBackground = true;
            writer.Start();

            IntPtr moduleHandle = GetModuleHandleW(null);
            _mouseHookId = SetWindowsHookExW(WH_MOUSE_LL, _mouseHookProc, moduleHandle, 0);
            if (_mouseHookId == IntPtr.Zero)
            {
                int err = Marshal.GetLastWin32Error();
                Console.Error.WriteLine("ERR:SetWindowsHookExW:" + err);
                Console.Error.Flush();
                // Keep the activation service alive even if the mouse hook isn't available.
                Console.Out.WriteLine("HOOK_FAILED");
                Console.Out.Flush();
            }

            _keyboardHookId = SetWindowsHookExW(WH_KEYBOARD_LL, _keyboardHookProc, moduleHandle, 0);
            if (_keyboardHookId == IntPtr.Zero)
            {
                int kbErr = Marshal.GetLastWin32Error();
                Console.Error.WriteLine("WARN:WH_KEYBOARD_LL:" + kbErr);
                Console.Error.Flush();
            }

            try
            {
                if (_mouseHookId != IntPtr.Zero)
                    Console.Out.WriteLine("READY");
                Console.Out.Flush();
            }
            catch (IOException)
            {
                Cleanup();
                return 0;
            }

            // Minimize/restore can rewrite the styles. The check does no shell work unless that happens.
            Timer trayStyle = trayWindow == IntPtr.Zero ? null : new Timer(
                delegate { UseTrayWindowStyle(trayWindow, parentPid); }, null, TrayStyleCheckMsec, TrayStyleCheckMsec);
            try
            {
                MSG msg;
                while (GetMessageW(out msg, IntPtr.Zero, 0, 0) > 0)
                {
                }
            }
            finally
            {
                if (trayStyle != null)
                    trayStyle.Dispose();
                Cleanup();
            }

            return 0;
        }

        private static IntPtr MouseHookCallback(int nCode, IntPtr wParam, IntPtr lParam)
        {
            if (nCode >= 0)
            {
                int message = wParam.ToInt32();
                // Keep injected clicks counted so remote desktop clients (e.g. GameViewer) work.
                if (message == WM_LBUTTONDOWN)
                {
                    _queue.TryAdd('L');
                }
                else if (message == WM_RBUTTONDOWN)
                {
                    _queue.TryAdd('R');
                }
                else if (message == WM_MBUTTONDOWN)
                {
                    _queue.TryAdd('M');
                }
            }

            return CallNextHookEx(_mouseHookId, nCode, wParam, lParam);
        }

        private static IntPtr KeyboardHookCallback(int nCode, IntPtr wParam, IntPtr lParam)
        {
            if (nCode >= 0)
            {
                int message = wParam.ToInt32();
                // Emit only an anonymous 'K' beat on fresh keydown without forwarding keycodes.
                if (message == WM_KEYDOWN || message == WM_SYSKEYDOWN)
                {
                    uint vk = (uint)Marshal.ReadInt32(lParam);
                    if (vk < 256)
                    {
                        int word = (int)(vk >> 6);
                        ulong bit = 1UL << (int)(vk & 63);
                        if ((_keysDown[word] & bit) == 0UL)
                        {
                            _keysDown[word] |= bit;
                            _queue.TryAdd('K');
                        }
                    }
                    else
                    {
                        _queue.TryAdd('K');
                    }
                }
                else if (message == WM_KEYUP || message == WM_SYSKEYUP)
                {
                    uint vk = (uint)Marshal.ReadInt32(lParam);
                    if (vk < 256)
                    {
                        int word = (int)(vk >> 6);
                        ulong bit = 1UL << (int)(vk & 63);
                        _keysDown[word] &= ~bit;
                    }
                }
            }

            return CallNextHookEx(_keyboardHookId, nCode, wParam, lParam);
        }

        private static void DrainQueueToStdout()
        {
            try
            {
                foreach (char button in _queue.GetConsumingEnumerable())
                {
                    Console.Out.WriteLine(button);
                    Console.Out.Flush();
                }
            }
            catch (IOException)
            {
                RequestQuit();
            }
            catch (ObjectDisposedException)
            {
                RequestQuit();
            }
        }

        private static void WatchParent(int parentPid)
        {
            IntPtr handle = OpenProcess(SYNCHRONIZE, false, parentPid);
            if (handle == IntPtr.Zero)
            {
                if (Marshal.GetLastWin32Error() == ERROR_INVALID_PARAMETER)
                {
                    RequestQuit();
                }
                return;
            }

            try
            {
                WaitForSingleObject(handle, INFINITE);
            }
            finally
            {
                CloseHandle(handle);
                RequestQuit();
            }
        }

        private static void RequestQuit()
        {
            if (Interlocked.Exchange(ref _quitPosted, 1) == 0 && _mainThreadId != 0)
            {
                PostThreadMessageW(_mainThreadId, WM_QUIT, UIntPtr.Zero, IntPtr.Zero);
            }
        }

        private static void Cleanup()
        {
            IntPtr mouseId = Interlocked.Exchange(ref _mouseHookId, IntPtr.Zero);
            if (mouseId != IntPtr.Zero)
            {
                UnhookWindowsHookEx(mouseId);
            }

            IntPtr keyboardId = Interlocked.Exchange(ref _keyboardHookId, IntPtr.Zero);
            if (keyboardId != IntPtr.Zero)
            {
                UnhookWindowsHookEx(keyboardId);
            }

            try
            {
                _queue.CompleteAdding();
            }
            catch (ObjectDisposedException)
            {
            }
        }
    }
}
