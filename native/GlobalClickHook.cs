using System;
using System.Collections.Concurrent;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;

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
        private const uint INFINITE = 0xFFFFFFFF;
        private const int ERROR_INVALID_PARAMETER = 87;

        private delegate IntPtr LowLevelHookProc(int nCode, IntPtr wParam, IntPtr lParam);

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

        private static int Main(string[] args)
        {
            int parentPid = 0;
            if (args.Length >= 1)
            {
                int.TryParse(args[0], out parentPid);
            }

            _mainThreadId = GetCurrentThreadId();

            // Force creation of this thread's message queue before starting watcher threads.
            MSG initMsg;
            PeekMessageW(out initMsg, IntPtr.Zero, 0, 0, PM_NOREMOVE);

            Console.CancelKeyPress += delegate(object sender, ConsoleCancelEventArgs e)
            {
                e.Cancel = true;
                RequestQuit();
            };

            if (parentPid > 0)
            {
                Thread watcher = new Thread(delegate() { WatchParent(parentPid); });
                watcher.IsBackground = true;
                watcher.Start();
            }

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
                _queue.CompleteAdding();
                return 1;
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
                Console.Out.WriteLine("READY");
                Console.Out.Flush();
            }
            catch (IOException)
            {
                Cleanup();
                return 0;
            }

            try
            {
                MSG msg;
                while (GetMessageW(out msg, IntPtr.Zero, 0, 0) > 0)
                {
                }
            }
            finally
            {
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
