param([switch]$Test)
$ErrorActionPreference = 'Stop'
$name = 'SwiftGlint'
$framework = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
$csc = Join-Path $framework 'csc.exe'
if (!(Test-Path -LiteralPath $csc)) { throw 'Requires Windows x64 with .NET Framework 4.8.' }
$out = Join-Path $PSScriptRoot 'build'
[IO.Directory]::CreateDirectory($out) | Out-Null
$exe = Join-Path $out "$name.exe"
$files = (Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.cs' -File).FullName
$refs = @('System.Windows.Forms','System.Drawing','System.Web.Extensions','System.Security','System.Net.Http','System.Management','System.IO.Compression','Accessibility')
$options = @($refs | ForEach-Object { "/r:$_.dll" })
$options += @("/r:$framework\WPF\System.Speech.dll","/r:$framework\WPF\UIAutomationClient.dll","/r:$framework\WPF\UIAutomationTypes.dll","/r:$framework\WPF\WindowsBase.dll")
& $csc /nologo /target:winexe /platform:x64 /optimize+ /codepage:65001 "/win32icon:$PSScriptRoot\app.ico" "/out:$exe" @options @files
if ($LASTEXITCODE) { throw "Compilation failed for $name" }
if ($Test) {
    foreach ($arg in '--self-test','--smoke-test') {
        $p = Start-Process -FilePath $exe -ArgumentList $arg -PassThru -WindowStyle Hidden
        if (!$p.WaitForExit(60000)) { $p.Kill(); throw "$name $arg timed out" }
        if ($p.ExitCode -ne 0) { throw "$name $arg failed ($($p.ExitCode))" }
        Write-Host "$name $arg OK"
    }
    $probe = Join-Path $out 'CandidateWindowTest.exe'
    & $csc /nologo /target:winexe /platform:x64 /optimize+ /codepage:65001 /main:CandidateWindowTest "/out:$probe" @options @files "$PSScriptRoot\tests\CandidateWindow.cs" "$PSScriptRoot\tests\CandidatePlacementTests.cs"
    if ($LASTEXITCODE) { throw 'Candidate window test compilation failed' }
    $p = Start-Process -FilePath $probe -PassThru -WindowStyle Hidden
    if (!$p.WaitForExit(15000)) { $p.Kill(); throw 'Candidate window test timed out' }
    if ($p.ExitCode -ne 0) { throw "Candidate window test failed ($($p.ExitCode))" }
    Write-Host "$name candidate window OK"
}
