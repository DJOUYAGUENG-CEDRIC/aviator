# Predicteur

Standalone Next.js planner for manually entering a sequence of multipliers and assigning them to a duration or time window.

## Local development

```powershell
npm install
npm run dev
```

Open `http://localhost:3000`.

## Vercel

The project uses the Next.js App Router and exports a static site to `out/`. Import the `predicteur` directory as its own Vercel project, or run the Vercel CLI from this directory after signing in and linking the Vercel project.

```powershell
npm run build
npx vercel login
npx vercel --prod
```

The schedule is saved in the current browser's `localStorage`. There is no login, database, or connection to the mobile game, so a schedule is private to the browser and device where it was created.
