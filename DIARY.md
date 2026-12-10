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
| SoC | Actions Micro (famiglia AM7xxx/AM8xxx, core MIPS) — sigla esatta da leggere aprendo |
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
     **`0xCC`** restituisce l'ASCII `1de1:1101` (handshake di identificazione),
     **`0xCB`** restituisce `ff 00` (stato/modo),
     **`0xEE`** agisce su un supporto (Not Ready sullo slot SD vuoto);
   - letture oltre la fine della NAND (LBA > 3755999): 0 byte, nessun errore →
     **nessuna area nascosta via SCSI**.
8. Predisposto l'archivio cifrato per i software originali: `scripts/vault.sh`
   (gpg AES256) + `firmware/MANIFEST.md` (solo nomi/hash). Creata la repo
   **privata** `github.com/francescobianco/philips-spf4628-vault`.
9. Caccia al firmware: Philips **non pubblica più** l'aggiornamento della
   SPF4628; Internet Archive era offline. Da riprovare.

---

## Cosa sappiamo del firmware / del chip

Dalla documentazione di dispositivi **imparentati** (non identici — da
confermare sul nostro esemplare):

- **libam7xxx** (proiettori Acer/PicoPix con lo stesso SoC): protocollo USB a
  pacchetti; comando di switch `55 53 42 43 … ff 02 …`. Sul nostro firmware
  non esiste.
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

## Strategia per la patch del firmware (il cuore del progetto)

Ordine logico; i primi passi servono a procurarci il materiale da patchare.

1. **Ottenere un'immagine del firmware.** Tre vie, in parallelo:
   - *software ufficiale Philips* (il file di upgrade da scheda SD): è la via
     più pulita, ci dà il formato dell'immagine e il meccanismo di flash
     supportato dal firmware stesso. → riprovare Internet Archive e forum.
   - *modalità ADFU* (`1de1:1205`): se riusciamo a entrarci, con l'adattatore
     e il tool ADFU si può leggere/scrivere la NAND a basso livello.
   - *UART + shell di boot*: leggere la NAND da una eventuale shell di root
     (come nel teardown MiraScreen, `dd if=/dev/nand_block`).
2. **Capire il formato.** Separare bootloader (MBRC/BREC), kernel/initrd,
   risorse grafiche, e soprattutto **dove e come il firmware gestisce i blocchi
   della NAND** (tabella blocchi guasti, ECC, FTL). Qui si decide come
   intervenire.
3. **Mappare i blocchi guasti reali** con i nostri script (confronto
   multi-lettura già pronto in `diagnose.sh`/`probe.sh`): produrre la lista
   degli indirizzi instabili.
4. **Patch.** Due approcci, dal meno invasivo:
   - *tabella bad-block*: far sì che il firmware marchi i blocchi guasti come
     inutilizzabili e li salti, riducendo la capacità utile ma restituendo
     affidabilità;
   - *dummy data*: nelle zone guaste non evitabili, scrivere un pattern noto e
     far sì che il firmware le tratti come riempimento/sola lettura, senza mai
     ricavarne contenuti né fidarsi dell'ECC.
5. **Riscrivere il firmware patchato** per la via sicura trovata al punto 1
   (preferibilmente l'upgrade da SD, che è il percorso previsto dal firmware) e
   verificare con gli script che le letture siano ora stabili.

**Regola d'oro:** prima di ogni scrittura, avere l'immagine originale nel vault
cifrato. La NAND è già compromessa, ma un bootloader intatto è ciò che ci
permette di riprovare: non sovrascriverlo alla cieca.

---

## Prossimi passi concreti

**Fisici (solo in ufficio, davanti alla cornice):**
1. **Scheda SD con foto**: se la cornice le mostra senza glitch, conferma che
   il punto debole è solo la NAND interna → la patch ha senso.
2. **ADFU**: cornice spenta, accendere tenendo premuto ciascun tasto a turno;
   cercare `1de1:1205` in `lsusb`.
3. **Apertura**: leggere la sigla del SoC e della NAND; individuare i contatti
   UART e collegare il **CH340** (già presente sul PC) a 115200 8N1 per vedere
   il boot.

**Software (anche da remoto):**
4. Riprovare l'indice di Internet Archive per
   `download.p4c.philips.com/files/s/spf46*` e cercare il file di upgrade su
   forum/mirror. Ogni originale trovato → `firmware/MANIFEST.md` (hash) + vault.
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
