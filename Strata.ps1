# Desktop launcher for the local Strata DeepSeek servers.
# Double-click Strata.bat. This window picks the model and settings, starts it, and refreshes stats every 5 seconds.
$ErrorActionPreference = 'Stop'
$Host.UI.RawUI.WindowTitle = 'Strata'

$WorkDir = Join-Path $env:LOCALAPPDATA 'Strata\terminal\current'
$Python = Join-Path $WorkDir 'python\python.exe'
$Port = 8081
$PidFile = Join-Path $env:TEMP 'strata-launcher.pid'
$SlotDir = Join-Path $env:LOCALAPPDATA 'Strata\launch\ds4-slots'

$Models = @(
    @{
        Name = '2.25 bpw'
        About = 'DeepSeek V4.1 Flash 1017 Uncensored'
        Config = Join-Path $env:LOCALAPPDATA 'Strata\launch\ist-das-2-25bpw-256k.json'
    }
)

function Get-GpuMib {
    if ($script:GpuMib) { return $script:GpuMib }
    $script:GpuMib = 16303
    try {
        $line = & nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits 2>$null | Select-Object -First 1
        $mib = 0
        if ([int]::TryParse((("$line").Trim()), [ref]$mib) -and $mib -gt 0) { $script:GpuMib = $mib }
    } catch { }
    return $script:GpuMib
}

function Get-Allocation($settings) {
    $ram = [int64]0
    $ssd = [int64]0
    $weights = [int64]0
    $pack = Read-Flag $settings.Text '--pack'
    if ($pack) {
        $packDir = $pack.Replace('\\', '\')
        $modelDir = $packDir
        $ds4 = Join-Path $packDir 'ds4.txt'
        if (Test-Path -LiteralPath $ds4) {
            foreach ($line in [IO.File]::ReadAllLines($ds4)) {
                if ($line.StartsWith('model_dir ')) { $modelDir = $line.Substring(10).Trim(); break }
            }
        }
        $tensorFile = Join-Path $packDir 'tensors.txt'
        if (Test-Path -LiteralPath $tensorFile) {
            foreach ($line in [IO.File]::ReadAllLines($tensorFile)) {
                if (-not $line.StartsWith('file ')) { continue }
                $parts = $line.Split(' ', 3)
                if ($parts.Length -lt 3) { continue }
                $rel = $parts[2].Trim()
                if ([IO.Path]::IsPathRooted($rel)) { $full = $rel }
                else { $full = [IO.Path]::GetFullPath((Join-Path $modelDir ($rel -replace '/', '\'))) }
                if (-not (Test-Path -LiteralPath $full)) { continue }
                $bytes = (Get-Item -LiteralPath $full).Length
                $name = [IO.Path]::GetFileName($full)
                if ($name -match 'Engram|dspark') { $ssd += $bytes }
                elseif ($name -match 'mmproj') {
                    if ($settings.Vision -eq 'on') { $ram += $bytes } else { $ssd += $bytes }
                }
                else { $weights += $bytes }
            }
        }
    }
    $inRam = $settings.InRam -eq 'yes'
    if ($settings.InRam -eq 'auto') {
        $free = [int64](Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory * 1KB
        $inRam = ($weights + 9GB) -lt $free
    }
    if ($inRam) { $ram += $weights } else { $ssd += $weights }
    $reserve = 600
    if ($settings.Reserve -ne 'auto') {
        [void][int]::TryParse([string]$settings.Reserve, [ref]$reserve)
    }
    $gpu = Get-GpuMib
    $vramMib = [math]::Max(0, $gpu - $reserve)
    $ramGb = [int][math]::Round($ram / 1GB)
    $ssdGb = [int][math]::Round($ssd / 1GB)
    [pscustomobject]@{
        Total = $ramGb + $ssdGb
        Ram = $ramGb
        Ssd = $ssdGb
        Vram = [int][math]::Round($vramMib / 1024)
        Card = [int][math]::Round($gpu / 1024)
    }
}

function Read-Flag([string]$text, [string]$flag) {
    $match = [regex]::Match($text, '(?m)"' + [regex]::Escape($flag) + '",\r?\n\s*"(?!--)([^"]*)"')
    if ($match.Success) { return $match.Groups[1].Value }
    return $null
}

function Write-Flag([string]$text, [string]$flag, [string]$value) {
    $pattern = '(?m)("' + [regex]::Escape($flag) + '",\r?\n\s*")(?!--)([^"]*)(")'
    $count = [regex]::Matches($text, $pattern).Count
    if ($count -lt 1) { throw "Could not find $flag in the launch file." }
    return [regex]::Replace($text, $pattern, ('${1}' + $value + '${3}'))
}

function Add-FlagAfterMmap([string]$text, [string]$flag, [string]$value) {
    $rx = [regex]'(?m)^([ \t]*)"--mmap-experts",\r?\n\1"(?!--)[^"]*"'
    $found = @($rx.Matches($text))
    $name = [regex]::Escape($flag)
    for ($i = $found.Count - 1; $i -ge 0; $i--) {
        $item = $found[$i]
        $before = $text.Substring(0, $item.Index)
        $starts = [regex]::Matches($before, '"(?:args|args_written|user_args|args_derived)"\s*:\s*\[')
        if ($starts.Count -gt 0) {
            $start = $starts[$starts.Count - 1].Index
            $rest = $text.Substring($start)
            $end = [regex]::Match($rest, '(?m)^[ \t]*\]')
            $body = $(if ($end.Success) { $rest.Substring(0, $end.Index) } else { $rest })
            if ($body -match ('"' + $name + '"')) { continue }
        }
        $indent = $item.Groups[1].Value
        $at = $item.Index + $item.Length
        $more = $false
        if ($at -lt $text.Length -and $text[$at] -eq ',') {
            $more = $true
            $at++
        }
        $tail = $(if ($more) { ',' } else { '' })
        $insert = "`r`n$indent`"$flag`",`r`n$indent`"$value`"$tail"
        $text = $text.Insert($at, $insert)
    }
    return $text
}

function Remove-Flag([string]$text, [string]$flag) {
    $pattern = '(?m)^([ \t]*)"' + [regex]::Escape($flag) + '",\r?\n\1"(?!--)[^"]*",?\r?\n'
    $text = [regex]::Replace($text, $pattern, '')
    return [regex]::Replace($text, ',(\r?\n[ \t]*\])', '$1')
}

function Remove-Bare([string]$text, [string]$flag) {
    $name = [regex]::Escape($flag)
    $text = [regex]::Replace($text, ('(?m)^([ \t]*)"' + $name + '",\r?\n(?=\1(?:"--|\]))'), '')
    $text = [regex]::Replace($text, ('(?m)^([ \t]*)"' + $name + '"\r?\n(?=\1\])'), '')
    return [regex]::Replace($text, ',(\r?\n[ \t]*\])', '$1')
}

function Test-Bare([string]$text, [string]$flag) {
    $name = [regex]::Escape($flag)
    foreach ($key in @('args', 'args_written', 'user_args', 'args_derived')) {
        $match = [regex]::Match($text, '(?s)"' + $key + '"\s*:\s*\[(.*?)\]')
        if (-not $match.Success) { continue }
        $body = $match.Groups[1].Value
        if ($body -match ('"' + $name + '"\s*,\s*"(?!--)')) { continue }
        if ($body -match ('"' + $name + '"')) { return $true }
    }
    return $false
}

function Add-Bare([string]$text, [string]$flag) {
    if (Test-Bare $text $flag) { return $text }
    $rx = [regex]'(?m)^([ \t]*)"--mmap-experts",\r?\n\1"(?!--)[^"]*"'
    $found = @($rx.Matches($text))
    for ($i = $found.Count - 1; $i -ge 0; $i--) {
        $item = $found[$i]
        $indent = $item.Groups[1].Value
        $at = $item.Index + $item.Length
        $more = $false
        if ($at -lt $text.Length -and $text[$at] -eq ',') {
            $more = $true
            $at++
        }
        $tail = $(if ($more) { ',' } else { '' })
        $text = $text.Insert($at, "`r`n$indent`"$flag`"$tail")
    }
    return $text
}

function Set-Arg([string]$text, [string]$flag, [string]$value) {
    $text = Remove-Bare $text $flag
    if ([string]::IsNullOrWhiteSpace($value) -or $value -eq 'auto') {
        return (Remove-Flag $text $flag)
    }
    if (Read-Flag $text $flag) { $text = Write-Flag $text $flag $value }
    return (Add-FlagAfterMmap $text $flag $value)
}

function Set-Switch([string]$text, [string]$flag, [bool]$on) {
    $text = Remove-Flag $text $flag
    $text = Remove-Bare $text $flag
    if ($on) { return (Add-Bare $text $flag) }
    return $text
}

function Flag-OrAuto([string]$text, [string]$flag) {
    $value = Read-Flag $text $flag
    if ($value) { return $value }
    return 'auto'
}

function Read-EnvString([string]$text, [string]$name) {
    $match = [regex]::Match($text, '"' + [regex]::Escape($name) + '"\s*:\s*"([^"]*)"')
    if ($match.Success) { return $match.Groups[1].Value }
    return $null
}

function Read-EnvNum([string]$text, [string]$name) {
    $match = [regex]::Match($text, '"' + [regex]::Escape($name) + '"\s*:\s*"(\d+)"')
    if ($match.Success) { return $match.Groups[1].Value }
    return $null
}

function Set-EnvString([string]$text, [string]$name, [string]$value) {
    $key = '"' + $name + '"'
    if ($text -match [regex]::Escape($key)) {
        return [regex]::Replace($text, '(' + [regex]::Escape($key) + '\s*:\s*")[^"]*(")', ('${1}' + $value + '${2}'), 1)
    }
    $nl = $(if ($text.Contains("`r`n")) { "`r`n" } else { "`n" })
    $env = [regex]::Match($text, '(?m)^([ \t]*)"env"\s*:\s*\{')
    if ($env.Success) {
        $indent = $env.Groups[1].Value
        $inner = $indent + $indent
        $start = $env.Index + $env.Length
        $close = [regex]::Match($text.Substring($start), '(?m)^' + [regex]::Escape($indent) + '\}')
        if ($close.Success) {
            $at = $start + $close.Index
            $before = $text.Substring(0, $at).TrimEnd()
            if (-not $before.EndsWith(',')) { $before += ',' }
            return $before + $nl + $inner + $key + ': "' + $value + '"' + $nl + $text.Substring($at)
        }
    }
    return $text
}

function Set-EnvNum([string]$text, [string]$name, [string]$value) {
    $key = '"' + $name + '"'
    if ($text -match [regex]::Escape($key)) {
        return [regex]::Replace($text, '(' + [regex]::Escape($key) + '\s*:\s*")\d+(")', ('${1}' + $value + '${2}'))
    }
    $nl = $(if ($text.Contains("`r`n")) { "`r`n" } else { "`n" })
    $env = [regex]::Match($text, '(?m)^([ \t]*)"env"\s*:\s*\{')
    if ($env.Success) {
        $indent = $env.Groups[1].Value
        $inner = $indent + $indent
        $start = $env.Index + $env.Length
        $close = [regex]::Match($text.Substring($start), '(?m)^' + [regex]::Escape($indent) + '\}')
        if ($close.Success) {
            $at = $start + $close.Index
            $before = $text.Substring(0, $at).TrimEnd()
            if (-not $before.EndsWith(',')) { $before += ',' }
            return $before + $nl + $inner + $key + ': "' + $value + '"' + $nl + $text.Substring($at)
        }
    }
    $indent = '  '
    $found = [regex]::Match($text, '(?m)^([ \t]+)"')
    if ($found.Success) { $indent = $found.Groups[1].Value }
    $inner = $indent + $indent
    $trim = $text.TrimEnd()
    $body = $trim.Substring(0, $trim.Length - 1).TrimEnd()
    if (-not $body.EndsWith(',')) { $body += ',' }
    $block = "$nl$indent`"env`": {$nl$inner$key`: `"$value`"$nl$indent}"
    return $body + $block + "$nl}"
}

function Read-JsonInt([string]$text, [string]$name) {
    $match = [regex]::Match($text, '"' + [regex]::Escape($name) + '"\s*:\s*(\d+)')
    if ($match.Success) { return $match.Groups[1].Value }
    return $null
}

function Set-JsonInt([string]$text, [string]$name, [string]$value) {
    $pattern = '"' + [regex]::Escape($name) + '"\s*:\s*\d+'
    if ([regex]::IsMatch($text, $pattern)) {
        return [regex]::Replace($text, $pattern, ('"' + $name + '": ' + $value), 1)
    }
    $nl = $(if ($text.Contains("`r`n")) { "`r`n" } else { "`n" })
    $anchor = [regex]::Match($text, '(?m)^([ \t]*)"arch"\s*:')
    if ($anchor.Success) {
        $line = $anchor.Groups[1].Value + '"' + $name + '": ' + $value + ',' + $nl
        return $text.Insert($anchor.Index, $line)
    }
    return $text
}

function Read-Sampling([string]$text, [string]$name) {
    $block = [regex]::Match($text, '"sampling"\s*:\s*\{[^}]*\}')
    if (-not $block.Success) { return $null }
    $match = [regex]::Match($block.Value, '"' + [regex]::Escape($name) + '"\s*:\s*(-?\d+(?:\.\d+)?)')
    if ($match.Success) { return $match.Groups[1].Value }
    return $null
}

function Set-Sampling([string]$text, [string]$name, [string]$value) {
    $match = [regex]::Match($text, '"sampling"\s*:\s*\{[^}]*\}')
    if (-not $match.Success) { return $text }
    $block = $match.Value
    $nl = $(if ($block.Contains("`r`n")) { "`r`n" } else { "`n" })
    $key = '"' + [regex]::Escape($name) + '"\s*:\s*-?\d+(?:\.\d+)?'
    $omit = [string]::IsNullOrWhiteSpace($value) -or $value -eq 'auto' -or $value -eq 'off'
    if ($omit) {
        if (-not [regex]::IsMatch($block, $key)) { return $text }
        $linePattern = '(?m)^[ \t]*' + $key + '[ \t]*,?[ \t]*\r?\n'
        $line = [regex]::Match($block, $linePattern)
        if ($line.Success) {
            $hadComma = $line.Value -match ','
            $block = $block.Remove($line.Index, $line.Length)
            if (-not $hadComma) {
                $block = [regex]::Replace($block, ',(\s*)\}', { param($m) $m.Groups[1].Value + '}' }, 1)
            }
        }
        return $text.Remove($match.Index, $match.Length).Insert($match.Index, $block)
    }
    if ([regex]::IsMatch($block, $key)) {
        $block = [regex]::Replace($block, $key, ('"' + $name + '": ' + $value), 1)
        return $text.Remove($match.Index, $match.Length).Insert($match.Index, $block)
    }
    $indent = '    '
    $found = [regex]::Match($block, '(?m)^([ \t]+)"')
    if ($found.Success) { $indent = $found.Groups[1].Value }
    $body = $block.TrimEnd()
    $body = $body.Substring(0, $body.Length - 1).TrimEnd()
    if (-not $body.EndsWith(',')) { $body += ',' }
    $close = $indent.Substring(0, [Math]::Max(0, $indent.Length - 2))
    $block = $body + $nl + $indent + '"' + $name + '": ' + $value + $nl + $close + '}'
    return $text.Remove($match.Index, $match.Length).Insert($match.Index, $block)
}

function Read-JsonString([string]$text, [string]$name) {
    $match = [regex]::Match($text, '"' + [regex]::Escape($name) + '"\s*:\s*"((?:\\.|[^"\\])*)"')
    if ($match.Success) { return $match.Groups[1].Value.Replace('\"', '"').Replace('\\', '\') }
    return $null
}

function Set-JsonString([string]$text, [string]$name, [string]$value) {
    $pattern = '"' + [regex]::Escape($name) + '"\s*:\s*"(?:\\.|[^"\\])*"'
    $omit = [string]::IsNullOrWhiteSpace($value) -or $value -eq 'auto'
    if ($omit) {
        if (-not [regex]::IsMatch($text, $pattern)) { return $text }
        $linePattern = '(?m)^[ \t]*' + $pattern + '[ \t]*,?[ \t]*\r?\n'
        $line = [regex]::Match($text, $linePattern)
        if (-not $line.Success) { return $text }
        $hadComma = $line.Value -match ','
        $text = $text.Remove($line.Index, $line.Length)
        if (-not $hadComma) {
            $text = [regex]::Replace($text, ',(\s*)\}', { param($m) $m.Groups[1].Value + '}' }, 1)
        }
        return $text
    }
    $esc = $value.Replace('\', '\\').Replace('"', '\"')
    $written = '"' + $name + '": "' + $esc + '"'
    if ([regex]::IsMatch($text, $pattern)) {
        return [regex]::Replace($text, $pattern, $written, 1)
    }
    $nl = $(if ($text.Contains("`r`n")) { "`r`n" } else { "`n" })
    $anchor = [regex]::Match($text, '(?m)^([ \t]*)"arch"\s*:')
    if ($anchor.Success) {
        $line = $anchor.Groups[1].Value + $written + ',' + $nl
        return $text.Insert($anchor.Index, $line)
    }
    return $text
}

function Drop-LaunchSet([string]$text, [string[]]$flags) {
    $match = [regex]::Match($text, '(?s)("launch_set"\s*:\s*\[)(.*?)(\])')
    if (-not $match.Success) { return $text }
    $body = $match.Groups[2].Value
    foreach ($flag in $flags) {
        $body = [regex]::Replace($body, '(?m)^[ \t]*"' + [regex]::Escape($flag) + '",?\r?\n', '')
    }
    $body = [regex]::Replace($body, ',(\s*)$', { param($m) $m.Groups[1].Value })
    return $text.Remove($match.Groups[2].Index, $match.Groups[2].Length).Insert($match.Groups[2].Index, $body)
}

function Set-SharedOutput([string]$configPath, [string]$value) {
    $shared = Join-Path (Split-Path -Parent $configPath) ([IO.Path]::GetFileNameWithoutExtension($configPath) + '.shared-settings.json')
    if (Test-Path -LiteralPath $shared) {
        $body = Set-JsonInt ([IO.File]::ReadAllText($shared)) 'max_tokens' $value
        [IO.File]::WriteAllText($shared, $body)
        return
    }
    [IO.File]::WriteAllText($shared, "{`r`n `"max_tokens`": $value`r`n}`r`n")
}

function Get-Settings([string]$path) {
    $text = [IO.File]::ReadAllText($path)
    $mmap = Read-Flag $text '--mmap-experts'
    $parallel = Read-Flag $text '--parallel'
    $promptThreads = Read-Flag $text '--threads'
    $cache = Read-EnvNum $text 'STRATA_DS4_SLOT_GB'
    $cacheRam = Read-EnvNum $text 'STRATA_DS4_SLOT_CAP'
    [pscustomobject]@{
        Text = $text
        Context = Read-Flag $text '--max-context'
        Threads = Read-Flag $text '--cpu-threads'
        Reserve = $(if (Read-Flag $text '--reserve-mib') { Read-Flag $text '--reserve-mib' } else { 'auto' })
        Experts = Read-Flag $text '--experts'
        InRam = $(switch ($mmap) { 'off' { 'yes' } 'auto' { 'auto' } default { 'no' } })
        Vision = $(if ((Read-Flag $text '--vision') -eq 'on') { 'on' } else { 'off' })
        DSpark = $(if (Read-Flag $text '--dspark') { Read-Flag $text '--dspark' } else { 'auto' })
        DSparkConf = $(if (Read-Flag $text '--dspark-conf') { Read-Flag $text '--dspark-conf' } else { '0.65' })
        Parallel = $(if ($parallel) { $parallel } else { '1' })
        PromptThreads = $(if ($promptThreads) { $promptThreads } else { 'off' })
        CacheGb = $(if ($cache) { $cache } else { '16' })
        CacheRam = $(if ($cacheRam) { $cacheRam } else { '2' })
        Gpus = $(Flag-OrAuto $text '--gpus')
        Tp = $(Flag-OrAuto $text '--tp')
        VramExperts = $(Flag-OrAuto $text '--vram-experts')
        PrefillChunk = $(Flag-OrAuto $text '--prefill-chunk')
        SsdCache = $(Flag-OrAuto $text '--ssd-cache')
        SsdPolicy = $(Flag-OrAuto $text '--ssd-policy')
        ExpertCache = $(if (Test-Bare $text '--no-expert-cache') { 'off' } else { 'on' })
        ExpertProfile = $((Flag-OrAuto $text '--expert-profile').Replace('\\', '\').Replace('\"', '"'))
        ProfileReadonly = $(if (Test-Bare $text '--profile-readonly') { 'on' } else { 'off' })
        DSparkBlock = $(Flag-OrAuto $text '--dspark-block')
        DSparkDepth = $(Flag-OrAuto $text '--dspark-depth')
        VisionHome = $(if (Test-Bare $text '--vision-resident') { 'GPU' } else { 'RAM' })
        VisionLazy = $(if (Test-Bare $text '--vision-lazy') { 'on' } else { 'off' })
        Temperature = $(if (Read-Sampling $text 'temperature') { Read-Sampling $text 'temperature' } else { '1.0' })
        TopP = $(if (Read-Sampling $text 'top_p') { Read-Sampling $text 'top_p' } else { '1.0' })
        MinP = $(if (Read-Sampling $text 'min_p') { Read-Sampling $text 'min_p' } else { '0' })
        TopK = $(if (Read-Sampling $text 'top_k') { Read-Sampling $text 'top_k' } else { 'off' })
        FrequencyPenalty = $(if (Read-Sampling $text 'frequency_penalty') { Read-Sampling $text 'frequency_penalty' } else { '0' })
        PresencePenalty = $(if (Read-Sampling $text 'presence_penalty') { Read-Sampling $text 'presence_penalty' } else { '0' })
        RepetitionPenalty = $(if (Read-Sampling $text 'repetition_penalty') { Read-Sampling $text 'repetition_penalty' } else { '1' })
        Seed = $(if (Read-Sampling $text 'seed') { Read-Sampling $text 'seed' } elseif (Read-Flag $text '--seed') { Read-Flag $text '--seed' } else { 'auto' })
        ReasoningEffort = $(if (Read-JsonString $text 'reasoning_effort') { Read-JsonString $text 'reasoning_effort' } else { 'max' })
        Stop = $(if (Read-JsonString $text 'stop') { Read-JsonString $text 'stop' } else { 'auto' })
        LayerSplit = $(Flag-OrAuto $text '--layer-split')
        Window = $(Flag-OrAuto $text '--window')
        Verbose = $(if (Test-Bare $text '--verbose') { 'on' } else { 'off' })
        ReasoningBudget = $(if (Read-JsonInt $text 'reasoning_budget_tokens') { Read-JsonInt $text 'reasoning_budget_tokens' } else { '32768' })
        MaxTokens = $(if (Read-JsonInt $text 'max_tokens') { Read-JsonInt $text 'max_tokens' } else { '131072' })
        ArenaPin = $(if ((Read-EnvString $text 'DS4_COPY_PIN') -eq '0') { 'off' } else { 'on' })
        IdleMinutes = $(if ($idle = Read-JsonInt $text 'idle_unload_s') { if ([int]$idle -le 0) { 'off' } else { [string]([int]([int]$idle / 60)) } } else { 'off' })
    }
}

function Save-Settings($model, $settings) {
    $mmap = $(switch ($settings.InRam) { 'yes' { 'off' } 'auto' { 'auto' } default { 'on' } })
    $text = $settings.Text
    $text = Write-Flag $text '--max-context' $settings.Context
    $text = Write-Flag $text '--cpu-threads' $settings.Threads
    if ($settings.Reserve -eq 'auto') { $text = Remove-Flag $text '--reserve-mib' }
    elseif (Read-Flag $text '--reserve-mib') { $text = Write-Flag $text '--reserve-mib' $settings.Reserve }
    else { $text = Add-FlagAfterMmap $text '--reserve-mib' $settings.Reserve }
    $text = Write-Flag $text '--experts' $settings.Experts
    $text = Write-Flag $text '--mmap-experts' $mmap
    $text = Set-Arg $text '--vision' $settings.Vision
    $text = Set-Arg $text '--dspark' $settings.DSpark
    $text = Set-Arg $text '--dspark-conf' $settings.DSparkConf
    if ($settings.Parallel -eq '1') { $text = Remove-Flag $text '--parallel' }
    elseif (Read-Flag $text '--parallel') { $text = Write-Flag $text '--parallel' $settings.Parallel }
    else { $text = Add-FlagAfterMmap $text '--parallel' $settings.Parallel }
    if (Read-Flag $text '--threads') { $text = Write-Flag $text '--threads' $settings.PromptThreads }
    elseif ($settings.PromptThreads -eq 'on') { $text = Add-FlagAfterMmap $text '--threads' 'on' }
    $text = Set-EnvString $text 'DS4_COPY_PIN' $(if ($settings.ArenaPin -eq 'off') { '0' } else { '1' })
    $text = Set-EnvNum $text 'STRATA_DS4_SLOT_GB' $settings.CacheGb
    $text = Set-EnvNum $text 'STRATA_DS4_SLOT_CAP' $settings.CacheRam
    $text = Set-Arg $text '--gpus' $settings.Gpus
    $text = Set-Arg $text '--tp' $settings.Tp
    $text = Set-Arg $text '--vram-experts' $settings.VramExperts
    $text = Set-Arg $text '--prefill-chunk' $settings.PrefillChunk
    $text = Set-Arg $text '--ssd-cache' $settings.SsdCache
    $text = Set-Arg $text '--ssd-policy' $settings.SsdPolicy
    $text = Set-Switch $text '--no-expert-cache' ($settings.ExpertCache -eq 'off')
    $profile = $settings.ExpertProfile
    if ($profile -and $profile -ne 'auto') { $profile = $profile.Replace('\', '\\').Replace('"', '\"') }
    $text = Set-Arg $text '--expert-profile' $profile
    $text = Set-Switch $text '--profile-readonly' ($settings.ProfileReadonly -eq 'on')
    $text = Set-Arg $text '--dspark-block' $settings.DSparkBlock
    $text = Set-Arg $text '--dspark-depth' $settings.DSparkDepth
    $text = Set-Switch $text '--vision-resident' ($settings.VisionHome -eq 'GPU')
    $text = Set-Switch $text '--vision-lazy' ($settings.VisionLazy -eq 'on')
    $text = Set-Arg $text '--temperature' 'auto'
    $text = Set-Arg $text '--seed' 'auto'
    $text = Set-Sampling $text 'temperature' $settings.Temperature
    $text = Set-Sampling $text 'top_p' $settings.TopP
    $text = Set-Sampling $text 'min_p' $settings.MinP
    $text = Set-Sampling $text 'top_k' $settings.TopK
    $text = Set-Sampling $text 'frequency_penalty' $settings.FrequencyPenalty
    $text = Set-Sampling $text 'presence_penalty' $settings.PresencePenalty
    $text = Set-Sampling $text 'repetition_penalty' $settings.RepetitionPenalty
    $text = Set-Sampling $text 'seed' $settings.Seed
    $text = Set-JsonString $text 'reasoning_effort' $settings.ReasoningEffort
    $text = Set-JsonString $text 'stop' $(if ($settings.Stop -eq 'auto') { $null } else { $settings.Stop })
    $text = Set-Arg $text '--layer-split' $settings.LayerSplit
    $text = Set-Arg $text '--window' $settings.Window
    $text = Set-Switch $text '--verbose' ($settings.Verbose -eq 'on')
    $idleSeconds = $(if ($settings.IdleMinutes -eq 'off' -or [int]$settings.IdleMinutes -le 0) { '0' } else { [string]([int]$settings.IdleMinutes * 60) })
    $text = Set-JsonInt $text 'idle_unload_s' $idleSeconds
    $text = Set-JsonInt $text 'reasoning_budget_tokens' $settings.ReasoningBudget
    $text = Set-JsonInt $text 'max_tokens' $settings.MaxTokens
    $text = Drop-LaunchSet $text @(
        '--max-context', '--cpu-threads', '--reserve-mib', '--experts', '--mmap-experts',
        '--vision', '--vision-lazy', '--prefill-chunk', '--parallel', '--threads',
        '--dspark', '--dspark-conf', '--gpus', '--tp', '--vram-experts', '--ssd-cache',
        '--ssd-policy', '--expert-profile', '--dspark-block', '--dspark-depth',
        '--temperature', '--seed', '--layer-split', '--window'
    )
    [IO.File]::WriteAllText($model.Config, $text)
    Set-SharedOutput $model.Config $settings.MaxTokens
}

function Read-Reserve([string]$current) {
    $entered = Read-Host "VRAM reserve in MiB, or auto [$current]"
    if ([string]::IsNullOrWhiteSpace($entered)) { return $current }
    if ($entered.Trim().ToLowerInvariant() -eq 'auto') { return 'auto' }
    $number = 0
    if (-not [int]::TryParse($entered, [ref]$number) -or $number -lt 0) {
        Write-Host 'Enter a whole number, or auto. Kept the current value.'
        return $current
    }
    return "$number"
}

function Read-Number([string]$label, [string]$current) {
    $entered = Read-Host "$label [$current]"
    if ([string]::IsNullOrWhiteSpace($entered)) { return $current }
    $number = 0
    if (-not [int]::TryParse($entered, [ref]$number) -or $number -lt 1) {
        Write-Host 'Enter a whole number above 0. Kept the current value.'
        return $current
    }
    return "$number"
}

function Read-Float([string]$label, [string]$current, [double]$min, [double]$max) {
    $entered = Read-Host "$label from $min to $max [$current]"
    if ([string]::IsNullOrWhiteSpace($entered)) { return $current }
    $number = 0.0
    $styles = [Globalization.NumberStyles]::Float
    $culture = [Globalization.CultureInfo]::InvariantCulture
    $parsed = [double]::TryParse($entered, $styles, $culture, [ref]$number)
    if (-not $parsed) { $parsed = [double]::TryParse($entered, [ref]$number) }
    if (-not $parsed -or $number -lt $min -or $number -gt $max) {
        Write-Host "Enter a number from $min to $max. Kept the current value."
        return $current
    }
    return $number.ToString('0.####', $culture)
}

function Read-Decimal([string]$label, [string]$current) {
    $entered = Read-Host "$label from 0 to 1 [$current]"
    if ([string]::IsNullOrWhiteSpace($entered)) { return $current }
    $number = 0.0
    $styles = [Globalization.NumberStyles]::Float
    $culture = [Globalization.CultureInfo]::InvariantCulture
    $parsed = [double]::TryParse($entered, $styles, $culture, [ref]$number)
    if (-not $parsed) { $parsed = [double]::TryParse($entered, [ref]$number) }
    if (-not $parsed -or $number -lt 0 -or $number -gt 1) {
        Write-Host 'Enter a number from 0 to 1. Kept the current value.'
        return $current
    }
    return $number.ToString('0.##', $culture)
}

function Read-Optional([string]$label, [string]$current) {
    $entered = Read-Host "$label, or auto [$current]"
    if ([string]::IsNullOrWhiteSpace($entered)) { return $current }
    if ($entered.Trim().ToLowerInvariant() -eq 'auto') { return 'auto' }
    $number = 0
    if (-not [int]::TryParse($entered, [ref]$number) -or $number -lt 0) {
        Write-Host 'Enter a whole number, or auto. Kept the current value.'
        return $current
    }
    return "$number"
}

function Read-Text([string]$label, [string]$current) {
    $entered = Read-Host "$label, or auto [$current]"
    if ([string]::IsNullOrWhiteSpace($entered)) { return $current }
    $value = $entered.Trim()
    if ($value.ToLowerInvariant() -eq 'auto') { return 'auto' }
    return $value
}

function Next-Policy([string]$current) {
    switch ($current) {
        'auto' { return 'lru' }
        'lru' { return 'lfu' }
        'lfu' { return 'lfulru' }
        default { return 'auto' }
    }
}

function Next-InRam([string]$current) {
    switch ($current) {
        'yes' { return 'auto' }
        'auto' { return 'no' }
        default { return 'yes' }
    }
}

function Next-DSpark([string]$current) {
    switch ($current) {
        'auto' { return 'on' }
        'on' { return 'none' }
        default { return 'auto' }
    }
}

function Get-ListenerPid {
    $conn = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($conn) { return [int]$conn.OwningProcess }
    return 0
}

function Stop-RunningModel {
    $ids = New-Object System.Collections.Generic.List[int]
    $owner = Get-ListenerPid
    if ($owner) { $ids.Add($owner) }
    Get-CimInstance Win32_Process | Where-Object {
        $_.Name -eq 'strata-dsv41.exe' -or $_.Name -eq 'ds41_generate.exe' -or
        ($_.CommandLine -and $_.CommandLine -match 'serve\.server|serve_ds41\.py')
    } | ForEach-Object { $ids.Add([int]$_.ProcessId) }
    if (Test-Path $PidFile) {
        $saved = 0
        if ([int]::TryParse((Get-Content $PidFile -Raw).Trim(), [ref]$saved) -and $saved -gt 0) { $ids.Add($saved) }
    }
    $ids = @($ids | Where-Object { $_ -gt 0 } | Select-Object -Unique)
    foreach ($id in $ids) {
        & taskkill.exe /PID $id /T /F 2>$null | Out-Null
    }
    Start-Sleep -Seconds 2
    Remove-Item $PidFile -Force -ErrorAction SilentlyContinue
}

function Test-EngineRunning {
    return [bool](Get-CimInstance Win32_Process -Filter "Name = 'strata-dsv41.exe'" -ErrorAction SilentlyContinue | Select-Object -First 1)
}

function Receive-Follows($follows) {
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($follow in $follows) {
        foreach ($line in @(Read-LogFollow $follow)) {
            Write-Host $line
            $lines.Add([string]$line)
        }
    }
    return $lines
}

function Get-EnginePid {
    $proc = Get-CimInstance Win32_Process -Filter "Name = 'strata-dsv41.exe'" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($proc) { return [int]$proc.ProcessId }
    return 0
}

function Set-EngineHold([int]$processId, [bool]$resume) {
    if (-not ('EngineHold' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class EngineHold {
    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool CloseHandle(IntPtr handle);
    [DllImport("ntdll.dll")]
    public static extern int NtSuspendProcess(IntPtr handle);
    [DllImport("ntdll.dll")]
    public static extern int NtResumeProcess(IntPtr handle);
    public static int Hold(int pid, bool resume) {
        IntPtr handle = OpenProcess(0x0800, false, pid);
        if (handle == IntPtr.Zero) return Marshal.GetLastWin32Error();
        int status = resume ? NtResumeProcess(handle) : NtSuspendProcess(handle);
        CloseHandle(handle);
        return status;
    }
}
'@
    }
    return [EngineHold]::Hold($processId, $resume)
}

function Test-SlotSavedLine([string]$line) {
    return $line -match 'ds4 slots: wrote \d+ conversation'
}

function Confirm-SavedSlots([string]$line) {
    $expected = 0
    if ($line -match '(\d+) there in all') { $expected = [int]$Matches[1] }
    $names = @()
    $sizes = @()
    $bins = @(Get-ChildItem -LiteralPath $SlotDir -Filter 'slot-*.bin' -File -ErrorAction SilentlyContinue | Sort-Object Name)
    $tmp = @(Get-ChildItem -LiteralPath $SlotDir -Filter '*.tmp' -File -ErrorAction SilentlyContinue)
    if ($tmp.Count -gt 0) { return $false }
    if ($expected -gt 0 -and $bins.Count -lt $expected) { return $false }
    foreach ($bin in $bins) {
        $names += $bin.Name
        $sizes += [int64]$bin.Length
    }
    Start-Sleep -Milliseconds 400
    $again = @(Get-ChildItem -LiteralPath $SlotDir -Filter 'slot-*.bin' -File -ErrorAction SilentlyContinue | Sort-Object Name)
    $tmp = @(Get-ChildItem -LiteralPath $SlotDir -Filter '*.tmp' -File -ErrorAction SilentlyContinue)
    if ($tmp.Count -gt 0 -or $again.Count -ne $bins.Count) { return $false }
    for ($i = 0; $i -lt $again.Count; $i++) {
        if ($again[$i].Name -ne $names[$i] -or [int64]$again[$i].Length -ne $sizes[$i]) { return $false }
    }
    return $true
}

function Start-UnloadRequest([string]$key) {
    $rs = [runspacefactory]::CreateRunspace()
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript({
        param($port, $apiKey)
        try {
            $reply = Invoke-RestMethod -Method Post -Uri "http://127.0.0.1:$port/v1/unload?wait=300" -Headers @{ Authorization = "Bearer $apiKey" } -Body '{}' -ContentType 'application/json' -TimeoutSec 3700
            return "status=$($reply.status)"
        } catch {
            return "error=$($_.Exception.Message)"
        }
    }).AddArgument($Port).AddArgument($key)
    return @{ Ps = $ps; Handle = $ps.BeginInvoke(); Runspace = $rs }
}

function Stop-SavedModel($model, [string]$key, $follows) {
    Write-Host ''
    if (-not (Test-EngineRunning)) {
        Write-Host 'The model is not loaded. There is nothing to save.'
        return $false
    }
    Write-Host 'Saving every conversation. The model stays loaded for 20 seconds after the save starts.'
    $request = Start-UnloadRequest $key
    $wrote = $false
    $deadline = [datetime]::UtcNow.AddSeconds(3600)
    try {
        while (-not $request.Handle.IsCompleted -and [datetime]::UtcNow -lt $deadline) {
            foreach ($line in @(Receive-Follows $follows)) {
                if ((Test-SlotSavedLine $line) -or $line -match 'conversations saved') { $wrote = $true }
            }
            Start-Sleep -Milliseconds 50
        }
        foreach ($line in @(Receive-Follows $follows)) {
            if ((Test-SlotSavedLine $line) -or $line -match 'conversations saved') { $wrote = $true }
        }
        if ($request.Handle.IsCompleted) {
            $result = [string]$request.Ps.EndInvoke($request.Handle)
            if ($result) { Write-Host $result }
            if ($result -match 'status=not loaded') {
                Write-Host 'The model is not loaded. There is nothing to save.'
                return $false
            }
        }
        if (-not $wrote) {
            if (Test-EngineRunning) {
                Write-Host 'The slot files were not written. The model is still loaded.'
            } else {
                Write-Host 'The engine exited before it wrote the slot files.'
            }
            return $false
        }
        if (Test-EngineRunning) {
            Write-Host 'The save finished and the engine is still running, so it was left loaded.'
            return $false
        }
        Write-Host 'Closing the server.'
        Stop-RunningModel
        Clear-StandbyCache
        return $true
    } finally {
        if (-not $request.Handle.IsCompleted) { $request.Ps.Stop() | Out-Null }
        $request.Ps.Dispose()
        $request.Runspace.Close()
        $request.Runspace.Dispose()
    }
}

function Clear-StandbyCache {
    Write-Host 'Clearing the standby cache.'
    $script = Join-Path $env:TEMP 'strata-clear-standby.ps1'
    @'
$ErrorActionPreference = "Stop"
Add-Type -TypeDefinition @"
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
public static class StandbyPurge {
    [StructLayout(LayoutKind.Sequential)]
    struct LUID { public uint Low; public int High; }
    [StructLayout(LayoutKind.Sequential)]
    struct LUID_AND_ATTRIBUTES { public LUID Luid; public uint Attributes; }
    [StructLayout(LayoutKind.Sequential)]
    struct TOKEN_PRIVILEGES { public uint PrivilegeCount; public LUID_AND_ATTRIBUTES Privileges; }
    [DllImport("advapi32.dll", SetLastError = true)]
    static extern bool OpenProcessToken(IntPtr ProcessHandle, uint DesiredAccess, out IntPtr TokenHandle);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool LookupPrivilegeValue(string lpSystemName, string lpName, out LUID lpLuid);
    [DllImport("advapi32.dll", SetLastError = true)]
    static extern bool AdjustTokenPrivileges(IntPtr TokenHandle, bool DisableAllPrivileges, ref TOKEN_PRIVILEGES NewState, int BufferLength, IntPtr PreviousState, IntPtr ReturnLength);
    [DllImport("ntdll.dll")]
    static extern int NtSetSystemInformation(int SystemInformationClass, ref int SystemInformation, int SystemInformationLength);
    public static string Run() {
        IntPtr token;
        if (!OpenProcessToken(Process.GetCurrentProcess().Handle, 0x0020 | 0x0008, out token))
            return "Could not open the process token (" + Marshal.GetLastWin32Error() + ").";
        LUID luid;
        if (!LookupPrivilegeValue(null, "SeProfileSingleProcessPrivilege", out luid))
            return "Could not look up the profile privilege (" + Marshal.GetLastWin32Error() + ").";
        TOKEN_PRIVILEGES tp = new TOKEN_PRIVILEGES();
        tp.PrivilegeCount = 1;
        tp.Privileges.Luid = luid;
        tp.Privileges.Attributes = 2;
        if (!AdjustTokenPrivileges(token, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero))
            return "Could not enable the profile privilege (" + Marshal.GetLastWin32Error() + ").";
        if (Marshal.GetLastWin32Error() == 1300)
            return "This window is not running as administrator.";
        int cmd = 4;
        int status = NtSetSystemInformation(80, ref cmd, 4);
        return status == 0 ? "Standby list cleared." : "The clear failed (status " + status + ").";
    }
}
"@
$me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { exit 2 }
$result = [StandbyPurge]::Run()
Write-Host $result
if ($result -ne "Standby list cleared.") { exit 1 }
'@ | Set-Content -LiteralPath $script -Encoding UTF8
    try {
        $me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
        if ($me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script
            return
        }
        $proc = Start-Process -FilePath powershell.exe -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ArgumentList @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script
        )
        if ($proc.ExitCode -eq 0) {
            Write-Host 'Standby list cleared.'
        } else {
            Write-Host "The standby clear did not finish (exit $($proc.ExitCode))."
        }
    } catch {
        Write-Host 'The standby clear was not run. Accept the administrator prompt to clear it.'
    } finally {
        Remove-Item -LiteralPath $script -Force -ErrorAction SilentlyContinue
    }
}

function Start-Model($model) {
    if (Get-ListenerPid) { Stop-RunningModel }
    $outLog = Join-Path $env:TEMP 'strata-launcher.out.log'
    $errLog = Join-Path $env:TEMP 'strata-launcher.err.log'
    $cmdFile = Join-Path $env:TEMP 'strata-start.cmd'
    $pythonExe = $Python
    $work = $WorkDir
    $launch = "`"$pythonExe`" -m serve.server --engine strata --config `"$($model.Config)`" --host 0.0.0.0 --port $Port > `"$outLog`" 2> `"$errLog`""
    @(
        '@echo off',
        'set PYTHONUTF8=1',
        'set PYTHONNOUSERSITE=1',
        "cd /d `"$work`"",
        $launch
    ) | Set-Content -Path $cmdFile -Encoding ASCII
    $proc = Start-Process -FilePath $cmdFile -WindowStyle Hidden -PassThru
    Set-Content -Path $PidFile -Value $proc.Id
    return $proc
}

function Get-ApiKey([string]$path) {
    $cfg = Get-Content -Raw $path | ConvertFrom-Json
    return [string]$cfg.api_key
}

function Get-Metrics([string]$key) {
    try {
        return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/metrics" -Headers @{ Authorization = "Bearer $key" } -TimeoutSec 3
    } catch {
        return $null
    }
}

function New-LogFollow([string]$path) {
    $pos = [int64]0
    if (Test-Path -LiteralPath $path) { $pos = (Get-Item -LiteralPath $path).Length }
    return [pscustomobject]@{ Path = $path; Pos = $pos }
}

function Read-LogFollow($follow) {
    if (-not (Test-Path -LiteralPath $follow.Path)) { return @() }
    $stream = $null
    try {
        $stream = [IO.File]::Open($follow.Path, 'Open', 'Read', 'ReadWrite')
        if ($follow.Pos -gt $stream.Length) { $follow.Pos = $stream.Length }
        [void]$stream.Seek($follow.Pos, 'Begin')
        $reader = New-Object IO.StreamReader($stream)
        $text = $reader.ReadToEnd()
        $follow.Pos = $stream.Position
        $reader.Dispose()
        $stream = $null
    } catch {
        return @()
    } finally {
        if ($stream) { $stream.Dispose() }
    }
    if ([string]::IsNullOrEmpty($text)) { return @() }
    return @($text -split "`r?`n" | Where-Object { $_ -ne '' })
}

function Show-Stats($model, $settings, $proc) {
    $key = Get-ApiKey $model.Config
    $cfg = Get-Content -Raw $model.Config | ConvertFrom-Json
    $engineLog = [string]$cfg.log
    $follows = @(
        (New-LogFollow $engineLog),
        (New-LogFollow (Join-Path $env:TEMP 'strata-launcher.out.log')),
        (New-LogFollow (Join-Path $env:TEMP 'strata-launcher.err.log'))
    )
    Write-Host 'Starting. The engine log prints here while it runs.'
    Write-Host $engineLog
    Write-Host 'Q starts the save, waits 20 seconds while the model stays loaded, then unloads.'
    Write-Host ''
    $next = [datetime]::MinValue
    while ($true) {
        if ($proc.HasExited) {
            Write-Host ''
            Write-Host 'The server process stopped.'
            $errLog = Join-Path $env:TEMP 'strata-launcher.err.log'
            if (Test-Path $errLog) { Get-Content $errLog -Tail 8 | ForEach-Object { Write-Host $_ } }
            Read-Host 'Press Enter'
            return
        }
        foreach ($follow in $follows) {
            foreach ($line in @(Read-LogFollow $follow)) { Write-Host $line }
        }
        if ([datetime]::UtcNow -ge $next) {
            $next = [datetime]::UtcNow.AddSeconds(5)
            $m = Get-Metrics $key
            $os = Get-CimInstance Win32_OperatingSystem
            $freeGb = [math]::Round($os.FreePhysicalMemory / 1MB, 1)
            if (-not $m) {
                Write-Host ("-- loading    RAM free {0} GB --" -f $freeGb)
            } else {
                $live = $m.live
                $state = [string]$live.state
                if (-not $state) { $state = 'starting' }
                $speed = ''
                if ($live.tok_s) { $speed = "  {0} tok/s" -f $live.tok_s }
                $gpuText = ''
                $gpu = $m.hardware
                $one = @($gpu.gpus) | Select-Object -First 1
                if ($one) { $gpuText = "  GPU {0}% {1}/{2} MiB" -f $one.util, $one.mem_used, $one.mem_total }
                Write-Host ("-- {0}{1}{2}  RAM free {3} GB --" -f $state, $speed, $gpuText, $freeGb)
            }
        }
        if ([Console]::KeyAvailable) {
            $keyPress = [Console]::ReadKey($true)
            if ($keyPress.Key -eq 'Q') {
                $closed = $false
                try { $closed = Stop-SavedModel $model $key $follows } catch { Write-Host $_.Exception.Message }
                if ($closed) { exit }
            }
        }
        Start-Sleep -Milliseconds 200
    }
}

function Choose-Value {
    param(
        [string]$Title,
        [string]$About,
        [string]$Current,
        [object[]]$Options,
        [ValidateSet('none', 'number', 'decimal', 'text', 'float')]
        [string]$Extra = 'none',
        [int]$NumberMin = 0,
        [double]$FloatMin = 0,
        [double]$FloatMax = 2
    )
    while ($true) {
        Clear-Host
        Write-Host $Title
        Write-Host $About
        Write-Host ''
        Write-Host "Current: $Current"
        Write-Host ''
        for ($i = 0; $i -lt $Options.Count; $i++) {
            $mark = $(if ([string]$Options[$i].Value -eq [string]$Current) { '  *' } else { '' })
            Write-Host ("{0,2}  {1}{2}" -f ($i + 1), $Options[$i].Label, $mark)
            if ($Options[$i].Note) { Write-Host ("    {0}" -f $Options[$i].Note) }
        }
        Write-Host ''
        if ($Extra -eq 'number') { Write-Host 'N  Type a whole number' }
        elseif ($Extra -eq 'decimal') { Write-Host 'N  Type a number from 0 to 1' }
        elseif ($Extra -eq 'float') { Write-Host "N  Type a number from $FloatMin to $FloatMax" }
        elseif ($Extra -eq 'text') { Write-Host 'T  Type a value' }
        Write-Host 'B  Back'
        $choice = (Read-Host 'Choose').Trim()
        if ([string]::IsNullOrWhiteSpace($choice) -or $choice.ToUpperInvariant() -eq 'B') { return $Current }
        $pick = 0
        if ([int]::TryParse($choice, [ref]$pick) -and $pick -ge 1 -and $pick -le $Options.Count) {
            return [string]$Options[$pick - 1].Value
        }
        if ($Extra -eq 'number' -and $choice.ToUpperInvariant() -eq 'N') {
            return (Read-Optional $Title $Current)
        }
        if ($Extra -eq 'decimal' -and $choice.ToUpperInvariant() -eq 'N') {
            return (Read-Decimal $Title $Current)
        }
        if ($Extra -eq 'float' -and $choice.ToUpperInvariant() -eq 'N') {
            return (Read-Float $Title $Current $FloatMin $FloatMax)
        }
        if ($Extra -eq 'text' -and $choice.ToUpperInvariant() -eq 'T') {
            return (Read-Text $Title $Current)
        }
        if ($Extra -eq 'number') {
            $number = 0
            if ([int]::TryParse($choice, [ref]$number) -and $number -ge $NumberMin) { return "$number" }
        }
        Write-Host 'That is not one of the choices.'
        Start-Sleep -Seconds 1
    }
}

function Show-Item([int]$n, [string]$name, [string]$value) {
    Write-Host ("{0,2}  {1,-22} {2}" -f $n, $name, $value)
}

function Edit-Model($model) {
    $settings = Get-Settings $model.Config
    while ($true) {
        Clear-Host
        Write-Host $model.Name
        Write-Host $model.About
        $alloc = Get-Allocation $settings
        Write-Host ("{0} GB model    RAM {1} GB    SSD {2} GB    VRAM {3} GB" -f $alloc.Total, $alloc.Ram, $alloc.Ssd, $alloc.Vram)
        Write-Host ''
        $reserveText = $(if ($settings.Reserve -eq 'auto') { 'auto (600 MiB)' } else { "$($settings.Reserve) MiB" })
        Show-Item 1 'VRAM reserve' $reserveText
        Show-Item 2 'CPU threads' $settings.Threads
        Show-Item 3 'Experts per word' $settings.Experts
        Show-Item 4 'Context' "$($settings.Context) tokens"
        Show-Item 5 'Experts in RAM' $settings.InRam
        Write-Host ''
        Show-Item 6 'Vision' $settings.Vision
        Show-Item 7 'Vision home' $settings.VisionHome
        Show-Item 8 'Vision lazy' $settings.VisionLazy
        Write-Host ''
        Show-Item 9 'DSpark' $settings.DSpark
        Show-Item 10 'DSpark confidence' $settings.DSparkConf
        Show-Item 11 'DSpark block' $settings.DSparkBlock
        Show-Item 12 'DSpark depth' $settings.DSparkDepth
        Write-Host ''
        Show-Item 13 'Parallel requests' $settings.Parallel
        Show-Item 14 'Long prompts' $settings.PromptThreads
        Show-Item 15 'Prompt chunk' $settings.PrefillChunk
        Write-Host ''
        Show-Item 16 'GPUs' $settings.Gpus
        Show-Item 17 'Tensor parallel' $settings.Tp
        Show-Item 18 'VRAM experts' $settings.VramExperts
        Show-Item 19 'SSD cache' $(if ($settings.SsdCache -eq 'auto') { 'auto' } else { "$($settings.SsdCache) GB" })
        Show-Item 20 'SSD policy' $settings.SsdPolicy
        Show-Item 21 'Expert cache' $settings.ExpertCache
        Show-Item 22 'Expert profile' $settings.ExpertProfile
        Show-Item 23 'Profile readonly' $settings.ProfileReadonly
        Write-Host ''
        Show-Item 24 'Conversation cache' "$($settings.CacheGb) GB"
        Show-Item 25 'Chats in RAM' $settings.CacheRam
        Write-Host ''
        Show-Item 26 'Temperature' $settings.Temperature
        Show-Item 27 'Seed' $settings.Seed
        Show-Item 28 'Layer split' $settings.LayerSplit
        Show-Item 29 'Window' $settings.Window
        Show-Item 30 'Verbose' $settings.Verbose
        Write-Host ''
        Show-Item 31 'Thinking budget' $settings.ReasoningBudget
        Show-Item 32 'Output tokens' $settings.MaxTokens
        Write-Host ''
        Show-Item 33 'Top P' $settings.TopP
        Show-Item 34 'Min P' $settings.MinP
        Show-Item 35 'Top K' $settings.TopK
        Show-Item 36 'Frequency penalty' $settings.FrequencyPenalty
        Show-Item 37 'Presence penalty' $settings.PresencePenalty
        Show-Item 38 'Repetition penalty' $settings.RepetitionPenalty
        Show-Item 39 'Reasoning effort' $settings.ReasoningEffort
        Show-Item 40 'Stop' $settings.Stop
        Show-Item 41 'Arena pin' $settings.ArenaPin
        $idleText = $(if ($settings.IdleMinutes -eq 'off') { 'off' } else { "$($settings.IdleMinutes) min" })
        Show-Item 42 'Unload when idle' $idleText
        Write-Host ''
        Write-Host 'S  Start with these settings'
        Write-Host 'B  Back'
        $choice = (Read-Host 'Choose').Trim().ToUpperInvariant()
        switch ($choice) {
            '1' {
                $settings.Reserve = Choose-Value -Title 'VRAM reserve' -Current $settings.Reserve -Extra number -About 'Graphics memory kept free for the prompt buffers and the desktop. auto is the engine value, 600 MiB. A larger reserve leaves more experts on the GPU. A small one builds a 16384-token prompt chunk and keeps fewer experts on the GPU.' -Options @(
                    @{ Value = '2400'; Label = '2400 MiB'; Note = 'The default. Prompt chunks stay at 4096.' },
                    @{ Value = '1625'; Label = '1625 MiB'; Note = 'The reserve on the earlier benchmark.' },
                    @{ Value = '600'; Label = '600 MiB'; Note = 'Same free memory as auto, written as a number.' },
                    @{ Value = 'auto'; Label = 'auto'; Note = '600 MiB. The engine decides.' }
                )
            }
            '2' {
                $settings.Threads = Choose-Value -Title 'CPU threads' -Current $settings.Threads -Extra number -NumberMin 1 -About 'Threads that compute the experts the GPU does not hold. This changes speed. The weights and the answers stay the same. This CPU has 20 performance cores. 32 counts the extra logical processors.' -Options @(
                    @{ Value = '22'; Label = '22'; Note = 'The default.' },
                    @{ Value = '20'; Label = '20'; Note = 'All performance cores.' },
                    @{ Value = '18'; Label = '18'; Note = 'Leaves two performance cores for Windows.' }
                )
            }
            '3' {
                $picked = Choose-Value -Title 'Experts per word' -Current $settings.Experts -Extra number -NumberMin 1 -About 'How many routed experts each word uses. The model was trained at 6. Fewer is faster and a little less exact.' -Options @(
                    @{ Value = '5'; Label = '5'; Note = 'The default.' },
                    @{ Value = '6'; Label = '6'; Note = 'Full quality, as the model was trained.' },
                    @{ Value = 'auto'; Label = 'auto'; Note = 'The engine picks.' }
                )
                if ($picked -ne 'auto') {
                    $n = [int]$picked
                    if ($n -lt 1) { $picked = $settings.Experts }
                }
                $settings.Experts = $picked
            }
            '4' {
                $settings.Context = Choose-Value -Title 'Context' -Current $settings.Context -Extra number -NumberMin 1 -About 'How many tokens one conversation can hold, input and output together. The model maximum is 1048576. There is no separate default mode. A missing flag is treated as 4096 until the engine is ready, so the saved value is the real window.' -Options @(
                    @{ Value = '1048576'; Label = '1048576'; Note = 'The default. 1,048,576 tokens.' },
                    @{ Value = '262144'; Label = '262144'; Note = '256K tokens.' },
                    @{ Value = '131072'; Label = '131072'; Note = '128K tokens.' },
                    @{ Value = '32768'; Label = '32768'; Note = '32K tokens.' }
                )
            }
            '5' {
                $settings.InRam = Choose-Value -Title 'Experts in RAM' -Current $settings.InRam -About 'Where the experts that do not fit on the GPU live. On this PC they fit, so yes and auto both copy about 145 GB into RAM. Yes breaks saving conversations. Leave this on auto.' -Options @(
                    @{ Value = 'auto'; Label = 'auto'; Note = 'The default. Copy all of them when they fit beside about 9 GB. Otherwise read them from the SSD, with no partial copy.' },
                    @{ Value = 'yes'; Label = 'yes'; Note = 'Breaks saving. Copy into RAM. If they do not all fit, the most-used stay in RAM and the rest are read from the SSD.' },
                    @{ Value = 'no'; Label = 'no'; Note = 'Read them from the SSD. Nothing is copied up front.' }
                )
            }
            '6' {
                $settings.Vision = Choose-Value -Title 'Vision' -Current $settings.Vision -About 'Lets the model read pictures. The picture file is about 0.9 GB. On puts it in RAM. Off leaves it on the SSD.' -Options @(
                    @{ Value = 'on'; Label = 'on'; Note = 'The default.' },
                    @{ Value = 'off'; Label = 'off' }
                )
            }
            '7' {
                $settings.VisionHome = Choose-Value -Title 'Vision home' -Current $settings.VisionHome -About 'Where the picture tower sits between pictures. RAM is the engine default and does not take a GPU flag. GPU keeps it on the card.' -Options @(
                    @{ Value = 'RAM'; Label = 'RAM'; Note = 'The default. Between pictures the tower sits in RAM.' },
                    @{ Value = 'GPU'; Label = 'GPU'; Note = 'Keep the tower on the card between pictures.' }
                )
            }
            '8' {
                $settings.VisionLazy = Choose-Value -Title 'Vision lazy' -Current $settings.VisionLazy -About 'When the picture tower is loaded. On waits for the first picture. Off loads it with the model.' -Options @(
                    @{ Value = 'on'; Label = 'on'; Note = 'The default. Load the tower on the first picture.' },
                    @{ Value = 'off'; Label = 'off'; Note = 'Load the tower at startup.' }
                )
            }
            '9' {
                $settings.DSpark = Choose-Value -Title 'DSpark' -Current $settings.DSpark -About 'A drafter that guesses the next words. On this model the engine leaves it unloaded, because the routed experts are far larger than the GPU and the extra checks do not pay.' -Options @(
                    @{ Value = 'auto'; Label = 'auto'; Note = 'The default. Load it only when the engine expects a gain. On this PC that leaves it unloaded.' },
                    @{ Value = 'on'; Label = 'on'; Note = 'Load it even when the engine would skip it.' },
                    @{ Value = 'none'; Label = 'none'; Note = 'Do not load it.' }
                )
            }
            '10' { $settings.DSparkConf = Choose-Value -Title 'DSpark confidence' -Current $settings.DSparkConf -Extra decimal -About 'How sure a DSpark guess must be before it is kept. 0 accepts more guesses. 1 keeps only a sure guess.' -Options @(
                    @{ Value = '0.65'; Label = '0.65'; Note = 'The default.' },
                    @{ Value = '0.5'; Label = '0.5' },
                    @{ Value = '0.8'; Label = '0.8' },
                    @{ Value = '1'; Label = '1' }
                ) }
            '11' { $settings.DSparkBlock = Choose-Value -Title 'DSpark block' -Current $settings.DSparkBlock -Extra number -About 'The most words DSpark guesses in one round. auto leaves the engine value.' -Options @(
                    @{ Value = 'auto'; Label = 'auto' },
                    @{ Value = '5'; Label = '5' }
                ) }
            '12' { $settings.DSparkDepth = Choose-Value -Title 'DSpark depth' -Current $settings.DSparkDepth -Extra number -About 'How deep a DSpark guess runs. auto leaves the engine value.' -Options @(
                    @{ Value = 'auto'; Label = 'auto' },
                    @{ Value = '1'; Label = '1' }
                ) }
            '13' {
                $picked = Choose-Value -Title 'Parallel requests' -Current $settings.Parallel -About 'How many conversations run at once. Each one needs its own buffers on the GPU, taken from the room the experts would use. The engine accepts 2 to 8. 1 leaves the flag out, and the engine runs one conversation.' -Options @(
                    @{ Value = '1'; Label = '1'; Note = 'The default. One conversation. The flag is left out.' },
                    @{ Value = '2'; Label = '2' },
                    @{ Value = '3'; Label = '3' },
                    @{ Value = '4'; Label = '4' },
                    @{ Value = '5'; Label = '5' },
                    @{ Value = '6'; Label = '6' },
                    @{ Value = '7'; Label = '7' },
                    @{ Value = '8'; Label = '8'; Note = 'The engine maximum.' }
                )
                if ([int]$picked -gt 8) { $picked = '8' }
                if ([int]$picked -lt 1) { $picked = '1' }
                $settings.Parallel = $picked
            }
            '14' {
                $settings.PromptThreads = Choose-Value -Title 'Long prompts' -Current $settings.PromptThreads -About 'Reads a long prompt layer by layer on all CPU threads. Off is the saved value.' -Options @(
                    @{ Value = 'off'; Label = 'off'; Note = 'The default.' },
                    @{ Value = 'on'; Label = 'on' }
                )
            }
            '15' {
                $settings.PrefillChunk = Choose-Value -Title 'Prompt chunk' -Current $settings.PrefillChunk -Extra number -NumberMin 1 -About 'How many prompt tokens the GPU reads in one pass. 4096 is the default. The context window stays 1048576 either way.' -Options @(
                    @{ Value = '4096'; Label = '4096'; Note = 'The default. The 2400 MiB reserve keeps this chunk.' },
                    @{ Value = '16384'; Label = '16384'; Note = 'Reads long prompts faster. Takes the VRAM that would hold extra experts, so replies are a little slower.' },
                    @{ Value = 'auto'; Label = 'auto'; Note = 'The reserve decides. 1625 MiB stays at 4096. 600 MiB moves to 16384.' }
                )
            }
            '16' { $settings.Gpus = Choose-Value -Title 'GPUs' -Current $settings.Gpus -Extra text -About 'Which graphics cards to use. This PC has one card, so auto is card 0. A list such as 0,1 is for more than one card.' -Options @(
                    @{ Value = 'auto'; Label = 'auto'; Note = 'The default. The engine uses the card it was given.' },
                    @{ Value = '0'; Label = '0'; Note = 'The first card only.' },
                    @{ Value = '0,1'; Label = '0,1'; Note = 'The first two cards.' }
                ) }
            '17' { $settings.Tp = Choose-Value -Title 'Tensor parallel' -Current $settings.Tp -Extra number -NumberMin 1 -About 'Split each layer across this many cards. auto is one card. It needs a matching GPU list.' -Options @(
                    @{ Value = 'auto'; Label = 'auto' },
                    @{ Value = '1'; Label = '1' },
                    @{ Value = '2'; Label = '2' }
                ) }
            '18' { $settings.VramExperts = Choose-Value -Title 'VRAM experts' -Current $settings.VramExperts -Extra number -About 'How many routed experts to keep on the GPU. There are 15360. auto lets the engine fill whatever room is left after the weights, the prompt chunk, and the reserve. The last auto start kept 507.' -Options @(
                    @{ Value = 'auto'; Label = 'auto'; Note = 'The default. The engine chooses from the free VRAM.' },
                    @{ Value = '507'; Label = '507'; Note = 'What an earlier auto start kept.' }
                ) }
            '19' { $settings.SsdCache = Choose-Value -Title 'SSD cache' -Current $settings.SsdCache -Extra number -About 'RAM kept for the hottest experts when they do not all fit, so they are not read from the SSD again. auto sizes it from free RAM. This PC has 256 GB, and the experts already use about 145 GB, so a 300 GB store is larger than the free RAM.' -Options @(
                    @{ Value = 'auto'; Label = 'auto'; Note = 'The default. The engine sizes the store from free RAM.' },
                    @{ Value = '64'; Label = '64 GB' },
                    @{ Value = '145'; Label = '145 GB'; Note = 'About the size of the experts already copied into RAM.' }
                ) }
            '20' {
                $settings.SsdPolicy = Choose-Value -Title 'SSD policy' -Current $settings.SsdPolicy -About 'Which experts the RAM store drops when it is full. auto leaves the engine policy. This only matters when the SSD cache is in use.' -Options @(
                    @{ Value = 'auto'; Label = 'auto' },
                    @{ Value = 'lru'; Label = 'lru'; Note = 'Drop the expert that was used longest ago.' },
                    @{ Value = 'lfu'; Label = 'lfu'; Note = 'Drop the expert that has been used the least.' },
                    @{ Value = 'lfulru'; Label = 'lfulru'; Note = 'Drop by least use, then by age.' }
                )
            }
            '21' {
                $settings.ExpertCache = Choose-Value -Title 'Expert cache' -Current $settings.ExpertCache -About 'The hot-expert cache on the GPU. Off sends --no-expert-cache and stops keeping those experts on the card.' -Options @(
                    @{ Value = 'off'; Label = 'off'; Note = 'The default. Sends --no-expert-cache.' },
                    @{ Value = 'on'; Label = 'on' }
                )
            }
            '22' { $settings.ExpertProfile = Choose-Value -Title 'Expert profile' -Current $settings.ExpertProfile -Extra text -About 'A file that says which experts are used most, so those are kept first. auto uses the pack''s own profile. none uses no profile. T types a file path.' -Options @(
                    @{ Value = 'auto'; Label = 'auto' },
                    @{ Value = 'none'; Label = 'none' }
                ) }
            '23' {
                $settings.ProfileReadonly = Choose-Value -Title 'Profile readonly' -Current $settings.ProfileReadonly -About 'On stops the engine from updating the expert profile while it serves.' -Options @(
                    @{ Value = 'off'; Label = 'off' },
                    @{ Value = 'on'; Label = 'on' }
                )
            }
            '24' { $settings.CacheGb = Choose-Value -Title 'Conversation cache' -Current $settings.CacheGb -Extra number -NumberMin 1 -About 'Disk space for saved conversations in the ds4-slots folder. A saved chat is the compressed state, so a follow-up reads only the new tokens. The folder is shared by this model and survives a restart of the same model.' -Options @(
                    @{ Value = '16'; Label = '16 GB'; Note = 'The default.' },
                    @{ Value = '32'; Label = '32 GB' }
                ) }
            '25' { $settings.CacheRam = Choose-Value -Title 'Chats in RAM' -Current $settings.CacheRam -Extra number -NumberMin 1 -About 'How many saved conversations stay in RAM. The rest stay in the disk folder. This does not move the live context window. That window stays on the GPU. Four long chats are a few GB.' -Options @(
                    @{ Value = '2'; Label = '2'; Note = 'The default.' },
                    @{ Value = '1'; Label = '1' },
                    @{ Value = '3'; Label = '3' },
                    @{ Value = '4'; Label = '4'; Note = 'The engine number when this setting is missing.' },
                    @{ Value = '8'; Label = '8' },
                    @{ Value = '16'; Label = '16' }
                ) }
            '26' { $settings.Temperature = Choose-Value -Title 'Temperature' -Current $settings.Temperature -Extra float -FloatMin 0 -FloatMax 2 -About 'How varied a reply is when the request does not send temperature. 1.0 is the OpenRouter value. 0 always picks the most likely word. A request that sends its own temperature wins. The next start uses the new value.' -Options @(
                    @{ Value = '1.0'; Label = '1.0'; Note = 'OpenRouter''s value.' },
                    @{ Value = '0.8'; Label = '0.8'; Note = 'The previous value.' },
                    @{ Value = '0'; Label = '0'; Note = 'Always the most likely word.' }
                ) }
            '27' {
                $picked = Choose-Value -Title 'Seed' -Current $settings.Seed -Extra number -NumberMin 1 -About 'A fixed random seed for requests that do not send one. auto lets each reply vary. A request that sends its own seed wins. The next start uses the new value.' -Options @(
                    @{ Value = 'auto'; Label = 'auto'; Note = 'No seed. Each reply can vary.' },
                    @{ Value = '1'; Label = '1' }
                )
                if ($picked -eq 'auto' -or $picked -match '^[1-9]\d*$') { $settings.Seed = $picked }
            }
            '28' { $settings.LayerSplit = Choose-Value -Title 'Layer split' -Current $settings.LayerSplit -Extra number -About 'A test split of the layers. auto leaves the engine''s own split. A number is the first layer of the split.' -Options @(
                    @{ Value = 'auto'; Label = 'auto' }
                ) }
            '29' { $settings.Window = Choose-Value -Title 'Window' -Current $settings.Window -Extra number -NumberMin 1 -About 'The short token window used under the prompt chunk. auto leaves the engine value, which has been 16 on this PC.' -Options @(
                    @{ Value = 'auto'; Label = 'auto'; Note = 'The engine chooses. The last start used 16.' },
                    @{ Value = '16'; Label = '16' }
                ) }
            '30' {
                $settings.Verbose = Choose-Value -Title 'Verbose' -Current $settings.Verbose -About 'More engine lines in the log. The Strata window already prints the log while the model runs.' -Options @(
                    @{ Value = 'off'; Label = 'off' },
                    @{ Value = 'on'; Label = 'on' }
                )
            }
            '31' {
                $picked = Choose-Value -Title 'Thinking budget' -Current $settings.ReasoningBudget -Extra number -NumberMin 0 -About 'The most tokens a reply may spend thinking before the answer. 32768 is Strata''s DeepSeek default. This sits inside the output cap. A request can send its own budget. The next start uses the new value.' -Options @(
                    @{ Value = '32768'; Label = '32768'; Note = 'The default.' },
                    @{ Value = '16384'; Label = '16384' },
                    @{ Value = '65536'; Label = '65536'; Note = '64K.' },
                    @{ Value = '131072'; Label = '131072'; Note = '128K.' }
                )
                if ($picked -match '^\d+$') { $settings.ReasoningBudget = $picked }
            }
            '32' {
                $picked = Choose-Value -Title 'Output tokens' -Current $settings.MaxTokens -Extra number -NumberMin 1 -About 'The most tokens a reply may generate when the request does not name max_tokens. Thinking and the answer share this cap. The prompt is separate. Prompt plus this cap share the context window. A long prompt shortens the cap to the room left. A request that sends max_tokens uses that instead. The next start uses the new value.' -Options @(
                    @{ Value = '131072'; Label = '131072'; Note = 'The default. 128K.' },
                    @{ Value = '8192'; Label = '8192' },
                    @{ Value = '16384'; Label = '16384' },
                    @{ Value = '32768'; Label = '32768' },
                    @{ Value = '65536'; Label = '65536'; Note = '64K.' },
                    @{ Value = '262144'; Label = '262144'; Note = '256K.' }
                )
                if ($picked -match '^\d+$') { $settings.MaxTokens = $picked }
            }
            '33' { $settings.TopP = Choose-Value -Title 'Top P' -Current $settings.TopP -Extra float -FloatMin 0.01 -FloatMax 1 -About 'Keeps the most likely words until their chances add up to this. 1.0 considers every word. Used when a request does not send top_p. The next start uses the new value.' -Options @(
                    @{ Value = '1.0'; Label = '1.0'; Note = 'OpenRouter''s value. Every word can be chosen.' },
                    @{ Value = '0.95'; Label = '0.95' },
                    @{ Value = '0.9'; Label = '0.9' }
                ) }
            '34' { $settings.MinP = Choose-Value -Title 'Min P' -Current $settings.MinP -Extra float -FloatMin 0 -FloatMax 1 -About 'Drops words that are too unlikely next to the best word. 0 leaves this off. Used when a request does not send min_p. The next start uses the new value.' -Options @(
                    @{ Value = '0.0'; Label = '0'; Note = 'Off. OpenRouter''s value.' },
                    @{ Value = '0.05'; Label = '0.05' },
                    @{ Value = '0.1'; Label = '0.1' }
                ) }
            '35' {
                $picked = Choose-Value -Title 'Top K' -Current $settings.TopK -Extra number -NumberMin 1 -About 'Only the K most likely words are considered. off is OpenRouter''s 0, and this server cannot store 0, so the field is left out. A number must be from 1 to 64. A request can still send its own. The next start uses the new value.' -Options @(
                    @{ Value = 'off'; Label = 'off'; Note = 'No cap. Same as OpenRouter''s 0.' },
                    @{ Value = '20'; Label = '20' },
                    @{ Value = '40'; Label = '40' },
                    @{ Value = '64'; Label = '64'; Note = 'The largest value this server stores.' }
                )
                if ($picked -eq 'off') { $settings.TopK = 'off' }
                elseif ($picked -match '^\d+$' -and [int]$picked -ge 1 -and [int]$picked -le 64) { $settings.TopK = $picked }
            }
            '36' { $settings.FrequencyPenalty = Choose-Value -Title 'Frequency penalty' -Current $settings.FrequencyPenalty -Extra float -FloatMin 0 -FloatMax 2 -About 'Makes a word less likely the more often it has already appeared. 0 is off. Used when a request does not send frequency_penalty. The next start uses the new value.' -Options @(
                    @{ Value = '0.0'; Label = '0'; Note = 'Off. OpenRouter''s value.' },
                    @{ Value = '0.5'; Label = '0.5' },
                    @{ Value = '1.0'; Label = '1.0' }
                ) }
            '37' { $settings.PresencePenalty = Choose-Value -Title 'Presence penalty' -Current $settings.PresencePenalty -Extra float -FloatMin 0 -FloatMax 2 -About 'Makes a word less likely once it has appeared at all. 0 is off. Used when a request does not send presence_penalty. The next start uses the new value.' -Options @(
                    @{ Value = '0.0'; Label = '0'; Note = 'Off. OpenRouter''s value.' },
                    @{ Value = '0.5'; Label = '0.5' },
                    @{ Value = '1.5'; Label = '1.5' }
                ) }
            '38' { $settings.RepetitionPenalty = Choose-Value -Title 'Repetition penalty' -Current $settings.RepetitionPenalty -Extra float -FloatMin 0.01 -FloatMax 2 -About 'Scales down words that already appeared. 1 is off. Used when a request does not send repetition_penalty. The next start uses the new value.' -Options @(
                    @{ Value = '1.0'; Label = '1'; Note = 'Off. OpenRouter''s value.' },
                    @{ Value = '1.05'; Label = '1.05' },
                    @{ Value = '1.1'; Label = '1.1' },
                    @{ Value = '1.2'; Label = '1.2' }
                ) }
            '39' { $settings.ReasoningEffort = Choose-Value -Title 'Reasoning effort' -Current $settings.ReasoningEffort -About 'How hard the model thinks when a request does not name an effort. max is the saved value. none turns thinking off. A request can send its own. The next start uses the new value.' -Options @(
                    @{ Value = 'max'; Label = 'max'; Note = 'The default. Effort 100.' },
                    @{ Value = 'high'; Label = 'high'; Note = 'Effort 75.' },
                    @{ Value = 'medium'; Label = 'medium' },
                    @{ Value = 'low'; Label = 'low' },
                    @{ Value = 'none'; Label = 'none'; Note = 'No thinking.' }
                ) }
            '40' {
                $picked = Choose-Value -Title 'Stop' -Current $settings.Stop -Extra text -About 'A text ending for requests that do not send stop. auto means no ending. The reply stops when that text would begin, and the text itself is not sent. A request that sends stop or stop_sequences wins. The next start uses the new value.' -Options @(
                    @{ Value = 'auto'; Label = 'auto'; Note = 'No stop text.' }
                )
                $settings.Stop = $picked
            }
            '41' {
                $settings.ArenaPin = Choose-Value -Title 'Arena pin' -Current $settings.ArenaPin -About 'On registers the copied experts with the GPU, so prompts read them in place. Task Manager counts that RAM as shared GPU memory. Off leaves the copies in ordinary RAM and stages them through a small buffer.' -Options @(
                    @{ Value = 'on'; Label = 'on'; Note = 'The default. Pin the copied experts.' },
                    @{ Value = 'off'; Label = 'off'; Note = 'Ordinary RAM. Shared GPU memory stays small.' }
                )
            }
            '42' {
                $settings.IdleMinutes = Choose-Value -Title 'Unload when idle' -Current $settings.IdleMinutes -Extra number -NumberMin 1 -About 'Minutes with no requests before the model leaves memory. The server stays up. The next request loads the model again, which takes the same time as a fresh start. off keeps it loaded.' -Options @(
                    @{ Value = 'off'; Label = 'off'; Note = 'The default. Stay loaded.' },
                    @{ Value = '10'; Label = '10 min'; Note = 'Unload after 10 minutes idle.' },
                    @{ Value = '30'; Label = '30 min'; Note = 'Unload after 30 minutes idle.' },
                    @{ Value = '60'; Label = '60 min'; Note = 'Unload after 60 minutes idle.' }
                )
            }
            'S' {
                try {
                    Save-Settings $model $settings
                    Get-Content -Raw $model.Config | ConvertFrom-Json | Out-Null
                    $proc = Start-Model $model
                    Show-Stats $model $settings $proc
                } catch {
                    Write-Host ''
                    Write-Host $_.Exception.Message
                    Read-Host 'Press Enter'
                }
                return
            }
            'B' { return }
            default { }
        }
    }
}

function Read-SlotInfo([string]$binPath) {
    $model = ''
    $tokens = ''
    $slot = ''
    $name = [IO.Path]::GetFileNameWithoutExtension($binPath)
    if ($name -match '-(\d+)$') { $slot = $Matches[1] }
    if (-not (Test-Path -LiteralPath $binPath)) { return @($model, $tokens, $slot) }
    try {
        $stream = New-Object System.IO.FileStream($binPath, 'Open', 'Read', 'ReadWrite')
        try {
            $buf = New-Object byte[] 8192
            $n = $stream.Read($buf, 0, $buf.Length)
        } finally {
            $stream.Close()
        }
        $text = [Text.Encoding]::ASCII.GetString($buf, 0, $n)
        if ($text -match 'IQ2_XXS') { $model = '2.00 bpw' }
        elseif ($text -match 'IQ2_XS') { $model = '2.25 bpw' }
        elseif ($text -match 'of-00006') { $model = 'Coder' }
        else { $model = 'other' }
        $mark = $text.LastIndexOf('gguf:')
        if ($mark -ge 0) {
            $i = $mark + 5
            while ($i -lt $n -and $buf[$i] -ge 48 -and $buf[$i] -le 57) { $i++ }
            if ($i -le $n - 8) { $tokens = [BitConverter]::ToUInt64($buf, $i).ToString() }
        }
    } catch {
        $model = 'unreadable'
    }
    return @($model, $tokens, $slot)
}

function Show-Slots {
    Clear-Host
    Write-Host 'Stored conversations'
    Write-Host $SlotDir
    Write-Host ''
    $rows = @()
    if (Test-Path -LiteralPath $SlotDir) {
        $rows = @(Get-ChildItem -LiteralPath $SlotDir -Filter 'slot-*.bin' -File | Sort-Object LastWriteTime -Descending)
    }
    if ($rows.Count -eq 0) {
        Write-Host 'None saved.'
        Write-Host ''
        Read-Host 'Press Enter'
        return
    }
    $total = [int64]0
    $n = 0
    Write-Host '      saved               size        tokens  slot  model'
    foreach ($bin in $rows) {
        $n++
        $metaPath = [IO.Path]::ChangeExtension($bin.FullName, '.meta')
        $metaLen = [int64]0
        if (Test-Path -LiteralPath $metaPath) { $metaLen = (Get-Item -LiteralPath $metaPath).Length }
        $bytes = [int64]$bin.Length + $metaLen
        $total += $bytes
        $info = @(Read-SlotInfo $bin.FullName)
        $mb = [math]::Round($bytes / 1MB, 0)
        $tokText = ''
        if ($info[1]) { $tokText = ([int64]$info[1]).ToString('N0', [Globalization.CultureInfo]::InvariantCulture) }
        Write-Host ("{0,3}  {1:yyyy-MM-dd HH:mm}  {2,6} MB  {3,11} tok  {4,4}  {5}" -f $n, $bin.LastWriteTime, $mb, $tokText, $info[2], $info[0])
    }
    Write-Host ''
    Write-Host ("{0} conversations, {1} GB" -f $rows.Count, [math]::Round($total / 1GB, 2))
    if (Get-ListenerPid) {
        Write-Host 'A model is running. Chats it still holds in memory are not in this list.'
    }
    Write-Host ''
    Read-Host 'Press Enter'
}

function Remove-Slots {
    Clear-Host
    Write-Host 'Delete stored conversations'
    Write-Host $SlotDir
    Write-Host ''
    if (Get-ListenerPid) {
        Write-Host 'A model is running. Chats still in its memory are saved again when it stops.'
        Write-Host 'Stop the model first if you want those gone too.'
        Write-Host ''
    }
    $answer = (Read-Host 'Type YES to delete every stored conversation').Trim()
    if ($answer -ne 'YES') {
        Write-Host 'Kept.'
        Start-Sleep -Seconds 1
        return
    }
    $files = @()
    if (Test-Path -LiteralPath $SlotDir) {
        $files = @(Get-ChildItem -LiteralPath $SlotDir -File | Where-Object { $_.Name -like 'slot-*.bin' -or $_.Name -like 'slot-*.meta' })
    }
    $failed = 0
    foreach ($file in $files) {
        try { Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop }
        catch { $failed++ }
    }
    Write-Host ("Deleted {0}. Failed {1}." -f ($files.Count - $failed), $failed)
    Start-Sleep -Seconds 2
}

while ($true) {
    Clear-Host
    Write-Host 'Strata'
    Write-Host ''
    for ($i = 0; $i -lt $Models.Count; $i++) {
        $model = $Models[$i]
        Write-Host ("{0}  {1}   {2}" -f ($i + 1), $model.Name, $model.About)
        $alloc = Get-Allocation (Get-Settings $model.Config)
        Write-Host ("   {0} GB model    RAM {1} GB    SSD {2} GB    VRAM {3} GB" -f $alloc.Total, $alloc.Ram, $alloc.Ssd, $alloc.Vram)
    }
    $stop = $Models.Count + 1
    $show = $Models.Count + 2
    $wipe = $Models.Count + 3
    Write-Host ''
    Write-Host ("{0}  Stop the running model" -f $stop)
    Write-Host ("{0}  Stored conversations" -f $show)
    Write-Host ("{0}  Delete stored conversations" -f $wipe)
    Write-Host 'Q  Quit'
    $choice = (Read-Host 'Choose').Trim().ToUpperInvariant()
    if ($choice -eq 'Q') { break }
    if ($choice -eq "$stop") {
        Stop-RunningModel
        Write-Host 'Stopped.'
        Start-Sleep -Seconds 1
        continue
    }
    if ($choice -eq "$show") {
        Show-Slots
        continue
    }
    if ($choice -eq "$wipe") {
        Remove-Slots
        continue
    }
    $index = 0
    if ([int]::TryParse($choice, [ref]$index) -and $index -ge 1 -and $index -le $Models.Count) {
        Edit-Model $Models[$index - 1]
    }
}
