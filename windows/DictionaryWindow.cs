using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Windows.Forms;

internal sealed partial class Lookup
{
    readonly DeskCard readingPane = new DeskCard();
    readonly DeskCard preferencePane = new DeskCard();
    readonly Timer searchDelay = new Timer { Interval = 175 };
    readonly DeskButton[] delays = new DeskButton[3], opacities = new DeskButton[3];
    readonly int[] delayOptions = { 100, 300, 500 }, opacityOptions = { 85, 95, 100 };
    DeskButton say, copy;

    void BuildWindow()
    {
        Ui.Setup(this, "SwiftGlint  ·  离线英汉词典", 880, 542, 754, 474);
        DoubleBuffered = true;
        var title = new Panel();
        Ui.Paint(title, (g,w,h) => {
            Desk.Logo(g, 0, 7, 42);
            Desk.Text(g, "离线词典", 56, 1, 200, 30, 21, Desk.Ink, true);
            Desk.Text(g, dictionary == null ? "未加载离线词典" : dictionary.Count.ToString("N0") + " 个中英词条", 57, 29, 300, 23, 12, Desk.Muted);
            Desk.Box(g, w-125, 13, 125, 29, 15, Color.FromArgb(25, dictionary == null ? Honey : Desk.Green));
            Desk.Box(g, w-111, 24, 7, 7, 4, dictionary == null ? Honey : Desk.Green);
            Desk.Text(g, dictionary == null ? "词典未就绪" : "本地查询", w-97, 13, 90, 29, 12, dictionary == null ? Honey : Desk.Green, true, 1);
        });
        word.Font = Desk.Font(Ui.Px(16));
        var input = Ui.Input(word, "中文或英文");
        var search = Ui.Button("查词", Search, true);
        search.BackColor = Color.FromArgb(176,91,16);
        var paste = Ui.Button("查剪贴板", Clip);
        var clear = Ui.Button("清空", () => { word.Clear(); word.Focus(); });
        AcceptButton = search;
        searchDelay.Tick += (s,e) => ResolveWord(false);
        word.TextChanged += (s,e) => {
            searchDelay.Stop();
            if (word.Text.Trim().Length == 0) ShowDefinition("", "", null);
            else searchDelay.Start();
        };
        caption.Font = Desk.Font(Ui.Px(21), true);
        caption.ForeColor = Honey;
        result.Font = Desk.Font(Ui.Px(16));
        result.ForeColor = Desk.Ink;
        result.BackColor = Desk.Card;
        say = Ui.Button("朗读", () => Speak(pronunciation));
        copy = Ui.Button("复制释义", () => {
            if (ToolBridge.Smoke || result.TextLength == 0) return;
            try { Clipboard.SetText(result.Text); status.Text = "已复制释义"; }
            catch (ExternalException) { status.Text = "剪贴板暂时不可用，请稍后重试。"; }
        });
        readingPane.Controls.AddRange(new Control[] { caption, say, copy, result });
        Ui.Arrange(readingPane, () => {
            int w = Ui.W(readingPane), h = Ui.H(readingPane);
            Ui.At(caption, 20, 15, w-210, 41);
            Ui.At(say, w-173, 19, 62, 33);
            Ui.At(copy, w-103, 19, 86, 33);
            Ui.At(result, 20, 83, w-40, h-102);
        });
        Ui.Paint(readingPane, DrawPage);

        preferencePane.Controls.AddRange(new Control[] { monitor, speak, hotkey });
        Ui.At(monitor, 16, 51, 218, 34);
        Ui.At(speak, 16, 237, 218, 34);
        Ui.At(hotkey, 16, 285, 218, 34);
        for (int i=0; i<3; i++)
        {
            int n = i;
            delays[i] = Ui.Button(delayOptions[i] + " ms", () => { dwellMilliseconds = delayOptions[n]; Save(); });
            opacities[i] = Ui.Button(opacityOptions[i]+"%", () => { hud.Opacity = opacityOptions[n]/100.0; Save(); });
            preferencePane.Controls.Add(delays[i]);
            preferencePane.Controls.Add(opacities[i]);
            Ui.At(delays[i], 16+i*74, 117, 69, 31);
            Ui.At(opacities[i], 16+i*74, 184, 69, 31);
        }
        Ui.Paint(preferencePane, (g,w,h) => {
            Desk.Text(g, "查词偏好", 16, 12, 185, 29, 16, Desk.Ink, true);
            Desk.Box(g, 16, 47, w-32, 1, 0, Desk.Rim);
            Desk.Text(g, "停留时间", 16, 90, w-32, 22, 12, Desk.Muted);
            Desk.Text(g, "浮窗不透明度", 16, 157, w-32, 22, 12, Desk.Muted);
            Desk.Box(g, 16, 229, w-32, 1, 0, Desk.Rim);
            Desk.Box(g, 16, 277, w-32, 1, 0, Desk.Rim);
            Desk.Text(g, "Ctrl + Alt + G  查询剪贴板", 17, 319, w-32, 23, 12, Desk.Muted);
        });
        status.Font = Desk.Font(Ui.Px(12)); status.ForeColor = Desk.Muted;
        Controls.AddRange(new Control[] { title, input, search, paste, clear, preferencePane, readingPane, status });
        Ui.Arrange(this, () => {
            int w = Ui.W(this), h = Ui.H(this), main = w-304;
            Ui.At(title, 20, 11, w-40, 56);
            Ui.At(input, 20, 81, main-246, 40);
            Ui.At(clear, main-219, 81, 60, 40);
            Ui.At(paste, main-152, 81, 91, 40);
            Ui.At(search, main-54, 81, 74, 40);
            Ui.At(readingPane, 20, 134, main, h-184);
            Ui.At(preferencePane, w-270, 81, 250, h-131);
            Ui.At(status, 21, h-43, w-42, 34);
        });
        Desk.Apply(this);
        result.BorderStyle = BorderStyle.None; result.BackColor = Desk.Card;
        ShowDefinition("", "", null);
        RefreshSettings();
    }

    void RefreshSettings()
    {
        if (delays[0] == null) return;
        for (int i=0; i<3; i++)
        {
            Pick(delays[i], dwellMilliseconds == delayOptions[i]);
            Pick(opacities[i], (int)Math.Round(100*hud.Opacity) == opacityOptions[i]);
        }
    }

    static void Pick(DeskButton button, bool selected)
    {
        button.BackColor = selected ? Color.FromArgb(89,65,41) : Desk.Field;
        button.ForeColor = selected ? Honey : Desk.Muted;
    }

    void ShowDefinition(string query, string meaning, string voice)
    {
        searchDelay.Stop();
        caption.Text = query;
        pronunciation = voice;
        result.Text = meaning;
        bool show = query.Length > 0;
        caption.Visible = result.Visible = say.Visible = copy.Visible = show;
        say.Enabled = copy.Enabled = voice != null;
        if (dictionary != null) status.Text = "CC-CEDICT / MDBG    ·    ECDICT    ·    支持简体、繁体和英文词头补全";
        readingPane.Invalidate();
    }

    void DrawPage(Graphics g, int w, int h)
    {
        if (caption.Text != "")
        {
            Desk.Box(g, 20, 66, w-40, 1, 0, Desk.Rim);
            return;
        }
        int cx = w/2, y = Math.Max(5, (h-168)/2);
        // Two overlapping language cards, drawn rather than relying on emoji fonts.
        var left = g.Save();
        g.TranslateTransform(cx-28, y+39); g.RotateTransform(-11);
        Desk.Box(g, -35,-35, 70,70, 16, Color.FromArgb(58,90,134));
        Desk.Text(g, "中", -35,-35, 70,70, 28, Color.FromArgb(195,222,255), true, 1);
        g.Restore(left);
        var right = g.Save();
        g.TranslateTransform(cx+28, y+53); g.RotateTransform(9);
        Desk.Box(g, -36,-36, 72,72, 17, Color.FromArgb(151,89,29));
        Desk.Text(g, "EN", -35,-35, 70,70, 24, Color.FromArgb(255,230,177), true, 1);
        g.Restore(right);
        Desk.Text(g, dictionary == null ? "需要离线词典" : "输入中文或英文查词", 0, y+102, w, 33, 17, Desk.Ink, true, 1);
        Desk.Text(g, dictionary == null ? "请先安装词典，再重新打开 SwiftGlint" : "输入时自动匹配，按 Enter 确认查询", 0, y+137, w, 25, 13, Desk.Muted, false, 1);
    }
}
