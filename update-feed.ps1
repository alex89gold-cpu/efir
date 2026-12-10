# ЭФИР — генератор feed.json из официальных источников.
#   ТНТ      — API телепрограммы (только с сервера: CORS закрыт), 10 дней вперёд
#   Пятница  — API расписания (CORS открыт; здесь — архив на сегодня), 1 день
#
# Запуск локально: powershell -ExecutionPolicy Bypass -File tv\update-feed.ps1
# Этот же файл запускает GitHub Actions раз в сутки.

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$root = $PSScriptRoot
$tntDays = 10
$utcNow = [DateTime]::UtcNow

# ---------- жанры: для подбора «похожего» ----------
$genreTnt = @{
  "xocu-na-tnt"           = "talent"
  "novaia-fabrika-zvezd"  = "talent"
  "muzykalnaya-intuitsiya"= "talent"
  "titany"                = "sport"
  "jenskiy-standup"       = "humor"
  "odnajdi-v-rossii"      = "humor"
  "comedyclub"            = "humor"
  "shou-voli"             = "humor"
  "prazdniki"             = "humor"
  "standup"               = "humor"
  "svetlakov"             = "humor"
  "zvezdy-v-afrike"       = "reality"
  "nevestaekstra-liubov"  = "love"
  "predprinimateli"       = "reality"
  "sokrovishha-imperatora"= "adventure"
  "bolsoe-pereselenie"    = "reality"
  "pogonia"               = "adventure"
  "vyzit-v-stambule"      = "adventure"
  "vyzitv-samarkande"     = "adventure"
  "vyzit-v-dubae"         = "adventure"
  "bolsoi-kush-2"         = "love"
  "bitva-silnejshih"      = "mystic"
  "bitvaextrasensov"      = "mystic"
  "ekstrasensy-revans"    = "mystic"
  "polyarniy"             = "series"
  "realniepazany"         = "series"
  "gornolyzka"            = "series"
  "polden"                = "series"
  "na-vysote"             = "series"
  "kukuskin"              = "series"
  "utro-tnt"              = "morning"
  "vremia-zavtraka"       = "morning"
}

# Пятница: ключ = нормализованное название (латиница/цифры)
$genreFri = @{
  "ставканалюбовь"          = "love"
  "выживалити"              = "adventure"
  "выживалитилегендаальфа"  = "adventure"
  "выживалитинаследники"    = "adventure"
  "выживатьвместе"          = "adventure"
  "адскийшеф"               = "reality"
  "умнеевсех"               = "talent"
  "дикиеягодки"             = "reality"
  "сладкиймирсренатомагзамовым" = "reality"
  "русскийшеф"              = "reality"
  "чтоянаделала"            = "reality"
  "черныйсписокнакухне"     = "reality"
  "черныйсписок"            = "reality"
  "наножах"                 = "reality"
  "битвашефов"              = "reality"
  "кондитер"                = "reality"
  "пацанки"                 = "reality"
  "пацанкиновыйсезон"       = "reality"
  "хочунапятницу"           = "talent"
  "фабриказвезд"            = "talent"
  "новыетанцы"              = "talent"
  "танцы"                   = "talent"
  "голос"                   = "talent"
  "полнаяпосадка"           = "reality"
  "секретынакухне"          = "reality"
  "пятницаnews"             = "news"
  "комиссаррекс"            = "series"
  "галилео"                 = "other"
}

$displayTnt = @{
  "comedyclub"       = "Комеди Клаб"
  "odnajdi-v-rossii" = "Однажды в России"
  "utro-tnt"         = "Утро ТНТ"
  "titany"           = "Титаны"
  "jenskiy-standup"  = "Женский Стендап"
  "bitva-silnejshih" = "Экстрасенсы. Битва сильнейших"
  "bitvaextrasensov" = "Битва экстрасенсов"
  "zvezdy-v-afrike"  = "Звёзды в джунглях"
  "realniepazany"    = "Реальные пацаны"
  "xocu-na-tnt"      = "Хочу на ТНТ"
}

function Clean-Html([string]$s) {
  if (-not $s) { return "" }
  $s = [regex]::Replace($s, '<svg[\s\S]*?</svg>', ' ')
  $s = [regex]::Replace($s, '<[^>]+>', ' ')
  $s = [System.Net.WebUtility]::HtmlDecode($s)
  $s = $s -replace [char]0x00A0, ' '
  return ([regex]::Replace($s, '\s+', ' ')).Trim()
}

function Norm-Title([string]$s) {
  if (-not $s) { return "" }
  $s = $s.ToLowerInvariant()
  $s = [regex]::Replace($s, '\(.*?\)', '')
  $s = [regex]::Replace($s, '[^а-яёa-z0-9]', '')
  return $s
}

$shows = New-Object System.Collections.ArrayList
$catalog = @{}

# =============== ТНТ ===============
function Parse-TntDay([string]$html) {
  $chunks = [regex]::Split($html, 'tv-program_time-slot_type_\w+')
  $out = @()
  foreach ($c in $chunks) {
    if ($c.Length -lt 40) { continue }
    $cut = $c.IndexOf('tvprogram_box-next')
    if ($cut -gt 300) { $c = $c.Substring(0, $cut) }

    $head = $c.Substring(0, [Math]::Min(900, $c.Length))
    $digits = ([regex]::Matches($head, '<span[^>]*>(\d)</span>') | ForEach-Object { $_.Groups[1].Value }) -join ''
    if ($digits -notmatch '^\d{4}') { continue }
    $hh = $digits.Substring(0, 2); $mm = $digits.Substring(2, 2)

    $tm = [regex]::Match($c, 'time-slot_title font-h2">([\s\S]*?)</div>')
    $title = Clean-Html $tm.Groups[1].Value
    if (-not $title) { continue }

    $slug = [regex]::Match($c, 'href="https://tnt-online\.ru/projects/([^"]+)"').Groups[1].Value
    $num  = Clean-Html ([regex]::Match($c, 'number-episode font-tv-program-number-info">([\s\S]*?)</div>').Groups[1].Value)
    $desc = Clean-Html ([regex]::Match($c, 'tvprogram_box_description body_text2">([\s\S]*?)</div>').Groups[1].Value)
    $img  = [regex]::Match($c, '<img[^>]+src="(https://tnt-online\.ru/storage[^"]+)"').Groups[1].Value
    if (-not $img) { $img = [regex]::Match($c, 'srcset="(https://tnt-online\.ru/storage/[^ "]+)').Groups[1].Value }

    $out += [pscustomobject]@{ hm = "$hh`:$mm"; title = $title; slug = $slug; num = $num; desc = $desc; img = $img }
  }
  return $out
}

$daySamara = $utcNow.AddHours(4).Date
$tntOk = 0

# 1) скачиваем все дни (нужен следующий день, чтобы узнать конец последней передачи)
$tntDaysData = [ordered]@{}
for ($i = 0; $i -lt $tntDays; $i++) {
  $date = $daySamara.AddDays($i).ToString("yyyy-MM-dd")
  try {
    $resp = Invoke-WebRequest -Uri "https://tnt-online.ru/api/get-tvprogram-by-date?date=$date" -UseBasicParsing -TimeoutSec 40 `
      -Headers @{ "User-Agent" = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120 Safari/537.36" }
    $raw = [System.Text.Encoding]::UTF8.GetString($resp.RawContentStream.ToArray())
    $json = $raw | ConvertFrom-Json
  } catch {
    Write-Host ("  ТНТ {0}  ошибка: {1}" -f $date, $_.Exception.Message)
    continue
  }

  $items = @(Parse-TntDay ([string]$json.items))
  if ($items.Count -eq 0) { continue }
  $tntOk++
  $tntDaysData[$date] = $items
  Write-Host ("  ТНТ {0}  {1} передач" -f $date, $items.Count)
}

# 2) собираем показы; конец — начало следующего слота (у последней передачи дня — первый слот следующего дня)
$tntDates = @($tntDaysData.Keys)
for ($di = 0; $di -lt $tntDates.Count; $di++) {
  $date = $tntDates[$di]
  $items = $tntDaysData[$date]
  $nextItems = $(if ($di + 1 -lt $tntDates.Count) { $tntDaysData[$tntDates[$di + 1]] } else { @() })
  $nextDate = $(if ($di + 1 -lt $tntDates.Count) { $tntDates[$di + 1] } else { $null })

  for ($k = 0; $k -lt $items.Count; $k++) {
    $it = $items[$k]
    $local = [DateTime]::ParseExact("$date $($it.hm)", "yyyy-MM-dd HH:mm", [CultureInfo]::InvariantCulture)
    $start = [DateTimeOffset]::new($local, [TimeSpan]::FromHours(3)).UtcDateTime

    if ($k + 1 -lt $items.Count) {
      $next = [DateTime]::ParseExact("$date $($items[$k + 1].hm)", "yyyy-MM-dd HH:mm", [CultureInfo]::InvariantCulture)
      if ($next -le $local) { $next = $next.AddDays(1) }
      $end = [DateTimeOffset]::new($next, [TimeSpan]::FromHours(3)).UtcDateTime
    } elseif ($nextDate -and $nextItems.Count -gt 0) {
      # конец последней передачи дня = начало первого слота следующего дня
      $next = [DateTime]::ParseExact("$nextDate $($nextItems[0].hm)", "yyyy-MM-dd HH:mm", [CultureInfo]::InvariantCulture)
      if ($next -le $local) { $next = $next.AddDays(1) }
      $end = [DateTimeOffset]::new($next, [TimeSpan]::FromHours(3)).UtcDateTime
    } else {
      $end = $start.AddMinutes(30)
    }

    $key = $(if ($it.slug) { "tnt:" + $it.slug } else { "tnt:t:" + (Norm-Title $it.title) })
    $g = $(if ($it.slug -and $genreTnt.ContainsKey($it.slug)) { $genreTnt[$it.slug] } elseif ($it.slug) { "other" } else { "movie" })

    [void]$shows.Add([pscustomobject]@{
      id = "tnt-$date-$($it.hm)"; c = "tnt"
      s = $start.ToString("yyyy-MM-ddTHH:mm:ssZ"); e = $end.ToString("yyyy-MM-ddTHH:mm:ssZ")
      t = $it.title; g = $g; n = $it.num; k = $key
    })

    if ($it.slug) {
      if (-not $catalog.ContainsKey($key)) {
        $catalog[$key] = @{ t = $it.title; g = $g; d = $it.desc; i = $it.img; titles = @{} }
      }
      $c = $catalog[$key]
      $c.titles[$it.title] = 1 + $(if ($c.titles.ContainsKey($it.title)) { $c.titles[$it.title] } else { 0 })
      if (-not $c.d -and $it.desc) { $c.d = $it.desc }
      if (-not $c.i -and $it.img) { $c.i = $it.img }
    } else {
      # фильм без страницы проекта — всё равно нужен каталог: постер и жанр
      if (-not $catalog.ContainsKey($key)) {
        $catalog[$key] = @{ t = $it.title; g = "movie"; d = $it.desc; i = $it.img; titles = @{} }
      }
      $c = $catalog[$key]
      $c.titles[$it.title] = 1
      if (-not $c.i -and $it.img) { $c.i = $it.img }
      if (-not $c.d -and $it.desc) { $c.d = $it.desc }
    }
  }
}

# =============== Пятница (только сегодня) ===============
$friOk = 0
try {
  $resp = Invoke-WebRequest -Uri "https://friday.ru/api/schedule/day" -UseBasicParsing -TimeoutSec 40 `
    -Headers @{ "User-Agent" = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120 Safari/537.36"; "Accept" = "application/json" }
  $raw = [System.Text.Encoding]::UTF8.GetString($resp.RawContentStream.ToArray())
  $json = $raw | ConvertFrom-Json
  $html = [string]$json.data.results
  $friOk = 1

  $parts = [regex]::Split($html, 'tvprogram-list__item')
  foreach ($p in $parts) {
    $sm = [regex]::Match($p, 'data-timestamp-start="(\d+)"')
    $em = [regex]::Match($p, 'data-timestamp-end="(\d+)"')
    $tm = [regex]::Match($p, 'episode__title _schedule">([^<]+)<')
    if (-not $sm.Success -or -not $tm.Success) { continue }

    $start = [DateTimeOffset]::FromUnixTimeMilliseconds([int64]$sm.Groups[1].Value).UtcDateTime
    $end = $(if ($em.Success) { [DateTimeOffset]::FromUnixTimeMilliseconds([int64]$em.Groups[1].Value).UtcDateTime } else { $start.AddMinutes(30) })
    $title = Clean-Html $tm.Groups[1].Value
    if (-not $title) { continue }

    $lm = [regex]::Match($p, 'project-slide__label">([^<]+)<')
    $label = Clean-Html $(if ($lm.Success) { $lm.Groups[1].Value } else { "" })
    $im = [regex]::Match($p, 'data-src="([^"]+)"')
    $img = $(if ($im.Success) { $im.Groups[1].Value } else { "" })
    $nt = Norm-Title $title

    $key = "fri:t:" + $nt
    $g = $(if ($genreFri.ContainsKey($nt)) { $genreFri[$nt] } elseif ($nt -match '^(ставка|любов)') { "love" } elseif ($nt -match 'выжив') { "adventure" } else { "other" })

    [void]$shows.Add([pscustomobject]@{
      id = "fri-" + $start.ToString("yyyy-MM-dd-HHmm") + "-" + $nt; c = "fri"
      s = $start.ToString("yyyy-MM-ddTHH:mm:ssZ"); e = $end.ToString("yyyy-MM-ddTHH:mm:ssZ")
      t = $title; g = $g; n = $label; k = $key
    })

    if (-not $catalog.ContainsKey($key)) {
      $catalog[$key] = @{ t = $title; g = $g; d = ""; i = $img; titles = @{} }
    }
    $c = $catalog[$key]
    $c.titles[$title] = 1
    if (-not $c.i -and $img) { $c.i = $img }
  }
  Write-Host ("  Пятница  {0} передач" -f ($parts.Count - 1))
} catch {
  Write-Host ("  Пятница  ошибка: {0}" -f $_.Exception.Message)
}

if ($shows.Count -eq 0) {
  Write-Host "Не удалось получить программу — feed.json не изменён."
  exit 1
}

# ---------- сборка каталога ----------
$catOut = @{}
foreach ($key in $catalog.Keys) {
  $c = $catalog[$key]
  $best = $c.titles.GetEnumerator() |
    Sort-Object @{Expression={$_.Value}; Ascending=$true}, @{Expression={$_.Key.Length}; Ascending=$true} |
    Select-Object -Last 1
  $name = if ($key.StartsWith("tnt:") -and $displayTnt.ContainsKey($key.Substring(4))) { $displayTnt[$key.Substring(4)] }
          elseif ($best) { $best.Key } else { $key }
  $catOut[$key] = [pscustomobject]@{ t = $name; g = $c.g; d = $c.d; i = $c.i }
}

$feed = [pscustomobject]@{
  generated = $utcNow.ToString("yyyy-MM-ddTHH:mm:ssZ")
  channels  = @(
    [pscustomobject]@{ id = "tnt"; name = "ТНТ"; days = $tntOk }
    [pscustomobject]@{ id = "fri"; name = "Пятница"; days = $friOk }
  )
  shows     = @($shows | Sort-Object s)
  catalog   = $catOut
}

$jsonOut = $feed | ConvertTo-Json -Depth 6 -Compress
$outPath = Join-Path $root "feed.json"
[System.IO.File]::WriteAllText($outPath, $jsonOut, (New-Object System.Text.UTF8Encoding($false)))

Write-Host ""
Write-Host ("feed.json готов: {0} КБ · {1} передач · ТНТ {2} дн · Пятница {3} дн" -f `
  [Math]::Round((Get-Item $outPath).Length / 1KB, 1), $shows.Count, $tntOk, $friOk)
