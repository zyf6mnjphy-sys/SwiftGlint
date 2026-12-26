param(
    [string]$Source,
    [string]$Destination = (Join-Path $env:LOCALAPPDATA 'SwiftGlint\Dictionaries')
)
$ErrorActionPreference = 'Stop'
if (-not ('DictionaryIndex' -as [type])) {
    Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'DictionaryIndex.cs')))
}
$files = @{
    'cedict.gz' = 'https://www.mdbg.net/chinese/export/cedict/cedict_1_0_ts_utf-8_mdbg.txt.gz'
    'ecdict.csv' = 'https://raw.githubusercontent.com/skywind3000/ECDICT/master/ecdict.csv'
    'ECDICT-LICENSE' = 'https://raw.githubusercontent.com/skywind3000/ECDICT/master/LICENSE'
}
$temporary = !$Source
if ($temporary) {
    $Source = Join-Path ([IO.Path]::GetTempPath()) ('SwiftGlint-' + [guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($Source) | Out-Null
}
try {
    if ($temporary) {
        $ProgressPreference = 'SilentlyContinue'
        foreach ($name in $files.Keys) {
            Invoke-WebRequest -UseBasicParsing -Uri $files[$name] -OutFile (Join-Path $Source $name)
        }
    }
    [DictionaryIndex]::Install((Resolve-Path -LiteralPath $Source).Path, $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Destination))
    Write-Host "Installed CC-CEDICT (CC BY-SA 4.0) and ECDICT (MIT) at $Destination"
}
finally {
    if ($temporary) {
        foreach ($name in $files.Keys) {
            [IO.File]::Delete((Join-Path $Source $name))
        }
        [IO.Directory]::Delete($Source)
    }
}
