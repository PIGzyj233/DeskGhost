using System;
using System.Collections.Concurrent;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;

namespace VrmDesktopPet
{
    internal static class GlobalClickHook
    {
        private const int WH_MOUSE_LL = 14;
        private const int WM_QUIT = 0x0012;
        private const int WM_LBUTTONDOWN = 0x0201;
        private const int WM_RBUTTONDOWN = 0x0204;
        private const int WM_MBUTTONDOWN = 0x0207;
        private const uint PM_NOREMOVE = 0x0000;
        private const uint SYNCHRONIZE = 0x00100000;
        private const uint INFINITE = 0xFFFFFFFF;
        private const int ERROR_INVALID_PARAMETER = 87;

        private delegate IntPtr LowLevelMouseProc(int nCode, IntPtr wParam, IntPtr lParam);

        // Keep delegate rooted in a static field for the lifetime of the hook.
        private static readonly LowLevelMouseProc _hookProc = HookCallback;
        private static readonly BlockingCollection<char> _queue =
            new BlockingCollection<char>(new ConcurrentQueue<char>(), 4096);

        private static IntPtr _hookId = IntPtr.Zero;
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
            LowLevelMouseProc lpfn,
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
            _hookId = SetWindowsHookExW(WH_MOUSE_LL, _hookProc, moduleHandle, 0);
            if (_hookId == IntPtr.Zero)
            {
                int err = Marshal.GetLastWin32Error();
                Console.Error.WriteLine("ERR:SetWindowsHookExW:" + err);
                Console.Error.Flush();
                _queue.CompleteAdding();
                return 1;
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

        private static IntPtr HookCallback(int nCode, IntPtr wParam, IntPtr lParam)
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

            return CallNextHookEx(_hookId, nCode, wParam, lParam);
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
            IntPtr id = Interlocked.Exchange(ref _hookId, IntPtr.Zero);
            if (id != IntPtr.Zero)
            {
                UnhookWindowsHookEx(id);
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
