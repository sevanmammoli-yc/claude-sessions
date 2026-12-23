<p align="center"><img src="assets/icon-1024.png" width="160" alt="Icona di Claude Sessions"></p>

# Claude Sessions

Una piccola sfera sempre in primo piano sul Mac che ti dice come stanno le tue sessioni di **Claude Code**:

- **blu/viola**: sta lavorando
- **arancione**: ti aspetta (una domanda, un permesso, un piano da approvare)
- **verde**: ha finito
- **rossa**: si è fermata per un errore

Passa il mouse sulla sfera per vedere la lista delle sessioni, con il conteggio per stato; cliccane una per aprire proprio quella sessione nell'app Claude. Il numero verde sulla sfera dice quante sessioni hanno finito.

Se Claude finisce il turno con una domanda per te ("Faccio il commit?"), la sessione diventa arancione e la riga mostra la domanda: la palla è tua, anche se tecnicamente ha finito.

Sotto, in **Da riprendere**, ci sono le sessioni che hai già visto ma sembrano rimaste a metà. Ogni riga dice perché è lì:

- **Ti ha chiesto: …**: Claude ti ha fatto una domanda e non hai risposto
- **Interrotta prima della risposta**: hai scritto (o l'hai fermata) e Claude non ha risposto
- **N file non salvati**: file modificati da quella sessione, non ancora salvati su git
- **Ci hai lavorato oggi**: tanti messaggi, un prompt lungo o tanto lavoro di Claude

Quelle di oggi ci sono tutte; dei giorni prima restano solo quelle in cui ci hai messo impegno, per al massimo 3 giorni. "Ci hai lavorato oggi" sparisce il giorno dopo, alle 5. Le aperture fatte dall'app Claude da sola non contano. Clicca la scritta per aprire o chiudere la lista, una sessione per riaprirla, la ✕ per dire che è finita (ricompare se ci lavori ancora). Archiviarla nell'app Claude la toglie per sempre.

Il pannello è alto al massimo il 70% dello schermo, e lo spazio va prima alle sessioni attive. "Da riprendere" mostra al massimo 5 righe; se ce ne sono altre, la sesta si vede a metà e sfuma, e il resto scorre. Quando le attive sono tante, "Da riprendere" scende a 3 righe (a 2 su uno schermo piccolo). Se nemmeno le attive ci stanno, scorrono anche loro: l'ultima riga si vede a metà e sotto c'è scritto quante altre ce ne sono e in che stato. Cliccala per scorrere fino a loro. Le sessioni al lavoro stanno in fondo, perché non ti chiedono niente.

Quando una sessione finisce, va in errore o ti aspetta, la sfera fa un piccolo salto e manda delle onde nel colore dello stato; nella lista la riga si accende. L'errore si nota di più: un'onda in più e un piccolo tremolio.

Quando non c'è nessuna sessione la sfera resta lì, spenta. Passandoci sopra puoi aprirne una nuova. Se la clicchi, si sveglia per un attimo.

Puoi trascinarla dove vuoi. Mentre la sposti compaiono dei segnaposto agli angoli dello schermo e al centro del bordo in alto e in basso. Se la lanci verso uno, o la lasci dentro il suo cerchio, ci scivola dentro; se la muovi piano, resta esattamente dove la posi.

La **luna** nel pannello accende la modalità notte: la sfera lancia un'onda su tutto lo schermo e diventa una luna. Finché è accesa, ogni sessione che finisce, ti aspetta o va in errore suona, e il Mac non va in stop.

La **ghiera** accanto alla luna apre le impostazioni, dentro il pannello:

- **Tema**: Mondi (una sfera con una luce dentro che fa da espressione: gira mentre lavora, vibra come una voce quando ti chiama, sorride quando ha finito, si spezza se va in errore), Personaggi (uno per ogni stato) o Materia (un oggetto 3D che si rimodella). Cambia subito.
- **Grandezza**: 75, 100, 125, 150 o 175%, qualunque tema tu scelga. Cambia mentre trascini.
- **Inside joke**: acceso o spento.
- **Apri all'avvio del Mac** e **Collegata a Claude Code**.

Ogni tanto dalla sfera esce qualcosa di strano, e prende tutto lo schermo. Non blocca i clic, dura poco e torna tutto normale; con "Riduci movimento" attivo sul Mac non succede. Se non ti va, spegni **Inside joke** nelle impostazioni.

## Scaricala

**[⬇︎ Scarica Claude-Sessions.zip](https://github.com/sevanmammoli-yc/claude-sessions/releases/latest/download/Claude-Sessions.zip)**

Serve un Mac con macOS 14 o più recente (Apple Silicon o Intel) e Claude Code installato.

1. Apri lo zip e trascina **Claude Sessions** nella cartella Applicazioni.
2. Aprila. Il Mac dirà che non può verificare lo sviluppatore: clicca **Fine**.
3. Vai in **Impostazioni di Sistema → Privacy e sicurezza**, scorri in fondo e clicca **Apri comunque** accanto a Claude Sessions.
4. Quando l'app lo chiede, clicca **Collega**.

Le sessioni di Claude Code che apri da quel momento compaiono nella sfera.

> L'avviso del punto 2 compare perché l'app non è firmata con un account sviluppatore Apple.

## Cosa vede e cosa no

| | |
|---|---|
| ✅ Claude Code nell'app Claude (scheda Code) | |
| ✅ Claude Code nel Terminale e negli editor (VS Code, Cursor…) | |
| ❌ Le chat normali di Claude (claude.ai o scheda Chat dell'app) | Non danno nessun segnale a programmi esterni |
| ❌ Le sessioni Claude Code nel cloud | Girano su un computer remoto, non sul tuo Mac |

## Cosa installa

Quando clicchi **Collega**, l'app:

- copia un piccolo programma (`cs-hook`) in `~/.claude/bin/`
- aggiunge alcuni *hook* in `~/.claude/settings.json`, dopo averne fatto un backup (`settings.json.bak-…`). Gli altri tuoi hook restano come sono.

Ogni volta che una sessione cambia stato, Claude Code avvisa `cs-hook`, che scrive lo stato in `~/.claude/session-status/`. Tutto resta sul tuo Mac: niente server, niente dati inviati.

Per scollegarla: apri la ghiera e spegni **Collegata a Claude Code**.

## Aggiornare

Dalla versione 0.3 l'app si aggiorna da sola. Ogni 6 ore guarda se su GitHub c'è una versione nuova; se c'è, la scarica e, appena non stai usando la sfera, si sostituisce e si riapre dov'era.

Se hai la 0.2 o una versione precedente, scarica lo zip una volta a mano e sostituisci l'app in Applicazioni: da lì in poi ci pensa lei.

## Per chi sviluppa

```bash
./build.sh                    # compila, crea dist/Claude-Sessions.zip e installa in ~/Applications
VERSION=0.3.0 ./build.sh      # con un numero di versione
```

Per pubblicare una nuova versione basta creare un tag: GitHub Actions compila l'app e la mette nella pagina Release.

```bash
git tag v0.3.0 && git push origin v0.3.0
```

Quando succedono le sorprese è in `src/app/Surprises.swift`; gli effetti a tutto schermo li disegna la scheda grafica (`Stage.swift` e `Shaders.swift`) e la fisica di palline, neve e vetro è in `Physics.swift`. I temi sono in `Worlds.swift`, `Globe.swift` e `Matter.swift` (questi due disegnati dalla scheda grafica con `Easel.swift`), le impostazioni in `Settings.swift`. Le copie lanciate dal terminale restano invisibili, per non sovrapporsi a quella vera: `CS_SHOW=1` le mostra. Per provare le sorprese senza aspettare, questo comando aggiunge **Prova una sorpresa** al menu del clic destro:

```bash
defaults write app.claudesessions.overlay surprisesMenu -bool true
```

---

Progetto personale, non affiliato ad Anthropic. Claude e Claude Code sono marchi di Anthropic.
