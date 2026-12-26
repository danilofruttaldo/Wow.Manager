export const meta = {
  name: 'aggiorna-addon',
  description: 'Audit CurseForge/GitHub di tutti gli addon WoW (versioni lette dal manifest) e installa gli aggiornamenti stabili',
  phases: [
    { title: 'Bootstrap', detail: 'legge addons/manifest.json: lista addon, versioni correnti, build' },
    { title: 'Audit', detail: 'latest vs current per ogni addon (cfwidget + GitHub fallback)' },
    { title: 'Update', detail: 'scarica/estrai/backup/installa gli out-of-date' },
  ],
}

const REPO = "c:/src/Wow.Manager"
const MANIFEST = `${REPO}/addons/manifest.json`
const ADDONS_PATH = "/c/Program Files (x86)/World of Warcraft/_retail_/Interface/AddOns"
// WoW Forever: gli addon col campo `giochi` che contiene "forever" vanno installati ANCHE
// qui, meno le cartelle elencate in `forever.senza` (oggi EllesmereUI senza DamageMeters e
// MythicTimer). Senza questo passo Forever resterebbe alla versione vecchia in silenzio.
// Dal lancio (client installato il 2026-11-01) e' _forever_: la beta stava in _classic_beta_,
// disinstallata, e scriverci ancora vorrebbe dire aggiornare una cartella che nessuno legge.
const FOREVER_PATH = "/c/Program Files (x86)/World of Warcraft/_forever_/Interface/AddOns"

// ---- Copia dello storico sussurri di WIM (dal 2026-12-26, richiesta utente) ----
// Parte subito e in parallelo al resto; il risultato si raccoglie solo in fondo. Lo script
// copia WIM.lua (WIM3_History + WIM3_HistoryArchive) in Documenti\WoW Backup\WIM, fuori dal
// repo e dalla WTF, solo se e' cambiato. Le chat sono private: mai nel repo.
const backupP = agent(
`Esegui esattamente questo comando PowerShell e restituisci il suo output testuale, senza commenti:
powershell -NoProfile -File ${REPO}/scripts/wim-backup.ps1
Non modificare nulla e non eseguire altro. Se il comando fallisce, restituisci il messaggio d'errore.`,
  { label: 'backup:wim', phase: 'Bootstrap', effort: 'low' }
)

// ---- Bootstrap: leggi il manifest (la fonte di verita') ----
phase('Bootstrap')
const BOOT_SCHEMA = {
  type: 'object',
  required: ['build', 'addons'],
  properties: {
    build: { type: 'string' }, // es "12.0.7.68235"
    foreverBuild: { type: 'string' }, // es "1.60.1.70707"
    addons: {
      type: 'array',
      items: {
        type: 'object',
        required: ['name', 'slug', 'current', 'source'],
        properties: {
          name: { type: 'string' },     // chiave nel manifest (es "BigWigs", "Leatrix_Plus")
          slug: { type: 'string' },      // ultimo segmento dell'url curseforge (es "big-wigs")
          current: { type: 'string' },   // campo version
          source: { type: 'string' },    // "cfwidget" oppure "github"
          repo: { type: 'string' },      // se github: owner/repo
          retail: { type: 'boolean' },   // installato su retail (giochi assente = solo retail)
          forever: { type: 'boolean' },  // installato anche su WoW Forever
          senza: { type: 'array', items: { type: 'string' } }, // cartelle NON installate su Forever
        },
        additionalProperties: true,
      },
    },
  },
  additionalProperties: true,
}
const boot = await agent(
`Leggi il file JSON ${MANIFEST}. Restituisci dati strutturati:
- build = il valore _meta.wow_build (stringa intera, es "12.0.7.68235").
- foreverBuild = il valore _meta.forever_build (stringa intera, es "1.60.1.70707").
- addons = un elemento per ogni chiave dentro "addons". Per ciascuno:
  - name = la CHIAVE dell'oggetto nel manifest (es "BigWigs", "Leatrix_Plus", "MythicDungeonTools").
  - slug = l'ULTIMO segmento del path del campo "url" (es url ".../addons/big-wigs" -> "big-wigs"; ".../teleport-me-nu" -> "teleport-me-nu").
  - current = il campo "version".
  - source/repo: DEFAULT source="cfwidget". ECCEZIONI (cfwidget rotto, usa GitHub releases): se name=="BigWigs" -> source="github", repo="BigWigsMods/BigWigs"; se name=="MythicDungeonTools" -> source="github", repo="Nnoggie/MythicDungeonTools"; se name=="BigWigs_Forever" -> source="github", repo="BigWigsMods/BigWigs_Forever" (slug 404 su cfwidget).
  - retail = true se il campo "giochi" e' assente OPPURE contiene "retail"; false se "giochi" esiste e non contiene "retail".
  - forever = true se il campo "giochi" esiste e contiene "forever", altrimenti false.
  - senza = l'array "forever.senza" se c'e', altrimenti [].
Non inventare addon: includi esattamente quelli presenti nel manifest.`,
  { label: 'bootstrap:manifest', phase: 'Bootstrap', schema: BOOT_SCHEMA }
)
if (!boot || !boot.addons || !boot.addons.length) {
  log('Bootstrap fallito: impossibile leggere il manifest. Stop.')
  return { error: 'bootstrap_failed' }
}
// Dal 2026-12-21 l'utente gioca solo a WoW Forever ("fino a prova contraria"): di default si
// auditano e installano SOLO gli addon con "forever" in `giochi`, e solo su _forever_. Gli addon
// condivisi (EllesmereUI, BigWigs...) restano alla versione vecchia su retail, e il campo
// `version` del manifest da quel momento vale per Forever. Per tornare al giro completo:
// Workflow({ name: "aggiorna-addon", args: { retail: true } }).
const CON_RETAIL = !!(args && args.retail)
const ADDONS = CON_RETAIL ? boot.addons : boot.addons.filter(a => a.forever)
if (!CON_RETAIL) {
  const saltati = boot.addons.filter(a => !a.forever).map(a => a.name)
  log(`Solo Forever: ${ADDONS.length} addon. Saltati perche' solo retail: ${saltati.join(', ') || 'nessuno'}.`)
}
// flavor token retail, es "12.0.7.68235" -> BUILD "12.0.7" e token "120007"
const p = boot.build.split('.')
const BUILD = `${p[0]}.${p[1]}.${p[2]}`
const TOKEN = `${p[0]}${String(p[1]).padStart(2, '0')}${String(p[2]).padStart(2, '0')}`
const BUILD_R = BUILD, TOKEN_R = TOKEN
// Addon SOLO Forever (retail=false): l'audit li confronta con la build di Forever, perche'
// pubblicano solo file per la 1.60.x e con la build retail non ne troverebbe mai uno.
const pf = (boot.foreverBuild || '').split('.')
const F_BUILD = pf.length >= 3 ? `${pf[0]}.${pf[1]}.${pf[2]}` : ''
const F_TOKEN = pf.length >= 3 ? `${pf[0]}${String(pf[1]).padStart(2, '0')}${String(pf[2]).padStart(2, '0')}` : ''
log(`Manifest: ${ADDONS.length} addon, build ${boot.build} (flavor ${TOKEN}), Forever ${F_BUILD || '?'}.`)

// ---- Audit ----
const AUDIT_SCHEMA = {
  type: 'object',
  required: ['name', 'current', 'latest', 'needsUpdate', 'source'],
  properties: {
    name: { type: 'string' }, current: { type: 'string' }, latest: { type: 'string' },
    needsUpdate: { type: 'boolean' }, source: { type: 'string' },
    downloadUrl: { type: 'string' }, fileName: { type: 'string' }, notes: { type: 'string' },
  },
  additionalProperties: true,
}

phase('Audit')
const audits = await parallel(ADDONS.map(a => () => {
  const soloForever = a.retail === false && a.forever && F_BUILD
  const BUILD = soloForever ? F_BUILD : BUILD_R
  const TOKEN = soloForever ? F_TOKEN : TOKEN_R
  const common = `Sei un auditor di versioni addon WoW. Build ${soloForever ? 'WoW Forever' : 'retail'} corrente: ${BUILD} (flavor token ${TOKEN}). Considera SOLO release stabili (NO alpha/beta). Addon: ${a.name}, versione installata: "${a.current}". Restituisci dati strutturati, niente prosa.`
  let prompt
  if (a.source === 'github') {
    prompt = `${common}
Esegui: curl -s --max-time 30 "https://api.github.com/repos/${a.repo}/releases/latest"
tag_name = versione latest. Tra gli assets prendi l'asset .zip (NON release.json): usa il suo browser_download_url come downloadUrl e il suo name come fileName.${soloForever ? `
ATTENZIONE: addon SOLO Forever. Se la release ha piu' zip per flavor (es. -Forever, -Vanilla, -TBC, -Wrath, -Cata, -Mists, -all), prendi SOLO quello che finisce in "-Forever.zip" (maiuscole/minuscole indifferenti). Mai "-all" (contiene tutti i flavor) ne' un altro flavor. Se manca lo zip -Forever: needsUpdate=false, notes che lo dice.` : ''}
needsUpdate = true se tag_name diverso da "${a.current}". source="github".`
  } else {
    prompt = `${common}
Esegui: curl -s --max-time 30 "https://api.cfwidget.com/wow/addons/${a.slug}"
Nel JSON "files" e' ordinato dal piu recente. Trova il PRIMO file con type=="release" il cui array "versions" contiene "${BUILD}".
ATTENZIONE multi-flavor (es. Leatrix_Plus): scarta filename con -classic/-bcc/-wrath/-cata/-mists/-titan e file le cui versions NON includono ${BUILD}. Prendi solo il release ${soloForever ? 'per WoW Forever' : 'retail'}.
latest = numero versione ricavato dal filename (es "Baganator-807.zip"->"807", "CursorRing-v1.5.3.zip"->"v1.5.3", "TomTom-v4.3.5-release.zip"->"v4.3.5-release"); mantieni prefisso 'v' se presente nel filename. fileName = nome esatto del file.
Costruisci downloadUrl forgecdn da file id: https://mediafilez.forgecdn.net/files/AAAA/BBB/<fileName> dove AAAA = prime 4 cifre del file id, BBB = cifre rimanenti SENZA zero iniziale (es 8261983 -> 8261/983 ; 8262012 -> 8262/12 ; 8231037 -> 8231/37).
VERIFICA: curl -sI --max-time 30 "<downloadUrl>" deve dare HTTP 200 e content-type zip/octet-stream. Se ricevi text/html o xml, il subbucket e' sbagliato: ricontrolla AAAA/BBB.
needsUpdate = true se latest diverso da "${a.current}". source="cfwidget".
Se cfwidget e' vuoto/errore: needsUpdate=false, latest="?", notes con l'errore.`
  }
  return agent(prompt, { label: `audit:${a.name}`, phase: 'Audit', schema: AUDIT_SCHEMA })
}))

const valid = audits.filter(Boolean)
const updates = valid.filter(x => x.needsUpdate && x.downloadUrl)
log(`Audit: ${valid.length}/${ADDONS.length} ok. Update: ${updates.length ? updates.map(u => u.name + ' ' + u.current + '->' + u.latest).join(', ') : 'NESSUNO'}`)

// ---- Update ----
const INSTALL_SCHEMA = {
  type: 'object', required: ['name', 'ok'],
  properties: {
    name: { type: 'string' }, newVer: { type: 'string' }, folders: { type: 'array', items: { type: 'string' } },
    ok: { type: 'boolean' }, tocInterface: { type: 'string' }, notes: { type: 'string' },
  },
  additionalProperties: true,
}

phase('Update')
const installed = await parallel(updates.map(u => () => {
  const m = ADDONS.find(a => a.name === u.name) || {}
  const senza = (m.senza || []).join(' ')
  // retail=false (addon solo Forever): niente passo 6, si installa solo il 6b.
  const passoRetail = (m.retail === false || !CON_RETAIL)
    ? `6. SALTA retail: ${m.retail === false ? 'questo addon sta SOLO su WoW Forever' : 'questo giro aggiorna solo WoW Forever'}, non toccare "${ADDONS_PATH}".\n`
    : `6. Per OGNI cartella X estratta: cp -r "${ADDONS_PATH}/X" "/tmp/wow-upd/wf/bak/X" 2>/dev/null ; rm -rf "${ADDONS_PATH}/X" ; cp -r "ext_${u.name}/X" "${ADDONS_PATH}/X"\n`
  const passoForever = m.forever
    ? `6b. ANCHE WoW Forever: per OGNI cartella X estratta che NON e' fra [${senza}]: cp -r "${FOREVER_PATH}/X" "/tmp/wow-upd/wf/bak/forever_X" 2>/dev/null ; rm -rf "${FOREVER_PATH}/X" ; cp -r "ext_${u.name}/X" "${FOREVER_PATH}/X". Le cartelle elencate fra parentesi su Forever NON si installano. Riporta in notes quante cartelle hai copiato su Forever.\n`
    : ''
  return agent(
`Installa l'update dell'addon WoW ${u.name} (${u.current} -> ${u.latest}). Sovrascrivi i file: le modifiche vengono lette al prossimo /reload o riavvio, non serve che WoW sia chiuso.
Passi (bash):
1. mkdir -p /tmp/wow-upd/wf/bak && cd /tmp/wow-upd/wf
2. curl -sL --max-time 180 -o "${u.fileName}" "${u.downloadUrl}"
3. file "${u.fileName}"  -> DEVE contenere "Zip archive". Se e' HTML/XML/ASCII, ferma e restituisci ok=false con notes.
4. rm -rf "ext_${u.name}" && mkdir "ext_${u.name}" && unzip -q "${u.fileName}" -d "ext_${u.name}"
5. ls -1 "ext_${u.name}"  -> sono le cartelle addon top-level da installare.
${passoRetail}${passoForever}7. Leggi la riga '## Version' e '## Interface' del .toc principale installato (su Forever se retail e' saltato) (quello che matcha il nome cartella primaria) per confermare.
Restituisci: name, newVer (dal toc), folders (array cartelle installate), tocInterface (riga ## Interface), ok=true se versione installata == "${u.latest}", notes.`,
    { label: `install:${u.name}`, phase: 'Update', schema: INSTALL_SCHEMA }
  )
}))

const backupWim = await backupP

return {
  backupWim: backupWim || 'backup WIM: agente senza risposta, copia NON verificata',
  build: boot.build,
  soloForever: !CON_RETAIL,
  flavor: TOKEN,
  auditedCount: valid.length,
  failedAudit: ADDONS.filter(a => !valid.find(v => v.name === a.name && v.latest !== '?')).map(a => a.name),
  upToDate: valid.filter(v => !v.needsUpdate && v.latest !== '?').map(v => `${v.name} ${v.current}`),
  updates: updates.map(u => ({ name: u.name, from: u.current, to: u.latest, downloadUrl: u.downloadUrl, fileName: u.fileName })),
  installed: installed.filter(Boolean),
  // PROMEMORIA post-run (manuale): aggiornare addons/manifest.json + installs.log con le versioni nuove;
  // ri-applicare le PATCH LOCALI se aggiornati: BigWigs (translation nag itIT off in Loader.lua),
  // TeleportMenu (Lightveil Recall Beacon 276371 spostato in Data/Items.lua ItemTeleports).
}
