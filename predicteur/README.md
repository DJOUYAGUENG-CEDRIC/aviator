# Predicteur Aviator

Standalone Next.js viewer for the shared Aviator rounds. It reads the server
state from Supabase. By default, it rapidly animates the reserved next-round
result during the server's five-second pause, then follows that round live. The
menu also offers the existing one-round-ahead display, which animates as soon
as the server preview is available. The account's control schedule can display
a private sequence on its signed-in phones; it does not alter shared server
results.

## Local development

```powershell
npm install
npm run dev
```

Set `NEXT_PUBLIC_SUPABASE_URL` and `NEXT_PUBLIC_SUPABASE_ANON_KEY` in
`predicteur/.env.local`. The shared round mirror is readable publicly. The
personal control schedule requires signing in with the player's existing
Supabase account; its table is protected by row-level security and stores one
active schedule per account for use on the two signed-in phones.

Open `http://localhost:3000`.

## Supabase setup

Run the migrations in order in the Supabase SQL Editor, after the earlier
account and game migrations:

1. `supabase/migrations/20261208000100_shared_round_engine.sql`
2. `supabase/migrations/20261210000100_server_owned_prediction_preview.sql`
3. `supabase/migrations/20261229000200_player_control_schedules.sql`
4. `supabase/migrations/20261229000300_account_device_limits.sql`

The second migration creates and publishes a server-owned preview for the next
round. When that round is inserted, the game engine consumes the same stored
multiplier and seed, so the displayed value matches its eventual crash result.
The current round's result remains hidden until it crashes. Player-edited
prediction policies and the old write RPC are removed.

The third migration adds the account-scoped control schedule. The interface
accepts 1 to 100 multipliers from 1.00x to 100.00x. A schedule can start
immediately for a chosen duration or use a start/end time window of up to 24
hours. When the planned end time passes, the schedule keeps running while any
programmed rounds remain. It returns to the selected normal display after the
last programmed round. Apply the migration before using the control section.

The fourth migration adds the per-account device limit (default 2). A player
must register the web browser as one of the allowed devices before using the
account-scoped control schedule.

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
