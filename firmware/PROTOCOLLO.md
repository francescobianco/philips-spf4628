# SPF4628/12 — USB e aggiornamento firmware

## Modalità PC osservata

Il descrittore di `1de1:1101` indica classe 08 (mass storage), sottoclasse
05 (SFF-8070i), protocollo 0x50 (Bulk-Only Transport). Endpoint bulk OUT
0x04 e IN 0x84. LUN 0 espone il volume foto FAT32; LUN 1 il lettore SD.
Il comando SCSI (CDB) viaggia nel Command Block Wrapper, seguito dalla fase
dati se prevista e dal Command Status Wrapper. Per confrontare due catture
annotare LUN, CDB e lunghezza, direzione, byte richiesti/trasferiti, stato e
sense in caso di errore. [Descrittori USB](../logs/spf4628-20261210T163802Z.log)

| CDB osservato (hex) | Fase dati | Risposta |
|---|---|---|
| `25 00 00 00 00 00 00 00 00 00` | IN | NAND: 8 byte, ultimo LBA 0x394fdf, blocco di 512 byte |
| `28 00 00 00 00 00 00 00 01 00` | IN 512 | NAND: settore zero uguale al backup |
| `cb` + 11 zeri | IN 512 | Good: NAND `ff 00`, SD vuota `00 00` |
| `cc` + 11 zeri | IN 512 | Good: NAND `1de1:1101` ASCII, SD vuota nove byte zero |
| `ee` + 11 zeri | IN 512 | NAND: Good senza payload; SD vuota: Medium not present |
| `ff 02` + 10 zeri | nessuna | Invalid command operation code |

[Capacità](../logs/probe-20261210T195855Z.log) · [Settore zero](../logs/probe-20261210T195841Z.log) · [CB/CC NAND](../logs/probe-20261210T195923Z.log) · [CB/CC SD](../logs/probe-20261210T195913Z.log) · [EE NAND](../logs/probe-20261210T193810Z.log) · [EE SD](../logs/probe-20261210T193813Z.log) · [FF 02](../logs/probe-20261210T182725Z.log)

Usare la fase IN indicata per CB/CC: ometterla ha già provocato reset USB.
La semantica dei due byte di CB è aperta. Per controllare l’effetto della
presenza della scheda, inserire una SD leggibile, confermare la capacità
con `scripts/probe.sh --lun sd --in 8 25000000000000000000`, poi eseguire
`scripts/probe.sh --lun sd --in 512 cb cc` e confrontare con il log SD vuota.
Questi scambi documentano la modalità PC. Un comando USB di aggiornamento
rimane da identificare.

## Percorso per ricostruire il firmware

1. **Identificare l’esemplare.** Trascrivere modello completo dall’etichetta e
   versione da Impostazioni → Info. La schermata del manuale mostra 1.04H
   come esempio. Annotare separatamente la revisione SCSI e, se si apre la
   cornice, fotografare le sigle di PCB, SoC e flash. [Manuale Philips, p. 25](https://www.documents.philips.com/assets/20231122/046be19efa454ec195dcb0c200dc1657.pdf#page=27)
2. **Procurare la base.** Cercare il pacchetto della variante esatta presso
   Philips o su un supporto originale. Il manuale descrive un aggiornamento
   dalla radice della SD, rilevato all’accensione e confermato dall’utente.
   Nome file, formato, controlli di integrità e destinazioni scritte restano
   sconosciuti. In alternativa acquisire un log passivo del boot per
   identificare loader e layout: prima verificare massa e livello logico,
   poi collegare solo TX della scheda a RX compatibile e massa comune.
   Annotare la provenienza di ogni eventuale dump e se contiene OOB/ECC.
   Il backup USB copre il volume foto; il suo hash identifica quel volume.
   [Supporto Philips SPF4628/12](https://www.philips.co.uk/c-p/SPF4628_12/digital-photoframe/support)
3. **Inventariare offline.** Eseguire i comandi sotto sul file originale.
   L’ispezione legge un file regolare e riporta dimensione, SHA-256,
   intestazione e, per uno ZIP, indice e CRC dichiarati. Un SHA-256 consente
   di confrontare copie; l’attribuzione a Philips e al modello richiede una
   provenienza documentata. Conservare originali e derivati in area privata.
4. **Ricostruire prima l’originale.** Per ciascun componente documentare
   offset nel contenitore, lunghezza, funzione, versione e hash. Distinguere
   offset nel file, indirizzo di destinazione e LBA del volume USB. Ricavare
   compressione, allineamenti, padding e controlli dal pacchetto e dalla
   documentazione del loader. In una directory privata estrarre e ricomporre
   senza modifiche; confrontare con `cmp originale ricostruito`. Spiegare
   ogni differenza prima di usare quel processo per generare una variante.
   Se il loader richiede una firma del produttore, registrare il vincolo di
   installazione e mantenere il lavoro su una copia offline.
5. **Scegliere una modifica verificabile.** Il chunk 1772 è un intervallo
   logico da 1 MiB. Per ora vi si è osservato un bit variabile in spazio
   libero. Per intervenire sulla gestione dei guasti servono la geometria
   fisica, il livello che gestisce ECC/rimappatura e un errore riproducibile
   su dati in uso. Per una prima modifica applicativa, se si dispone dei
   sorgenti o di un componente ricostruibile, simulare offline un errore di
   lettura di una foto: verificare che lo slideshow salti la foto, mostri
   la successiva e preservi album e metadati. Questo test copre la gestione
   dell’errore segnalato; un bit errato restituito con successo richiede un
   controllo d’integrità separato.
6. **Preparare il collaudo.** Registrare hash della base e della variante,
   componente cambiato, strumenti/versioni e risultato del test su foto sane
   e illeggibili. Prima di una prova fisica identificare le regioni scritte
   dall’updater e verificare una via di ripristino per quella stessa scheda.
   Al momento manca il pacchetto necessario per collaudare un’immagine SD.

Dalla radice del repository, assegnare alle tre variabili il percorso del
file acquisito, la fonte e la versione documentata (oppure «sconosciuta»).

```sh
python3 scripts/firmware-inspect.py "$PACCHETTO"
scripts/vault.sh add "$PACCHETTO" "$FONTE" "$VERSIONE"
make vault-verify
make vault-pack
```

## Riconoscimento da Windows (PhotoManager 1.0.1.6)

Analisi statica dell’eseguibile identificato nel [diario](../DIARY.md).
Con GNU objdump si possono verificare il ramo di riconoscimento e le stringhe:

```sh
exe="$LAVORO/app/PhotoManager.exe"
objdump -p "$exe"
objdump -d -Mintel --start-address=0x418a9c --stop-address=0x419000 "$exe"
objdump -s --start-address=0x57bb90 --stop-address=0x57bc00 "$exe"
```

A 0x418ac0 la routine prepara il codice Windows 0x002d1400
(IOCTL_STORAGE_QUERY_PROPERTY) e chiama DeviceIoControl. Nel chiamante,
dopo 0x418d53, verifica BusType 7 (USB) e legge i campi del descrittore
agli offset 0x0c, 0x10 e 0x14 (offset delle stringhe vendor, prodotto e
revisione). Il ramo Philips confronta le stringhe con `PHILIPS` e con
`Photo Frame` o nomi di slot come `SD`, con padding di spazi.

Il log della SPF4628 riporta `Philips / DPF NAND`: la stringa prodotto
differisce da quella cercata per la memoria interna. Il percorso analizzato
dimostra il riconoscimento mediante descrittori storage in questa versione.
La compatibilità complessiva e l’uso di CB, CC o EE da parte di altre
routine/versioni restano da verificare. [Identità SCSI osservata](../logs/spf4628-20261210T163802Z.log)

### Verifica con Ghidra 12.2 (2026-12-10)

Analisi headless di `PhotoManager.exe`, `util.dll` e `stoppm.exe` con uno
script che elenca ogni chiamata a `DeviceIoControl` e ogni costante IOCTL
SCSI/storage (`0x4D004`, `0x4D014`, `0x2D1400`, `0x70000`, `0x560000` e altre).
Esiste **una sola** chiamata, a `0x418ac9`, con codice `0x2D1400`
(`IOCTL_STORAGE_QUERY_PROPERTY`). Nessuna costante di SCSI pass-through,
nessuna stringa `1de1`, `DPF`, `UDISK`, firmware o upgrade. `util.dll` e
`stoppm.exe` non importano `DeviceIoControl`.

Conclusione: PhotoManager 1.0.1.6 riconosce la cornice dai descrittori
storage e poi lavora a livello di file system. **Non invia CB, CC né EE** e
non contiene un percorso di aggiornamento firmware. I percorsi sorgente
(`D:\SVNRoot\draft\alex\Photo Frame\...`, «Auto Run Software for Photo
Frame») indicano un software dell'OEM con marchio Philips.

## Comandi vendor = protocollo ADFU dell'SDK Actions AM7X (dal firmware PPX2340)

Fonte: `g_file_storage.ko` (Linux 2.6.27.29, MIPS32, non stripped) nella
rootfs ext2 del firmware ufficiale PicoPix PPX2340 V1.21 (hash nel
[manifest](MANIFEST.md)), decompilato con Ghidra 12.2. È il gadget
mass storage di Linux con aggiunte Actions. Il CDB sta a `fsg+0xb0`. I campi
a 16 bit aggiunti da Actions sono **little-endian**: lunghezza in CDB[7..8],
sotto-comando di B0 in CDB[9..10].

| opcode | nome Actions | fase dati | cosa fa | riscontro SPF4628 |
|---|---|---|---|---|
| `CB` | ADFU_TEST_READY | IN 2 | azzera, alloca un buffer, risponde `ff 00` | NAND `ff 00` ✔ |
| `CC` | ADFU_GETDISK | IN 9 | `sprintf("%04x:%04x",0x1de1,0x1101)` se `fsg+0xd0==0`, altrimenti zeri | NAND `1de1:1101`, SD zeri ✔ |
| `AF` | ADFU_GETSYSINFO | IN, lunghezza CDB[7..8] (256) | `fill_sysinfo`: tipo NAND, firma e checksum BREC, intestazione LFI (versione, stringhe INQUIRY) | **non provato** (scansione partiva da 0xC0) |
| `B0` | ADFU send data | dipende dal sotto-comando | protocollo di aggiornamento, vedi sotto | **non provato** |
| `FE`/`FF` | config change | nessuna | solo se il parametro `support_switch` è attivo, altrimenti Invalid opcode | Invalid opcode ✔ |
| `EE` | — | — | assente in questa build | Good su NAND: la build SPF4628 è diversa |

Sotto-comandi di `B0` (CDB[9..10]):

| sub | nome | direzione | effetto |
|---|---|---|---|
| 0 | — | nessuna | **`nand_logical_update()` senza alcun controllo. Mai inviare `b0` seguito da zeri.** |
| 6 | ADFU_UPDATA_MBREC | OUT | riscrive MBREC (boot) con verifica `mbrc_read_compare` |
| 7 | ADFU_UPDATA_BREC | OUT | riscrive BREC, verifica 0x55AA e checksum |
| 8 | ADFU_UPDATA_WDATA | OUT | `nand_adfu_write` all'LBA impostato da sub 9 |
| 9 | ADFU_UPDATA_WLBA | OUT 4 | imposta l'LBA di scrittura (`lfi_sector_num`) |
| 10 | ADFU_UPDATA_RDFW | IN, CDB[7..8] settori | `nand_adfu_read` dall'LBA impostato da sub 11, poi avanza |
| 11 | ADFU_UPDATA_RDLBA | OUT 4 | imposta l'LBA di lettura (`lfi_read_sector_num`) |

`nand_adfu_read` legge l'area firmware (LFI) della NAND, che il LUN 0 non
espone: settore 0 = intestazione LFI. La sequenza 11 → 10 è quindi una
**lettura del firmware** senza scritture. `probe.sh` oggi supporta solo la
fase IN: per il sub 11 serve aggiungere una fase OUT (`sg_raw -s 4 -i FILE`).

Primo test proposto, sola lettura: `AF` con 256 byte, CDB di 12 byte con
CDB[8]=0x01 (lunghezza 0x0100 little-endian):
`scripts/probe.sh --in 256 af0000000000000001000000`.

## Firmware SPF4628 1777.0000: driver NAND e caricatore (Ghidra, 2026-12-10)

Immagine verificata: `firmware/originals/spf4628/SPF4628-fw1777-E1.06-verified.bin`
(hash nel [manifest](MANIFEST.md)). Moduli in due formati: con intestazione
`KTCA` (40 byte: magic, entry, base di caricamento, fine BSS, dimensione immagine, …,
inizio e dimensione BSS), oppure codice grezzo a indirizzo fisso. Basi
ricavate allineando i `jal` agli inizi di funzione: `SYSCFG.SYS` (kernel)
0x80000000, `NAND648.DRV` 0x80015b80, `KINIT.BIN` ~0x80002cf8.

**`NAND648.DRV`** («nand.drv svn7663 Jul 26 2012»), MIPS32 LE:
- `nand_read_entry` @0x80015f98 → lettura logica `FUN_80017470` → FTL.
- `bch_ecc_correct` @0x8001de44 legge il controller BCH (registri 0xb00a00xx):
  pagina «vergine» (bit 9 di 0xb00a0004) → 0 senza correzione; nessun errore → 0;
  conteggio errori pari al massimo → **0x1002 (non correggibile)**; altrimenti corregge
  i bit (XOR) e, oltre la soglia, stampa `RECLAIM_ECC` e restituisce 0x1080.
- `FUN_8001fe10` legge una pagina con tentativi: su 0x1002 ritenta con
  attese e reset del chip (fino a 1000 volte), e alla fine
  **`if (r == 0x1100 || r == 0x1002) r = 0;`**: un errore non correggibile
  diventa un successo e i dati sbagliati salgono come buoni. È il
  comportamento misurato (≈1 settore su 1000 sbagliato senza errore).

**Caricatore del kernel (`SYSCFG.SYS`)**:
- `FUN_80001af0` (`fail to load %s`) → `FUN_80001d88` carica il modulo.
- `FUN_8000331c` apre il file: nome in 8.3 maiuscolo, scansione della
  tabella **della sola prima copia** (LFI 0x200–0x2000), FCB con settore e dimensione.
  **Il checksum della voce (+0x1c) non viene letto e le copie 2 e 3 non vengono
  usate.** `FUN_80001d88` legge l'header KTCA e carica a pagine da 4 KiB su richiesta.

Punti di patch candidati (da valutare, nessuna modifica fatta):
1. `FUN_8001fe10`: non mascherare 0x1002, o rileggere più volte e confrontare
   (le riletture dello stesso settore nel dump tornavano giuste).
2. Caricatore: verificare il checksum del modulo e, se errato, rileggere
   o usare la copia 2/3. Con il caricamento a pagine serve un controllo per pagina
   o una verifica completa al primo caricamento.

## Aggiornamento da SD: formato del file e procedura (Ghidra, 2026-12-10)

**`UPGRADE.APP`** (KTCA, base 0x5700000), funzione `FUN_05701a74`: un valore di
configurazione (`sysdata+0x940`) sceglie il file: 1 → `E:\Philips_SPH84X8a.BIN`,
**2 → `E:\Philips_SPF46x8e.BIN`** (famiglia SPF4608/4610/4628), 3 →
`E:\Philips_SPF23X7a.BIN`. La lettera d'unità viene sostituita con quella della scheda.
Se il file esiste, carica `upgrade.drv`, gli passa il percorso, mostra
l'avanzamento finché lo stato non diventa 3 (ok) o 4 (errore), poi riavvia. Nessuna
copia del file è stata trovata in rete.

**`UPGRADE.DRV`** («upgrade start 2010-07-28 svn:7682», KTCA, base 0x5200000):
il file è un contenitore **`ActionsFirmware`**, lo stesso formato del PPX2340.
- `FUN_052034bc`: legge i primi 0x400 byte e cerca la voce `CHECKSUM` (voci da
  32 byte: nome 16, poi offset +0x10, lunghezza +0x14, para1 +0x18, checksum +0x1c).
  **Checksum = somma a 32 bit delle parole LE dall'offset 0x40 alla fine**,
  verificata sul file ufficiale del PPX2340 (`0xdebfb9a6`). Nessuna firma
  crittografica. Se para1 ≠ 0 l'intestazione 0x40–0x400 passa prima da `FUN_05200000`
  (probabile decodifica; nel PPX2340 para1 = 0).
- `FUN_05202ebc` (main): esegue **sempre** Write_MBREC → Write_BREC →
  Write_Image; gli errori vengono registrati e si prosegue. Una voce assente produce
  «Item is not found» prima di scrivere: un file con la sola voce `FIRM` non
  dovrebbe toccare MBREC/BREC (da confermare nelle due funzioni).
- `FUN_05201f68` (Write_Image): voce `FIRM` = immagine LFI (come quella
  ricomposta); calcola le capacità (Scodecap, Scodebakcap, Udiskcap…), scrive
  FW, FW bak, FW bak2 (le tre copie), user/user bak, iso, vram.
  **Formatta il disco foto solo se `new UdiskOffset != OldUDiskOffset`**:
  a capacità invariate le foto restano.
- MBREC/BREC: verifica del checksum dell'elemento, scrittura di più copie e rilettura di confronto,
  con tentativo di ripristino del BREC se il confronto fallisce.

Rischi da chiarire prima di scrivere: semantica esatta dei campi della voce FIRM
(offset/size/address), confronto `0x3038304e`/`0x3039304e` ('N080'/'N090')
in Write_Image, comportamento a voce MBREC/BREC assente, via di ripristino
(ADFU via USB funziona in lettura; la scrittura passa da MBREC/BREC che resterebbero intatti).

### I tre punti chiariti e il file di prova (2026-12-10, sera)

1. **Voce FIRM** (`FUN_05201f68`): +0x10 offset nel file, +0x14 *size* (usata solo
   per calcolare Scodecap), +0x18 byte da scrivere (0 = size). Le voci si cercano
   per i primi 4 byte (`FUN_05200874`), mbrec/brec per tipo = BootDiskType (`F648`)
   più nome (`FUN_052009d8`), 32 posizioni da 0x20 byte.
2. **`N080`/`N090`** sono altri tipi di disco di avvio (BootDiskType): per loro il
   blocco è fisso a 4 KiB e il BREC si scrive una volta sola. Sul nostro `F648` il blocco
   viene dalla tabella NAND (byte 5 in KiB, o per i chip ≥2 GB pagine×settori×512).
3. **MBREC/BREC assenti**: `Write_MBREC` e `Write_BREC` restituiscono 1 con «Item is
   not found» **prima di qualsiasi scrittura**. Il main registra l'errore e
   prosegue con Write_Image. Bootloader intatto: confermato.

**Ostacolo trovato: l'aggiornamento ricalcola la disposizione della NAND.**
`FUN_0520168c` riscrive le capacità nell'intestazione LFI prima di scriverla:
Scodecap/Scodebak/Liccap = size FIRM arrotondata al blocco; Micap e Dspcap =
para1 della voce `UDAT` arrotondato; Autocap = dimensione `ISO`; Ucodecap = il resto.
`FUN_05201c0c` calcola l'offset del disco foto attuale come somma delle capacità
(0 se il checksum dell'intestazione è sbagliato). Se il nuovo differisce,
**azzera il primo settore del disco foto** («Writing format udisk»).
La cornice oggi ha Micap = Dspcap = 33808 settori = 2^4 × 2113: allineato
solo a blocchi ≤ 8 KiB. Una NAND MLC del 2011 ha blocchi da 128 KiB in su, quindi
**nessun file accettato da questo `UPGRADE.DRV` può conservare la disposizione**:
l'offset si sposta di qualche centinaio o migliaio di settori, il disco foto
viene formattato e l'area utente (Micap, `C:` con impostazioni e promemoria) resta
vuota. La disposizione attuale l'ha fatta un altro strumento, probabilmente quello di fabbrica via ADFU.

`scripts/make-upgrade.py` costruisce il contenitore (CHECKSUM + FIRM, con
`--ref` anche UDAT di dimensione 0 per tentare di conservare la disposizione) e lo verifica
rifacendo i controlli e il ricalcolo di `UPGRADE.DRV` per blocchi da 16 KiB a
2 MiB. Il file ufficiale del PPX2340 passa la verifica. Il file di prova con il firmware originale
(`Philips_SPF46x8e-stock-test.BIN`, hash nel manifest) è valido come contenitore, ma la
simulazione dice «photo disk FORMATTED» per ogni dimensione di blocco.

## Scrittura via USB (ADFU B0) sulla cornice: `FSG.DRV` (Ghidra, 2026-12-10)

Il gestore ADFU della cornice è `FSG.DRV` (KTCA, base 0x4000000), non il
`g_file_storage.ko` del PPX2340: la semantica di alcuni sotto-comandi è diversa.
Dispatcher B0 in `FUN_040022fc` (sotto-comando = CDB[9..10] LE, lunghezza = CDB[7..8] LE).
`FUN_04001f68` controlla la direzione: se è sbagliata, «phase error» e **nessuna
azione** (conferma l'incidente innocuo del 210727Z).

| sub | dir | lunghezza | effetto (`FSG.DRV`) |
|---|---|---|---|
| 0 | nessuna | — | libera i buffer, **flush del driver NAND** (servizio 7:2) e 7:0xf, stato 9 → a fine comando `*0xb0140014 = 0x34`: **riavvio**. Non è `nand_logical_update` come nel PPX2340 |
| 1 | nessuna | — | come 0 (flush incluso) ma **senza riavvio**: chiude la modalità aggiornamento |
| 2–5 | — | — | rifiutati |
| 6 | out | settori | scrive **MBREC** (4 copie, con verifica) — mai |
| 7 | out | settori | scrive **BREC** (con checksum 0x55AA) — mai |
| 8 | out | **settori** | scrive N settori dell'area LFI dal numero impostato con 9, in sequenza |
| 9 | out | **byte** (4) | numero del settore LFI di partenza per la scrittura (LE) |
| 10 | in | settori | lettura (già usata dal dump) |
| 11 | out | byte (4) | numero del settore di partenza per la lettura |

- **CB** (TEST_READY, `FUN_040020a4`) sulla LUN 0 mette la cornice in modalità
  aggiornamento: alloca i buffer ADFU, stato 0x3x, avvisa il sistema (`FUN_040074ac(5)`)
  e risponde `ff 00`. Fuori dalla LUN 0: «bad lun, we are updating».
- **Sub 8** (`FUN_0400157c`) → `nand_adfu_write` (servizio 7:9) per ogni settore →
  `FUN_80017834` nel driver NAND: compone le pagine in un buffer e le scrive
  attraverso l'FTL dell'area nascosta (`FUN_80019ccc`: blocchi di log, fusioni, nessuna
  cancellazione diretta da parte nostra). L'ultima pagina incompleta resta in RAM finché
  non arriva un flush (sub 0/1) o una scrittura su un'altra pagina.
- **Gli errori di scrittura non arrivano all'host**: sono solo stampati («ERR»).
  Ogni scrittura va riletta (0b/0a), più volte, visto che le letture sbagliano ~1/1000.
- Scrivendo il settore 0, FSG ricalcola da **quei dati** le sue variabili di
  disposizione (scode, bak, offset del disco foto) senza arrotondare né riscrivere nulla: con
  un'intestazione identica la disposizione resta quella di oggi. Niente ricalcolo come in `UPGRADE.DRV`.
- Massimo per comando: `DAT_04008748` (il buffer) — in lettura 32 settori, presumibilmente uguale.

**Procedura proposta** (non eseguita):
1. CB sulla LUN 0;
2. per ogni blocco di ≤32 settori: B0 9 (4 byte, LBA) poi B0 8 (dati);
3. rilettura e confronto di ogni blocco con 0b/0a, ripetendo le letture discordanti;
4. B0 1 (flush senza riavvio), rilettura completa, poi spegnere e riaccendere la cornice.

Il caricatore usa solo la copia 1 (settore 0), quindi la patch deve stare lì.
Ordine prudente: copia 3 (61440), poi copia 2 (22528), verificate, e per ultima la copia 1.
Non si sa ancora se il BREC ripieghi sulle copie 2 o 3 quando la 1 è rovinata, né come
entrare in modalità di ripristino ADFU del BREC: sono i due punti aperti del rischio.
Primo collaudo a rischio quasi nullo: riscrivere **un settore della copia 3 con il suo
contenuto identico**, rileggerlo e chiudere con B0 1.

### Collaudo della scrittura (2026-12-10 22:41 UTC, `logs/adfu-write-20261210T214128Z.log`)

`scripts/adfu-write-test.sh` (accetta solo blocchi di ≤32 settori allineati nella copia 3
e scrive solo dati uguali a quelli che la cornice restituisce): settori 65536–65567 letti tre
volte (uguali al dump), CB → `ff 00`, B0 09 + B0 08 (16 KiB) → esito positivo, B0 01 →
esito positivo, tre riletture identiche, TEST UNIT READY ok. Dopo il collaudo il settore 0 del
disco foto coincide con il backup e il kernel non ha registrato nulla. **Limite**: con dati
identici non si distingue una scrittura avvenuta da una ignorata. La prova vera è scrivere un
contenuto diverso nella copia 3 (che il caricatore non usa), rileggerlo e poi ripristinare.
