# Plan d'implémentation : mise au point au toucher, phase 2 (app iOS)

> **Exécution :** voie courte de CLAUDE.md (changement borné, une quinzaine de fichiers de l'app iOS) : le contrôleur prototype lui-même dans la copie de travail, une relecture par un agent neuf, le banc avec Djoko, puis le report sur `main` et la relecture finale par Opus. Cases cochées au fil de l'eau.

**Objectif :** dans l'app iOS, faire la mise au point comme dans l'Appareil photo : appui long sur la vidéo, carré jaune, badge « VERROUILLAGE AF », retour à l'autofocus, et une réglette manuelle que l'on affiche dans les Réglages. ptzd (phase 1) fait déjà la recherche et publie l'état `focus`.

**Spec :** [2026-12-07-mise-au-point-toucher-design.md](../specs/2026-12-07-mise-au-point-toucher-design.md), § 4 (exigences perçues), § 6 (protocole), § 9 (banc de la phase 2).

## Ce que ptzd fait déjà (lu dans `FocusController.swift`, 08/12)

- `focusAt` accepté : état `searching` publié (aucune publication si l'état était déjà `searching`, cas d'un nouvel appui pendant une recherche).
- Réussite : `locked(valeur)`. Échec : état `unavailable(noDetail | videoStopped)` publié **puis** erreur `uvcFailed` au seul iPhone qui a touché, avec le texte `FocusFailureText`. Ordre refusé par la caméra pendant la recherche : état `auto` (ou relu), puis `uvcFailed` avec un texte propre à ptzd.
- Refus immédiats (aucun changement d'état) : `cameraAbsent`, `privacyActive` ; `focusManual`/`focusAuto` refusés par la caméra : `uvcFailed`.
- `PTZController.publish()` ne regroupe pas : chaque changement de `focus` part dans un état.
- Côté app, `PTZClient` ne garde aujourd'hui que le code de la dernière erreur, sans son texte.

## Choix du constructeur (spec § 8, « animations exactes » et « disposition fine »)

1. **Logique pure, testée fait par fait** (observation 0368) : `FocusTouch`, l'automate du carré, ne connaît ni SwiftUI ni le réseau. Entrées : appui (point de l'image), état publié, erreur reçue, minuteries. Sorties : le carré (point, phase) et le texte du bandeau.
2. **Recherche reconnue par l'état publié** : après un appui, un `locked` ou un échec ne compte qu'une fois `searching` vu ; si l'état était déjà `searching` à l'appui, il compte comme vu. Course acceptée : une ancienne recherche qui finit pendant l'aller de l'appui suivant fige le carré une fois de trop ; le badge, lui, suit toujours l'état publié.
3. **Délais** : pas de `searching` 3 s après l'appui → carré retiré sans bruit (message perdu, connexion coupée : le bandeau de connexion parle) ; recherche de plus de 10 s → carré retiré (ptzd borne la sienne à 3 s sans image). Carré figé retiré 2 s après le verrou ; échec : deux clignotements (0,6 s), puis retiré.
4. **Bandeau** : seuls les deux textes `FocusFailureText` reçus avec `uvcFailed` s'affichent (avis de 5 s, comme le QR refusé). Un refus de la caméra avec un autre texte retire le carré sans ligne : l'état publié reste juste.
5. **Le carré suit l'image** : il est rangé en coordonnées de l'image et replacé par le zoom de l'affichage courant (pincer après l'appui ne le décroche pas du sujet).
6. **Badge** : visible quand l'état est `locked` ou `manual` (la réglette l'affiche aussi, spec § 4) ; dans la colonne d'état du haut (portrait : sous le bandeau et le badge rec ; paysage : dans la rangée d'état). Il reste en mode épuré, comme le badge rec. Le toucher envoie `focusAuto`.
7. **Réglette** : capsule jaune de 200 pt, bouton « A » au-dessus, montagne en haut (0 = loin), fleur en bas (1 = près), pastille à la valeur `locked`/`manual`, aucune pastille en auto ou en recherche. Un ordre par valeur entière (0 à 100) pendant le glissement, comme le zoom. Masquée en mode épuré, grisée hors connexion, sans caméra et en vie privée. Le réglage se range dans `SettingsStore` (clé `focusSliderShown`) et s'applique tout de suite, sans « Enregistrer ».
8. **Gestes** : appui long par `UILongPressGestureRecognizer` (0,5 s, 10 pt) dans `VideoGestureSurface` ; le toucher simple et le double toucher attendent son échec, qui tombe au lever du doigt : aucun retard ajouté. Toujours actif, il échoue au départ (`gestureRecognizerShouldBegin`) face à un ptzd sans `focus`, en vie privée, sans caméra, hors de l'image ou avant la première image : un toucher tenu redevient alors un tap. Il se reconnaît avec le pincement et le glissement. Petit retour haptique à la reconnaissance (comme l'Appareil photo). VoiceOver : action « Mise au point au centre ».
9. **Journal** : `Logger` catégorie `focus` (appui, point arrondi à 0,01, transitions, erreurs) : lisible par `idevicesyslog` au banc (observation 0353).

## Contraintes globales

Reprises de la phase 1 par différence. Retirées : la caméra réelle aux agents (aucun agent n'exécute), `FocusVideo`, ffmpeg, les suites ptzd (non touchées). Ajoutées : iOS et banc sur l'iPhone.

- **Swift 6 strict**, cible iOS 26, aucun avertissement neuf ; Swift Testing comme les suites voisines ; toute attente par `FakeScheduler`.
- **Textes en français** (l'app iOS n'a pas encore d'anglais, backlog) ; identifiants en anglais, commentaires `///` en français qui disent pourquoi.
- **Dépôt public** : ni adresse, ni chemin `/Users/…`, ni nom réel, ni capture réelle commitée.
- **Système en service** : ni go2rtc, ni ffmpeg, ni Homebridge ; aucun processus tué qu'on n'a pas lancé ; aucun ordre à la caméra sans prévenir Djoko.
- **Commits** en français, garde commun, jamais `--no-verify` ; `git add` des seuls fichiers de la tâche.
- **Vérification** : `.superpowers/sdd/2026-12-08-mise-au-point-toucher-phase-2/tests-ios.sh <journal neuf>` (xcodegen puis `xcodebuild test`, iPhone 17 sous iOS 27.0, signature coupée, sortie masquée). Référence sur `c4054c9`, le 08/12 : **288 tests en 24 suites, code 0** (la signature du simulateur est nécessaire : sans elle, 4 tests du trousseau échouent en -34018). Une suite seule : ajouter `-only-testing:NacelleTests/<Suite>`.

## Points de vigilance

1. Les gestes existants gardent leur sens (anti-but) : toucher simple, double toucher, pincement, glissement, joystick.
2. Chemins d'échec testés autant que les réussites (observation 0372) : refus immédiat, échec publié, refus de la caméra, message perdu, recherche sans fin, ptzd ancien, vie privée pendant une recherche.
3. Le point envoyé est dans l'image entière, zoom de l'affichage compris ; rien dans les bandes noires.

## Tâches

### Tâche 1 : client PTZ (ordres de mise au point, erreurs avec leur texte)

**Fichiers :** `ios/Nacelle/PTZ/PTZClient.swift`, `ios/NacelleTests/PTZClientTests.swift`.

- [x] Tests rouges : `focusAt`, `focusManual`, `focusAuto` envoient les messages du protocole ; une erreur reçue appelle `onError(code, texte)` (dont `uvcFailed` avec `FocusFailureText.noDetail`), et `lastError` reste rempli.
- [x] Code : trois méthodes d'envoi, rappel `onError`.
- [x] Suite verte.

### Tâche 2 : coordonnées de l'image sous le zoom de l'affichage

**Fichiers :** `ios/Nacelle/Video/VideoZoom.swift`, `ios/NacelleTests/VideoZoomTests.swift`.

- [x] Tests rouges : centre à 1× → (0,5 ; 0,5) ; coin haut gauche de l'image en portrait (bandes noires en haut et en bas) → (0 ; 0) ; point dans une bande → nil ; taille de vidéo inconnue → nil ; à 3× avec décalage, le point sous le doigt ; aller-retour image → vue → image.
- [x] Code : `imagePoint(at:viewSize:videoSize:)` et `viewPoint(forImage:viewSize:videoSize:)`.
- [x] Suite verte.

### Tâche 3 : l'automate du carré et le modèle de l'app

**Fichiers :** `ios/Nacelle/Control/FocusTouch.swift` (nouveau), `ios/Nacelle/App/AppModel.swift`, `ios/Nacelle/Settings/ConnectionSettings.swift` (`SettingsStore`), `ios/Nacelle/Control/StatusBanner.swift` si un texte s'y ajoute, `ios/NacelleTests/FocusTouchTests.swift` (nouveau), `ios/NacelleTests/AppModelTests.swift` (section « Mise au point au toucher »).

- [x] Tests rouges de `FocusTouch` : appui → carré `pending` ; `searching` → `searching` ; `locked` → `locked`, retiré 2 s plus tard ; `unavailable(noDetail)` → `failed`, retiré après le clignotement ; un `locked` d'avant l'appui ignoré tant que `searching` n'est pas vu ; appui pendant `searching` → le `locked` suivant compte ; nouvel appui → nouveau carré, les minuteries de l'ancien sans effet ; `unavailable(privacy)` ou `noCamera` → retiré ; `auto`/`manual` après `searching` → retiré ; 3 s sans `searching` → retiré ; 10 s de `searching` → retiré ; état perdu (nil) → retiré.
- [x] Tests rouges du modèle : appui disponible seulement connecté, caméra là, hors vie privée, `focus` publié ; ptzd ancien → ni appui ni réglette ; appui → `focusAt` au point donné ; badge visible pour `locked` et `manual` seulement ; toucher le badge et le « A » → `focusAuto` ; réglette → `focusManual(v/100)` ; `uvcFailed` + `FocusFailureText.noDetail` ou `.videoStopped` → avis dans le bandeau ; autre `uvcFailed` → pas d'avis ; réglage « Réglette » faux par défaut, retenu d'un lancement à l'autre, sans reconnexion.
- [x] Code : `FocusTouch` (avec `Scheduler`), branchement dans `AppModel` (`onError`, `onStateChange`), clé `focusSliderShown`.
- [x] Suite verte.

### Tâche 4 : appui long et carré jaune sur la vidéo

**Fichiers :** `ios/Nacelle/Video/VideoGestureSurface.swift`, `ios/Nacelle/Video/ZoomableVideoView.swift`, `ios/Nacelle/Control/FocusSquare.swift` (nouveau), `ios/Nacelle/Control/ControlScreen.swift`.

- [x] Reconnaisseur d'appui long (0,5 s, 10 pt), les deux toucher attendent son échec ; toujours actif ; il échoue au départ (`gestureRecognizerShouldBegin`) quand la mise au point est indisponible ou hors de l'image, et un toucher tenu redevient un tap (un reconnaisseur désactivé dont dépendent les taps n'aurait pas d'effet sûr) ; action VoiceOver.
- [x] Le carré : 70 pt, cadre fin jaune système, un petit trait au milieu de chaque côté ; apparaît à 1,3× puis se resserre (0,25 s) ; pulse en recherche ; figé au verrou puis s'estompe ; clignote deux fois à l'échec ; sans mouvement si « Réduire les animations ».
- [x] Compilation et suite verte.

### Tâche 5 : badge, réglette et réglage

**Fichiers :** `ios/Nacelle/Control/FocusControls.swift` (nouveau : badge et réglette), `ios/Nacelle/Control/ControlScreen.swift`, `ios/Nacelle/Settings/SettingsView.swift`.

- [x] Badge « VERROUILLAGE AF » (jaune, texte foncé), dans la colonne d'état ; toucher → `focusAuto`.
- [x] Réglette à gauche du zoom, bouton « A » entouré en autofocus ; accessible (ajustable).
- [x] Section « Mise au point » des Réglages : interrupteur « Réglette de mise au point », désactivé par défaut.
- [x] Compilation et suite verte.

### Tâche 6 : rendu vérifié et relecture

- [x] Rendu des trois vues (carré dans chaque phase, badge, réglette) et de l'écran entier (portrait, paysage) en images par `ImageRenderer`, dans un test jetable non commité (rangé dans l'espace du plan), lues par le contrôleur. `ImageRenderer` ne dessine pas les vues UIKit (vidéo, gestes) : la mise en page sur la vraie vidéo se voit au banc. Corrigé : le « A » sans fond, illisible sur une image claire.
- [x] Relecture par un agent neuf (Sonnet), sur la révision figée `a69f3b2` : 0 important, 8 mineurs, 6 remarques (rapport `revue-prototype.md` de l'espace du plan ; 10 tours, 1,08 M jetons relus pour 1,42 à 1,64 M estimés). Corrigés par le contrôleur : appui long qui échoue au départ s'il est indisponible ou hors de l'image (un toucher tenu redevient un tap), reconnu avec le pincement et le glissement, carré en attente retiré par les seuls refus de `focusAt`, image juste au changement de phase, pastille gardée au lâcher, « A » entouré après un échec (ptzd a remis l'autofocus), action VoiceOver et texte du réglage. Écartés : M8 (ptzd publie toujours `searching` d'abord, `FocusController.focusAt`), M4 (course acceptée, choix 2). Au banc : M7 (rangée d'état en paysage pendant un enregistrement), lisibilité, cadence des ordres de la réglette, interaction des gestes.

### Tâche 7 : banc avec Djoko sur l'iPhone (spec § 9, phase 2)

- [x] Avant le premier geste : journal de l'app (`idevicesyslog` filtré sur le processus et la catégorie `focus`) et `ptzd focus watch` sur le Mac, ouverts dans des onglets ; essai à blanc des deux. Le suivi de l'iPhone s'est perdu sans bruit une fois : relancé avec son propre état (« iPhone joint / perdu / relance »).
- [x] Version de banc installée sur l'iPhone (ptzd de la phase 1 déjà en service, vérifié par `ptzd focus watch`).
- [x] À la maison : appui long sur chaque plan (devant, derrière), badge, retour à l'auto par le badge, par le « A », par la fermeture de l'app (30 s), puis FaceTime en autofocus ; zoom de l'affichage à 3× ; vie privée (appui long sans effet, toucher tenu qui masque toujours l'interface) ; appui long dans une bande noire ; doigt tenu puis second doigt (pincement) ; réglette affichée et masquée ; gestes existants inchangés ; paysage pendant un enregistrement avec le badge.
- [-] En 4G : appui long et badge. Reporté par Djoko le 08/12, qui a choisi de clore la phase sans ce passage.

Résultats (registre `banc.md` de l'espace du plan) : tous les passages tenus à la maison ; fermeture de l'app puis FaceTime : autofocus revenu trois fois, resté figé deux fois. Le diagnostic du blocage (quatorze essais à un seul facteur, T1 à T22) n'a pas trouvé de cause : risque ouvert accepté par Djoko (spec § 7, backlog). Constat distinct : un plantage de go2rtc à la fermeture du lecteur de ptzd (backlog).

### Tâche 8 : clôture

- [x] Report sur `main` en quelques commits clairs ; relecture finale par Opus ; push. Relecture finale (Opus, sur `e79f9ea`, 17 tours, 2,74 M jetons relus pour 2,31 à 2,63 M estimés) : 1 important (réglette qui disparaissait pendant chaque connexion) et 1 mineur (plan), corrigés et repliés dans leurs commits ; 320 tests en 25 suites à la tête et au premier commit seul ; `main` poussé de `c4054c9` à `00f2abd`.
- [x] Case « Phase 2 » cochée dans la spec, § 9 complété ; contrôle Jalons (frise à 100 %, les deux phases terminées ; l'avertissement « Lecture incomplète » sur d'anciens plans existait avant la phase).
- [x] Ligne bilingue prête dans `NOTES-VERSIONS.md` (section 1.3.0, non publiée) ; version et publication décidées avec Djoko.
- [x] Inventaire de l'arbre ignoré de la copie, copie sans écraser, puis rangement soumis à Djoko (plans-djoko, règle 20). Rien d'unique dans les copies ; le registre du banc et les instruments du blocage copiés dans `.superpowers/autofocus-fige/` (local).
