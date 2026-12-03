# Aviator mobile

Maquette Flutter de l’interface Aviator, adaptée aux écrans mobiles.

## Lancer l’application

```powershell
flutter run
```

L’animation des manches et les commandes de mise fonctionnent localement pour la démonstration. Aucun serveur ni service de jeu n’est connecté.

## Migration Supabase (manches)

Le SQL de création de la table d’historique se trouve dans
`supabase/migrations/20261128000100_create_game_rounds.sql`.

Pour l’appliquer manuellement :

1. Ouvrir le projet dans Supabase, puis **SQL Editor** > **New query**.
2. Ouvrir le fichier SQL ci-dessus, copier tout son contenu et le coller dans la requête.
3. Cliquer sur **Run** et vérifier la réussite.
4. Dans **Table Editor**, vérifier que `public.game_rounds` existe.

Exécuter cette migration une seule fois sur le projet. Elle crée une table
consultable par les clients, mais bloque les insertions et mises à jour directes
depuis l’application Android via RLS. Les résultats de manches devront être
écrits par un serveur fiable ; ne jamais intégrer la clé `service_role` dans
l’application.

## Nettoyage automatique des manches

Le script de nettoyage se trouve dans
`supabase/migrations/20261128000200_cleanup_game_rounds.sql`. Dans Supabase,
ouvrir **SQL Editor** et exécuter tout le contenu une seule fois. Il active
`pg_cron`, conserve les 100 dernières manches terminées, supprime les manches
bloquées depuis plus de 2 heures et répète le nettoyage toutes les 5 minutes.

Les suppressions rendent les emplacements réutilisables par PostgreSQL via
`autovacuum`. Elles ne réduisent pas nécessairement immédiatement la taille du
disque affichée par Supabase.
