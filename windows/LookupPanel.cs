using System;
using System.Drawing;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows.Forms;

internal sealed partial class Lookup
{
    static readonly Color Honey = Color.FromArgb(255,195,103);
    int dwellMilliseconds = 300;
    string trayQuery, trayText, trayVoice, trayNotice;

    void PaintTray(TrayPanel p)
    {
        bool ready = dictionary != null;
        int y = ToolPanel.Header(p, ready ? "离线可用" : "缺少词典", ready ? TrayPanel.Green : Honey);
        int width = p.Width - 32;
        p.Box(16, y, width, 79, 12, TrayPanel.Surface);
        p.Text(ready ? dictionary.Count.ToString("N0") : "未加载", 29, y+7, 147, 34, 24, TrayPanel.Ink, true);
        p.Text(ready ? "双语词条" : "请安装离线词典", 30, y+43, 139, 23, 12, TrayPanel.Muted);
        int right = p.Width-28;
        p.Box(right-94, y+14, 37, 30, 9, Color.FromArgb(42, Honey));
        p.Text("中", right-94, y+14, 37, 30, 15, Honey, true, 1);
        p.Text("⇄", right-57, y+14, 20, 30, 15, TrayPanel.Muted, false, 1);
        p.Box(right-37, y+14, 37, 30, 9, Color.FromArgb(36, TrayPanel.Accent));
        p.Text("EN", right-37, y+14, 37, 30, 13, TrayPanel.Accent, true, 1);
        p.Text("CC-CEDICT  +  ECDICT", right-141, y+46, 141, 20, 11, TrayPanel.Muted, false, 2);
        y += 89;

        if (p.Preview)
        {
            PreviewRow(p, y, "候选浮窗", monitor.Checked ? dwellMilliseconds + " ms" : "未开启", monitor.Checked);
            PreviewRow(p, y+28, "自动朗读", speak.Checked ? "已开启" : "未开启", speak.Checked);
            p.Rule(16, y+61, width);
            p.Text("剪贴板查词", 17, y+69, 125, 26, 12, TrayPanel.Muted);
            p.Box(176, y+69, 116, 26, 7, TrayPanel.Surface);
            p.Text(!hotkey.Checked ? "快捷键关闭" : registered ? "Ctrl + Alt + G" : "快捷键冲突", 176, y+69, 116, 26, 12,
                registered ? TrayPanel.Ink : TrayPanel.Muted, true, 1);
            ToolPanel.Footer(p, y+98);
            return;
        }

        bool searchHot = p.Hit("输入中文或英文", 16, y, 195, 36, OpenSearch);
        p.Box(16, y, 195, 36, 9, searchHot ? TrayPanel.Hover : TrayPanel.Surface);
        p.Symbol("\uE721", 25, y+8, 20, TrayPanel.Muted);
        p.Text("输入中文或英文…", 52, y, 149, 36, 13, searchHot ? TrayPanel.Ink : TrayPanel.Muted);
        bool clipboard = ready && p.Hit("查剪贴板", 219, y, 129, 36, LookupClipboard, false);
        p.Box(219, y, 129, 36, 9, Color.FromArgb(clipboard ? 60 : 32, Honey));
        p.Symbol("\uE77F", 235, y+8, 20, ready ? Honey : TrayPanel.Muted);
        p.Text("查剪贴板", 262, y, 79, 36, 13, ready ? Honey : TrayPanel.Muted, true);
        y += 44;

        if (!ready)
        {
            p.Text("请运行 windows\\dictionaries.ps1 后重新打开。", 17, y, width, 27, 12, Honey);
            y += 34;
        }
        else if (trayQuery != null)
        {
            var lines = trayText.Split(new [] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries).Take(4).ToArray();
            int height = 50 + lines.Length*22;
            string query = trayQuery, fullText = trayText, voice = trayVoice;
            bool view = p.Hit("查看完整释义", 16, y+36, width, height-36, () => {
                ToolBridge.Show();
                word.Text = query;
                ShowDefinition(query, fullText, voice);
                word.SelectAll();
            });
            p.Box(16, y, width, height, 10, view ? TrayPanel.Hover : TrayPanel.Surface);
            p.Text(trayQuery, 28, y+6, 195, 30, 16, TrayPanel.Ink, true);
            if (trayVoice != null)
            {
                InlineButton(p, "朗读", 225, y+6, () => Speak(trayVoice));
                InlineButton(p, "复制", 283, y+6, CopyDefinition);
            }
            for (int i = 0; i < lines.Length; i++)
                p.Text(lines[i], 28, y+39+i*22, width-24, 21, 12, i == 0 ? TrayPanel.Ink : TrayPanel.Muted);
            y += height+8;
        }
        if (trayNotice != null)
        {
            p.Text(trayNotice, 18, y, width-4, 25, 12, Honey);
            y += 29;
        }
        p.Rule(16, y+2, width);
        y += 10;
        ToolPanel.Toggle(p, "输入法候选词浮窗", y, monitor.Checked, () => monitor.Checked = !monitor.Checked);
        y += 36;
        if (monitor.Checked)
        {
            Options(p, "停留时间", y, new [] { "100 ms", "300 ms", "500 ms" },
                new [] {100, 300, 500}, dwellMilliseconds, n => { dwellMilliseconds = n; Save(); });
            Options(p, "浮窗不透明度", y+35, new [] { "85%", "95%", "100%" },
                new [] {85, 95, 100}, (int)Math.Round(100*hud.Opacity), n => { hud.Opacity = n / 100.0; Save(); });
            y += 73;
        }
        ToolPanel.Toggle(p, "自动朗读英语", y, speak.Checked, () => speak.Checked = !speak.Checked);
        ToolPanel.Toggle(p, "快捷查词    Ctrl + Alt + G", y+36, hotkey.Checked, () => hotkey.Checked = !hotkey.Checked);
        y += 78;
        if (hotkey.Checked && !registered)
        {
            p.Text("快捷键已被占用，请点击「查剪贴板」。", 17, y, width, 22, 12, Honey);
            y += 26;
        }
        ToolPanel.Footer(p, y, "打开离线词典", OpenSearch);
    }

    static void PreviewRow(TrayPanel p, int y, string title, string state, bool on)
    {
        p.Box(18, y+10, 7, 7, 4, on ? TrayPanel.Green : TrayPanel.Muted);
        p.Text(title, 35, y, 132, 27, 13, TrayPanel.Ink);
        p.Text(state, 171, y, 120, 27, 12, on ? TrayPanel.Green : TrayPanel.Muted, false, 2);
    }

    static void Options(TrayPanel p, string label, int y, string[] titles, int[] choices, int current, Action<int> set)
    {
        p.Text(label, 18, y, 108, 31, 12, TrayPanel.Muted);
        for (int i = 0; i < choices.Length; i++)
        {
            int value = choices[i], x = 132+i*73;
            bool hot = p.Hit(label + " " + titles[i], x, y+2, 69, 28, () => set(value), false);
            p.Box(x, y+2, 69, 28, 7, value == current ? Color.FromArgb(36, Honey) : hot ? TrayPanel.Hover : TrayPanel.Surface);
            p.Text(titles[i], x, y+2, 69, 28, 12, value == current ? Honey : TrayPanel.Ink, false, 1);
        }
    }

    static void InlineButton(TrayPanel p, string label, int x, int y, Action click)
    {
        bool hot = p.Hit(label, x, y, 52, 29, click, false);
        p.Box(x, y, 52, 29, 7, Color.FromArgb(hot ? 65 : 28, TrayPanel.Accent));
        p.Text(label, x, y, 52, 29, 12, TrayPanel.Accent, false, 1);
    }

    void ClearTrayQuery()
    {
        trayQuery = trayText = trayVoice = trayNotice = null;
    }

    void LookupClipboard()
    {
        if (ToolBridge.Smoke || dictionary == null) return;
        ClearTrayQuery();
        try
        {
            string query = Clipboard.GetText().Trim();
            if (query.Length < 1 || query.Length > 120 || query.Any(Char.IsControl))
            {
                trayNotice = "请先复制不超过 120 个字符的单行词语。"; return;
            }
            var entries = dictionary.Lookup(query, true);
            if (entries.Count == 0)
            {
                trayNotice = "没有找到释义，请尝试更短的词语。"; return;
            }
            trayText = String.Join("\r\n\r\n", entries);
            trayVoice = VoiceText(query, entries[0]);
            trayQuery = query;
            if (speak.Checked) Speak(trayVoice);
        }
        catch (ExternalException) { trayNotice = "剪贴板暂时不可用，请稍后重试。"; }
        catch (Exception) { trayNotice = "词典读取失败，请检查离线词典。"; }
    }

    void CopyDefinition()
    {
        if (ToolBridge.Smoke || String.IsNullOrEmpty(trayText)) return;
        try { Clipboard.SetText(trayText); trayNotice = "已复制释义"; }
        catch (ExternalException) { trayNotice = "剪贴板暂时不可用，请稍后重试。"; }
    }

    void OpenSearch()
    {
        ToolBridge.Show(); word.Focus(); word.SelectAll();
    }
}
