"use client";

import { useEffect, useRef, useState } from "react";
import { getPredictorSupabase } from "../lib/supabase";

type ConnectionState = "connecting" | "connected" | "error";
type DisplayMode = "synchronized" | "one-ahead" | "control";
type BaseDisplayMode = Exclude<DisplayMode, "control">;
type ControlSchedule = {
  schedule_type: "duration" | "period";
  starts_at: string;
  start_round_number: number | null;
  multipliers: number[];
  duration_hours: number;
  duration_ends_at: string;
};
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

function getBrowserDeviceId() {
  const key = "aviator-account-device-id-v1";
  const existing = window.localStorage.getItem(key);
  if (existing && /^[a-zA-Z0-9_-]{20,80}$/.test(existing)) return existing;
  const generated = Array.from(crypto.getRandomValues(new Uint8Array(16)))
    .map((value) => value.toString(16).padStart(2, "0")).join("");
  window.localStorage.setItem(key, generated);
  return generated;
}

function toLocalDateTimeInput(value: string) {
  const date = new Date(value);
  return new Date(date.getTime() - date.getTimezoneOffset() * 60_000).toISOString().slice(0, 16);
}

function FlightBoard({ round, mode, phase, frame, controlRoundNumber, controlMultiplier }: {
  round: RoundState | null;
  mode: DisplayMode;
  phase: Phase;
  frame: FlightView;
  controlRoundNumber: number | null;
  controlMultiplier: number | null;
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
  const isPrediction = mode === "one-ahead" || mode === "control" || isSynchronizedPreview;
  const shownRound = isPrediction
    ? mode === "control" ? controlRoundNumber : previewAvailable ? round?.next_round_number : null
    : round?.round_number ?? null;
  const isPredictionResult = isPrediction && round?.status === "crashed" && previewAvailable;
  const serverCrashed = mode === "synchronized" && round?.status === "crashed";
  const shownMultiplier = isPrediction
    ? mode === "control" ? isPredictionResult ? controlMultiplier : frame.multiplier
      : previewAvailable ? isPredictionResult ? round?.next_round_multiplier ?? null : frame.multiplier : null
    : serverCrashed ? round?.crash_multiplier ?? null : frame.multiplier;
  const label = isPrediction
    ? mode === "control" ? isPredictionResult ? "COTE PROGRAMMÉE" : "MODE CONTROL · APERÇU PERSONNEL"
      : isPredictionResult ? "COTE PRÉDITE" : phase === "flying" || phase === "exiting" ? "PRÉVISION EN COURS" : "PROCHAINE PRÉVISION"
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
        {shownRound ? `${mode === "one-ahead" || mode === "control" ? "PRÉVISION" : "SERVEUR"} · MANCHE #${shownRound}` : "SERVEUR · EN ATTENTE"}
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
        <span>{mode === "control" ? "PROGRAMMATION PERSONNELLE · SYNCHRONISÉE SUR CE COMPTE" : isPrediction ? "APERÇU DU SERVEUR · UNE MANCHE EN AVANCE" : "AFFICHAGE SYNCHRONISÉ AVEC LE SERVEUR"}</span>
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
  const [displayMode, setDisplayMode] = useState<BaseDisplayMode>("synchronized");
  const [modeReady, setModeReady] = useState(false);
  const [menuOpen, setMenuOpen] = useState(false);
  const [authUser, setAuthUser] = useState<{ id: string; email: string | null } | null>(null);
  const [deviceReady, setDeviceReady] = useState(false);
  const [loginEmail, setLoginEmail] = useState("");
  const [loginPassword, setLoginPassword] = useState("");
  const [loginBusy, setLoginBusy] = useState(false);
  const [loginMessage, setLoginMessage] = useState("");
  const [loginMessageIsError, setLoginMessageIsError] = useState(false);
  const [schedule, setSchedule] = useState<ControlSchedule | null>(null);
  const [scheduleError, setScheduleError] = useState("");
  const [scheduleMessage, setScheduleMessage] = useState("");
  const [scheduleBusy, setScheduleBusy] = useState(false);
  const [plannedRoundsInput, setPlannedRoundsInput] = useState("10");
  const [scheduleType, setScheduleType] = useState<"duration" | "period">("duration");
  const [durationHours, setDurationHours] = useState(2);
  const [periodStartsAt, setPeriodStartsAt] = useState("");
  const [periodEndsAt, setPeriodEndsAt] = useState("");
  const [multipliers, setMultipliers] = useState<string[]>(Array(10).fill("2.00"));
  const [clockNow, setClockNow] = useState(Date.now());
  const lastForecastKey = useRef<string | null>(null);
  const animationFrame = useRef<number | null>(null);
  const focusControlAfterLogin = useRef(false);
  const authUserId = useRef<string | null>(null);

  useEffect(() => {
    const savedMode = window.localStorage.getItem(DISPLAY_MODE_KEY);
    if (savedMode === "synchronized" || savedMode === "one-ahead") setDisplayMode(savedMode);
    setModeReady(true);
  }, []);

  useEffect(() => {
    if (modeReady) window.localStorage.setItem(DISPLAY_MODE_KEY, displayMode);
  }, [displayMode, modeReady]);

  useEffect(() => {
    const supabase = getPredictorSupabase();
    void supabase.auth.getSession().then(({ data }) => {
      const user = data.session?.user;
      authUserId.current = user?.id ?? null;
      setAuthUser((current) => user && current?.id === user.id
        ? current
        : user ? { id: user.id, email: user.email ?? null } : null);
    });
    const { data: listener } = supabase.auth.onAuthStateChange((_event, session) => {
      const user = session?.user;
      const currentId = user?.id ?? null;
      setAuthUser((current) => user && current?.id === user.id
        ? current
        : user ? { id: user.id, email: user.email ?? null } : null);
      if (user && authUserId.current === user.id) return;
      authUserId.current = currentId;
      setDeviceReady(false);
      setSchedule(null);
      setScheduleMessage("");
      setScheduleError("");
    });
    return () => listener.subscription.unsubscribe();
  }, []);

  useEffect(() => {
    if (!authUser) {
      setDeviceReady(false);
      return;
    }
    let disposed = false;
    void getPredictorSupabase().rpc("register_my_device", {
      p_device_id: getBrowserDeviceId(),
      p_device_label: "Prédicteur web",
    }).then(async ({ error }) => {
      if (disposed) return;
      if (error) {
        setLoginMessageIsError(true);
        setLoginMessage(error.message.includes("DEVICE_LIMIT_REACHED")
          ? "La limite d’appareils de ce compte est atteinte. Contacte l’administrateur."
          : "Impossible de valider cet appareil. Vérifie les migrations Supabase.");
        await getPredictorSupabase().auth.signOut();
        return;
      }
      setDeviceReady(true);
      setLoginMessageIsError(false);
      setLoginMessage("Compte connecté.");
    });
    return () => { disposed = true; };
  }, [authUser]);

  useEffect(() => {
    if (!authUser || !deviceReady || !focusControlAfterLogin.current) return;
    focusControlAfterLogin.current = false;
    window.requestAnimationFrame(() => {
      document.getElementById("control-program-section")?.scrollIntoView({ behavior: "smooth", block: "start" });
    });
  }, [authUser, deviceReady]);

  useEffect(() => {
    if (!authUser || !deviceReady) {
      setSchedule(null);
      return;
    }
    let disposed = false;
    const supabase = getPredictorSupabase();
    const load = async () => {
      const { data, error } = await supabase
        .from("player_control_schedules")
        .select("schedule_type,starts_at,start_round_number,multipliers,duration_hours,duration_ends_at")
        .eq("player_id", authUser.id)
        .maybeSingle();
      if (disposed) return;
      if (error) {
        setScheduleError("Impossible de charger la programmation. Vérifie que la migration du mode control est appliquée.");
        return;
      }
      setSchedule(data ? {
        schedule_type: data.schedule_type as ControlSchedule["schedule_type"],
        starts_at: String(data.starts_at),
        start_round_number: data.start_round_number === null ? null : Number(data.start_round_number),
        multipliers: (data.multipliers as number[]).map(Number),
        duration_hours: Number(data.duration_hours),
        duration_ends_at: String(data.duration_ends_at),
      } : null);
      if (data) {
        const savedMultipliers = (data.multipliers as number[]).map((value) => Number(value).toFixed(2));
        setScheduleType(data.schedule_type as ControlSchedule["schedule_type"]);
        setPlannedRoundsInput(String(savedMultipliers.length));
        setMultipliers(savedMultipliers);
        setDurationHours(Number(data.duration_hours));
        setPeriodStartsAt(toLocalDateTimeInput(String(data.starts_at)));
        setPeriodEndsAt(toLocalDateTimeInput(String(data.duration_ends_at)));
      }
      setScheduleError("");
    };
    void load();
    const channel = supabase
      .channel(`control-schedule-${authUser.id}`)
      .on("postgres_changes", {
        event: "*", schema: "public", table: "player_control_schedules",
        filter: `player_id=eq.${authUser.id}`,
      }, () => { void load(); })
      .subscribe();
    return () => {
      disposed = true;
      void supabase.removeChannel(channel);
    };
  }, [authUser, deviceReady]);

  useEffect(() => {
    if (!authUser || !deviceReady) return;
    const timer = window.setInterval(() => {
      void getPredictorSupabase().rpc("register_my_device", {
        p_device_id: getBrowserDeviceId(),
        p_device_label: "Prédicteur web",
      }).then(async ({ error }) => {
        if (!error) return;
        setLoginMessage(error.message.includes("DEVICE_LIMIT_REACHED")
          ? "La limite d’appareils de ce compte est atteinte. Contacte l’administrateur."
          : "La connexion de cet appareil ne peut plus être validée.");
        setDeviceReady(false);
        await getPredictorSupabase().auth.signOut();
      });
    }, 60_000);
    return () => window.clearInterval(timer);
  }, [authUser, deviceReady]);

  useEffect(() => {
    if (!schedule) return;
    const timer = window.setInterval(() => setClockNow(Date.now()), 30_000);
    return () => window.clearInterval(timer);
  }, [schedule]);

  const nextServerRound = round?.next_round_number ?? (round ? round.round_number + 1 : 1);
  const scheduledLastRound = schedule?.start_round_number !== null && schedule
    ? schedule.start_round_number + schedule.multipliers.length - 1 : 0;
  const currentRoundIsScheduled = schedule?.start_round_number !== null && schedule && round && round.status !== "crashed"
    && round.round_number >= schedule.start_round_number && round.round_number <= scheduledLastRound;
  const controlRoundNumber = currentRoundIsScheduled && round ? round.round_number
    : schedule?.start_round_number !== null && schedule && nextServerRound >= schedule.start_round_number && nextServerRound <= scheduledLastRound
      ? nextServerRound : null;
  const controlIndex = schedule?.start_round_number !== null && schedule && controlRoundNumber !== null
    ? controlRoundNumber - schedule.start_round_number : -1;
  const controlMultiplier = schedule && controlIndex >= 0 ? schedule.multipliers[controlIndex] ?? null : null;
  const effectiveMode: DisplayMode = controlMultiplier === null ? displayMode : "control";
  const remainingControlRounds = schedule?.start_round_number === null ? schedule.multipliers.length
    : schedule ? controlRoundNumber !== null
    ? Math.max(0, schedule.multipliers.length - Math.max(0, controlIndex))
    : Math.max(0, schedule.multipliers.length - Math.max(0, nextServerRound - schedule.start_round_number)) : 0;
  const plannedDurationExpired = Boolean(schedule && clockNow >= new Date(schedule.duration_ends_at).getTime());

  const scheduleCompleted = Boolean(schedule && round && (
    schedule.start_round_number !== null && (round.round_number > scheduledLastRound
      || (round.round_number === scheduledLastRound && round.status === "crashed")
    )
  ));

  useEffect(() => {
    if (!authUser || !schedule || schedule.start_round_number !== null
      || clockNow < new Date(schedule.starts_at).getTime()) return;
    void getPredictorSupabase().rpc("activate_my_control_schedule").then(({ data, error }) => {
      if (error || !data) return;
      const activated = data as unknown as ControlSchedule;
      if (activated.start_round_number !== null) {
        setSchedule({
          ...schedule,
          start_round_number: Number(activated.start_round_number),
        });
      }
    });
  }, [authUser, clockNow, schedule]);

  useEffect(() => {
    if (!authUser || !schedule || !scheduleCompleted) return;
    let cancelled = false;
    void getPredictorSupabase().rpc("delete_my_control_schedule").then(({ error }) => {
      if (!cancelled && !error) {
        setSchedule(null);
        setScheduleMessage("Programmation terminée. Retour au mode normal.");
      }
    });
    return () => { cancelled = true; };
  }, [authUser, schedule, scheduleCompleted]);

  const handleLogin = async () => {
    setLoginBusy(true);
    setLoginMessage("");
    setLoginMessageIsError(false);
    const { data, error } = await getPredictorSupabase().auth.signInWithPassword({
      email: loginEmail.trim(), password: loginPassword,
    });
    setLoginBusy(false);
    if (error || !data.user) {
      setLoginMessageIsError(true);
      setLoginMessage("Connexion refusée. Vérifie l’adresse e-mail et le mot de passe.");
      return;
    }
    authUserId.current = data.user.id;
    setAuthUser((current) => current?.id === data.user!.id
      ? current
      : { id: data.user!.id, email: data.user!.email ?? null });
    setLoginMessage("Connexion établie. Validation de l’appareil…");
    setLoginPassword("");
  };

  const handleLogout = async () => {
    try {
      await getPredictorSupabase().rpc("unregister_my_device", {
        p_device_id: getBrowserDeviceId(),
      });
    } catch (_) {
      // Sign out still needs to complete if the device registry is unavailable.
    }
    await getPredictorSupabase().auth.signOut();
    setSchedule(null);
  };

  const handleSaveSchedule = async () => {
    setScheduleBusy(true);
    setScheduleMessage("");
    setScheduleError("");
    const plannedRounds = Number(plannedRoundsInput);
    if (!Number.isInteger(plannedRounds) || plannedRounds < 1 || plannedRounds > 100) {
      setScheduleError("Entre un nombre de manches compris entre 1 et 100.");
      setScheduleBusy(false);
      return;
    }
    const values = multipliers.slice(0, plannedRounds).map((value) => Number(value.replace(",", ".")));
    if (values.length !== plannedRounds || values.some((value) => !Number.isFinite(value) || value < 1 || value > 100)) {
      setScheduleError("Entre une cote comprise entre 1,00x et 100,00x pour chaque manche.");
      setScheduleBusy(false);
      return;
    }
    let startsAt = new Date();
    let endsAt = new Date(Date.now() + durationHours * 60 * 60_000);
    if (scheduleType === "period") {
      startsAt = new Date(periodStartsAt);
      endsAt = new Date(periodEndsAt);
      if (!periodStartsAt || !periodEndsAt || !Number.isFinite(startsAt.getTime()) || !Number.isFinite(endsAt.getTime())
        || startsAt.getTime() < Date.now() - 60_000 || endsAt <= startsAt
        || startsAt.getTime() > Date.now() + 30 * 24 * 60 * 60_000
        || endsAt.getTime() - startsAt.getTime() > 24 * 60 * 60_000) {
        setScheduleError("Choisis une période à venir, d’une durée maximale de 24 heures.");
        setScheduleBusy(false);
        return;
      }
    }
    const { data, error } = await getPredictorSupabase().rpc("save_my_control_schedule", {
      p_multipliers: values,
      p_schedule_type: scheduleType,
      p_starts_at: startsAt.toISOString(),
      p_ends_at: endsAt.toISOString(),
    });
    if (error || !data) {
      setScheduleError(error?.message ?? "Enregistrement impossible.");
      setScheduleBusy(false);
      return;
    }
    const saved = data as unknown as ControlSchedule;
    setSchedule({
      schedule_type: saved.schedule_type,
      starts_at: String(saved.starts_at),
      start_round_number: saved.start_round_number === null ? null : Number(saved.start_round_number),
      multipliers: (saved.multipliers as unknown as number[]).map(Number),
      duration_hours: Number(saved.duration_hours),
      duration_ends_at: String(saved.duration_ends_at),
    });
    setDisplayMode("synchronized");
    setScheduleMessage("Programmation enregistrée sur ce compte et ses deux téléphones.");
    setScheduleBusy(false);
  };

  const handleStopSchedule = async () => {
    setScheduleBusy(true);
    const { error } = await getPredictorSupabase().rpc("delete_my_control_schedule");
    if (error) setScheduleError(error.message);
    else {
      setSchedule(null);
      setScheduleMessage("Mode control arrêté. Retour au mode normal.");
    }
    setScheduleBusy(false);
  };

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
    const controlling = controlMultiplier !== null && controlRoundNumber !== null;
    if (displayMode !== "one-ahead" && !controlling) {
      lastForecastKey.current = null;
      return;
    }

    const previewRound = controlling ? controlRoundNumber : round?.next_round_number ?? null;
    const previewValue = controlling ? controlMultiplier : round?.next_round_multiplier ?? null;
    if (previewRound === null || previewValue === null) {
      setPhase("waiting");
      setFrame({ multiplier: 1, exitProgress: 0 });
      lastForecastKey.current = null;
      return;
    }

    const forecastKey = `${previewRound}:${previewValue}`;
    if (lastForecastKey.current === forecastKey && round?.status !== "crashed") return;
    lastForecastKey.current = forecastKey;
    if (animationFrame.current !== null) window.cancelAnimationFrame(animationFrame.current);

    const naturalDuration = Math.max(1200, Math.log(Math.max(1.01, previewValue)) / FLIGHT_RATE * 1000);
    const pauseRemaining = round?.status === "crashed" && round.finished_at
      ? new Date(round.finished_at).getTime() + 5000 - Date.now() - 150
      : null;
    if (pauseRemaining !== null && pauseRemaining <= 0) {
      setFrame({ multiplier: previewValue, exitProgress: 1 });
      setPhase("revealed");
      return;
    }
    const exitDuration = pauseRemaining === null ? EXIT_MS : Math.min(EXIT_MS, pauseRemaining * .14);
    const duration = pauseRemaining === null
      ? Math.min(naturalDuration, 4000)
      : Math.min(naturalDuration, Math.max(1, pauseRemaining - exitDuration));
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
        const exitProgress = Math.min(1, (exitTimestamp - exitStarted) / exitDuration);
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
  }, [controlMultiplier, controlRoundNumber, displayMode, round?.status, round?.finished_at, round?.next_round_number, round?.next_round_multiplier]);

  useEffect(() => {
    if (displayMode !== "synchronized" || controlMultiplier !== null) return;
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
      const remainingMs = launchAt - Date.now() - 150;
      if (remainingMs <= 0) {
        setFrame({ multiplier: targetMultiplier, exitProgress: 1 });
        setPhase("revealed");
        return;
      }
      const naturalDuration = Math.max(900, Math.log(Math.max(1.01, targetMultiplier)) / FLIGHT_RATE * 1000);
      const exitDuration = Math.min(EXIT_MS, remainingMs * .14);
      // Reserve time for the exit and finish the forecast before the server's
      // five-second pause ends. Late visitors get a proportionally faster flight.
      const flightDuration = Math.min(naturalDuration, Math.max(1, remainingMs - exitDuration));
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
  }, [controlMultiplier, displayMode, round?.round_id, round?.status, round?.started_at, round?.finished_at, round?.crash_multiplier, round?.next_round_number, round?.next_round_multiplier]);

  const serverStatus = connection === "connecting" ? "Connexion au serveur…"
    : connection === "error" ? connectionError || "Serveur indisponible"
      : round?.status === "flying" ? `Manche serveur #${round.round_number} en cours`
        : round?.status === "crashed" ? `Manche #${round.round_number} terminée`
          : round ? `Manche serveur #${round.round_number} en préparation` : "En attente de la première manche";
  const modeSummary = effectiveMode === "control"
    ? plannedDurationExpired
      ? `Durée prévue terminée · ${remainingControlRounds} manche${remainingControlRounds > 1 ? "s" : ""} restante${remainingControlRounds > 1 ? "s" : ""}`
      : `${remainingControlRounds} manche${remainingControlRounds > 1 ? "s" : ""} programmée${remainingControlRounds > 1 ? "s" : ""} restante${remainingControlRounds > 1 ? "s" : ""}`
    : effectiveMode === "one-ahead"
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
        <button type="button" className="hamburger-button" aria-label="Ouvrir le menu des modes" title="Modes et programmation" onClick={() => setMenuOpen(true)}>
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
        <FlightBoard round={round} mode={effectiveMode} phase={phase} frame={frame} controlRoundNumber={controlRoundNumber} controlMultiplier={controlMultiplier} />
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

            <section className="display-mode-section" aria-label="Choisir le mode du prédicteur">
              <p className="display-mode-title">CHOISIR UN MODE</p>
              <button type="button" className={`display-mode-option ${displayMode === "synchronized" && !schedule ? "selected" : ""}`} aria-pressed={displayMode === "synchronized" && !schedule} onClick={() => {
                setDisplayMode("synchronized");
                if (schedule) void handleStopSchedule();
              }}>
                <span><strong>Mode normal</strong><small>Suit l’affichage synchronisé avec le serveur.</small></span>
                <i />
              </button>
              <button type="button" className={`display-mode-option ${displayMode === "one-ahead" && !schedule ? "selected" : ""}`} aria-pressed={displayMode === "one-ahead" && !schedule} onClick={() => {
                setDisplayMode("one-ahead");
                if (schedule) void handleStopSchedule();
              }}>
                <span><strong>Une manche en avance</strong><small>Affiche la prévision serveur une manche avant.</small></span>
                <i />
              </button>
              <button type="button" className={`display-mode-option ${schedule ? "selected" : ""}`} aria-pressed={Boolean(schedule)} onClick={() => {
                if (authUser) {
                  document.getElementById("control-program-section")?.scrollIntoView({ behavior: "smooth", block: "start" });
                } else {
                  focusControlAfterLogin.current = true;
                  document.getElementById("control-account-section")?.scrollIntoView({ behavior: "smooth", block: "start" });
                }
              }}>
                <span><strong>Mode control</strong><small>{schedule ? "Programmation du compte active." : "Connecte-toi puis programme tes manches."}</small></span>
                <i />
              </button>
              <p className="display-mode-note">Le mode control est synchronisé sur les appareils de ce compte.</p>
            </section>

            <section id="control-account-section" className="control-account-section">
              <p className="display-mode-title">COMPTE</p>
              {authUser ? (
                <div className="control-account-row">
                  <span>{authUser.email ?? "Compte connecté"}</span>
                  <button type="button" className="small-action-button" onClick={() => void handleLogout()}>Déconnexion</button>
                </div>
              ) : (
                <div className="control-login-form">
                  <label className="field"><span>Adresse e-mail</span><input type="email" autoComplete="username" value={loginEmail} onChange={(event) => setLoginEmail(event.target.value)} /></label>
                  <label className="field"><span>Mot de passe</span><input type="password" autoComplete="current-password" value={loginPassword} onChange={(event) => setLoginPassword(event.target.value)} /></label>
                  <button type="button" className="save-button" disabled={loginBusy || !loginEmail || !loginPassword} onClick={() => void handleLogin()}>
                    {loginBusy ? "Connexion…" : "Se connecter pour synchroniser"}
                  </button>
                  {loginMessage ? <p className={`drawer-message ${loginMessageIsError ? "error" : "success"}`}>{loginMessage}</p> : null}
                  <p className="display-mode-note">Connecte ici le même compte que sur l’autre téléphone.</p>
                </div>
              )}
            </section>

            {authUser && deviceReady ? (
              <section id="control-program-section" className="control-program-section">
                <p className="display-mode-title">MODE CONTROL</p>
                <p className="control-help">Programme les cotes des prochaines manches. La durée indique la période prévue; si elle se termine avant les manches, la programmation continue jusqu’à la dernière cote.</p>
                {schedule ? (
                  <div className="control-active-card">
                    <strong>{schedule.start_round_number === null ? "Programmation en attente" : `${remainingControlRounds} manche${remainingControlRounds === 1 ? "" : "s"} restante${remainingControlRounds === 1 ? "" : "s"}`}</strong>
                    <span>{schedule.start_round_number === null
                      ? `Début prévu : ${new Date(schedule.starts_at).toLocaleString("fr-FR")}`
                      : `Début : manche #${schedule.start_round_number}`} · fin prévue : {new Date(schedule.duration_ends_at).toLocaleString("fr-FR")}</span>
                    {plannedDurationExpired ? <span>La durée est écoulée; la séquence ira jusqu’à la dernière manche programmée.</span> : null}
                  </div>
                ) : null}
                <label className="field">
                  <span>Nombre de manches <small>1 à 100</small></span>
                  <input type="number" min={1} max={100} step={1} inputMode="numeric" value={plannedRoundsInput} onChange={(event) => {
                    const raw = event.target.value;
                    setPlannedRoundsInput(raw);
                    const count = Number(raw);
                    if (raw !== "" && Number.isInteger(count) && count >= 1 && count <= 100) {
                      setMultipliers((previous) => Array.from({ length: count }, (_, index) => previous[index] ?? "2.00"));
                    }
                  }} onBlur={() => {
                    const count = Math.max(1, Math.min(100, Number(plannedRoundsInput) || 1));
                    setPlannedRoundsInput(String(count));
                    setMultipliers((previous) => Array.from({ length: count }, (_, index) => previous[index] ?? "2.00"));
                  }} />
                </label>
                <div className="mode-switch control-period-switch" aria-label="Type de période">
                  <button type="button" className={scheduleType === "duration" ? "selected" : ""} onClick={() => setScheduleType("duration")}>Durée</button>
                  <button type="button" className={scheduleType === "period" ? "selected" : ""} onClick={() => setScheduleType("period")}>De… à…</button>
                </div>
                {scheduleType === "duration" ? (
                  <label className="field">
                    <span>Durée prévue à partir de maintenant <small>1 à 24 heures</small></span>
                    <input type="number" min={1} max={24} value={durationHours} onChange={(event) => setDurationHours(Math.max(1, Math.min(24, Number(event.target.value) || 1)))} />
                  </label>
                ) : (
                  <div className="control-period-fields">
                    <label className="field"><span>Début de la période</span><input type="datetime-local" value={periodStartsAt} onChange={(event) => setPeriodStartsAt(event.target.value)} /></label>
                    <label className="field"><span>Fin prévue</span><input type="datetime-local" value={periodEndsAt} onChange={(event) => setPeriodEndsAt(event.target.value)} /></label>
                    <p className="display-mode-note">La séquence démarre à la première manche après l’heure de début.</p>
                  </div>
                )}
                <div className="control-table-wrap">
                  <table className="control-table">
                    <caption>Valeur de cote pour chaque manche programmée</caption>
                    <thead>
                      <tr><th scope="col">Manche</th><th scope="col">Cote prévue</th></tr>
                    </thead>
                    <tbody>
                      {multipliers.slice(0, Number(plannedRoundsInput) || 0).map((value, index) => (
                        <tr key={index}>
                          <th scope="row">#{index + 1}</th>
                          <td>
                            <label className="control-table-value">
                              <input
                                type="number"
                                min={1}
                                max={100}
                                step="0.01"
                                aria-label={`Cote prévue pour la manche ${index + 1}`}
                                value={value}
                                onChange={(event) => setMultipliers((previous) => previous.map((item, itemIndex) => itemIndex === index ? event.target.value : item))}
                              />
                              <span>x</span>
                            </label>
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
                <button type="button" className="save-button" disabled={scheduleBusy || !authUser || !deviceReady} onClick={() => void handleSaveSchedule()}>
                  {scheduleBusy ? "Enregistrement…" : schedule ? "Enregistrer la programmation" : "Activer le mode control"}
                </button>
                {schedule ? <button type="button" className="small-action-button stop-control-button" disabled={scheduleBusy} onClick={() => void handleStopSchedule()}>Arrêter et revenir au mode normal</button> : null}
                {scheduleError ? <p className="drawer-message error">{scheduleError}</p> : null}
                {scheduleMessage ? <p className="drawer-message success">{scheduleMessage}</p> : null}
              </section>
            ) : null}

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
