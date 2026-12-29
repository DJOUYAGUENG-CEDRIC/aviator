import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function requiredEnv(name: string): string {
  const value = Deno.env.get(name);
  if (!value) throw new Error(`Missing server configuration: ${name}`);
  return value;
}

function serviceKey(): string {
  const legacyKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (legacyKey) return legacyKey;

  const secretKeys = Deno.env.get("SUPABASE_SECRET_KEYS");
  if (secretKeys) {
    const parsed: unknown = JSON.parse(secretKeys);
    if (
      typeof parsed === "object" && parsed !== null &&
      "default" in parsed && typeof parsed.default === "string"
    ) {
      return parsed.default;
    }
  }
  throw new Error("No Supabase server secret is configured");
}

function expiryFromDays(days: unknown): string | null {
  if (days === null) return null;
  if (typeof days !== "number" || !Number.isInteger(days) || days < 1 || days > 3650) {
    throw new Response(
      "La durée doit être comprise entre 1 et 3650 jours, ou vide pour un accès sans expiration.",
      { status: 400 },
    );
  }
  return new Date(Date.now() + days * 24 * 60 * 60 * 1000).toISOString();
}

async function requireActiveAdmin(
  admin: SupabaseClient,
  req: Request,
): Promise<string> {
  const authorization = req.headers.get("Authorization") ?? "";
  const token = authorization.match(/^Bearer\s+(.+)$/i)?.[1];
  if (!token) throw new Response("Connexion requise.", { status: 401 });

  const { data, error } = await admin.auth.getUser(token);
  if (error || !data.user) {
    throw new Response("Session invalide. Reconnecte-toi.", { status: 401 });
  }

  const { data: profile, error: profileError } = await admin
    .from("profiles")
    .select("role,status,access_expires_at")
    .eq("id", data.user.id)
    .maybeSingle();

  if (profileError) throw new Error("Impossible de vérifier le profil administrateur.");
  const expiry = profile?.access_expires_at
    ? new Date(profile.access_expires_at).getTime()
    : null;
  if (
    !profile || profile.role !== "admin" || profile.status !== "active" ||
    (expiry !== null && (!Number.isFinite(expiry) || expiry <= Date.now()))
  ) {
    throw new Response("Cette opération est réservée à un administrateur actif.", {
      status: 403,
    });
  }
  return data.user.id;
}

async function requirePlayer(
  admin: SupabaseClient,
  playerId: unknown,
  adminId: string,
): Promise<string> {
  if (typeof playerId !== "string" || playerId.length < 20 || playerId === adminId) {
    throw new Response("Compte joueur invalide.", { status: 400 });
  }
  const { data, error } = await admin
    .from("profiles")
    .select("id,role")
    .eq("id", playerId)
    .maybeSingle();
  if (error || !data) throw new Response("Compte introuvable.", { status: 404 });
  if (data.role !== "player") {
    throw new Response("Les opérations de compte ne peuvent cibler qu’un joueur.", {
      status: 400,
    });
  }
  return data.id;
}

function deviceLimitFrom(value: unknown): number {
  if (typeof value !== "number" || !Number.isInteger(value) || value < 1 || value > 10) {
    throw new Response("Le nombre d’appareils doit être compris entre 1 et 10.", {
      status: 400,
    });
  }
  return value;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Méthode non autorisée." }, 405);

  try {
    const url = requiredEnv("SUPABASE_URL");
    const admin = createClient(url, serviceKey(), {
      auth: { autoRefreshToken: false, persistSession: false },
    });
    const adminId = await requireActiveAdmin(admin, req);
    let body: Record<string, unknown>;
    try {
      body = await req.json();
    } catch (_) {
      return json({ error: "Requête JSON invalide." }, 400);
    }
    if (!body || typeof body !== "object" || Array.isArray(body)) {
      return json({ error: "Requête invalide." }, 400);
    }

    switch (body.action) {
      case "create_player": {
        const email = typeof body.email === "string" ? body.email.trim() : "";
        const password = typeof body.password === "string" ? body.password : "";
        const username = typeof body.username === "string" ? body.username.trim() : "";
        const displayName = typeof body.display_name === "string"
          ? body.display_name.trim()
          : "";
        let maxDevices: number;
        try {
          maxDevices = deviceLimitFrom(body.max_devices ?? 2);
        } catch (error) {
          if (error instanceof Response) return json({ error: await error.text() }, error.status);
          throw error;
        }
        if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
          return json({ error: "Adresse e-mail invalide." }, 400);
        }
        if (password.length < 8 || password.length > 128) {
          return json({ error: "Le mot de passe doit contenir au moins 8 caractères." }, 400);
        }
        if (!/^[\p{L}\p{N}_.-]{3,32}$/u.test(username)) {
          return json({ error: "Le nom d’utilisateur doit contenir 3 à 32 lettres, chiffres, points, tirets ou soulignements." }, 400);
        }
        if (displayName.length < 1 || displayName.length > 50) {
          return json({ error: "Le nom affiché doit contenir entre 1 et 50 caractères." }, 400);
        }

        const accessExpiresAt = expiryFromDays(body.access_days);
        const { data: created, error: createError } = await admin.auth.admin.createUser({
          email,
          password,
          email_confirm: true,
          user_metadata: { username, display_name: displayName },
        });
        if (createError || !created.user) {
          return json({ error: createError?.message ?? "Création du compte impossible." }, 400);
        }

        const { error: profileError } = await admin.from("profiles").upsert({
          id: created.user.id,
          username,
          display_name: displayName,
          role: "player",
          status: "active",
          access_expires_at: accessExpiresAt,
          max_devices: maxDevices,
        }, { onConflict: "id" });
        if (profileError) {
          await admin.auth.admin.deleteUser(created.user.id);
          return json({ error: "Compte Auth créé mais profil invalide; création annulée." }, 400);
        }
        return json({
          id: created.user.id,
          username,
          access_expires_at: accessExpiresAt,
          max_devices: maxDevices,
        }, 201);
      }

      case "set_status": {
        const playerId = await requirePlayer(admin, body.player_id, adminId);
        if (body.status !== "active" && body.status !== "suspended") {
          return json({ error: "Statut invalide." }, 400);
        }
        const { error } = await admin
          .from("profiles")
          .update({ status: body.status })
          .eq("id", playerId);
        if (error) return json({ error: "Mise à jour du statut impossible." }, 400);
        return json({ id: playerId, status: body.status });
      }

      case "set_expiry": {
        const playerId = await requirePlayer(admin, body.player_id, adminId);
        const accessExpiresAt = expiryFromDays(body.access_days);
        const { error } = await admin
          .from("profiles")
          .update({ access_expires_at: accessExpiresAt })
          .eq("id", playerId);
        if (error) return json({ error: "Mise à jour de la durée d’accès impossible." }, 400);
        return json({ id: playerId, access_expires_at: accessExpiresAt });
      }

      case "set_device_limit": {
        const playerId = await requirePlayer(admin, body.player_id, adminId);
        let maxDevices: number;
        try {
          maxDevices = deviceLimitFrom(body.max_devices);
        } catch (error) {
          if (error instanceof Response) return json({ error: await error.text() }, error.status);
          throw error;
        }
        const { error } = await admin
          .from("profiles")
          .update({ max_devices: maxDevices })
          .eq("id", playerId);
        if (error) return json({ error: "Mise à jour de la limite d’appareils impossible." }, 400);
        return json({ id: playerId, max_devices: maxDevices });
      }

      default:
        return json({ error: "Opération inconnue." }, 400);
    }
  } catch (error) {
    if (error instanceof Response) {
      return json({ error: await error.text() }, error.status);
    }
    return json({ error: "Erreur serveur pendant l’opération admin." }, 500);
  }
});
