using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Threading.Tasks;
using System.Windows.Automation;
using System.Windows.Forms;

// Only inspect the controls owned by this invisible test window. The pointer
// coordinates are supplied to the reader directly, without sending input.
internal sealed class CandidateWindowTest : Form
{
    protected override bool ShowWithoutActivation { get { return true; } }

    [STAThread]
    static int Main()
    {
        Application.EnableVisualStyles();
        using (var window = new CandidateWindowTest { Opacity = 0, ShowInTaskbar = false, Size = new Size(420, 230) })
        using (var hud = new CandidateHud { Opacity = 0 })
        {
            var panel = new Panel { Dock = DockStyle.Fill, Name = "IME_Candidate_Window" };
            var list = new ListBox { Dock = DockStyle.Fill, Name = "TEMPLATE_PART_CandidatePanel", TabStop = false };
            list.Items.AddRange(new[] { "1苹果", "２．学习", "3.你好" });
            panel.Controls.Add(list);
            window.Controls.Add(panel);
            int result = 1;
            window.Shown += async (sender, args) => {
                try
                {
                    CandidatePlacementTests.Run();
                    var hwnd = window.Handle;
                    int pid = Process.GetCurrentProcess().Id;
                    var children = new HashSet<IntPtr>();
                    Candidate.CollectChildren(hwnd, children, new[] { -1 });
                    if (children.Count != 0) { result = 7; return; }
                    Candidate.CollectChildren(hwnd, children, new[] { pid });
                    if (!children.Contains(list.Handle) || children.Contains(hwnd)) { result = 8; return; }
                    Func<Point, Task<Candidate>> read = point => Task.Run(() =>
                        Candidate.ReadItems(AutomationElement.FromHandle(hwnd), hwnd, pid, point, false));
                    var away = new Point(Int32.MinValue, Int32.MinValue);
                    list.SelectedIndex = -1;
                    var first = await read(away);
                    if (first == null || first.Word != "苹果" || first.Hovered) { result = 2; return; }
                    list.SelectedIndex = 1;
                    var selected = await read(away);
                    if (selected == null || selected.Word != "学习") { result = 3; return; }
                    var row = list.RectangleToScreen(list.GetItemRectangle(2));
                    var hovered = await read(new Point(row.Left + 4, row.Top + 4));
                    if (hovered == null || hovered.Word != "你好" || !hovered.Hovered ||
                        !hovered.Panel.Contains(first.Bounds) || !hovered.Panel.Contains(selected.Bounds)) { result = 4; return; }
                    var path = Path.GetTempFileName();
                    try
                    {
                        using (var zh = new StringReader("學習 学习 [xue2 xi2] /to learn; to study/"))
                        using (var en = new StringReader(""))
                            DictionaryIndex.Build(zh, en, path);
                        using (var index = new DictionaryIndex(path))
                        {
                            var definitions = index.Lookup(selected.Word, false);
                            if (definitions.Count != 1 || definitions[0] != "to learn; to study") { result = 13; return; }
                            if (!hud.Present(selected, selected.Word + "   " + definitions[0]) ||
                                !hud.Visible || hud.Bounds.IntersectsWith(selected.Panel)) { result = 5; return; }
                        }
                    }
                    finally { File.Delete(path); }
                    hud.Hide();
                    panel.Name = "OrdinaryPanel";
                    list.Name = "OrdinaryList";
                    if (await read(away) != null) { result = 6; return; }
                    // This version of the panel supplies a localized list name only.
                    list.AccessibleName = "候选项面板";
                    var localized = await read(away);
                    if (localized == null || localized.Word != "学习") { result = 9; return; }
                    list.Visible = false;
                    var text = new Label { Text = "学习", Bounds = new Rectangle(8, 10, 104, 32) };
                    panel.Controls.Add(text);
                    if (await read(away) != null) { result = 10; return; }
                    panel.Name = "IME_Prediction_Window";
                    var empty = new Panel { Name = "IME_Candidate_Window", Bounds = new Rectangle(185, 5, 120, 25) };
                    window.Controls.Add(empty);
                    empty.BringToFront();
                    var prediction = await read(away);
                    if (prediction == null || prediction.Word != "学习" ||
                        !prediction.Bounds.IntersectsWith(text.RectangleToScreen(text.ClientRectangle))) { result = 11; return; }
                    text.Visible = false;
                    var edit = new TextBox { Name = "CandidateList", Text = "苹果" };
                    panel.Controls.Add(edit);
                    if (await read(away) != null) { result = 12; return; }
                    edit.Visible = false;
                    panel.Name = "TEMPLATE_PART_CandidatePanel";
                    var right = new Button { Text = "苹果", Bounds = new Rectangle(100, 8, 80, 36) };
                    var left = new Button { Text = "学习", Bounds = new Rectangle(8, 8, 80, 36) };
                    panel.Controls.AddRange(new Control[] { right, left });
                    var automatic = await read(away);
                    if (automatic == null || automatic.Word != "学习" || automatic.Hovered ||
                        !automatic.Panel.Contains(right.PointToScreen(new Point(5, 5)))) { result = 14; return; }
                    var alternate = await read(right.PointToScreen(new Point(5, 5)));
                    if (alternate == null || alternate.Word != "苹果" || !alternate.Hovered ||
                        alternate.Panel != automatic.Panel) { result = 15; return; }
                    right.Text = "1. 你好";
                    var numbered = await read(away);
                    if (numbered == null || numbered.Word != "你好") { result = 16; return; }
                    result = 0;
                }
                catch (Exception error) { Console.Error.WriteLine(error); }
                finally { window.Close(); }
            };
            window.FormClosed += (s,e) => Application.ExitThread();
            Desk.Present(window, false);
            Application.Run();
            return result;
        }
    }
}
