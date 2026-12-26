using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Speech.Synthesis;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Windows.Forms;

internal static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        try
        {
            if (args.Contains("--self-test")) return Tests();
            if (args.Length == 1 && args[0] == "--ime-status") return ToolBridge.PrintImeStatus();
            if (args.Length == 3 && args[0] == "--check-index")
            {
                using (var index = new DictionaryIndex(args[1]))
                {
                    var values = index.Lookup(args[2], false);
                    Console.WriteLine(String.Join("\n", values));
                    return values.Count > 0 ? 0 : 1;
                }
            }
            return ToolBridge.Run(args, () => new Lookup());
        }
        catch (Exception ex) { Console.Error.WriteLine(ex); return 1; }
    }

    static int Tests()
    {
        string path = Path.GetTempFileName();
        try
        {
            using (var zh = new StringReader("# CC-CEDICT\n蘋果 苹果 [ping2 guo3] /apple/"))
            using (var en = new StringReader("apple,apl,,\"苹果, 苹果树\",x\norchard,,,果园,x"))
                DictionaryIndex.Build(zh, en, path);
            using (var index = new DictionaryIndex(path))
            {
                if (index.Count != 4 || index.Lookup("苹果", false).Single() != "apple" ||
                    index.Lookup("蘋果", false).Single() != "apple" || !index.Lookup(" APPLE ", false).Single().Contains("苹果, 苹果树")
                    || !index.Lookup("orch", true).Single().Contains("果园") || index.Lookup("?", false).Count != 0 ||
                    Candidate.Parse("2、苹果") != "苹果" || Candidate.Parse("1.\n苹果") != null || Candidate.Parse("test") != null ||
                    Candidate.Parse("１．蘋果") != "蘋果" || Candidate.Parse("1苹果") != "苹果" ||
                    !Candidate.Marked("IME_Candidate_Window", "") || !Candidate.Marked("TEMPLATE_PART_CandidatePanel", "") ||
                    Candidate.Marked("ClipboardHistory", "ListViewItem"))
                    throw new Exception("Dictionary or candidate test failed.");
            }
            return 0;
        }
        finally { File.Delete(path); }
    }
}

internal sealed partial class Lookup : Form
{
    [DllImport("user32.dll")] static extern bool RegisterHotKey(IntPtr hwnd, int id, uint modifiers, uint key);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr hwnd, int id);
    readonly string options = Path.Combine(ToolBridge.DataDir, "preferences.txt");
    readonly TextBox word = new TextBox { MaxLength = 120 };
    readonly TextBox result = new TextBox { Multiline = true, ReadOnly = true, ScrollBars = ScrollBars.Vertical, BorderStyle = BorderStyle.None };
    readonly Label caption = new Label { TextAlign = ContentAlignment.MiddleLeft, AutoEllipsis = true, UseMnemonic = false };
    readonly Label status = new Label { TextAlign = ContentAlignment.MiddleLeft, AutoEllipsis = true, UseMnemonic = false };
    readonly DeskSwitch hotkey = new DeskSwitch { Text = "快捷查词", CheckAlign = ContentAlignment.MiddleRight };
    readonly DeskSwitch monitor = new DeskSwitch { Text = "输入法候选浮窗", CheckAlign = ContentAlignment.MiddleRight };
    readonly DeskSwitch speak = new DeskSwitch { Text = "自动朗读英语", CheckAlign = ContentAlignment.MiddleRight };
    const int PollInterval = 100;
    readonly Timer timer = new Timer { Interval = PollInterval };
    readonly CandidateHud hud = new CandidateHud();
    DictionaryIndex dictionary;
    SpeechSynthesizer speech;
    string pronunciation, last;
    readonly System.Diagnostics.Stopwatch dwell = new System.Diagnostics.Stopwatch();
    int monitorGeneration;
    string definition;
    int lastOwner;
    bool reading, registered;
    bool enteredPanel, pointerDiscovery;
    ImeStage progress = ImeStage.Waiting;
    internal ImeStage ImeProgress
    {
        get { return !monitor.Checked ? ImeStage.Disabled : dictionary == null ? ImeStage.NoDictionary : progress; }
    }

    public Lookup()
    {
        string path = Path.Combine(ToolBridge.DataDir, "Dictionaries", "words.bin");
        try { if (File.Exists(path)) dictionary = new DictionaryIndex(path); }
        catch (Exception e) { status.Text = e.Message; }
        if (dictionary == null && status.Text == "") status.Text = "离线词典未加载，请运行 windows\\dictionaries.ps1 后重新打开。";
        var values = File.Exists(options) ? File.ReadAllLines(options) : new string[0];
        foreach (var value in values)
        {
            int n;
            if (value.StartsWith("dwell=") && Int32.TryParse(value.Substring(6), out n) && n >= 0 && n <= 1000)
                dwellMilliseconds = n;
            if (value.StartsWith("opacity=") && Int32.TryParse(value.Substring(8), out n) && n >= 85 && n <= 100)
                hud.Opacity = n / 100.0;
        }
        hotkey.Checked = !ToolBridge.Smoke && !values.Contains("no-hotkey");
        monitor.Checked = !ToolBridge.Smoke && values.Contains("hud");
        speak.Checked = values.Contains("speak");
        hotkey.CheckedChanged += (s,e) => { Register(); Save(); };
        monitor.CheckedChanged += (s,e) => {
            monitorGeneration++;
            progress = ImeStage.Waiting;
            timer.Enabled = monitor.Checked;
            ResetCandidate();
            Save();
        };
        speak.CheckedChanged += (s,e) => Save();
        timer.Tick += Poll;
        timer.Enabled = monitor.Checked;
        ToolBridge.Status = () => (dictionary == null ? "未加载词典" : dictionary.Count.ToString("N0") + " 词") +
            (monitor.Checked ? " · 浮窗开" : " · 浮窗关") + (speak.Checked ? " · 朗读开" : "");
        ToolBridge.Action = cmd => { if (cmd == "lookup") Clip(); if (cmd == "hud") monitor.Checked = !monitor.Checked; };
        ToolBridge.PaintTray = PaintTray;
        ToolBridge.PanelClosed = ClearTrayQuery;
        Activated += (s,e) => word.Focus();
        BuildWindow();
    }

    void Save()
    {
        RefreshSettings();
        if (ToolBridge.Smoke) return;
        try
        {
            File.WriteAllLines(options, new [] { hotkey.Checked ? "" : "no-hotkey", monitor.Checked ? "hud" : "", speak.Checked ? "speak" : "",
                "dwell=" + dwellMilliseconds, "opacity=" + (int)Math.Round(100 * hud.Opacity) });
        }
        catch (Exception e) { status.Text = e.Message; }
    }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e); Register();
    }

    void Register()
    {
        if (ToolBridge.Smoke || !IsHandleCreated) return;
        if (registered) UnregisterHotKey(Handle, 27);
        registered = hotkey.Checked && RegisterHotKey(Handle, 27, 0x4003, (uint)Keys.G);
        if (hotkey.Checked && !registered) status.Text = "快捷键冲突 · 请使用托盘菜单查询剪贴板";
    }

    protected override void OnHandleDestroyed(EventArgs e)
    {
        if (registered) UnregisterHotKey(Handle, 27);
        registered = false;
        base.OnHandleDestroyed(e);
    }

    protected override void WndProc(ref Message message)
    {
        if (message.Msg == 0x0312 && message.WParam.ToInt32() == 27) Clip();
        base.WndProc(ref message);
    }

    void Clip()
    {
        ToolBridge.Show();
        try
        {
            string query = Clipboard.GetText().Trim();
            if (query.Length < 1 || query.Length > 120 || query.Any(Char.IsControl))
            {
                status.Text = "请先复制不超过 120 个字符的单行词语。"; return;
            }
            word.Text = query;
            word.SelectAll(); Search();
        }
        catch (ExternalException) { status.Text = "剪贴板正忙，请重试。"; }
    }

    static string VoiceText(string query, string meaning)
    {
        if (!Regex.IsMatch(query, @"[\u3400-\u9FFF]")) return query;
        string first = meaning.Split(new [] { '·', '\r', '\n' })[0];
        return Regex.Replace(first, @"\([^)]*\)", "").Trim();
    }

    void Search() { ResolveWord(true); }

    void ResolveWord(bool explicitSearch)
    {
        searchDelay.Stop();
        string query = word.Text.Trim();
        if (query.Length == 0 || dictionary == null)
        {
            ShowDefinition("", "", null);
            return;
        }
        try
        {
            var definitions = dictionary.Lookup(query, true);
            string voice = definitions.Count == 0 ? null : VoiceText(query, definitions[0]);
            ShowDefinition(query, definitions.Count == 0 ? "未找到释义" : String.Join("\r\n\r\n", definitions), voice);
            if (explicitSearch && speak.Checked) Speak(pronunciation);
        }
        catch (Exception e) { status.Text = e.Message; }
    }

    void Speak(string value)
    {
        if (ToolBridge.Smoke || String.IsNullOrWhiteSpace(value)) return;
        try
        {
            if (speech == null)
            {
                speech = new SpeechSynthesizer();
                var english = speech.GetInstalledVoices().FirstOrDefault(v => v.Enabled && v.VoiceInfo.Culture.TwoLetterISOLanguageName == "en");
                if (english != null) speech.SelectVoice(english.VoiceInfo.Name);
            }
            speech.SpeakAsyncCancelAll();
            speech.SpeakAsync(value);
        }
        catch (Exception e) { status.Text = "朗读不可用 · " + e.Message; }
    }

    void ResetCandidate()
    {
        enteredPanel = pointerDiscovery = false;
        last = definition = null;
        lastOwner = 0;
        dwell.Reset();
        timer.Interval = PollInterval;
        hud.Hide();
    }

    async void Poll(object sender, EventArgs e)
    {
        if (reading || dictionary == null || ToolBridge.Smoke) return;
        reading = true;
        int generation = monitorGeneration;
        try
        {
            ImeStage stage = ImeStage.Waiting;
            var candidate = await Task.Run(() => Candidate.Read(s => { if (s > stage) stage = s; }));
            if (IsDisposed || !monitor.Checked || generation != monitorGeneration) return;
            if (stage > progress) progress = stage;
            if (candidate == null)
            {
                if (last != null) ResetCandidate();
                return;
            }
            if (progress < ImeStage.Word) progress = ImeStage.Word;
            enteredPanel |= candidate.Hovered;
            pointerDiscovery |= candidate.PointerOnly;
            if (last != candidate.Word || lastOwner != candidate.Owner)
            {
                hud.Hide();
                last = candidate.Word;
                lastOwner = candidate.Owner;
                definition = null;
                dwell.Restart();
            }
            int remaining = dwellMilliseconds - (int)Math.Min(dwell.ElapsedMilliseconds, 1000L);
            timer.Interval = remaining > 0 ? Math.Max(15, Math.Min(PollInterval, remaining)) : PollInterval;
            if (remaining > 0) return;
            if (definition == null) definition = dictionary.Lookup(last, false).FirstOrDefault() ?? "";
            if (definition.Length == 0) return;
            if (progress < ImeStage.Definition) progress = ImeStage.Definition;
            bool newWord = !hud.Visible;
            if (!hud.Present(candidate, last + "   " + definition)) return;
            var displayed = pointerDiscovery ? ImeStage.ShownViaPointer :
                enteredPanel ? ImeStage.Shown : ImeStage.ShownAutomatic;
            if (progress < displayed) progress = displayed;
            if (newWord && speak.Checked) Speak(VoiceText(last, definition));
        }
        catch (Exception) { if (!IsDisposed) ResetCandidate(); }
        finally { reading = false; }
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        searchDelay.Dispose(); timer.Dispose(); hud.Dispose();
        if (speech != null) speech.Dispose();
        if (dictionary != null) dictionary.Dispose();
        base.OnFormClosed(e);
    }
}
