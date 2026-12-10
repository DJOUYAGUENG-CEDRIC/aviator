"use client";

import { useEffect, useRef, useState } from "react";
import { getPredictorSupabase } from "../lib/supabase";

type ConnectionState = "connecting" | "connected" | "error";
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

const FLIGHT_RATE = 0.082;
const EXIT_MS = 520;
const WIDTH = 720;
const HEIGHT = 405;
const TRACK_MAX = 24.42;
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
    const a = (end - before) / (t1 - tp);
    const b = (after - start) / (tn - t0);
    const u2 = u * u, u3 = u2 * u;
    return (2 * u3 - 3 * u2 + 1) * start + (u3 - 2 * u2 + u) * a * (t1 - t0)
      + (-2 * u3 + 3 * u2) * end + (u3 - u2) * b * (t1 - t0);
  };
  return { x: interpolate(xp, x0, x1, xn) * WIDTH, y: interpolate(yp, y0, y1, yn) * HEIGHT };
}

const SAMPLES = Array.from({ length: 121 }, (_, i) => positionFor(Math.exp(Math.log(TRACK_MAX) * i / 120)));
const DISTANCES = SAMPLES.map((point, i) => i === 0 ? 0 : SAMPLES.slice(1, i + 1).reduce((sum, item, j) => {
  const previous = SAMPLES[j];
  return sum + Math.hypot(item.x - previous.x, item.y - previous.y);
}, 0));
const TOTAL_DISTANCE = DISTANCES.at(-1) || 1;
const TRAIL_D = `M 0 ${HEIGHT} ${SAMPLES.map((p) => `L ${p.x.toFixed(2)} ${p.y.toFixed(2)}`).join(" ")}`;

function pathProgress(multiplier: number) {
  if (multiplier <= 1) return 0;
  const t = Math.max(0, Math.min(1, Math.log(Math.min(multiplier, TRACK_MAX)) / Math.log(TRACK_MAX)));
  const sample = t * (SAMPLES.length - 1);
  const index = Math.min(SAMPLES.length - 2, Math.floor(sample));
  const fraction = sample - index;
  const distance = DISTANCES[index] + (DISTANCES[index + 1] - DISTANCES[index]) * fraction;
  return distance / TOTAL_DISTANCE;
}

function areaPath(reveal: number) {
  if (reveal <= 0) return "";
  const distance = Math.min(1, reveal) * TOTAL_DISTANCE;
  let index = 0;
  while (index < DISTANCES.length - 2 && DISTANCES[index + 1] < distance) index += 1;
  const span = DISTANCES[index + 1] - DISTANCES[index];
  const f = span > 0 ? (distance - DISTANCES[index]) / span : 0;
  const a = SAMPLES[index], b = SAMPLES[index + 1];
  const end = { x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f };
  const points = SAMPLES.slice(0, index + 1).map((p) => `L ${p.x.toFixed(2)} ${p.y.toFixed(2)}`);
  points.push(`L ${end.x.toFixed(2)} ${end.y.toFixed(2)}`);
  return `M 0 ${HEIGHT} ${points.join(" ")} L ${end.x.toFixed(2)} ${HEIGHT} Z`;
}

function multiplierAt(startedAt: string | null) {
  if (!startedAt) return 1;
  const elapsed = Math.max(0, Date.now() - new Date(startedAt).getTime()) / 1000;
  return Math.min(100, Math.exp(FLIGHT_RATE * elapsed));
}

function moneyQuote(value: number) {
  return `${value.toFixed(2).replace(".", ",")}x`;
}

function FlightBoard({ round, phase, frame, forecastRound, forecastValue }: {
  round: RoundState | null;
  phase: Phase;
  frame: FlightView;
  forecastRound: number | null;
  forecastValue: number | null;
}) {
  const point = positionFor(frame.multiplier);
  const progress = phase === "waiting" ? 0 : pathProgress(frame.multiplier);
  const dashOffset = 1000 * (1 - progress);
  const planeStyle = {
    left: `${point.x / WIDTH * 100 + .7 + frame.exitProgress * 115}%`,
    top: `${point.y / HEIGHT * 100}%`,
    opacity: phase === "exiting" ? 1 - frame.exitProgress : 1,
  } as const;

  return (
    <div className="aviator-board">
      <div className="board-rays" />
      <div className="board-vignette" />
      <svg className="flight-graph" viewBox={`0 0 ${WIDTH} ${HEIGHT}`} preserveAspectRatio="none" aria-hidden="true">
        <defs><linearGradient id="flight-fill" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stopColor="#ff1749" stopOpacity=".32" /><stop offset="1" stopColor="#ff1749" stopOpacity="0" /></linearGradient></defs>
        <path className="flight-area" d={areaPath(progress)} fill="url(#flight-fill)" />
        <path className="flight-glow" d={TRAIL_D} pathLength="1000" strokeDasharray="1000" strokeDashoffset={dashOffset} />
        <path className="flight-line" d={TRAIL_D} pathLength="1000" strokeDasharray="1000" strokeDashoffset={dashOffset} />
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
        {forecastRound ? `PRÉVISION · MANCHE #${forecastRound}` : round ? `SERVEUR · MANCHE #${round.round_number}` : "SERVEUR · EN ATTENTE"}
      </div>
      <div className="flight-readout" aria-live="polite">
        <span className="flight-label">
          {phase === "revealed" ? "COTE PRÉDITE" : phase === "flying" || phase === "exiting" ? "PRÉVISION EN COURS" : round?.status === "flying" ? "MANCHE SERVEUR EN COURS" : "PROCHAINE PRÉVISION"}
        </span>
        <strong className={phase === "revealed" ? "revealed-quote" : ""}>
          {phase === "revealed" && forecastValue !== null
            ? moneyQuote(forecastValue)
            : phase === "flying" || phase === "exiting"
              ? moneyQuote(frame.multiplier)
              : round?.status === "flying"
                ? moneyQuote(multiplierAt(round.started_at))
                : "—,—x"}
        </strong>
        {phase === "revealed" && forecastValue !== null ? <span className="predicted-caption">Cote prédite : {moneyQuote(forecastValue)}</span> : null}
      </div>
      <div className="board-footer">
        <span className={`flight-status-dot ${phase}`} />
        <span>{phase === "flying" || phase === "exiting" ? "MANCHE PRÉDICTIVE EN COURS" : phase === "revealed" ? "RÉSULTAT DU SERVEUR · EN ATTENTE DU TOUR SUIVANT" : "LE PRÉDICTEUR SUIT LE SERVEUR"}</span>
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
  const [forecastRound, setForecastRound] = useState<number | null>(null);
  const [forecastValue, setForecastValue] = useState<number | null>(null);
  const [menuOpen, setMenuOpen] = useState(false);
  const lastForecastNumber = useRef<number | null>(null);
  const animationFrame = useRef<number | null>(null);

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
      const next: RoundState = {
        round_id: Number(data.round_id),
        round_number: Number(data.round_number),
        status: data.status as RoundState["status"],
        scheduled_start_at: data.scheduled_start_at ? String(data.scheduled_start_at) : null,
        started_at: data.started_at ? String(data.started_at) : null,
        finished_at: data.finished_at ? String(data.finished_at) : null,
        crash_multiplier: data.crash_multiplier === null ? null : Number(data.crash_multiplier),
        next_round_number: data.next_round_number === null ? null : Number(data.next_round_number),
        next_round_multiplier: data.next_round_multiplier === null ? null : Number(data.next_round_multiplier),
      };
      setRound(next);

      const { data: historyData, error: historyError } = await supabase
        .from("game_round_states")
        .select("round_number,crash_multiplier")
        .eq("status", "crashed")
        .order("round_number", { ascending: false })
        .limit(8);
      if (!historyError && !disposed && historyData) {
        setHistory(historyData.map((row) => ({ round_number: Number(row.round_number), multiplier: Number(row.crash_multiplier) })));
      }

      const previewNumber = next.next_round_number;
      const previewMultiplier = next.next_round_multiplier;
      if (previewNumber === null || previewMultiplier === null) {
        setForecastRound(null);
        setForecastValue(null);
        setPhase("waiting");
        lastForecastNumber.current = null;
        if (animationFrame.current !== null) window.cancelAnimationFrame(animationFrame.current);
        animationFrame.current = null;
        return;
      }
      setForecastRound(previewNumber);
      setForecastValue(previewMultiplier);
      if (lastForecastNumber.current === previewNumber) return;

      if (animationFrame.current !== null) window.cancelAnimationFrame(animationFrame.current);
      lastForecastNumber.current = previewNumber;
      const naturalDuration = Math.max(1200, Math.log(Math.max(1.01, previewMultiplier)) / FLIGHT_RATE * 1000);
      // Finish the preview flight within the server's five-second inter-round pause.
      const duration = Math.min(naturalDuration, 4000);
      setFrame({ multiplier: 1, exitProgress: 0 });
      setPhase("flying");

      const started = performance.now();
      const step = (timestamp: number) => {
        if (disposed) return;
        const elapsed = Math.max(0, timestamp - started);
        const t = Math.min(1, elapsed / duration);
        const value = Math.min(previewMultiplier, Math.exp(Math.log(Math.max(1.01, previewMultiplier)) * t));
        setFrame({ multiplier: Math.max(1, value), exitProgress: 0 });
        if (t < 1) {
          animationFrame.current = window.requestAnimationFrame(step);
        } else {
          setFrame({ multiplier: previewMultiplier, exitProgress: 0 });
          setPhase("exiting");
          const exitStarted = performance.now();
          const exit = (exitTimestamp: number) => {
            if (disposed) return;
            const exitT = Math.min(1, (exitTimestamp - exitStarted) / EXIT_MS);
            setFrame({ multiplier: previewMultiplier, exitProgress: exitT });
            if (exitT < 1) animationFrame.current = window.requestAnimationFrame(exit);
            else {
              animationFrame.current = null;
              setPhase("revealed");
            }
          };
          animationFrame.current = window.requestAnimationFrame(exit);
        }
      };
      animationFrame.current = window.requestAnimationFrame(step);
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

  const serverStatus = connection === "connecting" ? "Connexion au serveur…"
    : connection === "error" ? connectionError || "Serveur indisponible"
      : round?.status === "flying" ? `Manche serveur #${round.round_number} en cours`
        : round?.status === "crashed" ? `Manche #${round.round_number} terminée`
          : round ? `Manche serveur #${round.round_number} en préparation` : "En attente de la première manche";
  const countdownText = connection === "connected"
    ? "Prévision serveur · une manche à l’avance"
    : "Connexion aux résultats partagés";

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

      <section className="game-stage" aria-label="Prédiction partagée du serveur">
        <FlightBoard
          round={round}
          phase={phase}
          frame={{ ...frame, multiplier: phase === "flying" || phase === "exiting" ? frame.multiplier : phase === "revealed" && forecastValue !== null ? forecastValue : round?.status === "flying" ? multiplierAt(round.started_at) : 1 }}
          forecastRound={forecastRound}
          forecastValue={forecastValue}
        />
        <div className="stage-status">
          <span className={`status-pip ${connection}`} />
          <span>{serverStatus}</span>
          <span className="stage-separator">·</span>
          <span>{countdownText}</span>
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
            <p className="drawer-note">Les manches, les prévisions et les résultats proviennent du serveur. Cette page est en lecture seule.</p>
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
