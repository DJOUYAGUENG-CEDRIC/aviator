"use client";

import { useEffect, useState } from "react";

type ScheduleMode = "duration" | "range";
type ScheduledQuote = { index: number; multiplier: number; at: number };
type SavedProgram = {
  mode: ScheduleMode;
  startAt: number;
  endAt: number;
  cadenceMinutes: number;
  quotes: ScheduledQuote[];
  autoMode: boolean;
  activeIndex: number;
  nextAdvanceAt: number | null;
  savedAt: number;
};

const STORAGE_KEY = "predicteur:program:v1";
const MAX_WINDOW_MINUTES = 7 * 24 * 60;

function localDateTimeValue(date: Date) {
  const pad = (value: number) => String(value).padStart(2, "0");
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}T${pad(date.getHours())}:${pad(date.getMinutes())}`;
}

function defaultStart() {
  const date = new Date(Date.now() + 5 * 60_000);
  date.setSeconds(0, 0);
  const remainder = date.getMinutes() % 5;
  if (remainder) date.setMinutes(date.getMinutes() + 5 - remainder);
  return localDateTimeValue(date);
}

function formatMultiplier(value: number) {
  return `${value.toFixed(2).replace(".", ",")}x`;
}

function formatCountdown(milliseconds: number) {
  const totalSeconds = Math.max(0, Math.ceil(milliseconds / 1000));
  const hours = Math.floor(totalSeconds / 3600);
  const minutes = Math.floor((totalSeconds % 3600) / 60);
  const seconds = totalSeconds % 60;
  return hours > 0
    ? `${hours}:${String(minutes).padStart(2, "0")}:${String(seconds).padStart(2, "0")}`
    : `${String(minutes).padStart(2, "0")}:${String(seconds).padStart(2, "0")}`;
}

export default function PredictorPage() {
  const [mode, setMode] = useState<ScheduleMode>("duration");
  const [startAt, setStartAt] = useState("");
  const [durationMinutes, setDurationMinutes] = useState("60");
  const [endAt, setEndAt] = useState("");
  const [cadenceMinutes, setCadenceMinutes] = useState("5");
  const [quotesText, setQuotesText] = useState("");
  const [autoMode, setAutoMode] = useState(true);
  const [savedProgram, setSavedProgram] = useState<SavedProgram | null>(null);
  const [currentIndex, setCurrentIndex] = useState(0);
  const [nextAdvanceAt, setNextAdvanceAt] = useState<number | null>(null);
  const [message, setMessage] = useState("");
  const [messageKind, setMessageKind] = useState<"error" | "success">("error");
  const [menuOpen, setMenuOpen] = useState(false);
  const [hydrated, setHydrated] = useState(false);
  const [now, setNow] = useState(0);

  useEffect(() => {
    const initialStart = defaultStart();
    setStartAt(initialStart);
    setEndAt(localDateTimeValue(new Date(new Date(initialStart).getTime() + 60 * 60_000)));
    const initialNow = Date.now();
    setNow(initialNow);

    try {
      const raw = window.localStorage.getItem(STORAGE_KEY);
      if (raw) {
        const parsed = JSON.parse(raw) as Partial<SavedProgram>;
        const validQuotes = Array.isArray(parsed.quotes) && parsed.quotes.length > 0 && parsed.quotes.every((quote) =>
          Number.isFinite(quote.multiplier) && Number.isFinite(quote.at),
        );
        if (
          (parsed.mode === "duration" || parsed.mode === "range") &&
          validQuotes &&
          Number.isFinite(parsed.startAt) &&
          Number.isFinite(parsed.endAt) &&
          Number.isFinite(parsed.cadenceMinutes)
        ) {
          const quotes = parsed.quotes as ScheduledQuote[];
          const storedIndex = Number.isInteger(parsed.activeIndex) ? Number(parsed.activeIndex) : -1;
          const scheduleIndex = quotes.reduce((index, quote, quoteIndex) => quote.at <= initialNow ? quoteIndex : index, -1);
          const activeIndex = Math.max(0, Math.min(quotes.length - 1, storedIndex >= 0 ? storedIndex : scheduleIndex));
          const storedNext = Number.isFinite(parsed.nextAdvanceAt) ? Number(parsed.nextAdvanceAt) : null;
          const restoredAutoMode = typeof parsed.autoMode === "boolean" ? parsed.autoMode : true;
          const restoredNext = !restoredAutoMode || activeIndex >= quotes.length - 1
            ? null
            : storedNext ?? quotes[activeIndex + 1]?.at ?? null;
          const restored: SavedProgram = {
            mode: parsed.mode,
            startAt: Number(parsed.startAt),
            endAt: Number(parsed.endAt),
            cadenceMinutes: Number(parsed.cadenceMinutes),
            quotes,
            autoMode: restoredAutoMode,
            activeIndex,
            nextAdvanceAt: restoredNext,
            savedAt: Number(parsed.savedAt ?? initialNow),
          };
          setSavedProgram(restored);
          setCurrentIndex(activeIndex);
          setNextAdvanceAt(restoredNext);
          setMode(restored.mode);
          setStartAt(localDateTimeValue(new Date(restored.startAt)));
          setEndAt(localDateTimeValue(new Date(restored.endAt)));
          setDurationMinutes(String(Math.round((restored.endAt - restored.startAt) / 60_000)));
          setCadenceMinutes(String(restored.cadenceMinutes));
          setQuotesText(restored.quotes.map((quote) => quote.multiplier.toFixed(2).replace(".", ",")).join("; "));
          setAutoMode(restored.autoMode);
        } else {
          window.localStorage.removeItem(STORAGE_KEY);
        }
      }
    } catch {
      window.localStorage.removeItem(STORAGE_KEY);
    }
    setHydrated(true);
  }, []);

  useEffect(() => {
    const timer = window.setInterval(() => setNow(Date.now()), 1000);
    return () => window.clearInterval(timer);
  }, []);

  useEffect(() => {
    if (!autoMode || !savedProgram || nextAdvanceAt === null || currentIndex >= savedProgram.quotes.length - 1) return;
    const timer = window.setInterval(() => {
      const currentTime = Date.now();
      setNow(currentTime);
      if (currentTime < nextAdvanceAt) return;

      const intervalMs = savedProgram.cadenceMinutes * 60_000;
      const steps = Math.floor((currentTime - nextAdvanceAt) / intervalMs) + 1;
      const nextIndex = Math.min(savedProgram.quotes.length - 1, currentIndex + steps);
      const nextTime = nextIndex >= savedProgram.quotes.length - 1
        ? null
        : nextAdvanceAt + steps * intervalMs;
      const updated: SavedProgram = { ...savedProgram, activeIndex: nextIndex, nextAdvanceAt: nextTime };
      window.localStorage.setItem(STORAGE_KEY, JSON.stringify(updated));
      setSavedProgram(updated);
      setCurrentIndex(nextIndex);
      setNextAdvanceAt(nextTime);
    }, 1000);
    return () => window.clearInterval(timer);
  }, [autoMode, savedProgram, currentIndex, nextAdvanceAt]);

  function markProgramDirty() {
    if (savedProgram) {
      window.localStorage.removeItem(STORAGE_KEY);
      setSavedProgram(null);
      setCurrentIndex(0);
      setNextAdvanceAt(null);
    }
    setMessage("");
  }

  function reportError(text: string) {
    setMessageKind("error");
    setMessage(text);
  }

  function updateAutoMode(enabled: boolean) {
    setAutoMode(enabled);
    if (!savedProgram) return;

    const scheduledNext = savedProgram.quotes[currentIndex + 1]?.at ?? null;
    const upcomingTime = enabled && scheduledNext !== null
      ? scheduledNext > Date.now()
        ? scheduledNext
        : Date.now() + savedProgram.cadenceMinutes * 60_000
      : null;
    const updated: SavedProgram = { ...savedProgram, autoMode: enabled, nextAdvanceAt: upcomingTime };
    window.localStorage.setItem(STORAGE_KEY, JSON.stringify(updated));
    setSavedProgram(updated);
    setNextAdvanceAt(upcomingTime);
  }

  function validateProgram() {
    const currentTime = Date.now();
    const start = new Date(startAt).getTime();
    if (!Number.isFinite(start)) return reportError("Choisis l’heure de début.");
    if (start < currentTime - 60_000) return reportError("L’heure de début doit être actuelle ou future.");

    const cadence = Number(cadenceMinutes);
    if (!Number.isInteger(cadence) || cadence < 1 || cadence > 1440) {
      return reportError("L’intervalle doit être entre 1 et 1 440 minutes.");
    }

    let end: number;
    if (mode === "duration") {
      const duration = Number(durationMinutes);
      if (!Number.isInteger(duration) || duration < 1 || duration > MAX_WINDOW_MINUTES) {
        return reportError("La durée doit être entre 1 minute et 7 jours.");
      }
      end = start + duration * 60_000;
    } else {
      end = new Date(endAt).getTime();
      if (!Number.isFinite(end) || end <= start) return reportError("L’heure de fin doit suivre le début.");
      if (end - start > MAX_WINDOW_MINUTES * 60_000) return reportError("La plage ne peut pas dépasser 7 jours.");
    }

    const values = quotesText.split(";").map((value) => value.trim()).filter(Boolean);
    if (!values.length) return reportError("Saisis au moins une cote.");
    const multipliers: number[] = [];
    for (let index = 0; index < values.length; index += 1) {
      const value = Number(values[index].replace(",", "."));
      if (!Number.isFinite(value) || value < 1 || value > 100) {
        return reportError(`La cote ${index + 1} doit être comprise entre 1x et 100x.`);
      }
      multipliers.push(Math.round(value * 100) / 100);
    }

    const slots = multipliers.map((multiplier, index) => ({ index: index + 1, multiplier, at: start + index * cadence * 60_000 }));
    if (slots[slots.length - 1].at > end) {
      const count = Math.floor((end - start) / (cadence * 60_000)) + 1;
      return reportError(`La période permet ${count} cotes à cet intervalle.`);
    }

    const activeIndex = Math.max(0, slots.reduce((index, quote, quoteIndex) => quote.at <= currentTime ? quoteIndex : index, -1));
    const upcomingTime = slots[activeIndex + 1]?.at ?? null;
    const program: SavedProgram = {
      mode,
      startAt: start,
      endAt: end,
      cadenceMinutes: cadence,
      quotes: slots,
      autoMode,
      activeIndex,
      nextAdvanceAt: autoMode ? upcomingTime : null,
      savedAt: currentTime,
    };

    try {
      window.localStorage.setItem(STORAGE_KEY, JSON.stringify(program));
      setSavedProgram(program);
      setCurrentIndex(activeIndex);
      setNextAdvanceAt(program.nextAdvanceAt);
      setNow(currentTime);
      setMessageKind("success");
      setMessage(`Programme enregistré · ${slots.length} cotes`);
      setMenuOpen(false);
    } catch {
      reportError("Impossible d’enregistrer le programme sur cet appareil.");
    }
  }

  function predictNext() {
    if (!savedProgram || currentIndex >= savedProgram.quotes.length - 1) return;
    const currentTime = Date.now();
    const nextIndex = currentIndex + 1;
    const upcomingTime = autoMode && nextIndex < savedProgram.quotes.length - 1
      ? currentTime + savedProgram.cadenceMinutes * 60_000
      : null;
    const updated: SavedProgram = { ...savedProgram, activeIndex: nextIndex, nextAdvanceAt: upcomingTime };
    window.localStorage.setItem(STORAGE_KEY, JSON.stringify(updated));
    setSavedProgram(updated);
    setCurrentIndex(nextIndex);
    setNextAdvanceAt(upcomingTime);
    setNow(currentTime);
  }

  const activeQuote = savedProgram?.quotes[currentIndex];
  const hasNextQuote = Boolean(savedProgram && currentIndex < savedProgram.quotes.length - 1);
  const beforeStart = Boolean(savedProgram && now < savedProgram.startAt && currentIndex === 0);
  const countdown = beforeStart && savedProgram
    ? savedProgram.startAt - now
    : nextAdvanceAt !== null
      ? nextAdvanceAt - now
      : null;

  return (
    <main className="blue-screen">
      <button
        type="button"
        className="hamburger-button"
        aria-label="Ouvrir les réglages"
        aria-expanded={menuOpen}
        onClick={() => { setMessage(""); setMenuOpen(true); }}
      >
        <span /><span /><span />
      </button>

      <section className="quote-stage" aria-live="polite">
        {activeQuote ? (
          <>
            <span className="stage-label">COTE ACTUELLE</span>
            <strong className="stage-quote">{formatMultiplier(activeQuote.multiplier)}</strong>
            <span className="stage-progress">{currentIndex + 1} / {savedProgram?.quotes.length}</span>
            <span className="stage-timer">
              {!hasNextQuote
                ? "Fin du programme"
                : autoMode && countdown !== null
                  ? `${beforeStart ? "Début" : "Suivante"} dans ${formatCountdown(countdown)}`
                  : autoMode ? "Mode automatique prêt" : "Mode manuel · appuie sur Prédire"}
            </span>
          </>
        ) : (
          <>
            <span className="stage-label">PRÉDICTEUR</span>
            <strong className="stage-quote empty-quote">—,—x</strong>
          </>
        )}
        <button className="predict-button" type="button" disabled={!hydrated || !hasNextQuote} onClick={predictNext}>
          PRÉDIRE
        </button>
        {savedProgram && !hasNextQuote ? <span className="finished-note">Fin de la séquence</span> : null}
      </section>

      {menuOpen ? (
        <div className="drawer-layer" onClick={() => setMenuOpen(false)}>
          <aside className="settings-drawer" role="dialog" aria-modal="true" aria-labelledby="settings-title" onClick={(event) => event.stopPropagation()}>
            <div className="drawer-heading">
              <div>
                <span className="drawer-kicker">RÉGLAGES</span>
                <h2 id="settings-title">Programmer les cotes</h2>
              </div>
              <button type="button" className="drawer-close" aria-label="Fermer le menu" onClick={() => setMenuOpen(false)}>×</button>
            </div>

            <div className="mode-switch" role="group" aria-label="Durée du programme">
              <button type="button" aria-pressed={mode === "duration"} className={mode === "duration" ? "selected" : ""} onClick={() => { setMode("duration"); markProgramDirty(); }}>Durée</button>
              <button type="button" aria-pressed={mode === "range"} className={mode === "range" ? "selected" : ""} onClick={() => { setMode("range"); markProgramDirty(); }}>Heure de fin</button>
            </div>

            <div className="settings-fields">
              <label className="field">
                <span>Début</span>
                <input type="datetime-local" value={startAt} onChange={(event) => { setStartAt(event.target.value); markProgramDirty(); }} />
              </label>
              {mode === "duration" ? (
                <label className="field">
                  <span>Durée totale</span>
                  <div className="number-input"><input type="number" min="1" max={MAX_WINDOW_MINUTES} value={durationMinutes} onChange={(event) => { setDurationMinutes(event.target.value); markProgramDirty(); }} /><small>min</small></div>
                </label>
              ) : (
                <label className="field">
                  <span>Fin</span>
                  <input type="datetime-local" value={endAt} onChange={(event) => { setEndAt(event.target.value); markProgramDirty(); }} />
                </label>
              )}
              <label className="field">
                <span>Intervalle entre les cotes</span>
                <div className="number-input"><input type="number" min="1" max="1440" value={cadenceMinutes} onChange={(event) => { setCadenceMinutes(event.target.value); markProgramDirty(); }} /><small>min</small></div>
              </label>
              <label className="field">
                <span>Cotes <small>séparées par ;</small></span>
                <input className="quote-input" type="text" inputMode="decimal" autoComplete="off" placeholder="1,50 ; 2,10 ; 1,80" value={quotesText} onChange={(event) => { setQuotesText(event.target.value); markProgramDirty(); }} />
              </label>
              <label className="auto-setting">
                <span className="auto-copy"><strong>Mode automatique</strong><small>Passer seul à la cote suivante</small></span>
                <input type="checkbox" role="switch" checked={autoMode} onChange={(event) => updateAutoMode(event.target.checked)} />
                <span className="auto-switch" aria-hidden="true"><span /></span>
              </label>
            </div>

            {message ? <p className={`drawer-message ${messageKind}`} role="status">{message}</p> : null}
            <button className="save-button" type="button" disabled={!hydrated} onClick={validateProgram}>
              Enregistrer le programme
            </button>
            <p className="drawer-note">Les cotes avancent au clic ou à la fin de chaque intervalle. Programme enregistré sur cet appareil.</p>
          </aside>
        </div>
      ) : null}
    </main>
  );
}
