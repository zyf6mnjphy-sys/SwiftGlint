# SwiftGlint

**Windows 10/11 x64** · [下载 Windows 版](https://github.com/zyf6mnjphy-sys/SwiftGlint/releases?q=windows-) · [构建记录](https://github.com/zyf6mnjphy-sys/SwiftGlint/actions/workflows/windows-release.yml)

解压 SwiftGlint-windows-x64.zip 后双击 Install.cmd，安装到当前用户。需要 .NET Framework 4.8。主窗口或托盘面板按 Ctrl+Shift+U 手动检查更新。运行中每日匿名检查，确认后核对 GitHub 资产大小与 SHA-256，退出、安装并重启。请先保存工作并等待任务结束。安装包未做 Authenticode 签名。

**SwiftGlint · macOS**　[下载 Apple Silicon 版](https://github.com/zyf6mnjphy-sys/SwiftGlint/releases/latest) · [检查更新与发布说明](MacUpdates.md) · [自动构建](https://github.com/zyf6mnjphy-sys/SwiftGlint/actions/workflows/mac-release.yml)

本地中英文查词工具。macOS 版使用原有 Swift 包和 build.sh。Windows 版位于 windows 目录，使用 .NET Framework 4.8、WinForms、Windows 语音合成与 UI Automation。

## Windows 10 / 11 x64

在仓库根目录用 PowerShell 运行以下命令。

~~~powershell
& .\windows\build.ps1 -Test
& .\windows\dictionaries.ps1
& .\windows\install.ps1 -Launch
~~~

词典脚本下载 CC-CEDICT 和 ECDICT，把中英词条归一化后建立有序 UTF-8 索引，并验证「苹果」和 apple 双向查词。可用 -Source 指向已包含 cedict.gz、ecdict.csv 和 ECDICT-LICENSE 的目录进行离线安装。升级词典前先从托盘退出程序。词典在 %LOCALAPPDATA%\SwiftGlint\Dictionaries，正常查词不会访问网络。

- 输入简体、繁体中文或英文时，左侧自动匹配本地词条并提供词头补全。按 Enter 确认查询，结果可复制或朗读。右侧「查词偏好」可调整浮窗延迟、不透明度、自动朗读与快捷键，与托盘面板同步。
- 按 Ctrl+Alt+G 或在托盘点击「查剪贴板」读取当前剪贴板中的单行词语。快捷键可关闭，程序不会持续监听剪贴板。
- 悬停预览词典、候选浮窗、朗读和快捷键状态，不展示查询记录。点击展开后可直接查看剪贴板释义、朗读和复制，点击释义可在主窗口查看完整内容。收起面板会清空面板内的查词结果。可单独开关候选浮窗、朗读和快捷键，启用浮窗后可设置停留时间与不透明度。
- 无参数运行、传入 `--panel` 或点击 ToolHub 中的工具名称会打开托盘面板。开始菜单、`--show` 或 ToolHub 右侧箭头打开完整窗口。
- 朗读使用本机已安装的英语语音。可在窗口单击朗读，也可勾选自动朗读。
- 候选浮窗默认关闭。在查词偏好中打开后，用微软拼音输入 `xuexi`，让“学习”在候选栏中停留片刻。浮窗自动跟随选中项，未标记选中项时优先使用序号 1 或第一个可见候选。鼠标移到其他候选上可临时切换释义，移开后恢复自动选择。停留时间可设为 100、300 或 500 毫秒。
- 浮窗优先放在整条候选栏下方。下方空间不足或会挡住打字行时，依次尝试右侧、左侧和上方。系统未提供光标位置时，浮窗会预留一行空间。
- 仅在 TextInputHost 或 ChsIME 的可见候选控件中取词，不读取编辑框、密码框或普通应用文本。需要输入法通过 UI Automation 提供候选文字和位置，且本地词典有对应的完整词条。部分输入法和长句可能没有浮窗，可用快捷键手动查询。
- 如果浮窗没有出现，在 PowerShell 运行 `& "$env:LOCALAPPDATA\Programs\SwiftGlint\SwiftGlint.exe" --ime-status | Out-String`。结果只表示自上次开启浮窗以来到达的最远步骤，关闭再开启可清零。诊断状态只存于内存，不包含输入内容或窗口信息。

| 状态 | 含义 |
| --- | --- |
| Disabled / NoDictionary | 浮窗关闭或词典未加载 |
| Waiting / InputHost | 等待检测，或只找到输入法进程 |
| InputWindow / CandidatePanel | 找到输入法窗口或候选控件，尚未读到可用词语 |
| Word | 读到了词，可能停留时间不足或词典没有匹配项 |
| Definition | 已查到释义，尚未显示浮窗 |
| ShownViaPointer / Shown | 由鼠标位置发现候选窗口，或鼠标进入过候选栏后显示了浮窗 |
| ShownAutomatic | 在鼠标未进入候选栏时已自动显示浮窗 |

- 关闭窗口后程序留在托盘。ToolHub 或命令行可用 --lookup 查剪贴板、--hud 切换浮窗、--show 打开主窗口、--quit 退出。退出后可通过系统设置或 windows\uninstall.ps1 卸载，个人设置与词典保留。
- 构建时使用 -Test 会验证小型双向索引、繁简体、补全、CSV 引号、候选过滤及真实窗体启动。测试不读剪贴板、不注册快捷键、不播放声音。

## 词典与许可

[CC-CEDICT](https://www.mdbg.net/chinese/dictionary?page=cc-cedict) 由社区维护、MDBG 发布，源自 CEDICT，Copyright (C) 1997, 1998 Paul Andrew Denisowski。脚本提取简繁体词头及英文释义并建立索引。CC-CEDICT 数据和相应改编部分采用 [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) 许可。

[ECDICT](https://github.com/skywind3000/ECDICT) 使用 MIT 许可。安装时将上游许可与署名保存到词典目录。仓库不包含词典文件。
