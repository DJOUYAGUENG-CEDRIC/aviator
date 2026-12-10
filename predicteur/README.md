# Predicteur Aviator

Standalone Next.js viewer for the shared Aviator rounds. It reads the server
state from Supabase. By default, it rapidly animates the reserved next-round
result during the server's five-second pause, then follows that round live. The
menu also offers the existing one-round-ahead display, which animates as soon
as the server preview is available. This preference is local to the browser and
never changes a server result. Players cannot configure or publish multipliers.

## Local development

```powershell
npm install
npm run dev
```

Set `NEXT_PUBLIC_SUPABASE_URL` and `NEXT_PUBLIC_SUPABASE_ANON_KEY` in
`predicteur/.env.local`. The page uses the public read-only policy on the
shared round mirror; no Supabase user account is created and no write access
is used.

Open `http://localhost:3000`.

## Supabase setup

Run the migrations in order in the Supabase SQL Editor, after the earlier
account and game migrations:

1. `supabase/migrations/20261208000100_shared_round_engine.sql`
2. `supabase/migrations/20261210000100_server_owned_prediction_preview.sql`

The second migration creates and publishes a server-owned preview for the next
round. When that round is inserted, the game engine consumes the same stored
multiplier and seed, so the displayed value matches its eventual crash result.
The current round's result remains hidden until it crashes. Player-edited
prediction policies and the old write RPC are removed.

**The next multiplier is intentionally visible to every visitor of this page
before the round starts.** Anyone who can see it can know the upcoming result.

## Vercel

Import the `predicteur` directory as its own Vercel project and set
`NEXT_PUBLIC_SUPABASE_URL` plus `NEXT_PUBLIC_SUPABASE_ANON_KEY` in the project
environment variables.

```powershell
npm run build
npx vercel login
npx vercel --prod
```
