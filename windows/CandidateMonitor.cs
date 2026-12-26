using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows.Automation;
using System.Windows.Forms;

// Only report the furthest stage reached since enabling the HUD. No content,
// window identifiers, locations or timestamps leave the process.
internal enum ImeStage { Disabled, NoDictionary, Waiting, InputHost, InputWindow, CandidatePanel, Word, Definition, ShownViaPointer, Shown, ShownAutomatic }

internal sealed class Candidate
{
    public string Word;
    public Rectangle Bounds, Panel, Caret;
    public int Owner;
    public bool Hovered;
    public bool PointerOnly;
    int priority;

    delegate bool WindowVisitor(IntPtr hwnd, IntPtr context);
    [DllImport("user32.dll")] static extern bool EnumWindows(WindowVisitor visitor, IntPtr context);
    [DllImport("user32.dll")] static extern bool EnumThreadWindows(int thread, WindowVisitor visitor, IntPtr context);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr parent, WindowVisitor visitor, IntPtr context);
    [StructLayout(LayoutKind.Sequential)]
    struct NativeRect { public int left, top, right, bottom; }
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hwnd, out NativeRect rect);
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Point point);
    [StructLayout(LayoutKind.Sequential)]
    struct GuiThreadInfo
    {
        public int size, flags;
        public IntPtr active, focus, capture, menu, move, caret;
        public int left, top, right, bottom;
    }
    [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint threadId, ref GuiThreadInfo info);
    [DllImport("user32.dll")] static extern bool ClientToScreen(IntPtr hwnd, ref Point point);
    [DllImport("oleacc.dll")] static extern int AccessibleObjectFromWindow(IntPtr hwnd, uint objectId,
        ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out Accessibility.IAccessible caret);
    [StructLayout(LayoutKind.Sequential)]
    struct LastInputInfo { public int size, tick; }
    [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LastInputInfo info);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr hwnd, int attribute, out int value, int size);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, string title);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out int pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr hwnd, StringBuilder value, int capacity);

    public static string Parse(string label)
    {
        if (String.IsNullOrEmpty(label) || label.Length > 60 || label.Contains("\n") || label.Contains("\r")) return null;
        string text = Regex.Replace(label.Trim(), @"^[0-9０-９]{1,2}[\s.．、）):：]*", "");
        return Regex.IsMatch(text, @"^[\u3400-\u9FFF]{1,24}$") ? text : null;
    }

    static readonly Dictionary<int, Process> hosts = new Dictionary<int, Process>();
    static readonly List<int> hostThreads = new List<int>();
    static readonly Stopwatch refreshed = new Stopwatch();
    static readonly Stopwatch idleScan = new Stopwatch();
    static bool tracking;
    static int lastProbe;
    // Shell composition can temporarily reparent a CoreWindow outside the
    // desktop window list. Recheck ownership before every use of a saved HWND.
    static readonly HashSet<IntPtr> surfaces = new HashSet<IntPtr>();

    // Called by a single, non-overlapping background poll. XAML popup classes
    // differ across Windows builds, so identify the owner before asking UIA.
    static void RefreshHosts()
    {
        if (refreshed.IsRunning && refreshed.ElapsedMilliseconds < 3000) return;
        foreach (Process proc in hosts.Values) proc.Dispose();
        hosts.Clear();
        hostThreads.Clear();
        foreach (string name in new[] { "TextInputHost", "ChsIME" })
            foreach (var proc in Process.GetProcessesByName(name))
            {
                hosts[proc.Id] = proc;
                try { foreach (ProcessThread thread in proc.Threads) hostThreads.Add(thread.Id); }
                catch (InvalidOperationException) { }
                catch (System.ComponentModel.Win32Exception) { }
            }
        surfaces.RemoveWhere(h => {
            int pid; GetWindowThreadProcessId(h, out pid);
            return !hosts.ContainsKey(pid);
        });
        refreshed.Restart();
    }

    // Only inspect candidate controls inside the Windows input host. Never inspect
    // editors, focused fields, other applications, or keyboard events.
    public static Candidate Read(Action<ImeStage> report)
    {
        // While idle, avoid walking window lists ten times a second. Only the
        // elapsed time is used. Resume on the very next poll after activity.
        var input = new LastInputInfo { size = Marshal.SizeOf(typeof(LastInputInfo)) };
        uint quiet = GetLastInputInfo(ref input) ? unchecked((uint)(Environment.TickCount - input.tick)) : 0;
        bool idle = quiet > 1800;
        if (idle && !tracking && idleScan.IsRunning && idleScan.ElapsedMilliseconds < 900) return null;
        idleScan.Restart();
        RefreshHosts();
        if (hosts.Count == 0) return null;
        report(ImeStage.InputHost);
        bool probe = !tracking && quiet >= 100 && quiet < 1000 && input.tick != lastProbe;
        if (probe) lastProbe = input.tick;
        var found = ReadWindows(report, !idle || tracking, probe);
        tracking = found != null;
        return found;
    }

    // A CoreWindow can be reparented to an ApplicationFrameWindow belonging to
    // a different process. Enumerate HWNDs only here. Never read the frame's UIA.
    internal static void CollectChildren(IntPtr frame, HashSet<IntPtr> windows, ICollection<int> owners)
    {
        if (frame == IntPtr.Zero || !IsWindowVisible(frame)) return;
        EnumChildWindows(frame, (child, unused) => {
            int pid; GetWindowThreadProcessId(child, out pid);
            if (owners.Contains(pid) && IsWindowVisible(child)) windows.Add(child);
            return true;
        }, IntPtr.Zero);
    }

    // Positions are hit-tested without moving the mouse or reading an editor.
    static void CollectAt(Point point, HashSet<IntPtr> windows)
    {
        var hwnd = WindowFromPoint(point);
        int pid; GetWindowThreadProcessId(hwnd, out pid);
        if (hosts.ContainsKey(pid)) windows.Add(hwnd);
    }

    static Rectangle CaretBounds()
    {
        var info = new GuiThreadInfo { size = Marshal.SizeOf(typeof(GuiThreadInfo)) };
        if (GetGUIThreadInfo(0, ref info) && info.caret != IntPtr.Zero)
        {
            var origin = new Point(info.left, info.top);
            if (ClientToScreen(info.caret, ref origin))
                return new Rectangle(origin.X, origin.Y, Math.Max(1, info.right - info.left), Math.Max(16, info.bottom - info.top));
        }

        // Ask only for the system caret's rectangle, never the focused control
        // or a text range. Some applications report no caret via USER32.
        const uint OBJID_CARET = 0xFFFFFFF8;
        var iid = typeof(Accessibility.IAccessible).GUID;
        Accessibility.IAccessible caret = null;
        try
        {
            if (AccessibleObjectFromWindow(IntPtr.Zero, OBJID_CARET, ref iid, out caret) == 0 && caret != null)
            {
                int x, y, w, h;
                caret.accLocation(out x, out y, out w, out h, 0);
                if (h > 0 && h < 256 && w >= 0 && w < 128) return new Rectangle(x, y, Math.Max(1, w), h);
            }
        }
        catch (COMException) { }
        catch (ArgumentException) { }
        finally { if (caret != null && Marshal.IsComObject(caret)) Marshal.ReleaseComObject(caret); }
        return Rectangle.Empty;
    }

    static Rectangle WindowBounds(IntPtr hwnd)
    {
        NativeRect rect;
        if (!GetWindowRect(hwnd, out rect) || rect.left >= rect.right || rect.top >= rect.bottom)
            return Rectangle.Empty;
        return Rectangle.FromLTRB(rect.left, rect.top, rect.right, rect.bottom);
    }

    // When the app exposes no system caret, a detached XAML flyout can
    // disappear from the HWND lists entirely. Hit-test the input host surface
    // once after activity settles. This only tests ownership, never pixels,
    // titles, accessibility trees of other apps, or physical mouse input.
    static void FindFlyout(HashSet<IntPtr> windows)
    {
        var checkedAreas = new HashSet<Rectangle>();
        int remaining = 1600;
        int dx = Math.Max(96, Ui.Px(140)), dy = Math.Max(22, Ui.Px(30));
        foreach (var surface in surfaces)
        {
            int pid; GetWindowThreadProcessId(surface, out pid);
            if (!hosts.ContainsKey(pid)) continue;
            var area = WindowBounds(surface);
            if (area.IsEmpty || !checkedAreas.Add(area)) continue;
            IntPtr previous = IntPtr.Zero;
            for (int y = area.Bottom - dy / 2; y >= area.Top; y -= dy)
            for (int x = area.Left + dx / 2; x < area.Right; x += dx)
            {
                if (--remaining < 0) return;
                var hit = WindowFromPoint(new Point(x, y));
                if (hit == previous) continue;
                previous = hit;
                int owner; GetWindowThreadProcessId(hit, out owner);
                if (!hosts.ContainsKey(owner)) continue;
                windows.Add(hit);
                return;
            }
        }
    }

    static Candidate ReadWindows(Action<ImeStage> report, bool active, bool probe)
    {
        var pointer = Cursor.Position;
        var windows = new HashSet<IntPtr>();
        var seen = new HashSet<IntPtr>();
        WindowVisitor collect = (hwnd, context) => {
            if (hwnd == IntPtr.Zero || !IsWindowVisible(hwnd)) return true;
            int pid; GetWindowThreadProcessId(hwnd, out pid);
            if (!hosts.ContainsKey(pid) || !seen.Add(hwnd)) return true;
            int cloak;
            if (DwmGetWindowAttribute(hwnd, 14, out cloak, sizeof(int)) != 0 || cloak == 0)
                windows.Add(hwnd);
            else
            {
                // The backing window can span the whole screen. Its centre may
                // be nowhere near the candidate strip. Check item bounds later.
                surfaces.Add(hwnd);
            }
            return true;
        };
        var caret = CaretBounds();
        if (!caret.IsEmpty)
        {
            foreach (int side in new[] { 1, -1 })
            {
                int edge = side == 1 ? caret.Bottom : caret.Top;
                CollectAt(new Point(caret.Left + 12, edge + side * 16), windows);
                CollectAt(new Point(caret.Left + 12, edge + side * 46), windows);
                CollectAt(new Point(caret.Left - 12, edge + side * 28), windows);
            }
        }
        foreach (var cls in new[] { "Windows.UI.Core.CoreWindow", "ApplicationFrameWindow" })
        {
            IntPtr window = IntPtr.Zero;
            for (int i = 0; i < 64; ++i)
            {
                window = FindWindowEx(IntPtr.Zero, window, cls, null);
                if (window == IntPtr.Zero) break;
                if (cls == "ApplicationFrameWindow") CollectChildren(window, windows, hosts.Keys);
                else collect(window, IntPtr.Zero);
            }
        }
        EnumWindows(collect, IntPtr.Zero);
        if (windows.Count == 0)
            foreach (int thread in hostThreads) EnumThreadWindows(thread, collect, IntPtr.Zero);
        if (windows.Count == 0 && probe) FindFlyout(windows);
        var automatic = new HashSet<IntPtr>(windows);
        if (active) windows.UnionWith(surfaces);
        var pointed = WindowFromPoint(pointer);
        int pointedPid; GetWindowThreadProcessId(pointed, out pointedPid);
        bool pointerOnly = hosts.ContainsKey(pointedPid) && windows.Add(pointed);
        foreach (IntPtr hwnd in windows)
        {
            try
            {
                int pid; GetWindowThreadProcessId(hwnd, out pid);
                Process proc;
                if (!hosts.TryGetValue(pid, out proc) || proc.HasExited || !IsWindowVisible(hwnd)) continue;
                bool verifyHit = hwnd != pointed && !automatic.Contains(hwnd);
                if (!verifyHit) report(ImeStage.InputWindow);
                var root = AutomationElement.FromHandle(hwnd);
                if (root == null || root.Current.ProcessId != pid || root.Current.IsPassword) continue;
                var name = new StringBuilder(160);
                GetClassName(hwnd, name, name.Capacity);
                var found = ReadItems(root, hwnd, pid, pointer, name.ToString() == "IME_Candidate_Window", report);
                if (found != null)
                {
                    if (verifyHit)
                    {
                        var box = found.Bounds;
                        var hit = WindowFromPoint(new Point(box.Left + box.Width / 2, box.Top + box.Height / 2));
                        int owner; GetWindowThreadProcessId(hit, out owner);
                        if (owner != pid) continue;
                    }
                    surfaces.Add(hwnd);
                    found.Hovered |= found.Panel.Contains(pointer) || hwnd == pointed;
                    found.PointerOnly = pointerOnly && hwnd == pointed;
                    found.Caret = caret;
                    return found;
                }
            }
            catch (ElementNotAvailableException) { }
            catch (InvalidOperationException) { }
            catch (ArgumentException) { }
            catch (COMException) { }
            catch (System.ComponentModel.Win32Exception) { }
            catch (UnauthorizedAccessException) { }
        }
        return null;
    }

    // Fetch structure and geometry in one cross-process call. Names are read
    // separately, only for candidate controls or a recognized list's title.
    static CacheRequest Metadata()
    {
        var request = new CacheRequest { TreeFilter = Automation.RawViewCondition, TreeScope = TreeScope.Subtree };
        request.Add(AutomationElement.ProcessIdProperty);
        request.Add(AutomationElement.IsPasswordProperty);
        request.Add(AutomationElement.ControlTypeProperty);
        request.Add(AutomationElement.AutomationIdProperty);
        request.Add(AutomationElement.ClassNameProperty);
        request.Add(AutomationElement.IsOffscreenProperty);
        request.Add(AutomationElement.BoundingRectangleProperty);
        request.Add(AutomationElement.HasKeyboardFocusProperty);
        request.Add(SelectionItemPattern.IsSelectedProperty);
        return request;
    }

    internal static Candidate ReadItems(AutomationElement root, IntPtr hwnd, int pid, Point pointer, bool candidateWindow,
        Action<ImeStage> report = null)
    {
        var scan = new Scan { Owner = pid, Pointer = pointer, Report = report };
        scan.Visit(root.GetUpdatedCache(Metadata()), candidateWindow, false, false, 0);
        if (scan.Best == null) return null;
        // Include pagination and composition when the HWND tightly wraps the
        // list, but never position against a full-screen XAML backing window.
        var frame = WindowBounds(hwnd);
        var panel = scan.Panel;
        if (frame.Contains(panel) && frame.Width <= Math.Max(Ui.Px(680), panel.Width + Ui.Px(200)) &&
            frame.Height <= panel.Height + Ui.Px(128)) panel = frame;
        scan.Best.Panel = panel;
        return scan.Best;
    }

    internal static bool Marked(string id, string cls)
    {
        return id == "IME_Prediction_Window" ||
            (id + " " + cls).IndexOf("candidate", StringComparison.OrdinalIgnoreCase) >= 0;
    }

    sealed class Scan
    {
        public int Owner;
        public Point Pointer;
        public Action<ImeStage> Report;
        public Candidate Best;
        public Rectangle Panel;

        public void Visit(AutomationElement element, bool marked, bool inList, bool selected, int depth)
        {
            if (depth > 32) return;
            var node = element.Cached;
            var type = node.ControlType;
            if (node.ProcessId != Owner || node.IsPassword || type == ControlType.Edit || type == ControlType.Document) return;
            bool list = type == ControlType.List;
            bool row = type == ControlType.ListItem || type == ControlType.DataItem || type == ControlType.MenuItem;
            bool marker = Marked(node.AutomationId, node.ClassName);
            marked |= marker;
            if (!marked && (list || type == ControlType.Menu))
            {
                switch (element.Current.Name)
                {
                    case "Candidate Item Panel": case "候选项面板":
                    case "Conversion Candidate List": case "转换候选项列表":
                    case "Expanded Candidate List": case "展开的候选项列表":
                        marked = true;
                        break;
                }
            }
            inList |= list || type == ControlType.ListItem || type == ControlType.DataItem ||
                (marker && Regex.IsMatch(node.AutomationId + " " + node.ClassName, @"Candidate(List|Panel|Item)", RegexOptions.IgnoreCase));
            // A list item can provide selection while its child supplies the
            // Chinese text and the only usable screen rectangle.
            bool item = row || type == ControlType.Button || type == ControlType.Text || (type == ControlType.Custom && marker);
            if (marked && item)
            {
                selected |= node.HasKeyboardFocus ||
                    Object.Equals(element.GetCachedPropertyValue(SelectionItemPattern.IsSelectedProperty, true), true);
                if (Report != null) Report(ImeStage.CandidatePanel);
                var rect = node.BoundingRectangle;
                if (!node.IsOffscreen && !rect.IsEmpty && rect.Width >= 1 && rect.Height >= 1)
                {
                    var bounds = Rectangle.FromLTRB((int)rect.Left, (int)rect.Top, (int)rect.Right, (int)rect.Bottom);
                    if (Screen.FromRectangle(bounds).Bounds.IntersectsWith(bounds))
                        Consider(element.Current.Name, bounds, selected, inList, row);
                }
            }
            var children = element.CachedChildren;
            if (children == null) return;
            foreach (AutomationElement child in children)
            {
                try { Visit(child, marked, inList, selected, depth + 1); }
                catch (ElementNotAvailableException) { }
                catch (InvalidOperationException) { }
                catch (COMException) { }
            }
        }

        void Consider(string text, Rectangle bounds, bool selected, bool inList, bool row)
        {
            var word = Parse(text);
            if (word == null) return;
            bool hover = bounds.Contains(Pointer);
            bool first = Regex.IsMatch(text, @"^\s*[1１](?![0-9０-９])");
            int rank = hover ? 6 : selected ? 5 : first ? 4 : inList ? 3 : row ? 2 : 1;
            Panel = Panel.IsEmpty ? bounds : Rectangle.Union(Panel, bounds);
            if (Best != null)
            {
                bool earlier = bounds.Bottom <= Best.Bounds.Top ||
                    (bounds.Top < Best.Bounds.Bottom && bounds.Left < Best.Bounds.Left);
                if (Best.priority > rank || (Best.priority == rank && !earlier)) return;
            }
            Best = new Candidate { Word = word, Bounds = bounds, Owner = Owner, Hovered = hover, priority = rank };
        }
    }
}

internal sealed class CandidateHud : Form
{
    readonly Label caption;
    Rectangle previousPanel, previousCaret;
    public CandidateHud()
    {
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        AutoScaleMode = AutoScaleMode.None;
        BackColor = Desk.Bg;
        ForeColor = Desk.Ink;
        Font = Desk.Font(Ui.Px(14));
        Padding = new Padding(Ui.Px(25), Ui.Px(10), Ui.Px(13), Ui.Px(10));
        caption = new Label { Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleLeft, AutoEllipsis = true, UseMnemonic = false };
        Controls.Add(caption);
        Ui.Paint(this, (g,w,h) => {
            Desk.Box(g, 11, 10, 4, h-20, 2, Color.FromArgb(255,195,103));
            using (var outline = TrayPanel.Round(0,0,w-1,h-1,12))
            using (var pen = new Pen(Desk.Rim)) g.DrawPath(pen,outline);
        });
        SizeChanged += (s,e) => {
            using (var path = TrayPanel.Round(0,0,Width,Height,Ui.Px(12))) Region = new Region(path);
        };
        Desk.Apply(this);
    }

    protected override bool ShowWithoutActivation { get { return true; } }
    protected override CreateParams CreateParams
    {
        get
        {
            var cp = base.CreateParams;
            cp.ExStyle |= 0x08000000 | 0x00000080 | 0x00000020;
            return cp;
        }
    }

    public bool Present(Candidate candidate, string body)
    {
        var panel = candidate.Panel.IsEmpty ? candidate.Bounds : candidate.Panel;
        if (Visible && panel == previousPanel && candidate.Caret == previousCaret && caption.Text == body) return true;
        var area = Screen.FromRectangle(panel).WorkingArea;
        int maxWidth = Math.Min(Ui.Px(380), area.Width);
        var flags = TextFormatFlags.WordBreak | TextFormatFlags.NoPrefix;
        var text = TextRenderer.MeasureText(body, Font, new Size(Math.Max(1, maxWidth - Padding.Horizontal), 0), flags);
        var size = new Size(Math.Min(maxWidth, Math.Max(Ui.Px(140), text.Width + Padding.Horizontal + Ui.Px(3))),
            Math.Min(Ui.Px(108), text.Height + Padding.Vertical + Ui.Px(2)));
        var target = CandidatePlacement.Place(area, panel, candidate.Caret, size, Ui.Px(8));
        if (target.IsEmpty)
        {
            Hide();
            return false;
        }
        previousPanel = panel;
        previousCaret = candidate.Caret;
        Bounds = target;
        caption.Text = body;
        return Desk.Present(this, false);
    }
}
