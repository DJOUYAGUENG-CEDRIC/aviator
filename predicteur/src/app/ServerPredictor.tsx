"use client";

import { useEffect, useRef, useState } from "react";
import { getPredictorSupabase } from "../lib/supabase";

type ConnectionState = "connecting" | "connected" | "error";
type DisplayMode = "synchronized" | "one-ahead";
type RoundState = {
  round_id: number;
  round_number: number;
  status: "waiting" | "flying" | "crashed";
  scheduled_start_at: string | null;
  started_at: string | null;
  finished_at: string | null;
  crash_multiplier: number | null;
  next_round_number: number | null;
  next_round_multiplier: number | null;
};
type Phase = "waiting" | "flying" | "exiting" | "revealed";
type FlightView = { multiplier: number; exitProgress: number };

const DISPLAY_MODE_KEY = "aviator-predictor-display-mode-v2";
const FLIGHT_RATE = 0.082;
const EXIT_MS = 520;
const WIDTH = 720;
const HEIGHT = WIDTH / 1.76;
const TRACK_MAX = 24.42;
const PLANE_SCALE = WIDTH * 0.28 / 350;

// These are the same sampled positions used by Flutter's _flightPlanePosition.
const KEYS: ReadonlyArray<readonly [number, number, number]> = [
  [1.00, .015, .940], [1.09, .152, .807], [1.19, .250, .659], [1.29, .300, .537],
  [1.40, .406, .420], [1.52, .454, .337], [1.65, .488, .280], [1.80, .511, .250],
  [1.95, .529, .280], [2.12, .602, .498], [2.31, .656, .650], [2.51, .677, .733],
  [2.72, .684, .759], [2.96, .672, .720], [3.22, .650, .615], [3.50, .579, .446],
  [3.80, .527, .280], [4.13, .595, .498], [4.23, .618, .554], [4.88, .722, .637],
  [5.30, .665, .525], [5.76, .645, .460], [5.90, .659, .633], [6.41, .670, .663],
  [6.97, .664, .641], [7.51, .645, .572], [8.23, .601, .437], [9.02, .548, .241],
  [9.72, .589, .398], [10.56, .678, .554], [11.47, .670, .637], [12.46, .689, .667],
  [13.54, .684, .646], [14.71, .662, .572], [15.99, .601, .433], [17.23, .553, .259],
  [18.26, .670, .534], [21.74, .600, .445], [23.62, .601, .309], [24.42, .601, .309],
];

function positionFor(multiplier: number) {
  const value = Math.min(TRACK_MAX, Math.max(1, multiplier));
  const log = Math.log(value);
  let segment = 0;
  while (segment < KEYS.length - 2 && value > KEYS[segment + 1][0]) segment += 1;
  const [m0, x0, y0] = KEYS[segment];
  const [m1, x1, y1] = KEYS[segment + 1];
  const [mp, xp, yp] = KEYS[Math.max(0, segment - 1)];
  const [mn, xn, yn] = KEYS[Math.min(KEYS.length - 1, segment + 2)];
  const t0 = Math.log(m0), t1 = Math.log(m1), tp = Math.log(mp), tn = Math.log(mn);
  const u = Math.max(0, Math.min(1, (log - t0) / (t1 - t0)));
  const interpolate = (before: number, start: number, end: number, after: number) => {
    const slope0 = (end - before) / (t1 - tp);
    const slope1 = (after - start) / (tn - t0);
    const u2 = u * u, u3 = u2 * u;
    return (2 * u3 - 3 * u2 + 1) * start
      + (u3 - 2 * u2 + u) * slope0 * (t1 - t0)
      + (-2 * u3 + 3 * u2) * end
      + (u3 - u2) * slope1 * (t1 - t0);
  };

  // Match Flutter's right-edge clamp so the logo and propeller stay in frame.
  const maxX = WIDTH - WIDTH * .013 - 460 * PLANE_SCALE - 2;
  return {
    x: Math.max(0, Math.min(interpolate(xp, x0, x1, xn) * WIDTH, maxX)),
    y: interpolate(yp, y0, y1, yn) * HEIGHT,
  };
}

function curveEndpoint(multiplier: number) {
  const plane = positionFor(multiplier);
  return {
    x: plane.x + WIDTH * .28 * (4 / 300),
    y: plane.y + HEIGHT * .015,
  };
}

// This matches the cubic bezier in Flutter's _FlightPainter, including its
// control points; the curve endpoint stays attached to the plane's tail.
function flightCurvePath(multiplier: number) {
  const end = curveEndpoint(multiplier);
  return `M 0 ${HEIGHT} C ${(end.x * .15).toFixed(3)} ${HEIGHT} ${(end.x * .72).toFixed(3)} ${(end.y + end.x * .14).toFixed(3)} ${end.x.toFixed(3)} ${end.y.toFixed(3)}`;
}

function areaPath(multiplier: number) {
  const end = curveEndpoint(multiplier);
  return `${flightCurvePath(multiplier)} L ${end.x.toFixed(3)} ${HEIGHT} L 0 ${HEIGHT} Z`;
}

function multiplierAt(startedAt: string | null) {
  if (!startedAt) return 1;
  const elapsed = Math.max(0, Date.now() - new Date(startedAt).getTime()) / 1000;
  return Math.min(100, Math.exp(FLIGHT_RATE * elapsed));
}

function moneyQuote(value: number) {
  return `${value.toFixed(2).replace(".", ",")}x`;
}

function FlightBoard({ round, mode, phase, frame }: {
  round: RoundState | null;
  mode: DisplayMode;
  phase: Phase;
  frame: FlightView;
}) {
  const point = positionFor(frame.multiplier);
  const graphVisible = phase !== "waiting";
  const curve = graphVisible ? flightCurvePath(frame.multiplier) : "";
  const area = graphVisible ? areaPath(frame.multiplier) : "";
  const exitOffset = WIDTH * 1.15 * frame.exitProgress ** 3;
  const planeStyle = {
    left: `${(point.x + WIDTH * .013 - 7 * PLANE_SCALE + exitOffset) / WIDTH * 100}%`,
    top: `${(point.y + HEIGHT * .015 - 163 * PLANE_SCALE) / HEIGHT * 100}%`,
  } as const;

  const previewAvailable = round?.next_round_number !== null
    && round?.next_round_number !== undefined
    && round?.next_round_multiplier !== null
    && round?.next_round_multiplier !== undefined;
  const isSynchronizedPreview = mode === "synchronized"
    && round?.status === "crashed"
    && previewAvailable;
  const isPrediction = mode === "one-ahead" || isSynchronizedPreview;
  const shownRound = isPrediction
    ? previewAvailable ? round?.next_round_number : null
    : round?.round_number ?? null;
  const isPredictionResult = isPrediction && phase === "revealed" && previewAvailable;
  const serverCrashed = mode === "synchronized" && round?.status === "crashed";
  const shownMultiplier = isPrediction
    ? previewAvailable ? isPredictionResult ? round?.next_round_multiplier ?? null : frame.multiplier : null
    : serverCrashed ? round?.crash_multiplier ?? null : frame.multiplier;
  const label = isPrediction
    ? isPredictionResult ? "COTE PRÉDITE" : phase === "flying" || phase === "exiting" ? "PRÉVISION EN COURS" : "PROCHAINE PRÉVISION"
    : serverCrashed ? "RÉSULTAT SERVEUR" : round?.status === "flying" ? "MANCHE SERVEUR EN COURS" : "EN ATTENTE DU SERVEUR";

  return (
    <div className="aviator-board">
      <div className="board-rays" />
      <div className="board-vignette" />
      <svg className="flight-graph" viewBox={`0 0 ${WIDTH} ${HEIGHT}`} preserveAspectRatio="none" aria-hidden="true">
        <path className="flight-area" d={area} fill="#a90039" fillOpacity=".663" />
        <path className="flight-line" d={curve} />
      </svg>

      {phase !== "revealed" ? (
        <div className="flight-plane" style={planeStyle} aria-hidden="true">
          <div className="plane-body"><img src="/avion.png" alt="" draggable="false" /></div>
          <svg className="plane-propeller" viewBox="0 0 178 178">
            <defs>
              <clipPath id="upper-blade"><rect x="76" y="19" width="31" height="63" /></clipPath>
              <clipPath id="lower-blade"><rect x="76" y="108" width="32" height="73" /></clipPath>
            </defs>
            <g className="propeller-tilt">
              <g className="propeller-scale">
                <image href="/avion.png" x="-277.1" y="15.7" width="392.9" height="165.9" clipPath="url(#upper-blade)" />
                <image href="/avion.png" x="-277.1" y="15.7" width="392.9" height="165.9" clipPath="url(#lower-blade)" />
              </g>
            </g>
            <ellipse cx="89" cy="89" rx="6.7" ry="4" className="propeller-hub" />
          </svg>
        </div>
      ) : null}

      <div className="server-round-pill">
        {shownRound ? `${mode === "one-ahead" ? "PRÉVISION" : "SERVEUR"} · MANCHE #${shownRound}` : "SERVEUR · EN ATTENTE"}
      </div>
      <div className="flight-readout" aria-live="polite">
        <span className="flight-label">{label}</span>
        <strong className={phase === "revealed" ? "revealed-quote" : ""}>
          {shownMultiplier === null || shownMultiplier === undefined ? "—,—x" : moneyQuote(shownMultiplier)}
        </strong>
        {isPredictionResult && shownMultiplier !== null && shownMultiplier !== undefined
          ? <span className="predicted-caption">Cote prédite : {moneyQuote(shownMultiplier)}</span>
          : null}
      </div>
      <div className="board-footer">
        <span className={`flight-status-dot ${phase}`} />
        <span>{isPrediction ? mode === "synchronized" ? "PRÉVISION CALÉE SUR LE PROCHAIN DÉPART" : "APERÇU DU SERVEUR · UNE MANCHE EN AVANCE" : "AFFICHAGE SYNCHRONISÉ AVEC LE SERVEUR"}</span>
      </div>
    </div>
  );
}

export default function ServerPredictor() {
  const [connection, setConnection] = useState<ConnectionState>("connecting");
  const [connectionError, setConnectionError] = useState("");
  const [round, setRound] = useState<RoundState | null>(null);
  const [history, setHistory] = useState<Array<{ round_number: number; multiplier: number }>>([]);
  const [phase, setPhase] = useState<Phase>("waiting");
  const [frame, setFrame] = useState<FlightView>({ multiplier: 1, exitProgress: 0 });
  const [displayMode, setDisplayMode] = useState<DisplayMode>("synchronized");
  const [modeReady, setModeReady] = useState(false);
  const [menuOpen, setMenuOpen] = useState(false);
  const lastForecastKey = useRef<string | null>(null);
  const animationFrame = useRef<number | null>(null);

  useEffect(() => {
    const savedMode = window.localStorage.getItem(DISPLAY_MODE_KEY);
    if (savedMode === "synchronized" || savedMode === "one-ahead") setDisplayMode(savedMode);
    setModeReady(true);
  }, []);

  useEffect(() => {
    if (modeReady) window.localStorage.setItem(DISPLAY_MODE_KEY, displayMode);
  }, [displayMode, modeReady]);

  useEffect(() => {
    let disposed = false;
    let channel: ReturnType<ReturnType<typeof getPredictorSupabase>["channel"]> | null = null;

    const refresh = async () => {
      const supabase = getPredictorSupabase();
      const { data, error } = await supabase
        .from("game_round_states")
        .select("round_id,round_number,status,scheduled_start_at,started_at,finished_at,crash_multiplier,next_round_number,next_round_multiplier")
        .order("round_number", { ascending: false })
        .limit(1)
        .maybeSingle();
      if (error) throw error;
      if (disposed) return;

      if (!data) {
        setRound(null);
        return;
      }
      setRound({
        round_id: Number(data.round_id),
        round_number: Number(data.round_number),
        status: data.status as RoundState["status"],
        scheduled_start_at: data.scheduled_start_at ? String(data.scheduled_start_at) : null,
        started_at: data.started_at ? String(data.started_at) : null,
        finished_at: data.finished_at ? String(data.finished_at) : null,
        crash_multiplier: data.crash_multiplier === null ? null : Number(data.crash_multiplier),
        next_round_number: data.next_round_number === null ? null : Number(data.next_round_number),
        next_round_multiplier: data.next_round_multiplier === null ? null : Number(data.next_round_multiplier),
      });

      const { data: historyData, error: historyError } = await supabase
        .from("game_round_states")
        .select("round_number,crash_multiplier")
        .eq("status", "crashed")
        .order("round_number", { ascending: false })
        .limit(8);
      if (!historyError && !disposed && historyData) {
        setHistory(historyData.map((row) => ({
          round_number: Number(row.round_number),
          multiplier: Number(row.crash_multiplier),
        })));
      }
    };

    const connect = async () => {
      try {
        channel = getPredictorSupabase()
          .channel("predictor-server-rounds-readonly")
          .on("postgres_changes", { event: "*", schema: "public", table: "game_round_states" }, () => {
            void refresh().catch((error: unknown) => {
              if (disposed) return;
              setConnection("error");
              setConnectionError(error instanceof Error ? error.message : "Lecture du serveur impossible.");
            });
          })
          .subscribe((status) => {
            if (status === "SUBSCRIBED" && !disposed) {
              setConnection("connected");
              setConnectionError("");
              void refresh().catch((error: unknown) => {
                if (disposed) return;
                setConnection("error");
                setConnectionError(error instanceof Error ? error.message : "Lecture du serveur impossible.");
              });
            }
          });
        await refresh();
        if (disposed) return;
        setConnection("connected");
        setConnectionError("");
      } catch (error) {
        if (disposed) return;
        setConnection("error");
        setConnectionError(error instanceof Error ? error.message : "Connexion au serveur impossible.");
      }
    };

    void connect();
    return () => {
      disposed = true;
      if (animationFrame.current !== null) window.cancelAnimationFrame(animationFrame.current);
      if (channel) void getPredictorSupabase().removeChannel(channel);
    };
  }, []);

  useEffect(() => {
    if (displayMode !== "one-ahead") {
      lastForecastKey.current = null;
      return;
    }

    const previewRound = round?.next_round_number ?? null;
    const previewValue = round?.next_round_multiplier ?? null;
    if (previewRound === null || previewValue === null) {
      setPhase("waiting");
      setFrame({ multiplier: 1, exitProgress: 0 });
      lastForecastKey.current = null;
      return;
    }

    const forecastKey = `${previewRound}:${previewValue}`;
    if (lastForecastKey.current === forecastKey) return;
    lastForecastKey.current = forecastKey;
    if (animationFrame.current !== null) window.cancelAnimationFrame(animationFrame.current);

    const naturalDuration = Math.max(1200, Math.log(Math.max(1.01, previewValue)) / FLIGHT_RATE * 1000);
    const duration = Math.min(naturalDuration, 4000);
    setFrame({ multiplier: 1, exitProgress: 0 });
    setPhase("flying");

    let cancelled = false;
    let frameId = 0;
    const started = performance.now();
    const step = (timestamp: number) => {
      if (cancelled) return;
      const t = Math.min(1, Math.max(0, timestamp - started) / duration);
      const multiplier = Math.min(previewValue, Math.exp(Math.log(Math.max(1.01, previewValue)) * t));
      setFrame({ multiplier: Math.max(1, multiplier), exitProgress: 0 });
      if (t < 1) {
        frameId = window.requestAnimationFrame(step);
        animationFrame.current = frameId;
        return;
      }

      setFrame({ multiplier: previewValue, exitProgress: 0 });
      setPhase("exiting");
      const exitStarted = performance.now();
      const exit = (exitTimestamp: number) => {
        if (cancelled) return;
        const exitProgress = Math.min(1, (exitTimestamp - exitStarted) / EXIT_MS);
        setFrame({ multiplier: previewValue, exitProgress });
        if (exitProgress < 1) {
          frameId = window.requestAnimationFrame(exit);
          animationFrame.current = frameId;
        } else {
          animationFrame.current = null;
          setPhase("revealed");
        }
      };
      frameId = window.requestAnimationFrame(exit);
      animationFrame.current = frameId;
    };

    frameId = window.requestAnimationFrame(step);
    animationFrame.current = frameId;
    return () => {
      cancelled = true;
      window.cancelAnimationFrame(frameId);
      if (animationFrame.current === frameId) animationFrame.current = null;
    };
  }, [displayMode, round?.next_round_number, round?.next_round_multiplier]);

  useEffect(() => {
    if (displayMode !== "synchronized") return;
    lastForecastKey.current = null;
    if (!round) {
      setPhase("waiting");
      setFrame({ multiplier: 1, exitProgress: 0 });
      return;
    }

    if (round.status === "waiting") {
      setPhase("waiting");
      setFrame({ multiplier: 1, exitProgress: 0 });
      return;
    }

    let cancelled = false;
    let frameId = 0;
    if (round.status === "flying") {
      setPhase("flying");
      const tick = () => {
        if (cancelled) return;
        setFrame({ multiplier: multiplierAt(round.started_at), exitProgress: 0 });
        frameId = window.requestAnimationFrame(tick);
        animationFrame.current = frameId;
      };
      frameId = window.requestAnimationFrame(tick);
      animationFrame.current = frameId;
    } else if (round.next_round_number !== null && round.next_round_multiplier !== null) {
      const targetMultiplier = round.next_round_multiplier;
      const launchAt = round.finished_at
        ? new Date(round.finished_at).getTime() + 5000
        : Date.now() + 5000;
      const remainingMs = Math.max(250, launchAt - Date.now() - 100);
      const naturalDuration = Math.max(900, Math.log(Math.max(1.01, targetMultiplier)) / FLIGHT_RATE * 1000);
      const exitDuration = Math.min(EXIT_MS, Math.max(120, remainingMs * .14));
      // Reserve time for the exit and finish the forecast before the server's
      // five-second pause ends. Late visitors get a proportionally faster flight.
      const flightDuration = Math.max(120, Math.min(naturalDuration, remainingMs - exitDuration));
      setFrame({ multiplier: 1, exitProgress: 0 });
      setPhase("flying");
      const started = performance.now();
      const fly = (timestamp: number) => {
        if (cancelled) return;
        const t = Math.min(1, Math.max(0, timestamp - started) / flightDuration);
        const multiplier = Math.min(targetMultiplier, Math.exp(Math.log(Math.max(1.01, targetMultiplier)) * t));
        setFrame({ multiplier: Math.max(1, multiplier), exitProgress: 0 });
        if (t < 1) {
          frameId = window.requestAnimationFrame(fly);
          animationFrame.current = frameId;
          return;
        }

        setFrame({ multiplier: targetMultiplier, exitProgress: 0 });
        setPhase("exiting");
        const exitStarted = performance.now();
        const exit = (exitTimestamp: number) => {
          if (cancelled) return;
          const exitProgress = Math.min(1, (exitTimestamp - exitStarted) / exitDuration);
          setFrame({ multiplier: targetMultiplier, exitProgress });
          if (exitProgress < 1) {
            frameId = window.requestAnimationFrame(exit);
            animationFrame.current = frameId;
          } else {
            animationFrame.current = null;
            setPhase("revealed");
          }
        };
        frameId = window.requestAnimationFrame(exit);
        animationFrame.current = frameId;
      };
      frameId = window.requestAnimationFrame(fly);
      animationFrame.current = frameId;
    } else {
      setFrame({ multiplier: round.crash_multiplier ?? 1, exitProgress: 1 });
      setPhase("revealed");
    }

    return () => {
      cancelled = true;
      window.cancelAnimationFrame(frameId);
      if (animationFrame.current === frameId) animationFrame.current = null;
    };
  }, [displayMode, round?.round_id, round?.status, round?.started_at, round?.finished_at, round?.crash_multiplier, round?.next_round_number, round?.next_round_multiplier]);

  const serverStatus = connection === "connecting" ? "Connexion au serveur…"
    : connection === "error" ? connectionError || "Serveur indisponible"
      : round?.status === "flying" ? `Manche serveur #${round.round_number} en cours`
        : round?.status === "crashed" ? `Manche #${round.round_number} terminée`
          : round ? `Manche serveur #${round.round_number} en préparation` : "En attente de la première manche";
  const modeSummary = displayMode === "one-ahead"
    ? "Aperçu exact d'une manche avant son lancement"
    : round?.status === "crashed"
      ? "Prévision rapide de la prochaine cote pendant la pause serveur"
      : "Manche affichée en direct; prochaine prévision pendant la pause";

  return (
    <main className="aviator-screen">
      <header className="aviator-header">
        <div className="brand-plane"><img src="/avion.png" alt="" /></div>
        <span className="aviator-brand">Aviator</span>
        <span className="server-live"><i className={`connection-dot ${connection}`} />{connection === "connected" ? "LIVE" : connection === "connecting" ? "…" : "OFFLINE"}</span>
        <button type="button" className="hamburger-button" aria-label="Voir les informations serveur" onClick={() => setMenuOpen(true)}>
          <span /><span /><span />
        </button>
      </header>

      <div className="history-strip" aria-label="Historique des manches serveur">
        {history.length ? history.map((item) => (
          <span className={item.multiplier < 2 ? "history-low" : "history-high"} key={item.round_number}>
            {item.multiplier.toFixed(2)}x
          </span>
        )) : <span className="history-empty">Résultats des manches serveur</span>}
      </div>

      <section className="game-stage" aria-label="Résultats partagés du serveur">
        <FlightBoard round={round} mode={displayMode} phase={phase} frame={frame} />
        <div className="stage-status">
          <span className={`status-pip ${connection}`} />
          <span>{serverStatus}</span>
          <span className="stage-separator">·</span>
          <span>{modeSummary}</span>
        </div>
      </section>

      {menuOpen ? (
        <div className="drawer-layer" onClick={() => setMenuOpen(false)}>
          <aside className="settings-drawer readonly-drawer" role="dialog" aria-modal="true" aria-labelledby="drawer-title" onClick={(event) => event.stopPropagation()}>
            <div className="drawer-heading">
              <div><span className="drawer-kicker">RÉSULTATS PARTAGÉS</span><h2 id="drawer-title">Suivi serveur</h2></div>
              <button type="button" className="drawer-close" aria-label="Fermer" onClick={() => setMenuOpen(false)}>×</button>
            </div>
            <div className="readonly-status"><i className={`connection-dot ${connection}`} /><span>{serverStatus}</span></div>

            <section className="display-mode-section" aria-label="Mode d'affichage du prédicteur">
              <p className="display-mode-title">MODE D'AFFICHAGE</p>
              <button type="button" className={`display-mode-option ${displayMode === "synchronized" ? "selected" : ""}`} aria-pressed={displayMode === "synchronized"} onClick={() => setDisplayMode("synchronized")}>
                <span><strong>Synchronisé au serveur</strong><small>L'avion prévoit rapidement la prochaine cote pendant la pause, avant son départ.</small></span>
                <i />
              </button>
              <button type="button" className={`display-mode-option ${displayMode === "one-ahead" ? "selected" : ""}`} aria-pressed={displayMode === "one-ahead"} onClick={() => setDisplayMode("one-ahead")}>
                <span><strong>Une manche en avance</strong><small>L'avion simule la cote réservée à la prochaine manche.</small></span>
                <i />
              </button>
              <p className="display-mode-note">Ce choix est enregistré sur cet appareil. Il ne change aucun résultat du serveur.</p>
            </section>

            <p className="drawer-note">Les manches et leurs cotes viennent du serveur. Aucun résultat ne peut être modifié depuis cette page.</p>
            <div className="server-history-list">
              {history.map((item) => (
                <div className="server-history-row" key={item.round_number}>
                  <span>Manche #{item.round_number}</span>
                  <strong className={item.multiplier < 2 ? "history-low" : "history-high"}>{moneyQuote(item.multiplier)}</strong>
                </div>
              ))}
              {!history.length ? <span className="shared-empty">Aucune manche terminée.</span> : null}
            </div>
          </aside>
        </div>
      ) : null}
    </main>
  );
}
