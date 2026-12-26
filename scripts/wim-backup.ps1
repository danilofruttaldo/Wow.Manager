# Copia di sicurezza dello storico sussurri di WIM (WoW Forever).
#
# WIM tiene conversazioni e archivio in un solo SavedVariables di account
# (WTF/Account/<ACC>/SavedVariables/WIM.lua: WIM3_History, WIM3_HistoryArchive).
# Lo lancia /aggiorna-addon a ogni giro: una copia datata in una cartella FUORI
# dal repo e fuori dalla WTF, solo se il file e' cambiato dall'ultima copia.
# Le chat sono private: non finiscono mai nel repo.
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

New-Item -ItemType Directory -Force -Path $Dest | Out-Null
foreach ($f in $fonti) {
    $acc = Split-Path (Split-Path (Split-Path $f -Parent) -Parent) -Leaf
    $hash = (Get-FileHash $f -Algorithm SHA256).Hash
    $ultima = Get-ChildItem -Path $Dest -Filter "WIM-$acc-*.lua" -ErrorAction SilentlyContinue |
        Sort-Object Name | Select-Object -Last 1
    if ($ultima -and (Get-FileHash $ultima.FullName -Algorithm SHA256).Hash -eq $hash) {
        Write-Output ("WIM {0}: invariato dall'ultima copia ({1})" -f $acc, $ultima.Name)
        continue
    }
    $nome = "WIM-{0}-{1}.lua" -f $acc, (Get-Date -Format "yyyyMMdd-HHmm")
    Copy-Item $f (Join-Path $Dest $nome)
    $kb = [math]::Round((Get-Item $f).Length / 1KB)
    Write-Output ("WIM {0}: copiato {1} ({2} KB) in {3}" -f $acc, $nome, $kb, $Dest)
}
