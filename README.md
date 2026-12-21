<p align="center"><img src="assets/icon-1024.png" width="160" alt="Icona di Claude Sessions"></p>

# Claude Sessions

Una piccola sfera sempre in primo piano sul Mac che ti dice come stanno le tue sessioni di **Claude Code**:

- **blu/viola**: sta lavorando
- **arancione**: ti aspetta (una domanda, un permesso, un piano da approvare)
- **verde**: ha finito
- **rossa**: si è fermata per un errore

Passa il mouse sulla sfera per vedere la lista delle sessioni, con il conteggio per stato; cliccane una per aprire proprio quella sessione nell'app Claude. Il numero verde sulla sfera dice quante sessioni hanno finito.

Quando una sessione finisce, va in errore o ti aspetta, la sfera fa un piccolo salto e manda delle onde nel colore dello stato; nella lista la riga si accende. L'errore si nota di più: un'onda in più e un piccolo tremolio.

Quando non c'è nessuna sessione la sfera resta lì, spenta. Passandoci sopra puoi aprire una nuova sessione o riprendere l'ultima. Se la clicchi, si sveglia per un attimo.

Puoi trascinarla dove vuoi. Mentre la sposti compaiono dei segnaposto agli angoli dello schermo e al centro del bordo in alto e in basso. Se la lanci verso uno, o la lasci dentro il suo cerchio, ci scivola dentro; se la muovi piano, resta esattamente dove la posi.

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

Per scollegarla: clic destro sulla sfera → togli la spunta a **Collegata a Claude Code**.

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

---

Progetto personale, non affiliato ad Anthropic. Claude e Claude Code sono marchi di Anthropic.
