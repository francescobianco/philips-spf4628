# Diario di ricostruzione — Philips SPF4628

## Premessa: perché lo facciamo

Questa cornice digitale **non è utilizzabile con il suo firmware originale**: la
memoria NAND interna è degradata e restituisce dati instabili (vedi le prove
qui sotto). Il firmware di fabbrica si fida della NAND e, quando legge un
blocco rovinato, produce i glitch e gli errori che hanno fatto ritirare la
cornice dal soggiorno.

L'obiettivo del progetto **non è buttare l'hardware**. L'idea è:

> **patchare il firmware perché gestisca la NAND rotta** — isolare i blocchi
> difettosi, trattarli come zone morte e, dove serve, riempirli con *dummy
> data* (dati fittizi coerenti), così che il firmware non ci legga né scriva
> contenuti utili e la cornice torni usabile con la parte sana della memoria.

In pratica vogliamo aggiungere al firmware una forma di **bad-block
management**/mappa di blocchi guasti che oggi manca o non basta. Il resto del
chip (SoC, schermo, lettore SD, USB) funziona: è solo la NAND il punto debole.

Questo diario racconta cosa è stato fatto e come proseguire. Per i dettagli
operativi di ogni log vedi `AGENTS.md`; questo file è il filo del ragionamento.

---

## Stato dell'hardware (accertato)

| cosa | valore |
|---|---|
| USB ID | `1de1:1101` (Actions Microelectronics), stringhe `ARTEK` / `UDISK` |
| velocità USB | 2.0 high speed (480 Mbit/s) |
| SoC | USB attribuito ad Actions Micro; famiglia, core e sigla del SoC da verificare sulla scheda |
| memoria interna | NAND, vista come `Philips DPF NAND`, 1 923 072 000 byte (~1,79 GiB) |
| filesystem | FAT32, etichetta `PhotoFrame`, nessuna tabella partizioni; 32 settori riservati, 2 FAT da 3661 settori |
| seconda unità | lettore schede `DPF SD/MMC/XD` (LUN 1), "Not Ready" senza scheda |
| contenuto | 55 foto JPEG, ~16% pieno |

**Diagnosi della NAND.** Due letture complete della memoria danno contenuti
diversi senza che nessuno scriva. In un caso il blocco 1772 (zona dati non
allocata) è passato da tutto `0xFF` a `0xFF` con **un solo bit ribaltato
(0xF7 a offset 0x0d306a)**: un bit-flip in un blocco cancellato. È il quadro
tipico di **NAND MLC invecchiata** (read-disturb, ECC saltato sulle pagine
cancellate). Le pagine *scritte* sono protette da ECC, quindi le 55 foto
risultano integre; ma la memoria non è affidabile nel tempo. Verdetto degli
script: `READ_UNSTABLE`. La scrittura di un file di prova invece funziona
(scrive, rilegge identico, cancella).

---

## Cronologia

### 2026-12-10 — pomeriggio (in ufficio, alla postazione)

1. Collegata la cornice via USB. Non compariva come disco: **`usb_modeswitch`**
   la scambia per un proiettore Philips PicoPix (stesso USB ID) e stacca il
   driver `usb-storage`. Scritta la regola udev `41-...-no-modeswitch.rules`.
   (Prima versione sbagliata: `RUN=""` è rifiutato da udev; corretta in
   `RUN:="/bin/true"`.)
2. Scritto `scripts/diagnose.sh`: ricognizione USB, lettura completa ×2 con
   immagine di backup, `fsck -n`, prova di scrittura, confronto blocco per
   blocco. Output in `logs/`, con riga di riepilogo `chiave=valore` e verdetto.
3. Aggiunto l'heartbeat a schermo (lo script sembrava bloccato perché scriveva
   solo nel log — vedi memoria `long-scripts-show-progress`).
4. Prima diagnosi: NAND instabile, hub USB che fa cadere il mouse (EMI).
   L'utente conferma: ritirata dal soggiorno per glitch che sembravano software.

### 2026-12-10 — sera (da casa, via SSH su VPN aziendale)

5. Riorganizzati gli script in `scripts/` + `Makefile` (`make init/diagnose`).
   `make init` installa strumenti e regole udev, trova la cornice ovunque sia
   collegata, e verifica l'accesso senza sudo (regola `70-...-access.rules`,
   vendor `1de1`). **Nota SSH:** la regola `uaccess` vale per la sessione
   fisica alla postazione, non per SSH; i nodi `/dev/sg*`, `/dev/sdX` possono
   non essere scrivibili da remoto finché `make init` non gira sulla sessione
   giusta.
6. Salvato il blocco 1772 e trovato il bit-flip (sopra).
7. `scripts/probe.sh`: manda comandi SCSI uno alla volta, si ferma se la
   cornice cambia USB ID o smette di rispondere. Risultati:
   - stack SCSI minimo: solo INQUIRY standard, niente VPD, niente REPORT LUNS;
   - opcode `0xFF` (lo switch display dei PicoPix / libam7xxx è `ff 02`): tutti
     "Invalid opcode" → **questa cornice non ha la modalità display AM7xxx**;
   - scansione `0xC0`–`0xFE`: rispondono solo tre opcode —
     sul LUN NAND `0xCC` restituisce l’ASCII `1de1:1101` e `0xCB`
     restituisce `ff 00`. Il significato di `0xCB` resta aperto.
     Con `0xEE` il lettore SD vuoto risponde «Medium not present»;
   - i sei tentativi di lettura oltre la fine avevano LBA entro la capacità
     e chiedevano zero settori. Il comportamento oltre capacità resta aperto.
8. Predisposto l'archivio cifrato per i software originali: `scripts/vault.sh`
   (gpg AES256) + `firmware/MANIFEST.md` (solo nomi/hash). Creata la repo
   **privata** `github.com/francescobianco/philips-spf4628-vault`.
9. Caccia al firmware: Philips **non pubblica più** l'aggiornamento della
   SPF4628; Internet Archive era offline. Da riprovare.

---

### Verifica sulla cornice e punto di ripresa (19:58–19:59 UTC)

Con CDB di 10 byte, READ CAPACITY restituisce `00 39 4f df 00 00 02 00`
(ultimo LBA 3.755.999, settori da 512 byte). READ(10) di un settore
restituisce 512 byte sia a LBA 0 sia all’ultimo LBA. Il settore zero
coincide byte per byte con l’immagine di backup del pomeriggio.
[Settore zero](logs/probe-20261210T195841Z.log) ·
[Capacità e ultimo settore](logs/probe-20261210T195855Z.log).

| CDB di 12 byte, fase IN 512 | NAND | SD vuota |
|---|---|---|
| CB seguito da zeri | Good, `ff 00` | Good, `00 00` |
| CC seguito da zeri | Good, ASCII `1de1:1101` | Good, nove byte zero |

La lunghezza delle risposte coincide sui due LUN, il contenuto cambia.
Il prossimo confronto richiede una SD leggibile: verificare la capacità
del LUN SD, poi ripetere CB e CC sullo stesso LUN. Se i byte cambiano,
la presenza della scheda influisce sulla risposta. Se restano a zero,
avremo osservato lo stesso risultato nei due stati provati.
[SD vuota](logs/probe-20261210T195913Z.log) · [NAND](logs/probe-20261210T195923Z.log).

## Cosa sappiamo del firmware / del chip

Dalla documentazione di dispositivi **imparentati** (non identici — da
confermare sul nostro esemplare):

- **libam7xxx** (proiettori Acer/PicoPix della famiglia studiata): protocollo USB a
  pacchetti; comando di switch `55 53 42 43 … ff 02 …`. La SPF4628 ha rifiutato il CDB provato.
- **Teardown MiraScreen** (Actions AM8252/AM8251, MIPS 24K): catena di boot
  **BROM → MBRC → BREC → server ADFU**; NAND con geometria nota; partizioni
  `rootfs,user1,vram,reserve`; MBR testuale "Actions MicroElectronics Native
  MBR…"; console **UART 115200 8N1 su ttyS1**; modalità download **ADFU**
  enumerata come **`1de1:1205`** (cortocircuitando dei pin o tenendo premuto un
  tasto all'accensione). Strumento ADFU open source:
  `github.com/96boards-bubblegum/linaro-adfu-tool`.

Da verificare sul nostro esemplare: sigla esatta del SoC, geometria reale
della NAND, layout delle partizioni e dove sta il firmware.

---

## Preparazione del firmware custom — punto di ripresa

La via di aggiornamento documentata per SPF4628 è la SD. In modalità PC
abbiamo verificato il trasporto mass storage e due LUN. La lettura USB del
volume foto non fornisce un’immagine di ripristino del firmware. Il manifest locale elenca ora un installer PC; manca ancora un aggiornamento SD. La ricerca sul supporto Philips non ha prodotto un
pacchetto SPF4628/12; una query CDX per `download.p4c.philips.com/files/s/spf46*`
con filtro HTTP 200 ha restituito una lista vuota. Una seconda query per
prefisso senza filtro è scaduta dopo 20 secondi.

Il prossimo dato da raccogliere sulla cornice è **Impostazioni → Info →
versione software**, insieme alla sigla completa sull’etichetta. La 1.04H
illustrata nel manuale è un indizio per la ricerca. Per un eventuale dump
serve prima identificare i chip o acquisire il log di boot in ricezione.

Il [protocollo e la procedura di ricostruzione](firmware/PROTOCOLLO.md)
raccolgono CDB, fasi dati, risposte e fonti, seguiti dalla procedura
dall’acquisizione fino al collaudo. Il primo passo offline disponibile è
`python3 scripts/firmware-inspect.py FILE`. Il primo traguardo della build
è ricomporre l’originale e verificarne i byte. Per la patch NAND manca
ancora una relazione verificata fra LBA instabile e blocco fisico. Una
prima modifica circoscritta e testabile è la gestione di una foto
illeggibile nello slideshow, se il componente si rivelerà ricostruibile.

### Verifica da remoto del backup FAT32

Dalla VPN è possibile lavorare sulla copia già acquisita. La scansione in
sola lettura delle directory allocate del backup del pomeriggio, usando la
prima FAT, conta 5 directory inclusa la radice e 56 file. Le estensioni
dei nomi brevi FAT sono 55 `JPE` e una vuota. Il file senza estensione pesa 76 byte
e contiene esclusivamente un GUID tra parentesi graffe in UTF-16LE. Questo inventario copre solo i file
attivi del volume esposto. Il [log diagnostico](logs/spf4628-20261210T163802Z.log)
riporta indipendentemente 56 file e 55 JPEG.

### Ricerca da remoto di PhotoManager

Il [supporto Philips spagnolo per PCSW200/00](https://www.philips.es/c-p/PCSW200_00/software-de-ordenador-para-photoframe/soporte)
è indicizzato con PhotoManager **1.0.1.7**, ZIP da **12,4 MB**, 25 luglio 2008.
Philips elenca un software PC con la stessa versione e dimensione per la
[7FF2CMI/00](https://www.philips.fr/c-p/7FF2CMI_00/lcd-17.8-cm-7-pouce-zone-de-vis.-16.5-cm-6.5-pouce/aide).
Questo amplia la ricerca ai CD della serie 7FF. L’identità dei due pacchetti
richiederà il confronto degli hash. Per SPF2007/12 Philips elenca invece
[PhotoManager 4.01](https://www.philips.co.uk/c-p/SPF2007_12/7-inch-multimedia-43-frame-ratio/support).

Le API PRX per PCSW200/00 (UK e Spagna) hanno restituito il solo URL prodotto.
Il percorso ipotizzato `/files/p/pcsw200_00/pcsw200_00_pcs_eng.zip`
su `download.p4c.philips.com` ha restituito HTTP 530 e 17 byte di testo.
Anche il tentativo sul percorso 7FF1M4/75 tramite l’host con prefisso
`www.download` ha restituito HTTP 530. Wayback Availability ha segnalato
un errore upstream 403 per entrambi i percorsi consultati: lo stato delle
copie storiche rimane aperto.

**Punto di ripresa:** acquisire il CD PCSW200/00 o quello della 7FF2CMI/00
con PhotoManager 1.0.1.7. Inventariare installer, eseguibili, DLL e INF su
una copia privata. Cercare identificativi USB in ASCII e UTF-16LE e verificare
come il programma seleziona il volume. L’import di DeviceIoControl da solo
non identifica il comando SCSI; anche una semplice enumerazione dei volumi
può richiamarlo. Attribuire CB/CC all’applicazione solo con un riscontro nel
percorso di chiamata o in una cattura. Nessun binario acquisito in questa
sessione; compatibilità con SPF4628/12 ancora aperta.

### Recupero riuscito — Philips Photo Manager 1.0.1.6

1. Nel catalogo Internet Archive la ricerca limitata a `mediatype:software`
   con `title:photoframe OR title:"photo frame" OR 7ff2 OR pcsw200 OR photomanager`
   ha individuato il [CD Philips Photo Frame V 3.0](https://archive.org/details/philips-photo-frame-v-3.0).
   Il campo `files` dei [metadati](https://archive.org/metadata/philips-photo-frame-v-3.0)
   elenca `Philips PhotoFrame v3.0.iso` (355508224 byte).
2. Letta la directory ISO con `xorriso -indev "$ISO" -find /PhotoManager/setup.exe -exec report_lba`.
   L’installer occupa 13040733 byte a partire dal settore ISO 162316
   (2048 byte/settore). Il server ha restituito HTTP 206 per l’intervallo
   inclusivo 332423168–345463900. Il [secondo CD archiviato](https://archive.org/details/pf-edfu)
   contiene lo stesso percorso alla stessa posizione. Gli installer recuperati
   dalle due immagini coincidono byte per byte. Il confronto copre il file
   dell’installer; le immagini ISO complete hanno hash di catalogo diversi.
3. Per recuperare lo stesso file dalla radice del repo, eseguire
   `scripts/recover-photomanager.sh` (oppure aggiungere `--alternate` per il secondo CD) e `make vault-verify`. Lo script controlla
   SHA-256 prima di pubblicare il file nella directory locale ignorata da Git.
   Il [manifest](firmware/MANIFEST.md) conserva hash e provenienza. Per creare
   la copia di conservazione cifrata usare `make vault-pack` con la passphrase
   del proprietario, quindi conservare il .tar.gpg nel vault privato.
4. In una directory privata estrarre con
   `innoextract -d "$LAVORO" firmware/originals/PhotoManager-CD3-setup.exe`.
   La dicitura del CD è v3.0, l’installer si presenta come Photo Manager 1.1,
   mentre la risorsa Windows FileVersion di setup e applicazione indica
   **1.0.1.6**. SHA-256 di `app/PhotoManager.exe`:
   `d38889e792664af1fbac54c6c2ce7d961670f30709afabf30a2abe0e633ea4a0`.
   La release 1.0.1.7 rimane un candidato distinto.

Il [risultato dell’analisi statica](firmware/PROTOCOLLO.md#riconoscimento-da-windows-photomanager-1016)
individua un confronto sul descrittore storage. Per verificare se una release
successiva introduce il supporto per DPF NAND, ripetere lo stesso confronto
sulla 1.0.1.7 o sulla 4.01. Per altri utenti lo script e l’hash consentono il
recupero senza distribuire nel repository pubblico l’eseguibile proprietario.

### Ipotesi OEM: il firmware non è di Philips (2026-12-10 sera)

Ipotesi del proprietario: Philips non ha scritto un firmware proprio, e i
firmware di cornici con lo stesso chip sono equivalenti. Riscontri finora:

- l'ID USB `1de1` è di Actions Microelectronics; le stringhe USB sono di un
  terzo (`ARTEK` / `UDISK`), non di Philips;
- le immagini prodotto sul catalogo Philips si chiamano `tpv_*`, e manuali e
  guide delle SPF arrivano da `tpvpxmqas.saas.contentserv.com`: le cornici
  erano prodotte su licenza da **TPV**;
- l'API PRX non elenca firmware per nessuna SPF della stessa generazione
  (SPF1017, 2007, 2017, 4008, 4608, 4610, 4628, 5008, 5010, 5208, 7008,
  7010, 7208, 1208); le pagine di supporto attuali non hanno «Software & drivers».

Nessun firmware compatibile trovato in rete (forum EN/RU/CN, Softpedia,
Acer AF307). I firmware Actions dell'epoca usano il contenitore **AFI**, per
cui esistono estrattori (`s1fwx`, ATJUpload). Per scegliere i candidati serve
la sigla del SoC: senza, "stesso chip" resta un'ipotesi. Il firmware esatto
è comunque nella NAND, in un'area che la modalità PC non espone.

### Primo firmware assimilabile: PicoPix PPX2340 (AM7531)

Non è una cornice: è un proiettore Philips/Sagemcom del 2014. Il firmware
ufficiale è ancora online sul bucket del licenziatario Philips (hash nel
[manifest](firmware/MANIFEST.md)). È costruito sullo stesso SDK Actions
«AM7X DPF»: intestazione `ActionsFirmware`, partizioni ADFU, MBRC, BREC,
LINUX, rootfs; SoC AM7531, Linux su MIPS, driver NAND `am7x_nftl`. Nella
tabella USB a 0x65c3c4 ci sono `1de1:1101`, `actions` e **`artek`**, e il
gadget mass storage si presenta come `HS UDISK DEVICE`. Quindi `ARTEK` e
`UDISK` della nostra cornice sono le stringhe predefinite dell'SDK Actions,
non di Philips: l'ipotesi OEM regge. Un frame Hama con 1de1:1101 riportava
`GENERIC DPF NAND` / `GENERIC DPF SD/MMC/XD` ([thread usb-storage](https://groups.google.com/a/lists.one-eyed-alien.net/g/usb-storage/c/0nUG2gflLVw)):
`DPF NAND` è il nome generico dell'SDK con il vendor sostituito.
La stringa `DPF NAND` non compare nel firmware del PPX2340. Il gestore dei comandi
vendor (`usb_debug`, «invalid vendor cmd») va ancora collegato a CB/CC/EE.
Scartati: Sony DPF-D830 (MStar), Transcend PF700 (Amlogic), Kodak (Amlogic),
Rollei e Hama (nessun firmware pubblicato).

### I comandi CB/CC sono ADFU dell'SDK Actions (disassemblaggio PPX2340)

Nel firmware del PPX2340, `g_file_storage.ko` gestisce gli stessi opcode
della nostra cornice con lo **stesso codice**: CB = `ADFU_TEST_READY`
risponde `ff 00`, CC = `ADFU_GETDISK` stampa `1de1:1101` solo sul primo
LUN, altrimenti zeri. Coincidono con le risposte della SPF4628 byte per
byte: l'ipotesi OEM è confermata, la cornice usa l'SDK Actions AM7X.
Lo stesso modulo ha due comandi che la scansione 0xC0–0xFE non poteva
vedere: **AF** (`ADFU_GETSYSINFO`, sola lettura: tipo NAND, BREC,
intestazione firmware) e **B0** (aggiornamento: scrittura boot, scrittura
NAND, e lettura del firmware con i sotto-comandi 11 e 10). Dettagli e trappole
(B0 con il sotto-comando 0 = `nand_logical_update` senza controlli) in
[PROTOCOLLO](firmware/PROTOCOLLO.md#comandi-vendor--protocollo-adfu-dellsdk-actions-am7x-dal-firmware-ppx2340).
Prossimo passo: AF da 256 byte sulla cornice, poi lettura del firmware via
B0 11 → 10 per avere il firmware vero della SPF4628.

### AF sulla cornice: sysinfo letto (21:05 UTC)

`scripts/probe.sh --in 256 af0000000000000001000000` → Good, 256 byte,
cornice sana dopo ([log](logs/probe-20261210T210547Z.log)). Contenuto:
`SYS INFO`, `HWc9`; **`F648`** (stessa sigla dei blocchi di boot del
PPX2340); intestazione firmware `FW` + 1de1:1101 + versione
**`1777.0000.MT_`**, vendor/prodotto SDK `actions` / `media player`;
BREC con firma `aa55` e checksum `0x1318`; **`0x394fe0` = 3 756 000
settori** (la capacità del LUN 0) e **`0x3ba000` = 3 907 584 settori**
logici in totale. Restano **151 584 settori (~74 MiB) non esposti al PC**:
l'area firmware letta da `nand_adfu_read`. Prossimo passo: aggiungere a
`probe.sh` la fase OUT e leggerla con B0 11 → 10.

### Primo settore del firmware nascosto letto via ADFU (21:07 UTC)

`probe.sh` ha ora `--out HEX` (fase dati verso la cornice) e rifiuta ogni
`b0` con sotto-comando diverso da 0a/0b. Sequenza:
`scripts/probe.sh --out 00000000 b000000000000004000b0000` (RDLBA = 0), poi
`scripts/probe.sh --in 512 b000000000000001000a0000` (RDFW, 1 settore) →
Good, 512 byte, cornice sana ([LBA](logs/probe-20261210T210757Z.log) ·
[settore](logs/probe-20261210T210758Z.log)). È l'intestazione LFI: `55aa`,
`1777.0000.MT_`, 1de1:1101, `actions`/`media player`, le stesse capacità di AF,
anno `0x07db` = 2011, **`F:E1.06` / `U:U1.06`**, **`Philips`** /
`USB DISK DEVICE` / `1.00` (origine della risposta INQUIRY), descrittori
USB `Actions Semiconductor Co., Ltd.` e `Actions Mtp Device` (`1de1:2200`),
checksum `19a2` in coda.

Incidente senza danni: provando il blocco di sicurezza ho inviato per errore B0 0b e B0 0a
senza fase dati (log 210727Z e 210729Z). La cornice ha fatto stall, il kernel
ha resettato l'USB, e la cornice è tornata sana. Nel codice decompilato,
`check_adfu_command` rifiuta il comando prima di agire se la direzione non torna.
Da ora: blocco di sicurezza provato solo offline.

### Firmware della SPF4628 copiato e verificato (21:11–21:20 UTC)

`scripts/dump-firmware.sh` legge l'area nascosta con B0 0b/0a a blocchi
di 32 settori (16 KiB: con 64 la cornice va in stall e il kernel la resetta).
Due copie complete da 151 584 settori, zero settori illeggibili, 33 e 27
riprese automatiche dopo reset USB sparsi a caso
([1](logs/dump-20261210T211130Z.log) · [2](logs/dump-20261210T211623Z.log)).

Contenuto: **non Linux** ma il sistema a moduli Actions (come i lettori MP3/MP4):
intestazione LFI + tabella di **69 file 8.3** (`KINIT.BIN`, `SYSCFG.SYS`,
`NAND648.DRV`, `FS.DRV`, `UDISK.APP`, `UPGRADE.DRV/APP`, `DECJPEG.DRV`,
`CONFIG.APP`, `EASY.RES`, font `U16/U24.BIN`…), 19 298 settori = 9,4 MiB.
Il codice è MIPS little-endian. Il firmware è presente in **tre copie**
(settori 0, 22528, 61440). Checksum per file = somma a 32 bit di parole LE;
intestazione = somma a 16 bit dei byte 0..509.

**Il guasto visto da vicino:** la NAND contiene i dati giusti, ma ogni
tanto una lettura restituisce dati sbagliati **senza errore**. Le due copie
differiscono in 142 settori su 151 584. Nella prima, `U24.BIN` era sbagliato
in copia 1 e 2: rilette, quelle zone coincidono con la copia buona.
Nella seconda copia del firmware erano sbagliati anche `DECBUF.DRV` e `U16.BIN`, nella terza
`CONFIG.APP`. È la causa dei glitch: la cornice carica dalla stessa NAND.

`scripts/firmware-assemble.py` sceglie per ogni file una lettura con
checksum giusto: ciascuna copia completa da sola dà 69/69 file verificati e le
due immagini ricomposte sono identiche. Risultato: `SPF4628-fw1777-E1.06-verified.bin`
(hash nel [manifest](firmware/MANIFEST.md)), solo in `firmware/originals/`.

### Trovato nel codice il perché dei dati sbagliati (Ghidra, 21:30 UTC circa)

Nel driver `NAND648.DRV`, la lettura di pagina con tentativi (`FUN_8001fe10`), dopo
fino a 1000 tentativi falliti per errore ECC non correggibile, esegue
`if (r == 0x1100 || r == 0x1002) r = 0;`: **l'errore viene riportato come
successo**. Il caricatore dei moduli nel kernel non controlla i checksum e usa
solo la prima delle tre copie. Una pagina letta male arriva così dritta in memoria come
codice, risorsa o foto: sono i glitch. Dettagli e punti di patch in
[PROTOCOLLO](firmware/PROTOCOLLO.md#firmware-spf4628-17770000-driver-nand-e-caricatore-ghidra-2026-12-10).

### Come funziona l'aggiornamento da SD (Ghidra, 21:40 UTC circa)

Il file da mettere nella radice della SD si chiama **`Philips_SPF46x8e.BIN`**
(scelto da `UPGRADE.APP` in base a un valore di configurazione; esistono anche
`Philips_SPH84X8a.BIN` e `Philips_SPF23X7a.BIN`). Non se ne trova copia in rete.
Il formato è il contenitore `ActionsFirmware` del PPX2340. L'unico controllo è
una **somma a 32 bit** (dall'offset 0x40 alla fine, voce `CHECKSUM`), verificata
sul file ufficiale del PPX2340: nessuna firma. `UPGRADE.DRV` scrive in
sequenza MBREC, BREC e immagine `FIRM` (le tre copie del firmware). Le voci
assenti vengono saltate con un errore registrato. Il disco foto viene formattato
solo se cambia il suo offset. Possiamo quindi costruire un `Philips_SPF46x8e.BIN` con
la sola voce `FIRM`, contenente il firmware patchato, senza toccare il bootloader.
Dettagli in [PROTOCOLLO](firmware/PROTOCOLLO.md#aggiornamento-da-sd-formato-del-file-e-procedura-ghidra-2026-12-10).

### File d'aggiornamento di prova e un ostacolo (22:00 UTC circa)

I tre dubbi sono chiariti (dettagli in PROTOCOLLO). Senza le voci MBREC/BREC il bootloader
non viene toccato. `scripts/make-upgrade.py` costruisce e verifica un
`Philips_SPF46x8e.BIN` con il firmware originale (non mandato alla cornice). Il contenitore è
valido, ma `UPGRADE.DRV` **ricalcola la disposizione della NAND** arrotondando
le aree al blocco della NAND. L'area utente attuale (33808 settori) non è
allineata a nessun blocco realistico, quindi qualsiasi aggiornamento da SD sposterebbe il disco
foto, lo **formatterebbe** e svuoterebbe l'area delle impostazioni. Le foto sono già
salvate in `backups/`, ma il rischio sull'area utente non è misurato. L'alternativa che
conserva la disposizione è scrivere le sole tre copie del firmware via ADFU
(B0 9 + 8), che va studiata in `g_file_storage.ko` e nel BREC.

### I comandi di scrittura via USB (Ghidra, 22:30 UTC circa)

Il gestore ADFU della cornice è `FSG.DRV`. B0 9 imposta il settore, B0 8 scrive
settori dell'area firmware attraverso l'FTL del driver NAND (niente cancellazioni a
mano). B0 1 svuota la cache del driver senza riavviare, B0 0 svuota e riavvia: sulla
cornice **non** è il `nand_logical_update` del PPX2340. Scrivendo per questa
via la disposizione della NAND non viene ricalcolata, quindi foto e impostazioni restano. Gli
errori di scrittura però non arrivano al PC: ogni blocco va riletto. Procedura e rischi in
[PROTOCOLLO](firmware/PROTOCOLLO.md#scrittura-via-usb-adfu-b0-sulla-cornice-fsgdrv-ghidra-2026-12-10).

### Primo collaudo di scrittura (22:41 UTC)

Riscritti via USB 32 settori della copia 3 (65536–65567) con il loro stesso contenuto:
tutti i comandi sono stati accettati, le riletture tornano identiche, la cornice risponde e il disco
foto è intatto. Con dati identici però non è ancora provato che la scrittura sia
avvenuta davvero. Prossima prova: un contenuto diverso nella copia 3, poi il ripristino.

### ▶ RIPRENDERE DA QUI (2026-12-10, 22:50 UTC)

Stato: la scrittura via USB è collaudata solo con dati identici (log
`adfu-write-20261210T214128Z`). Passo successivo concordato: nella copia 3
(settori 65536–65567) scrivere gli stessi 16 KiB **con un byte cambiato**, verificare
che la rilettura mostri la modifica, poi **ripristinare subito l'originale** e verificare
di nuovo. `scripts/adfu-write-test.sh` va esteso per accettare dati diversi
(solo copia 3) e una modalità di ripristino. Solo dopo: la patch di `FUN_8001fe10` in `NAND648.DRV`.

### Idee: accesso remoto senza aprire la cornice (2026-12-10, 23:00 UTC)

- **Mini-USB (lato dispositivo)**: un **Raspberry Pi Zero 2 W** come host USB al
  posto del PC, raggiungibile in SSH via Wi-Fi. I nostri script girano senza
  modifiche a 480 Mbit/s. Un ESP32-S3 (USB OTG host, solo 12 Mbit/s) potrebbe fare da
  ponte SCSI via Wi-Fi, ma va scritto il firmware.
- **USB host della cornice** (`AOTG_UHC.DRV` + `USB_STOR.DRV`): un ESP32-S3 che
  si presenta come chiavetta con foto aggiornate via Wi-Fi. Funziona con il firmware
  originale e porta le foto fuori dalla NAND guasta. I nomi `usb_hid`/`usb_ptp2`/`usb_uvc`
  compaiono nel codice, ma i driver non sono nel firmware, quindi niente tastiera.
  Da verificare se la presa USB-A c'è su questo modello.
- **Slot SD**: niente schede di rete SDIO (nessun driver). Funzionano invece:
  - le **schede SD con Wi-Fi** (ezShare, FlashAir), viste come normali schede: la cornice
    si accorge dei file nuovi solo quando rilegge la scheda; da verificare il supporto SDHC;
  - un commutatore **SDWire/SD-Mux** comandato dal Pi: foto, file
    `Philips_SPF46x8e.BIN` e una possibile via di **ripristino**, tutto da remoto.
  La scheda nello slot compare anche via USB come LUN 1.
- Combinazione proposta: Pi Zero 2 W sulla mini-USB + SDWire nello slot.

### Idea: sveglia da tavolo con stile personalizzato (2026-12-10, 23:00 UTC)

Obiettivo: usare la cornice come sveglia/orologio da tavolo con una grafica nostra,
con modifiche puntuali e senza toccare il codice. Cosa c'è già:
- RTC esterno **PT7C4337** con allarmi (`COM_UI.DRV`), app `alarm.app`/`calendar.app`
  (in `EXPLORER.CFG`), suonerie `alarm1..6.wav`, `STANDBY.APP` che gestisce gli allarmi a
  cornice spenta. Chip **AM7333**, pannello AUO 800×600 (`COLOR.DAT`).
- **L'interfaccia è in Flash**: `SWFDEC.DRV` (lettore SWF) + `SWFEXT.DRV`
  (API native per gli SWF, fra cui `al_addAlarm`/`al_setAlarm`/`al_getAlarmInfo`).
- Gli SWF stanno nell'**area utente nascosta**, un **FAT16** al settore 83968
  (33808 settori, Micap), con copia di riserva al 117776 (Dspcap): sono dentro i nostri dump.
  Contiene **`CLOCK0.SWF`…`CLOCK17.SWF`** (18 quadranti), `clockmenu.swf`, `MAIN.SWF`,
  `MAINMENU.SWF`, `SETTING.SWF`, `STARTUP.SWF`, 40 `vmodeplayN.swf`, `FUI.RES`,
  le cartelle **`CLOCK/00..17.JPG`** (sfondi dei quadranti), `EVENT/`, `reminderBgMode/`,
  e un **`CHECKSUM.BIN`** da capire. Immagini estratte (ignorate da git):
  `firmware/originals/spf4628/userC-a.img`, `userC-b.img`, `userCbak-a.img`.
  Le due copie lette differiscono in pochi punti (letture instabili) e la copia di riserva
  in 11827 byte: da confrontare file per file.
- Piano a modifiche crescenti:
  1. sostituire uno sfondo `CLOCK/NN.JPG` con un JPEG nostro, stessa risoluzione
     (solo dati, nessun codice);
  2. sostituire un `CLOCKn.SWF` con un quadrante nostro (Flash Lite / AS2, da decompilare un
     originale con ffdec per vedere quali API native usa);
  3. eventualmente un'app «sveglia» SWF che usa `al_*`.
  La scrittura passa per ADFU B0 9/8 sull'area utente (riscrivendo tutto il FAT16
  ricostruito, poi la copia di riserva), dopo il collaudo con byte cambiato.
  Da capire prima: cosa verifica `CHECKSUM.BIN`, e se l'app ripiega sulla copia di riserva.

### Emulatore dell'interfaccia (2026-12-10, 23:05 UTC)

`make emulator` (`scripts/emulator.sh`, `HOST=0.0.0.0` o un IP per la rete, porta 12080):
pagina bianca con la foto frontale ufficiale della cornice (scaricata in
`~/opt/spf4628-frame/`, non nel repo) e lo schermo 800×600 agganciato in prospettiva.
Gli SWF originali girano in **Ruffle** (`~/opt/ruffle/web`, nightly 2026-12-10, zip
sha256 ce39dd6f…050c). Le 293 chiamate native (`sys_*`, `pe_*`, `locale_*`, `ml_*`, `fl_*`…,
lista in `emulator/natives.json`) sono funzioni JavaScript simulate in `emulator/emu.js`,
registrate in un pannello. I file vengono da `userC-good/`, ricomposto per maggioranza dalle tre
copie lette dell'area utente (4 file su 190 differivano), con `scripts/fat-extract.py`.
Funziona: il menu principale (`MAIN.SWF`) e i quadranti (`CLOCKn.SWF`) si disegnano.
Da fare: i tasti non navigano ancora (la cornice usa codici tasto suoi, da trovare); le
lancette restano a 12:00 perché il loro `onEnterFrame` parte solo con un'inizializzazione
che probabilmente fa `MAIN.SWF`/il firmware (serve disassemblare l'AVM1, per esempio con ffdec);
i testi sono i nomi `IDS_*` senza prefisso finché non decodifichiamo `FUI.RES`.

### Emulatore: lancette vive, viste e foto vere (2026-12-10, 23:15 UTC)

- **Perché le chiamate di sistema non partivano**: i wrapper `Actions.SystemInfo.*` chiamano
  `ExternalInterface` con il nome nudo, che il player della cornice rende globale e Ruffle no.
  Funzionavano solo i testi, perché `Locale` usa `flash.external.ExternalInterface`.
  Soluzione: `emulator/shim.swf` (159 byte, generato da `scripts/make-shim.py`) esegue
  `_global.ExternalInterface = flash.external.ExternalInterface` e poi carica la schermata.
  **Ora le lancette segnano l'ora vera**, e partono anche le chiamate di menu e media library.
- Barra laterale: sezione **Viste** con sei pulsanti (menu principale, orologio, presentazione,
  sfoglia foto, promemoria, impostazioni).
- **Foto vere**: `scripts/fat-extract.py` ora legge anche FAT32 (con `mmap` e `--only jpg,jpeg`).
  Ha estratto 55 foto dal backup in `backups/photos/<stamp>/` (fuori da git).
  `scripts/emulator-server.py` le serve **solo con la chiave d'accesso**
  (`backups/.emulator-key`, stampata all'avvio: aprire `http://HOST:12080/?k=CHIAVE`
  una volta, poi resta un cookie). Il resto della pagina è libero.
- **Da fare domani**: le viste presentazione/sfoglia chiamano la media library
  (`ml_openDB`, `ml_openView(1,0)`, `ml_getNum` → oggi 0, `ml_GetAlbumNum`…): va simulata
  restituendo le 55 foto, e `pe_Open`/`pe_Show` devono disegnarle sotto il Flash. Restano da
  trovare i codici dei tasti della cornice (`sys_check_gpio` viene interrogato di continuo:
  probabilmente è da lì che legge i pulsanti) e da decodificare `FUI.RES` per i testi.
  Avvio: `HOST=192.168.144.10 make emulator`.

## Prossimi passi concreti

**Fisici (solo in ufficio, davanti alla cornice):**
1. **Scheda SD con foto**: confrontare gli stessi file su SD e NAND e annotare
   la riproducibilità dei glitch.
2. **ADFU**: cornice spenta, accendere tenendo premuto ciascun tasto a turno;
   cercare `1de1:1205` in `lsusb`.
3. **Apertura**: leggere la sigla del SoC e della NAND; individuare i contatti
   UART e verificarne la tensione. Acquisire il boot in sola ricezione come
   descritto nella procedura; 115200 8N1 è un’ipotesi iniziale.

**Software (anche da remoto):**
4. Riprovare l'indice di Internet Archive per
   `download.p4c.philips.com/files/s/spf46*` e `www.download.p4c.philips.com/...`.
   Tentativo del 2026-12-10 sera **non valido**: il CDX rispondeva HTTP 403
   con corpo vuoto anche per `philips.com/`, e l'API Availability segnalava
   `upstream_error 403`. Le risposte vuote non sono prove d'assenza:
   controllare sempre il codice HTTP (`curl -w '%{http_code}'`). L'host
   Philips risponde 530 a qualunque file, anche ai manuali che esistevano.
   I firmware Philips delle cornici si chiamano `<modello>_fus_aen.*` (per esempio
   `7ff2fpa_27e_fus_aen.exe` su Softpedia): da cercare `spf4628_12_fus_*`. Ogni originale trovato → `firmware/MANIFEST.md` (hash) + vault.
5. Studiare `linaro-adfu-tool` e il formato immagine della famiglia Actions.

---

## Strumenti nel repository

| percorso | a cosa serve |
|---|---|
| `make init` | prepara il PC: strumenti, regole udev, accesso alla cornice |
| `make diagnose` / `scripts/diagnose.sh` | verifica completa, log in `logs/` |
| `scripts/probe.sh` | manda comandi SCSI vendor uno alla volta (sperimentale) |
| `scripts/vault.sh` | archivio cifrato dei software originali |
| `firmware/MANIFEST.md` | elenco pubblico (nomi + SHA-256) dei file originali |
| `udev/41-…` | ferma `usb_modeswitch` sulla cornice |
| `udev/70-…` | dà accesso diretto alla cornice (vendor `1de1`) |
| `AGENTS.md` | come un agente deve leggere i log e lo stato |

Repo pubblica: `github.com/francescobianco/philips-spf4628`
Vault privato: `github.com/francescobianco/philips-spf4628-vault`

### 2026-12-10 notte — Emulatore: presentazione con le foto vere e joystick

- **Comandi della cornice** nel pannello: joystick a 4 direzioni con clic
  centrale e tasto sopra. Tastiera: frecce, Invio = clic centrale,
  spazio = tasto sopra. Codici Flash usati dall'interfaccia: 37-40 frecce,
  13 Invio. Il tasto sopra per ora è Esc (27), che MAIN.SWF tratta come
  tasto casa/indietro: da verificare sulla cornice vera.
- L'interfaccia chiede i file in minuscolo (`play.swf`, `mainmenu_cc.swf`)
  ma sulla FAT sono `PLAY.SWF`: il server ora cerca i nomi senza
  distinguere maiuscole e minuscole. Così MAIN.SWF carica davvero il menu.
- PLAY.SWF funziona solo dentro MAIN.SWF (usa `MainSWF.*`). I bottoni
  Presentazione e Sfoglia foto aprono il menu e premono il joystick.
- Funzioni native ricavate dal registro delle chiamate:
  - `ml_getInfo(cmd, indice)`: con cmd 3 restituisce il percorso `D:\...`;
  - `pe_Rotate(percorso, angolo)` avvia la decodifica e la foto viene
    disegnata;
  - `pe_GetDecodedErr(percorso)` viene interrogata finché vale -2;
    0 vuol dire pronta.
- `pe_GetSlideShowTime` restituisce un **indice** nella tabella
  `interval_time` = [5, 10, 30, 60, 300, 1800, 3600, 14400, 43200,
  86400, 0] secondi: 5 voleva dire mezz'ora.
- Il trace observer di Ruffle va impostato dopo `load()`: ora le `trace`
  della UI finiscono nel registro (utili: `sta1 =`, `pause slide`, ...).
- Risultato: le 55 foto del backup scorrono ogni ~5 s nella presentazione
  originale. OK durante la presentazione la mette in pausa (come sulla
  cornice).

### 2026-12-10 notte — Foto "duplicate" e 7 foto rotte: era l'estrattore

- 7 delle 55 foto estratte non si aprivano (Tancredi00/IMG_0119-02, 0128-01,
  0134-01/02, 0148-01/02/03): niente intestazione JPEG, solo dati compressi
  presi da metà di un'altra foto. **Errore di `scripts/fat-extract.py`, non
  del dump né della NAND**: in FAT32 il cluster iniziale ha 16 bit alti
  all'offset 20 della voce di directory, e lo script leggeva solo i 16 bassi
  (offset 26). Così i file oltre il cluster 65535 partivano dal punto sbagliato.
  Corretto: ora tutte le 55 foto si decodificano (PIL `load()`) e l'estrazione
  in `backups/photos/` è stata rifatta.
- Le coppie `-01`/`-02` sono duplicati veri, messi così sulla cornice:
  - stesse dimensioni, stesso scatto, stessa elaborazione Snapseed;
  - differiscono solo in una striscia: la `-01` ha la firma
    "Serena C photography", la `-02` no;
  - le `-03`/`-04` sono elaborazioni diverse (bianco e nero, esposizione).
- Nessuna coppia è identica byte per byte: il dump non ha duplicato niente.

### 2026-12-11 — Emulatore: dissolvenza in sincrono, miniature, foto 800x600

- La dissolvenza "fuori tempo" che vedeva il proprietario veniva dal mio
  livello `#bg`: la dissolvenza partiva subito, ma la foto originale (~5 MB)
  sulla VPN arrivava secondi dopo e compariva di colpo. Ora il server
  serve `/screen/PATH`: la foto già adattata a 800x600 su nero (come il
  motore foto con PE_DECODE_MODE_LBOX), ~40 KB. La dissolvenza scambia
  la foto solo quando questa è arrivata.
- BROWSE.SWF e PLAY.SWF caricano le immagini anche come clip Flash:
  `MovieClipLoader.loadClip("D:\\dir\\file.jpeg")`. Ruffle non sa cosa sia
  `D:`: con `urlRewriteRules` `D:` → `/screen/` e `C:` → `/assets/`. Ora
  le copertine delle cartelle in Sfoglia foto mostrano le foto vere.
- `sys_getPrivateDiskSymbol` deve restituire `C:\` (la UI ci attacca
  direttamente `slitemplate\No.swf`); `sys_media2Disk` una lettera (`D`),
  a cui la UI aggiunge `:\`.
- `pe_GetSlideShowEffect`: 0 = nessun effetto (mask_idx 11 = No.swf; l'array
  `masks` è in ordine inverso), 1 = casuale, n ≥ 2 = modello n-2.
  Nella presentazione i clip Flash con maschera restano invisibili in Ruffle
  (anche con la dissolvenza): la foto visibile resta quella del mio livello.
- APERTO: in Sfoglia foto, nella vista della foto singola, Flash disegna
  sopra la foto una copia ingrandita (si vede un angolo). Il nome del file
  avanza giusto, sotto c'è la foto corretta. Da capire quale clip la scala
  (`full_loader`/`top_mc`, ratio 3 da `pe_SetPlayRatio(3)`?).

### 2026-12-11 — Prima sveglia nostra: `emulator/custom/sveglia.swf`

- Disegno nostro (niente grafica Philips), quindi nel repo:
  - sfondo nero, ora grande a sinistra in cifre vettoriali a tratto sottile;
  - secondi piccoli in grigio, i due punti che "respirano";
  - sotto, una riga sottile, la data in italiano e lo stato della sveglia.
- Stessa tecnologia degli orologi originali: SWF 8 / AS2, funzioni native
  del firmware chiamate con `ExternalInterface.call`:
  `sys_getHour/Min/Second`, `sys_getDay/Month/Year/Week`,
  `sys_getAlarmHour/Min/Enable`.
- Niente compilatore Flash: `scripts/make-clock.py` scrive direttamente i tag
  SWF e il bytecode AVM1 (2,7 KB in tutto). Le cifre sono forme vettoriali,
  quindi l'ora non dipende dai font della cornice. Data e sveglia usano il
  font di sistema `_sans`: sulla cornice vera va verificato.
- Nell'emulatore: bottoni "Sveglia classic" e "Sveglia smooth" (Viste)
  in File.
- Prossimo passo verso la cornice: metterla al posto di un `CLOCKn.SWF`
  nell'area utente FAT16 (scrittura ADFU, dopo il collaudo del byte cambiato).
- Correzione del lampeggio: dava fastidio che lampeggiasse tutta la sveglia.
  - Le forme semplici (DefineShape) non sono indirizzabili da AS2, quindi
    `colon._alpha` finiva sull'intero filmato: ora i due punti sono dentro
    uno sprite.
  - Niente più ciclo di due fotogrammi: tornare al fotogramma 1 ricrea tutti
    i clip. Ora c'è un fotogramma solo con `_root.onEnterFrame`.
- Modalità "nessuna distrazione", richiesta dal proprietario: niente secondi e
  niente lampeggio. Lo schermo cambia solo allo scattare del minuto (e la data
  a mezzanotte).
- Cifre 3, 6 e 9 ridisegnate con gli archi dello zero (quarti di raggio 50),
  come chiesto dal proprietario:
  - la coda del 9 è l'arco in basso a sinistra dello zero, tagliato a metà;
  - il 6 è il 9 capovolto;
  - il 3 ha in alto e in basso gli archi dello zero; solo dove le due pance
    si incontrano gli archi sono più bassi (45 invece di 50), perché due
    archi interi non entrano in 180.
- Anche 2 e 5 con gli archi dello zero:
  - il 2: i due archi in alto, mezzo arco, poi la diagonale quasi tangente;
  - il 5: pancia e coda dello zero, attaccate all'asta con mezzo arco.
- Curve deformate, segnalate dal proprietario sul 3 e sul 6. Causa: ogni
  quarto di cerchio era una sola Bézier quadratica, che non è un arco
  (sembra un rombo arrotondato; si vede nelle pance chiuse). Ora le cifre
  sono descritte con archi veri `("A", cx, cy, r, da, a)` sui due cerchi
  dello zero (centri y 50 e 130, raggio 50). Lo script li spezza in
  quadratiche da 45° al massimo (errore 0,03 % del raggio).
  - Il 3 sono i due cerchi che si incrociano a (80, 90), più il braccio
    centrale: nessun arco schiacciato.
  - Le code (2, 3, 5, 6, 9) sono archi da 45°.
- Due varianti tenute entrambe, su richiesta del proprietario: **classic**
  (le prime cifre, disegnate a occhio) e **smooth** (archi veri dello zero).
  Il comportamento è lo stesso: nessuna distrazione, cambia solo al minuto.
  `scripts/make-clock.py --style=classic|smooth` scrive
  `emulator/custom/sveglia-classic.swf` / `sveglia-smooth.swf`.
  Per ora il proprietario usa la **classic**.
- **Smooth rifatta sullo zero classic** (correzione di un mio errore). Avevo
  sostituito anche lo zero con archi di cerchio, perdendo il riferimento. Lo
  zero classic non è fatto di cerchi: ogni angolo è una quadratica con il
  controllo nell'angolo di un quadrato 50x50, più piena di un arco.
  Ora nella smooth:
  - lo zero è identico alla classic;
  - ogni curva delle altre cifre è uno dei suoi angoli, specchiato o
    spostato, oppure un pezzo esatto tagliato con de Casteljau;
  - le "pance" sono zeri senza lati dritti (4 angoli, alte 100);
  - le code sono metà esatte degli angoli: finiscono in (12,5; 167,5).
    Prima finivano in (18,75; 167,5), un'altra piccola distorsione;
  - il 3: le due pance si incrociano in (84,7; 90), punto calcolato, e lì le
    curve vengono tagliate;
  - l'8 resta quello classic.
- Fase di verifica: `--guide` disegna lo zero classic in rosso sopra
  2 3 5 6 9 (nello sprite delle cifre). Il `sveglia-smooth.swf` dell'emulatore
  è costruito con la guida; dove le curve combaciano il rosso sparisce sotto
  il bianco.

### ▶ RIPRENDERE DA QUI (2026-12-11 notte)

- Sveglia: il proprietario usa la **classic**. La smooth (sullo zero classic,
  con la guida rossa `--guide`) aspetta il suo giudizio. Se le curve
  combaciano, togliere la guida e decidere l'8.
- Emulatore, punto aperto: in Sfoglia foto, nella vista della foto singola,
  Flash disegna sopra la foto una copia ingrandita.
- Hardware: collaudo della scrittura ADFU con un byte cambiato sulla copia 3,
  poi mettere la sveglia al posto di un `CLOCKn.SWF` nell'area utente.
- Articolo sul metodo usato per le due varianti:
  https://hardcode.blog/posts/ai/20261210-prototipare-per-differenza/
