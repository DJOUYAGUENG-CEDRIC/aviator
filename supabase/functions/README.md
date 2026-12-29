# Administration des comptes

`admin-accounts/index.ts` est le point d’entrée serveur utilisé par le panneau
administrateur Android. Déploie-le comme Edge Function nommée
`admin-accounts`.

Pour le déployer depuis le tableau de bord Supabase :

1. Ouvre le projet, puis **Edge Functions**.
2. Choisis **Deploy a new function** → **Via Editor**.
3. Nomme la fonction `admin-accounts` et remplace le modèle par le contenu de
   `admin-accounts/index.ts`.
4. Dans **Settings**, désactive **Verify JWT with legacy secret**, puis clique
   sur **Save changes**.

La fonction utilise la clé serveur fournie dans l’environnement Supabase. Ne
place jamais de clé `service_role` ou de clé secrète dans le `.env` Android.
L'application transmet la session de l'utilisateur connecté. Le contrôle
gateway « legacy secret » est désactivé parce qu'il ne prend en charge que les
anciens JWT. La fonction valide elle-même le jeton auprès de Supabase Auth puis
vérifie que l'appelant est un administrateur actif avant d'appliquer une
modification. Ne retire pas cette validation du code.

Les migrations qui créent `profiles`, `is_active_account()` et
`access_expires_at` doivent avoir été appliquées avant le déploiement. Pour la
limite d’appareils, applique aussi
`supabase/migrations/20261229000300_account_device_limits.sql` avant de
redéployer la fonction mise à jour.
