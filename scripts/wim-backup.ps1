# Copia di sicurezza dello storico sussurri di WIM (WoW Forever).
#
# WIM tiene conversazioni e archivio in un solo SavedVariables di account
# (WTF/Account/<ACC>/SavedVariables/WIM.lua: WIM3_History, WIM3_HistoryArchive).
# Lo lancia /aggiorna-addon a ogni giro, e fa due cose in una cartella FUORI dal
# repo e fuori dalla WTF (le chat sono private: non finiscono mai nel repo):
#
#  1. una copia datata di WIM.lua, solo se il file e' cambiato dall'ultima copia;
#  2. un file di testo PER PERSONA in <Dest>\conversazioni\<nome>.txt, da leggere:
#     in ordine cronologico, a blocchi per sessione (pausa di oltre 30 minuti) con
#     giorno e data in testa. Sotto c'e' <Dest>\dati\<nome>.txt, una riga per
#     messaggio ("aaaa-mm-gg hh:mm:ss  Mittente: testo"): e' quello che si FONDE a
#     ogni giro, quindi un messaggio gia' scritto resta anche quando WIM lo pota dal
#     suo storico (tetto di 500 per contatto) e la storia si allunga e basta. Il file
#     leggibile si rifa' da li'.
#
# Formato letto (WIM 3.20): nell'archivio ogni conversazione e' una stringa Lua
# "return {{[\"type\"]=1,[\"time\"]=...,[\"from\"]=...,[\"msg\"]=...,[\"inbound\"]=...,
# [\"convo\"]=...},...}"; nello storico vivo (WIM3_History) gli stessi campi stanno
# in tabelle normali. Si leggono entrambi.
#
# Uso: powershell -NoProfile -File scripts\wim-backup.ps1 [-Dest <cartella>]

param(
    [string]$Wow = "C:\Program Files (x86)\World of Warcraft\_forever_",
    [string]$Dest = (Join-Path ([Environment]::GetFolderPath("MyDocuments")) "WoW Backup\WIM")
)
$ErrorActionPreference = "Stop"

$fonti = @(Get-ChildItem -Path (Join-Path $Wow "WTF\Account") -Directory -ErrorAction SilentlyContinue |
    ForEach-Object { Join-Path $_.FullName "SavedVariables\WIM.lua" } |
    Where-Object { Test-Path $_ })
if ($fonti.Count -eq 0) {
    Write-Output "WIM: nessun SavedVariables (WIM mai uscito dal gioco?), niente da copiare"
    exit 0
}

# Stringa Lua tra virgolette (senza le virgolette) -> testo.
function ConvertFrom-LuaString([string]$s) {
    $sb = New-Object System.Text.StringBuilder
    $i = 0
    while ($i -lt $s.Length) {
        $ch = $s[$i]
        if ($ch -ne [char]92 -or $i + 1 -ge $s.Length) { [void]$sb.Append($ch); $i++; continue }
        $n = $s[$i + 1]
        if ($n -eq 'n') { [void]$sb.Append("`n"); $i += 2 }
        elseif ($n -eq 'r') { $i += 2 }
        elseif ($n -eq 't') { [void]$sb.Append("`t"); $i += 2 }
        elseif ($n -match '\d') {
            $m = [regex]::Match($s.Substring($i + 1), '^\d{1,3}')
            [void]$sb.Append([char][int]$m.Value); $i += 1 + $m.Length
        }
        else { [void]$sb.Append($n); $i += 2 }
    }
    $sb.ToString()
}

$reRecord = [regex]'\{(?:"(?:[^"\\]|\\.)*"|[^{}"])*\}'
$reField = [regex]'\["(\w+)"\]\s*=\s*("(?:[^"\\]|\\.)*"|[^,}\s]+)'
$reArchivio = [regex]'\["((?:[^"\\]|\\.)+)"\]\s*=\s*"(return \{(?:[^"\\]|\\.)*)"'

# Codici di colore e link di WoW -> testo leggibile.
function Get-TestoPulito([string]$t) {
    $t = [regex]::Replace($t, '\|H[^|]*\|h(.*?)\|h', '$1')
    $t = [regex]::Replace($t, '\|c[0-9A-Fa-f]{8}', '')
    $t = $t.Replace('|r', '').Replace("`r", '').Replace("`n", ' / ')
    $t
}

# Tutti i record con ["msg"] di un testo Lua -> oggetti.
function Get-Messaggi([string]$testo, [string]$contattoDefault) {
    foreach ($m in $reRecord.Matches($testo)) {
        if ($m.Value -notmatch '\["msg"\]') { continue }
        $r = @{}
        foreach ($f in $reField.Matches($m.Value)) {
            $v = $f.Groups[2].Value
            if ($v.StartsWith('"')) { $v = ConvertFrom-LuaString $v.Substring(1, $v.Length - 2) }
            $r[$f.Groups[1].Value] = $v
        }
        if (-not $r.ContainsKey('time')) { continue }
        $contatto = if ($r['convo']) { $r['convo'] } else { $contattoDefault }
        if (-not $contatto) { continue }
        [pscustomobject]@{
            Contatto = $contatto
            Riga     = "{0}  {1}: {2}" -f ([DateTimeOffset]::FromUnixTimeSeconds([long]$r['time']).LocalDateTime.ToString('yyyy-MM-dd HH:mm:ss')),
                       $r['from'], (Get-TestoPulito $r['msg'])
        }
    }
}

# Righe ordinate "aaaa-mm-gg hh:mm:ss  Mittente: testo" -> testo da leggere: un blocco
# per sessione (pausa di oltre $PAUSA_MIN minuti = sessione nuova), con giorno e data in
# testa e la sola ora sulle righe. Il nome del giorno lo da' la cultura it-IT, cosi' nel
# file .ps1 non serve scrivere lettere accentate.
$PAUSA_MIN = 30
$it = [Globalization.CultureInfo]::GetCultureInfo('it-IT')
function Format-Sessioni([string]$contatto, [string[]]$ordinate) {
    $out = New-Object System.Collections.Generic.List[string]
    $out.Add("Conversazioni con $contatto")
    $prec = $null
    foreach ($l in $ordinate) {
        $t = [datetime]::ParseExact($l.Substring(0, 19), 'yyyy-MM-dd HH:mm:ss', $null)
        if ($null -eq $prec -or ($t - $prec).TotalMinutes -gt $PAUSA_MIN) {
            $out.Add('')
            $out.Add('===== ' + $t.ToString('dddd d MMMM yyyy, HH:mm', $it) + ' =====')
        }
        $out.Add($l.Substring(11))
        $prec = $t
    }
    $out
}

New-Item -ItemType Directory -Force -Path $Dest | Out-Null
$dirConv = Join-Path $Dest "conversazioni"
$dirDati = Join-Path $Dest "dati"
New-Item -ItemType Directory -Force -Path $dirConv, $dirDati | Out-Null
$utf8 = New-Object System.Text.UTF8Encoding($true)

foreach ($f in $fonti) {
    $acc = Split-Path (Split-Path (Split-Path $f -Parent) -Parent) -Leaf

    # 1. copia datata
    $hash = (Get-FileHash $f -Algorithm SHA256).Hash
    $ultima = Get-ChildItem -Path $Dest -Filter "WIM-$acc-*.lua" -ErrorAction SilentlyContinue |
        Sort-Object Name | Select-Object -Last 1
    if ($ultima -and (Get-FileHash $ultima.FullName -Algorithm SHA256).Hash -eq $hash) {
        Write-Output ("WIM {0}: invariato dall'ultima copia ({1})" -f $acc, $ultima.Name)
    }
    else {
        $nome = "WIM-{0}-{1}.lua" -f $acc, (Get-Date -Format "yyyyMMdd-HHmm")
        Copy-Item $f (Join-Path $Dest $nome)
        $kb = [math]::Round((Get-Item $f).Length / 1KB)
        Write-Output ("WIM {0}: copiato {1} ({2} KB) in {3}" -f $acc, $nome, $kb, $Dest)
    }

    # 2. un file per persona
    $testo = [IO.File]::ReadAllText($f, [Text.Encoding]::UTF8)
    $iArch = $testo.IndexOf('WIM3_HistoryArchive = {')
    $iVivo = $testo.IndexOf('WIM3_History = {')
    $msg = New-Object System.Collections.Generic.List[object]
    if ($iVivo -ge 0) {
        $fine = if ($iArch -gt $iVivo) { $iArch } else { $testo.Length }
        foreach ($x in (Get-Messaggi $testo.Substring($iVivo, $fine - $iVivo) $null)) { $msg.Add($x) }
    }
    if ($iArch -ge 0) {
        foreach ($a in $reArchivio.Matches($testo.Substring($iArch))) {
            $contatto = ConvertFrom-LuaString $a.Groups[1].Value
            $blob = ConvertFrom-LuaString $a.Groups[2].Value
            foreach ($x in (Get-Messaggi $blob $contatto)) { $msg.Add($x) }
        }
    }

    $nuove = 0; $persone = 0
    foreach ($g in ($msg | Group-Object Contatto)) {
        $base = ($g.Name -replace '[\\/:*?"<>|]', '_') + ".txt"
        $fileDati = Join-Path $dirDati $base
        $righe = New-Object System.Collections.Generic.HashSet[string]
        if (Test-Path $fileDati) { foreach ($l in [IO.File]::ReadAllLines($fileDati, $utf8)) { if ($l) { [void]$righe.Add($l) } } }
        $prima = $righe.Count
        foreach ($x in $g.Group) { [void]$righe.Add($x.Riga) }
        $fileLeggibile = Join-Path $dirConv $base
        if ($righe.Count -eq $prima -and (Test-Path $fileDati) -and (Test-Path $fileLeggibile)) { continue }
        $nuove += $righe.Count - $prima; $persone++
        $ordinate = [string[]]($righe | Sort-Object)
        [IO.File]::WriteAllLines($fileDati, $ordinate, $utf8)
        [IO.File]::WriteAllLines($fileLeggibile, [string[]](Format-Sessioni $g.Name $ordinate), $utf8)
    }
    Write-Output ("WIM {0}: {1} messaggi letti, {2} nuovi in {3} file per persona ({4})" -f $acc, $msg.Count, $nuove, $persone, $dirConv)
}
