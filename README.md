# ETF Reminder — Spécifications fonctionnelles

Application Android (Flutter) personnelle dont le but est de m'aider à investir
chaque mois sur mon PEA, sur plusieurs ETF, en respectant une répartition
cible réglable, tout en tenant compte des contraintes d'achat de BoursoBank
(montant minimum par ordre, achat en actions entières).

> Statut : implémentation faite et **testée en direct sur émulateur Android**
> avec tes 2 ETF réels (ajout ETF, calcul du plan mensuel avec prix Yahoo
> Finance en direct, confirmation de transaction, camembert, écran Stats).
> `flutter analyze` et `flutter test` passent, `flutter build apk --debug`
> compile. Google Sheets n'a pas pu être testé (nécessite le setup Google
> Cloud ci-dessous, à faire par toi). Reste aussi à me donner le détail de
> tes 2 transactions déjà faites pour que je seed le Sheet au premier
> lancement.

## 1. Objectif

Tous les mois, l'appli me dit **exactement combien virer sur mon PEA** et
**sur quel(s) ETF investir combien**, pour :

- me rapprocher de ma répartition cible entre mes ETF (ex. 1/3 Europe,
  1/3 US, 1/3 Asie — pourcentages réglables dans l'appli) ;
- tout en investissant un montant total mensuel à peu près fixe (ex. ~200 €) ;
- en respectant les contraintes réelles de BoursoBank : montant minimum par
  ordre et achat en nombre entier d'actions (donc le montant réel viré peut
  légèrement dépasser la cible, ex. 203,10 € au lieu de 200 €).

Je me sers de l'appli pour connaître le montant exact à virer *avant* de
faire le virement vers mon PEA, puis je confirme dans l'appli une fois
l'ordre passé chez BoursoBank.

## 2. Concepts clés

- **ETF suivi** : nom, ticker/identifiant pour aller chercher le prix,
  catégorie (EU / US / Asie / ... — libre), pourcentage cible de répartition.
- **Répartition cible** : calculée par l'appli selon la règle « mi-chemin +
  tendance » (§3.2), plus réglée à la main. Chaque ETF est rattaché à une
  région du MSCI ACWI, dont le poids est récupéré automatiquement.
- **Capital investi** : somme des montants historiquement investis sur
  chaque ETF (= la source de vérité vient des transactions enregistrées,
  pas d'une valorisation de marché — cf. §3.4).
- **Transaction** : un versement réel effectué sur un ETF donné, à une
  date donnée, pour un montant donné (et le prix unitaire au moment de
  l'achat, pour dérider le nombre d'actions achetées).

## 3. Fonctionnalités

### 3.1 Configuration des ETF (écran de réglages)

- CRUD sur la liste des ETF suivis : ISIN (→ ticker Yahoo dérivé
  automatiquement), catégorie, % cible.
- Pour chaque ETF : **sa région MSCI ACWI** (États-Unis, Europe développée,
  émergents, ou « Autre » avec un poids saisi à la main). Le poids de chaque
  région est récupéré automatiquement (§3.2). Un ETF sans poids est exclu
  de la répartition.
- Réglage du montant mensuel cible d'investissement (ex. 200 €).
- Réglage du montant minimum par ordre BoursoBank (ex. 200 €), un seul
  réglage global pour tous les ETF.
- Réglage de la date/fréquence du rappel mensuel.

### 3.2 Répartition cible et achat du mois — règle « mi-chemin + tendance »

**Révisé une 3e fois** : la répartition n'est plus un réglage manuel, elle
suit une règle. L'ancien algorithme (recherche de la meilleure combinaison
d'ETF, sur le capital investi) a été retiré.

**Poids MSCI ACWI (automatique, à chaque ouverture).** Le site MSCI bloque les
requêtes automatiques (challenge anti-robot), donc l'appli lit le fichier
quotidien des positions du **SPDR MSCI ACWI UCITS ETF** (State Street,
réplication physique complète de l'indice, `.xlsx` public), et additionne le
poids de chaque ligne par pays : États-Unis, Europe développée (pays du MSCI
Europe), émergents (pays du MSCI EM). Les autres marchés développés (Japon,
Canada, Australie…) ne comptent dans aucune des trois, comme sur la fiche.
La règle d'origine fixe la base une fois par an ; l'appli la recalcule
plutôt à chaque ouverture (et à chaque rafraîchissement), en même temps que
les cours et les perfs 6 mois : une seule logique de mise à jour, et les
poids régionaux bougent de toute façon lentement. Si la récupération
échoue, l'appli garde les derniers poids connus (cache local, sinon la
colonne `poids_acwi_pct` du Sheet). Vérifié le 15/12/2026 : US 64,3 /
Europe 14,0 / émergents 11,1.
Ces poids ne sont pas affichés dans les réglages : on les retrouve, avec
leur date, à l'étape 1 de la fiche « Règles de calcul » (tête de renard).

**Cible de base.** Les poids MSCI ACWI (des 3 régions suivies) sont
ramenés à 100 % entre les ETF suivis, puis moyennés avec une répartition
égale (1/N, soit 33,3 % avec 3 ETF). Fin 2025 : 70,5 / 16,8 / 12,7 →
**S&P 500 52 %, Europe 25 %, émergents 23 %**.

**Tendance (chaque mois).** Performance sur 6 mois de chaque ETF (cours du
jour comparé à la dernière clôture d'il y a 6 mois, via le graphique 1 an de
Yahoo Finance) : le meilleur gagne **+10 pts** de cible, le moins bon perd
**−10 pts**, celui du milieu garde sa cible de base. Si la perf d'un ETF est
inconnue, aucune tendance n'est appliquée (cible de base telle quelle,
avertissement à l'écran).

**Quand.** La cible du mois est recalculée à chaque ouverture de l'appli (et
à chaque rafraîchissement / modification des ETF), puis réécrite dans
l'onglet `config` du Google Sheet (§5). Le plan du mois utilise toujours la
cible du moment : celle en vigueur au moment de l'investissement.

**Achat.**
1. Manque de chaque ETF = `cible du mois × (valeur du portefeuille + budget
   du mois) − valeur actuelle de la ligne`, en **valeur de marché** (actions
   détenues × cours du jour), plus en capital investi.
2. On achète **un seul ETF** : celui qui a le plus gros manque, pour environ
   le budget du mois (ex. 300 €) en actions entières (nombre d'actions le
   plus proche du budget, jamais sous le minimum d'ordre BoursoBank).
3. On ne vend jamais : seuls les achats orientent la répartition.

Comme les cibles font 100 %, la somme des manques vaut le budget : il y a
toujours au moins un ETF à acheter.

Commission estimée par ordre = `brut × taux commission`, arrondi au centime.

### 3.3 Récupération des prix des ETF

- Source retenue : **Yahoo Finance** (API non-officielle, gratuite, sans
  clé). L'ISIN saisi par l'utilisateur ne suffit pas à deviner le ticker
  Yahoo (`{ISIN}.PA` ne fonctionne pas de façon fiable — testé en pratique :
  pour FR0011550193 ça renvoie un symbole obsolète à prix figé à 0, pour
  FR0013412020 ça renvoie une 404). L'appli résout donc l'ISIN en ticker via
  l'endpoint de recherche Yahoo (`/v1/finance/search?q={ISIN}`), qui renvoie
  le bon ticker coté (ex. `ETZ.PA` pour FR0011550193, `PAEEM.PA` pour
  FR0013412020), en préférant une cotation Euronext Paris si disponible.
  Toujours pas de saisie manuelle de ticker à faire — juste l'ISIN.
- À chaque calcul mensuel (et idéalement en cache, rafraîchi à la demande),
  l'appli va chercher le prix actuel de chaque ETF suivi.
- En cas d'échec réseau ou de changement d'API côté Yahoo (API non
  officielle, peut casser sans préavis), utiliser le dernier prix connu en
  cache.
- **Erreurs d'API, toutes au même endroit** : chaque appel réseau qui échoue
  (cours Yahoo par ETF, poids MSCI ACWI, connexion Google, lecture du Sheet,
  écriture de la répartition / d'une transaction / de l'inflation dans le
  Sheet) est signalé dans un bandeau rouge qui monte du bas de l'écran, une
  ligne par valeur concernée avec la raison courte ("pas de connexion",
  "délai dépassé", "Google a répondu 401"…). Les erreurs d'une même
  opération (lancement, rafraîchissement, validation du mois) sont
  regroupées en un seul bandeau. Pour les lectures, la dernière valeur
  connue reste utilisée. Pour les écritures faites par l'utilisateur
  (transaction, ETF, inflation), le Google Sheet est écrit **d'abord** et le
  téléphone n'est mis à jour qu'après confirmation de Google : sinon la
  synchro suivante écraserait la modification locale avec l'ancienne version
  du Sheet. Le jeton Google est redemandé à chaque requête (il expire au
  bout d'environ 1 h, et Android garde souvent l'appli en vie bien plus
  longtemps en arrière-plan). Délai max de 15 s par requête Yahoo, 20 s pour le
  fichier ACWI.

### 3.4 Écran principal

- Diagramme camembert de la répartition actuelle **en valeur de marché**
  par ETF (couleur par ETF/catégorie), capital investi rappelé en dessous.
- Taper sur la tête de renard (barre du haut) ouvre par le bas une fiche
  « Règles de calcul » : les 4 étapes (cible de base, tendance du mois,
  achat, jamais de vente), chacune avec les chiffres du moment, et les
  sources. Croix en haut à droite pour fermer.
- Aucune mention de la cible sur l'accueil : elle n'apparaît que, discrète,
  sous chaque ETF dans les réglages (« Cible y % », cible du
  mois, tendance comprise). Le détail du
  calcul (base, perf 6 mois, ajustement, cible du mois) reste visible dans
  l'onglet `config` du Google Sheet.
- Comparaison visuelle avec la répartition cible (ex. anneau extérieur =
  cible, camembert intérieur = actuel — ou simple texte "cible 33% / actuel
  41%").
- Rappel du calcul du mois en cours : montant **total** à virer d'abord
  (somme de tous les ordres du mois), puis le détail par ETF — "Vire 464 €"
  suivi de "Achète 12 actions de [ETF EU] pour 253 €", "Achète 6 actions de
  [ETF Emergents] pour 214 €", etc.
- **Un seul bouton** "J'ai fait la transaction(s)" même quand plusieurs
  ordres sont proposés le même mois (l'utilisateur les passe tous à la
  suite chez BoursoBank) → ouvre un formulaire pré-rempli avec une section
  par ETF (montant, actions, prix, commission, tous modifiables) et une
  date commune → enregistre toutes les lignes dans Google Sheets **en une
  seule requête** et arrête les rappels du mois. Le formulaire reste ouvert
  (bouton « Enregistrement dans Google Sheets… ») jusqu'à la confirmation de
  Google ; ce n'est qu'ensuite que la transaction est enregistrée sur le
  téléphone et le mois marqué comme fait. En cas d'échec, rien n'est
  enregistré nulle part, le formulaire reste ouvert avec les valeurs
  saisies, l'erreur s'affiche dans le même bandeau rouge et le bouton
  devient « Réessayer ».

### 3.5 Stockage des données (Google Sheets)

- Les transactions sont la source de vérité, stockées dans un Google Sheet
  (pas de base locale persistante autre qu'un cache) :
  colonnes → `date | isin | montant_eur | prix_unitaire | nb_actions | commission_eur`.
  `montant_eur` est le montant **brut** (actions × prix, cohérent avec le
  reste de l'appli qui raisonne en valeur d'actions) ; la commission
  BoursoBank est stockée à part dans `commission_eur` — le montant net
  réellement débité = `montant_eur + commission_eur`.
- Au démarrage, l'appli lit tout l'historique du Sheet pour reconstruire
  l'état (capital par ETF, dernière transaction, etc.).
- Quand je confirme une transaction dans l'appli, une ligne est ajoutée au
  Sheet.
- Objectif : réinstallation sur un nouveau téléphone = tout se resynchronise
  depuis le Sheet, aucune perte de données.
- Authentification : Google Sign-In / OAuth avec le compte Google personnel
  (cf. §4).

### 3.6 Notifications de rappel mensuel

- Le jour J configuré du mois (ex. le 1er), une notification part : "Il est
  temps d'investir 💰" (le montant précis n'est pas dans la notif — il
  dépend du prix du jour, calculé à l'ouverture de l'appli).
- Si le plan du mois n'est pas terminé, la notification revient **tous les
  jours** jusqu'à ce qu'il le soit (même appli fermée → planification
  native via `flutter_local_notifications`, pas un simple timer en
  mémoire). Dès que le plan du mois est complet, les rappels s'arrêtent et
  se reprogrammeront pour le mois suivant.
- Si le jour J est déjà passé ce mois-ci sans que le plan soit terminé
  (arrive seulement en cas de (re)configuration — au fil de l'usage normal,
  la reprogrammation après confirmation retombe toujours sur une date
  future), l'appli ne saute **pas** au mois prochain : le rappel se
  reprogramme pour très bientôt (aujourd'hui ou demain à l'heure
  configurée). Pas de notification immédiate séparée pour ce cas — c'est
  redondant avec ça, et compliquait inutilement la logique. Pour tester le
  rappel sans attendre : régler le jour sur aujourd'hui et l'heure sur dans
  quelques minutes déclenche le vrai rappel programmé (plus représentatif
  qu'une notif de test isolée). Un bouton "Envoyer une notification de
  test" existe aussi dans les réglages pour juste vérifier que
  permission/bannière/clic fonctionnent sur l'appareil, indépendamment du
  jour configuré.
- Alarme **exacte** (`AndroidScheduleMode.exactAllowWhileIdle`) plutôt
  qu'approximative — sur Android 12+, ça nécessite une permission à part
  (`SCHEDULE_EXACT_ALARM`) que l'utilisateur doit activer manuellement dans
  les réglages système (l'appli fournit un raccourci) ; sans ça, l'OS peut
  retarder ou perdre silencieusement un rappel "inexact", notamment avec
  l'économiseur de batterie de certains constructeurs Android. L'appli
  retombe sur le mode inexact si la permission n'est pas accordée, plutôt
  que d'échouer.
- Priorité/importance **max** + catégorie "reminder" pour un affichage en
  bannière (heads-up), comme une notif de SMS.
- Taper sur la notification ramène toujours sur l'écran d'accueil, même si
  un autre écran (Réglages, Stats) était ouvert.
- **Exemption d'optimisation batterie** : même avec la permission d'alarme
  exacte accordée, un rappel *programmé* peut être tué silencieusement par
  la gestion batterie agressive de certains constructeurs Android (Xiaomi,
  Oppo/Vivo, Huawei, Samsung en mode "optimisé", ...) dès que l'appli n'est
  plus au premier plan — repéré en usage réel : le bouton de notification
  *immédiate* fonctionnait très bien, la notification *programmée* à une
  heure précise non. Il n'y a pas de plugin Flutter pour ça, donc un tout
  petit canal natif Android (`MainActivity.kt`) ouvre l'écran système
  standard de demande d'exemption (`ACTION_REQUEST_IGNORE_BATTERY_
  OPTIMIZATIONS`), plutôt que d'ajouter une dépendance entière pour un seul
  appel.
- Bannière d'avertissement sur l'écran d'accueil + indicateurs dans les
  réglages (notifications, alarmes exactes, **et** optimisation batterie)
  si l'un des trois est désactivé côté OS, avec un raccourci pour l'activer
  — pour éviter de découvrir silencieusement, un mois plus tard, qu'aucun
  rappel n'est jamais arrivé.
- **Diagnostic de la programmation elle-même** : la vérification
  "puis-je programmer une alarme exacte" côté Dart peut répondre oui alors
  que l'appel natif échoue quand même au moment réel de la programmation
  (vu en usage réel) — l'erreur était auparavant silencieuse. Elle est
  maintenant capturée, affichée telle quelle dans les réglages
  ("Erreur lors de la dernière programmation : ..."), et un repli
  automatique sur le mode inexact est tenté plutôt que de ne rien
  programmer du tout. Un indicateur "Rappel bien enregistré auprès du
  système" (vérifié via la vraie liste des notifications en attente côté
  OS, pas déduit) confirme si la programmation a effectivement abouti.

### 3.7 Écran Stats / Projections

- Historique des versements (courbe dans le temps, par ETF et total).
- Projection de la valeur du portefeuille à horizon N années, à partir d'une
  hypothèse de rendement annuel (réglable, ex. 7%) et de la poursuite des
  versements mensuels.
- Comparaison avec l'inflation (montant investi en euros constants vs
  courants) — taux annuel saisi/réglable par l'utilisateur, un taux par
  année depuis l'année du premier investissement jusqu'à l'année en cours.
  Pour l'année en cours (non terminée), le taux renseigné est appliqué au
  prorata des jours écoulés depuis le 1er janvier. Pas d'appel à une API
  d'inflation officielle en v1.
- Éventuellement : performance réelle si on ajoute la valorisation de marché
  (nécessite de garder les prix historiques, pas juste au moment de l'achat).

## 4. Architecture technique (proposition)

- **Flutter**, Android uniquement (les dossiers `ios/` et `macos/` ont été
  retirés du repo — l'appli ne cible que Android pour l'instant ; ils
  peuvent être régénérés avec `flutter create .` si besoin plus tard).
- `flutter_local_notifications` + `timezone` : déjà en place pour les
  rappels natifs.
- `shared_preferences` : cache local (réglages, dernier prix connu, dernier
  état calculé) — pas de base de données locale complexe, Google Sheets fait
  office de backend.
- `google_sign_in` + `googleapis` (Sheets API v4) : lecture/écriture du
  Google Sheet avec le compte Google personnel, via OAuth (connexion Google
  au premier lancement, pas de compte de service embarqué).
- Un client HTTP vers Yahoo Finance pour les cours (§3.3).
- `fl_chart` (ou équivalent) pour le camembert et les graphiques de stats.
- Pas de backend serveur : tout tourne en local sur le téléphone, avec Google
  Sheets comme unique stockage distant.

## 4bis. Design système

Basé sur l'icône de l'appli (`assets/icon/renard.jpeg`, un renard groovy
orange/noir sur fond blanc) — palette et typographie dans
`lib/theme/app_theme.dart`.

- **Couleurs** : orange `#FC842D` (échantillonné sur le pelage du renard) en
  couleur primaire, noir doux `#1C1B17` (encre/texte, boutons secondaires),
  fond blanc cassé `#FFF8F0`, cartes blanches avec une ombre douce orangée.
  Sur un bouton orange, le texte est en noir (pas blanc) — le blanc sur cet
  orange ne passe pas le contraste (2,5:1 contre 7:1 avec l'encre).
- **Palette des graphiques** : 5 couleurs catégorielles dérivées du orange/
  noir (orange, terracotta, ambre, acajou, corail) — validées avec la
  méthode du skill dataviz (bande de luminosité, seuil de chroma,
  séparation daltonisme ΔE 22+ sur paires adjacentes). Le contraste marque/
  fond est en WARN pour 3 des 5 couleurs, ce qui est légal seulement si un
  texte de secours accompagne toujours la couleur — d'où la légende de
  l'écran principal qui affiche toujours le nom + montant en texte, jamais
  juste une pastille de couleur.
- **Typographie** : Google Fonts "Fredoka" partout (rounded, doux,
  généreux — l'esprit "groovy" demandé), chargée à l'exécution (nécessite
  une connexion réseau au premier lancement, puis mise en cache).
- **Boutons** : grands rayons arrondis (24px), padding généreux, police en
  gras — `FilledButton` orange/encre pour l'action principale, `OutlinedButton`
  encre pour le secondaire.
- **Icône de l'appli** : générée depuis `assets/icon/renard_icon.png` (le
  renard recentré avec une marge de sécurité pour les icônes adaptatives
  Android) via `flutter_launcher_icons` — pour régénérer après un changement
  d'image : `dart run flutter_launcher_icons`.

## 5. Modèle de données

### Google Sheet — onglet `transactions`

| date       | isin         | montant_eur | prix_unitaire | nb_actions | commission_eur |
|------------|--------------|-------------|----------------|------------|-----------------|
| 2026-08-01 | FR0011550193 | 203.10      | 67.70          | 3          | 1.02            |

`montant_eur` = brut (actions × prix). Montant réellement viré = `montant_eur
+ commission_eur`. Taux de commission réglable dans les paramètres (§7),
déduit des transactions réelles de l'utilisateur : **0,5 %** du montant brut,
arrondi au centime (vérifié sur 2 transactions réelles : 0,55€ sur 110,78€ et
1,05€ sur 210,80€, les deux tombent exactement sur ce taux).

### Google Sheet — onglet `config`

| isin | nom | categorie | region | poids_acwi_pct | cible_base_pct | perf_6m_pct | tendance_pts | cible_mois_pct | maj_le |
|------|-----|-----------|--------|----------------|----------------|-------------|--------------|----------------|--------|
| FR0011550193 | BNP Paribas Easy STOXX Europe 600 | Europe | europe | 13.99 | 24.48 | 3.2 | 0 | 24.48 | 2026-12-15 09:00 |

`region` ∈ `us | europe | emergents | manuel`. `poids_acwi_pct` = poids
récupéré (ou saisi pour `manuel`). Les colonnes suivantes sont écrites par
l'appli à chaque recalcul (§3.2) pour garder trace de la répartition en
vigueur. Un ancien Sheet avec un nombre en 4e colonne (`pct_cible`) reste
lisible : la région est alors devinée depuis la catégorie.

### Google Sheet — onglet `inflation`

| annee | taux_pct |
|-------|----------|
| 2024  | 4.9      |
| 2025  | 1.5      |
| 2026  | 6.0      |

Une ligne par année depuis le premier investissement jusqu'à l'année en
cours, saisie/modifiable dans l'appli. Pour l'année en cours, le calcul
"euros constants" applique le taux renseigné au prorata du nombre de jours
écoulés depuis le 1er janvier (cf. §3.7).

## 6. Hors périmètre (v1)

- Multi-devise (tout est en EUR).
- Multi-comptes / multi-utilisateurs.
- Frais de courtage modélisés uniquement comme un taux fixe en % (pas de
  palier, pas de minimum de commission — voir §7 si BoursoBank applique un
  barème plus complexe que 0,5% linéaire).
- Vente d'ETF / rééquilibrage par arbitrage (uniquement rééquilibrage par
  les flux entrants).

## 7. Décisions prises

- **Répartition du budget mensuel** : règle « mi-chemin + tendance » (§3.2),
  un seul ETF acheté par mois, celui qui a le plus gros manque en valeur de
  marché.
- **Authentification Google Sheets** : Google Sign-In / OAuth avec le compte
  Google personnel.
- **Camembert de l'écran principal** : valeur de marché (c'est sur elle que
  la règle calcule les manques).
- **Minimum BoursoBank** : un seul réglage global (pas par ETF).
- **Google Sheet** : n'existe pas encore, l'appli le crée de zéro au premier
  lancement (onglets `transactions` et `config`, cf. §5).
- **Config des ETF (nom/ticker/%cible)** : sauvegardée dans l'onglet
  `config` du Google Sheet (pas seulement en local), pour survivre à une
  réinstallation comme les transactions.
- **Relance des rappels** : intervalle fixe, tous les jours, jusqu'à
  confirmation.

- **Liste des ETF (v1)** : FR0011550193 (BNP Paribas Easy Stoxx Europe 600)
  et FR0013412020 (Amundi PEA Emergent ESG Transition), répartition cible
  50/50 provisoire, prix via Yahoo Finance (`{ISIN}.PA`), cf. §3.3 et §5.
  D'autres ETF pourront être ajoutés plus tard juste en saisissant leur
  ISIN.
- **Seed initial du Sheet** : les 2 investissements faits avant la création
  de l'appli (24/10/2025 et 13/07/2026, tous deux sur FR0011550193) ont été
  ajoutés à la main dans l'onglet `transactions` du Sheet.
- **Inflation** : taux annuel réglable, un par année (cf. §3.7 et onglet
  `inflation` en §5), pas d'appel à une source officielle en v1.
- **Commission BoursoBank** : taux fixe réglable en % (0,5% par défaut,
  déduit des 2 transactions réelles ci-dessus — détail en §5), appliqué sur
  le montant brut pour calculer le montant exact à virer.

## 8. Prérequis côté Google Cloud (à faire par toi avant l'auth Google Sheets)

L'authentification OAuth (Google Sign-In) nécessite un projet Google Cloud
avec l'API Google Sheets activée et un identifiant client OAuth Android. Ce
sont des étapes que tu devras faire toi-même dans la console Google Cloud
(je peux te guider pas à pas le moment venu) :

1. Créer un projet Google Cloud (ou réutiliser un projet perso existant).
2. Activer l'API "Google Sheets API" (et "Google Drive API", utilisée
   uniquement pour retrouver le Sheet existant après réinstallation).
3. Configurer l'écran de consentement OAuth (en mode "Test" avec ton propre
   compte Google comme utilisateur autorisé — pas besoin de validation
   Google pour un usage strictement personnel).
4. Créer un identifiant OAuth "Android" avec :
   - nom de package : `com.arthur2cs.etf_reminder`
   - empreinte SHA-1 (build debug, générée localement) :
     `DE:C9:F0:2A:00:2A:F9:06:1B:C4:40:A7:97:8A:F0:D7:FC:BC:9A:15`
   - il faudra refaire cette étape avec l'empreinte SHA-1 de la clé de
     signature *release* le jour où tu distribues un build signé (pas
     nécessaire tant que tu restes en debug/sideload).
