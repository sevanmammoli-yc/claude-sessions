#!/usr/bin/env python3
"""Genera i suoni della modalità notte in assets/sounds/ (WAV 44.1 kHz, 16 bit).

Scelte, dalla ricerca:
- Tutto ruota intorno a Do5 = 523 Hz: i suoni intorno a 520 Hz svegliano meglio di quelli acuti
  (Bruck & Thomas, sveglie antincendio) e non sono stridenti.
- Melodici, non bip: i suoni sentiti come melodici danno meno intontimento al risveglio (McFarlane, RMIT).
- Direzione = emozione: salire e maggiore è positivo, scendere e semitono è negativo (earcon research).
- Urgenza = velocità, altezza, ripetizione (Edworthy): errore è il più rapido, ti aspetta si ripete.
- Timbro "opale": barra tipo vibrafono (parziali 1, 4, 10) con attacco netto e coda morbida.
  Ti aspetta ed errore aggiungono armoniche dispari (un po' di onda quadra), che svegliano di più.
"""
import math, random, struct, wave, os

SR = 44100
random.seed(7)

def hz(note):  # "C5", "Db5", "G#4"
    names = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
    n = names[note[0]]; rest = note[1:]
    while rest and rest[0] in "b#":
        n += -1 if rest[0] == "b" else 1; rest = rest[1:]
    midi = 12 * (int(rest) + 1) + n
    return 440 * 2 ** ((midi - 69) / 12)

def strike(buf, at, f, amp, decay=0.9, odd=0.0, length=2.5, detune=0.0):
    """Una nota di barra: fondamentale + parziali 4x e 10x che muoiono prima, più armoniche dispari."""
    start = int(at * SR); n = int(length * SR)
    partials = [(1, 1.0, decay), (4, 0.22, decay * 0.25), (10, 0.05, decay * 0.08)]
    partials += [(k, odd / k, decay * 0.5) for k in (3, 5, 7)] if odd else []
    ph = [random.random() * 6.28 for _ in partials]
    for i in range(n):
        j = start + i
        if j >= len(buf): break
        t = i / SR
        att = min(1.0, t / 0.004)  # attacco netto, 4 ms
        v = 0.0
        for (k, a, d), p in zip(partials, ph):
            fk = f * k
            wob = fk * detune / 5.5 * math.cos(2 * math.pi * 5.5 * t)  # leggero vibrato: l'opale che brilla
            v += a * math.exp(-t / d) * math.sin(2 * math.pi * fk * t - wob + p)
        buf[j] += amp * att * v

def reverb(dry, wet=0.22):
    """Riverbero Schroeder piccolo: 4 comb + 2 allpass. Dà aria, come una stanza buia."""
    out = [0.0] * len(dry)
    for d, g in ((1557, .80), (1617, .79), (1491, .81), (1422, .78)):
        b = [0.0] * d; k = 0
        for i, x in enumerate(dry):
            y = b[k]; b[k] = x + y * g; k = (k + 1) % d
            out[i] += y / 4
    for d, g in ((225, .5), (556, .5)):
        b = [0.0] * d; k = 0
        for i, x in enumerate(out):
            y = b[k]; v = x + y * g; b[k] = v; out[i] = y - g * v; k = (k + 1) % d
    return [x * (1 - wet) + y * wet for x, y in zip(dry, out)]

def render(name, notes, seconds, peak=0.89):
    buf = [0.0] * int(seconds * SR)
    for args in notes: strike(buf, **args)
    buf = reverb(buf)
    m = max(abs(x) for x in buf) or 1
    fade = int(0.08 * SR)
    for i in range(fade): buf[-1 - i] *= i / fade
    path = os.path.join(os.path.dirname(__file__), "..", "assets", "sounds", f"night-{name}.wav")
    with wave.open(path, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes(b"".join(struct.pack("<h", int(x / m * peak * 32767)) for x in buf))
    print("ok", name)

# Finita: arpeggio maggiore che sale e si posa sul Do. "Fatto, tutto a posto."
render("done", [
    dict(at=0.00, f=hz("C5"), amp=0.55, decay=0.5),
    dict(at=0.09, f=hz("E5"), amp=0.55, decay=0.5),
    dict(at=0.18, f=hz("G5"), amp=0.6, decay=0.6),
    dict(at=0.30, f=hz("C6"), amp=0.5, decay=1.1, detune=0.002),
], 2.2)

# Ti aspetta: quinta che sale e non si risolve, come una domanda. Due volte, la seconda più forte:
# respira come la sfera ambra e chiede una risposta.
render("waiting", [
    dict(at=0.00, f=hz("C5"), amp=0.45, decay=0.45, odd=0.18),
    dict(at=0.16, f=hz("G5"), amp=0.5, decay=0.9, odd=0.18, detune=0.003),
    dict(at=0.85, f=hz("C5"), amp=0.6, decay=0.45, odd=0.22),
    dict(at=1.01, f=hz("G5"), amp=0.65, decay=1.1, odd=0.22, detune=0.003),
], 2.9)

# Errore: semitono che scende (Reb → Do), staccato e più rapido degli altri. "Uh-oh, uh-oh."
# Grave e ruvido quanto basta per essere un problema, senza diventare una sirena.
render("error", [
    dict(at=0.00, f=hz("Db5"), amp=0.55, decay=0.18, odd=0.3),
    dict(at=0.12, f=hz("C5"), amp=0.55, decay=0.3, odd=0.3),
    dict(at=0.42, f=hz("Db5"), amp=0.6, decay=0.18, odd=0.3),
    dict(at=0.54, f=hz("C5"), amp=0.62, decay=0.6, odd=0.3),
    dict(at=0.54, f=hz("C4"), amp=0.3, decay=0.6, odd=0.2),
], 2.0)

# Buonanotte (quando accendi): triade maggiore che scende lenta e piano. Calma, si spegne.
render("on", [
    dict(at=0.00, f=hz("G5"), amp=0.4, decay=0.7, detune=0.002),
    dict(at=0.22, f=hz("E5"), amp=0.38, decay=0.8, detune=0.002),
    dict(at=0.44, f=hz("C5"), amp=0.42, decay=1.4, detune=0.002),
], 2.6)
