# Plan d'implémentation : mise au point au toucher, phase 1 (socle ptzd)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Objectif (Goal) :** ptzd sait faire la mise au point de la Tiny 2 sur un point de l'image. Il commande « Focus absolute » et « Focus auto » en UVC, lit le flux local de go2rtc tant qu'un iPhone est connecté, et cherche le réglage le plus net par un balayage enchaîné, puis le verrouille. Il publie l'état `focus` et répond aux messages `focusAt`, `focusManual` et `focusAuto`. L'app iOS (phase 2) s'appuiera sur ce socle.

**Architecture :**
- **Protocole** (`Packages/NacelleProtocol`) : trois messages client, l'état `FocusState` en champ optionnel `focus` et les textes d'échec partagés.
- **UVC** (`UVCCamera`, `UVCPayload`, `CameraDevice`) : sélecteurs 0x06 (Focus absolute, 2 octets) et 0x08 (Focus auto, 1 octet), et la commande de débogage `ptzd uvc focus`.
- **Logique pure dans PTZCore**, testée sans matériel :
  - `Sharpness` : netteté d'une zone sur la luminance, à l'échelle 640 × 360 de l'essai ;
  - `FocusSweep` : le balayage enchaîné, qui rattache chaque image à son ordre par le retard de la chaîne ;
  - `FocusController` : arbitrage, lecteur ouvert avec les iPhone, 30 s sans iPhone, vie privée, relecture, démarrage et arrêt.
- **Lecteur du flux** (nouvelle cible `FocusVideo`) : le mp4 fragmenté de `/api/stream.mp4` lu par `URLSession`, découpé par `FMP4Demuxer`, puis décodé par `VTDecompressionSession`. La netteté de la zone est calculée sur la file du décodeur, et seule la mesure revient au fil principal.
- **Câblage** (`PTZController`, `PTZDaemon`, `WebSocketServer`) : messages, état publié, autofocus remis à l'arrêt (SIGTERM et fin du parent).
- **Commandes de banc** : `ptzd focus at|auto|manual|watch`, qui passe par le service en marche (client de confiance sur 127.0.0.1), et `ptzd focus-video`, qui mesure le lecteur seul (première image, cadence, retard, processeur).

**Technologies (Tech Stack) :** Swift 6 strict, Swift Testing, IOKit (UVC), URLSession (lecture en continu), CoreMedia et VideoToolbox, ffmpeg de Homebrew **dans les tests seulement**, pour produire une fixture synthétique déjà commitée.

**Spec :** [docs/superpowers/specs/2026-12-07-mise-au-point-toucher-design.md](../specs/2026-12-07-mise-au-point-toucher-design.md), validée par Djoko le 07/12/2026, mise à jour avec le premier essai (§ 2, § 5, § 7, § 9).

## Résultat du premier essai (07/12/2026, avec Djoko)

Mesures complètes : `.superpowers/essai-mise-au-point/flux/resultats.md` (local, images de Djoko).

- Plage UVC « Focus absolute » : 0 à 100, pas de 1, défaut 0 ; « Focus auto » : défaut 1. Les ordres UVC sont suivis d'effet pendant que ptzd et go2rtc tournent : **pas de repli par le SDK**.
- Sur le flux H.264 de go2rtc, le visage est net à 12 et la tasse à 28, chacun à environ 30 % au réglage de l'autre. De près, le pic est étroit : un logo est net à 40, mais tombe à 5 % à 30 et à 9 % à 50.
- Retard entre l'ordre et l'image : 344 à 402 ms (370 ms environ). L'objectif bouge en une image.
- Un balayage enchaîné trouve le pic à ±3, et ±3 garde 86 à 100 % de la netteté.
- La première image arrive 1,5 à 2 s après l'ouverture du flux. **Décision de Djoko** : le lecteur reste ouvert tant qu'un iPhone est connecté.

## Contraintes globales (Global Constraints)

Reprises du plan go2rtc (2026-10-12) par différence. Lignes retirées : xcstrings et vouvoiement (aucun texte d'interface dans cette phase ; les textes du protocole suivent le modèle d'`ExposureFailureText`), go2rtc figé et `go2rtc.yaml` (non touchés), `publication.py`. Ligne ajoutée : la caméra réelle.

- **Swift :** Swift 6, concurrence stricte, paquets en `swift-tools-version: 6.0`, **aucun avertissement**. macOS 15, Apple Silicon. Aucun initialiseur ne touche le vrai système par défaut.
- **Tests :** Swift Testing (`@Suite`, `@Test`, `#expect`, `#require`), comme les suites voisines de `mac/ptzd/Tests`. **Toute attente est bornée** : `FakeScheduler` pour le temps simulé, et 5 s au plus pour une attente réelle (décodeur).
- **Style :** identifiants en anglais, commentaires en français dans le style voisin (`///` qui disent pourquoi). Journal de ptzd en français, sans mot de passe ni adresse autre que 127.0.0.1.
- **Piège Swift 6 :** une closure écrite dans un type `@MainActor` plante si un autre fil l'appelle. Les rappels de `URLSession` et de VideoToolbox arrivent sur d'autres fils : le lecteur y calcule la netteté sur des types `Sendable` non isolés, puis passe au fil principal par `DispatchQueue.main.async` avec `MainActor.assumeIsolated`, comme `UVCCamera.open`.
- **Dépôt public :** aucune adresse IP réelle (127.0.0.1 permise), aucun chemin `/Users/…`, aucun nom réel, aucune image réelle. La fixture vidéo est **synthétique** (`testsrc2` de ffmpeg) ; les images de l'essai restent sous `.superpowers/`.
- **Système en service :** les agents d'exécution ne lancent jamais l'app, ptzd en service, go2rtc, `launchctl`, `scripts/install-mac.sh`, `outils/publier.sh` ni `gh`. Ils n'arrêtent aucun processus qu'ils n'ont pas lancé et ne touchent ni à `~/Applications`, ni à `~/Library/Application Support/ObsbotNacelle`, ni au go2rtc, au ffmpeg ou au Homebridge de Djoko. **Pas de push.**
- **Caméra réelle :** aucun ordre à la caméra sans Djoko. Les commandes `ptzd uvc focus …`, `ptzd focus …` et `ptzd focus-video` se lancent au banc, par le contrôleur, après avoir prévenu Djoko. La sortie du SDK n'est jamais citée.
- **Commits :** en français, signés Djoko (garde commun pre-commit et commit-msg, jamais `--no-verify`) ; la dernière ligne est la ligne `Co-Authored-By:` du modèle qui commite ; `git add` des seuls fichiers de la tâche.
- **Disque :** en fin de tâche, supprimer ses propres `.build` régénérables (`mac/ptzd/.build`, `Packages/NacelleProtocol/.build`, `mac/app/PTZBotKit/.build`) dans la copie de travail seulement.
- **Commandes de vérification** (depuis la racine de la copie de travail) :
  - `(cd Packages/NacelleProtocol && swift test)` : vérifié le 07/12 sur `3d150e9`, **56 tests en 8 suites** ;
  - `(cd mac/ptzd && swift test)` : vérifié le 07/12, **514 tests** (UVCCameraTests 5 en 1 suite, PTZServerTests 91 en 7, PTZCoreTests 396 en 27 avec 3 problèmes connus, PTZAuthTests 22 en 3) ; journal : `.superpowers/sdd/mise-au-point-phase-1/reference-tests.log` ;
  - `(cd mac/app/PTZBotKit && swift test)` : PTZBotKit dépend du protocole ; à lancer à la tâche 1 (non lancé en préparant le plan) ;
  - l'app iOS compile : commande à relever dans `ios/project.yml` et l'historique avant la tâche 1 (non vérifiée en préparant le plan).

## Points de vigilance (Review Focus)

1. **La caméra n'est jamais laissée en mise au point figée** (anti-but de la spec). Cela couvre :
   - le départ du dernier iPhone suivi de 30 s ;
   - l'arrêt propre de ptzd (SIGTERM de PTZBot, fin du parent) ;
   - le démarrage de ptzd ;
   - l'entrée en vie privée pendant une recherche.

   Tests : `FocusControllerTests.lastIPhoneLeaves`, `iphoneReturnsInTime`, `startupSetsAuto`, `privacyDuringSearch` (tâche 5), et le banc (arrêt de PTZBot).
2. **Un seul pilote** : aucun ordre de mise au point pendant la vie privée (voulue, en cours, caméra peut-être en mode natif, vérification de la position rétablie). Garde : `privacy.allowsTracking`, comme `recenter`. Tests : `FocusControllerTests.refusedDuringPrivacy`, et l'invariant `checkSingleDriver` de `FakeCamera` étendu aux ordres de mise au point (tâche 2).
3. **Le dernier appui gagne** : un `focusAt` pendant une recherche l'annule. Aucun ordre de l'ancienne ne part après, et aucune de ses images n'entre dans la nouvelle. Tests : `FocusSweepTests.cancelStopsOrders`, `FocusControllerTests.newPointWins`.
4. **L'état publié suit la caméra**, jamais l'ordre seul : une caméra revenue d'elle-même en autofocus (veille, redémarrage, branchement) fait publier `auto`. Tests : `FocusControllerTests.cameraRevertedToAuto`, `presenceChangeRereads`.
5. **Le lecteur ne fuit pas** :
   - il ne garde ni fil ni connexion après sa fermeture, et sa réouverture ne double rien ;
   - un flux coupé (go2rtc relancé) se rouvre seul, tant qu'un iPhone est là ;
   - aucune adresse avec mot de passe n'apparaît, ni dans le code ni dans le journal.

   Tests : `Go2rtcVideoReaderTests.reopenAfterEnd`, `stopCancelsTask`, `urlHasNoCredentials` (tâche 4).

## Fichiers

| Fichier | Tâche | Rôle |
|---|---|---|
| `Packages/NacelleProtocol/Sources/NacelleProtocol/Messages.swift` | 1 | `focusAt`, `focusManual`, `focusAuto`, `FocusState`, `FocusFailureText`, champ `focus` |
| `Packages/NacelleProtocol/Sources/NacelleProtocol/Codec.swift` | 1 | codage des messages et de `focus` |
| `Packages/NacelleProtocol/Tests/NacelleProtocolTests/CodecTests.swift` | 1 | tests |
| `mac/ptzd/Sources/PTZCore/CameraDevice.swift` | 2 | `setFocus`, `setFocusAuto`, `readFocusAuto` |
| `mac/ptzd/Sources/UVCCamera/UVCPayload.swift`, `UVCCamera.swift` | 2 | sélecteurs 0x06 et 0x08 |
| `mac/ptzd/Sources/ptzd/UVCDebugCommand.swift` | 2 | `ptzd uvc focus get|auto|<0-100>` |
| `mac/ptzd/Tests/PTZCoreTests/FakeCamera.swift` | 2 | mise au point simulée, invariant du pilote unique |
| `mac/ptzd/Tests/UVCCameraTests/UVCPayloadTests.swift` | 2 | tests |
| `mac/ptzd/Sources/PTZCore/Sharpness.swift` | 3 | netteté d'une zone (pure) |
| `mac/ptzd/Sources/PTZCore/FocusSweep.swift` | 3 | balayage enchaîné (pur, horloge injectée) |
| `mac/ptzd/Tests/PTZCoreTests/SharpnessTests.swift`, `FocusSweepTests.swift` | 3 | tests |
| `mac/ptzd/Sources/FocusVideo/FMP4Demuxer.swift` | 4 | boîtes mp4 → paramètres H.264 et échantillons |
| `mac/ptzd/Sources/FocusVideo/H264Decoder.swift` | 4 | VideoToolbox → plan de luminance |
| `mac/ptzd/Sources/FocusVideo/Go2rtcVideoReader.swift` | 4 | lecture HTTP, réouverture, mesure de la zone |
| `mac/ptzd/Sources/ptzd/FocusVideoCommand.swift` | 4 | `ptzd focus-video` |
| `mac/ptzd/Tests/FocusVideoTests/…` et `Resources/mire.mp4` | 4 | tests et fixture synthétique |
| `mac/ptzd/Package.swift` | 4 | cible `FocusVideo` et ses tests |
| `mac/ptzd/Sources/PTZCore/FocusController.swift` | 5 | arbitrage, lecteur, minuteries, publication |
| `mac/ptzd/Sources/PTZCore/PTZController.swift` | 5 | messages, état, vie privée, événements |
| `mac/ptzd/Sources/PTZServer/WebSocketServer.swift` | 5 | aucun changement attendu : vérifier que `focus*` passe par `default` |
| `mac/ptzd/Sources/ptzd/PTZDaemon.swift`, `FocusCommand.swift` | 5 | câblage, arrêt propre, `ptzd focus …` |
| `mac/ptzd/Tests/PTZCoreTests/FocusControllerTests.swift`, `FakeFocusVideo.swift` | 5 | tests |
| `docs/superpowers/specs/2026-12-07-mise-au-point-toucher-design.md` | 6 | arbitrages d'exécution, case « Phase 1 » |
| `NOTES-VERSIONS.md` | 6 | entrée de la prochaine version, sans numéro (décidé avec Djoko) |

Lecteurs à recompiler et relancer après la tâche 1, d'après `git grep -l "StateSnapshot(" -- '*.swift'` à relancer à la tâche 1 : ptzd, PTZBotKit (panneau Mac), l'app iOS. `StateSnapshot.init` gagne un paramètre à valeur par défaut : aucun appelant ne change.

## Points vérifiés en préparant ce plan

- UVC : `GET_MIN` 0, `GET_MAX` 100, `GET_RES` 1, `GET_DEF` 0 pour le sélecteur 0x06 ; `GET_CUR` et `GET_DEF` 1 pour 0x08 (mesuré le 07/12 par `mesure-focus lire`, `.superpowers/essai-mise-au-point/flux/`).
- `bmControls = 0x023e3e` : bit 5 (Focus absolute) et bit 17 (Focus auto) présents (spike du 05/10).
- Flux : `http://127.0.0.1:1984/api/stream.mp4?src=obsbot` donne 30 im/s en 1080p, sans authentification (essais 1 et 2). `PTZConfig` a déjà `go2rtcAPI` (défaut `http://127.0.0.1:1984`, refusé s'il n'est pas local) et `streamName` (défaut `obsbot`) : `mac/ptzd/Sources/PTZCore/PTZConfig.swift`, lignes 21 à 110.
- Le client de confiance 127.0.0.1 est authentifié d'office, et les messages non administratifs passent par `controller.handle` (`WebSocketServer.swift`, branche `default`). `PairCommand` montre le client WebSocket local (`ws://127.0.0.1:<port>`).
- `PTZController.remoteClientsChanged(_:)` reçoit déjà le nombre d'iPhone authentifiés (`WebSocketServer.countRemoteClients`).
- PTZBot arrête ptzd par SIGTERM, puis SIGKILL 5 s plus tard (`ServiceSupervisor.swift`, ligne 141). ptzd n'a aujourd'hui aucun gestionnaire de SIGTERM (`git grep -n "SIGTERM" -- mac/ptzd/Sources` : seulement un commentaire de `ResidentAIRunner`).
- Aucune app n'aiguille de façon exhaustive sur `ClientMessage` (`git grep "case .recenter" -- ios mac/app` : aucun résultat) ; un ajout de cas ne casse que `Codec.swift` et `PTZController.swift`.
- Seuils d'échec, tirés de l'essai 2 (balayage de 0 à 60) : une case sans détail plafonne à 1 ; les cases à pic lointain ont un rapport max/médiane de 1,3 à 1,7 sur 0-60. **Valeurs de départ, supposées, réglées au banc** : pic < 10 ou rapport max/médiane < 1,3 sur 0-100 → échec « sans détail ».

## Écarts à la spec, et pourquoi

Ils sont reportés dans la spec à la tâche 6, s'ils ne le sont pas déjà au commit de ce plan.

- La relecture de « Focus auto » a sa propre minuterie de 10 s, active seulement hors autofocus, au lieu de passer par le gardien. Raison : le gardien lit par `obsbot-ai`, que la mise au point UVC n'exige pas.
- Une recherche demandée lecteur fermé (commande de débogage du Mac) ouvre le lecteur : ≈ 3,5 s au lieu de ≈ 1,9 s.

## Ordre et présence de Djoko

- Tâches 1 à 5 : sans Djoko, aucune ne touche la caméra. Les tâches 2, 3 et 4 sont indépendantes après la tâche 1 ; la tâche 5 dépend de toutes.
- Tâche 6 : relecture, banc avec Djoko, report sur `main`.

---

### Tâche 1 : protocole

**Fichiers :** `Messages.swift`, `Codec.swift`, `CodecTests.swift` (`Packages/NacelleProtocol`).

- [x] **Étape 1 : tests rouges.** Dans `CodecTests.swift`, sur le modèle des tests d'`autoExposure` :
  - aller-retour de `focusAt(x: 0.25, y: 0.75)`, `focusManual(value: 0.4)`, `focusAuto` ;
  - JSON attendu : `{"type":"focusAt","x":0.25,"y":0.75}`, `{"type":"focusManual","value":0.4}`, `{"type":"focusAuto"}` ;
  - valeurs hors de 0…1 ramenées dans la plage au décodage, comme `move` (`unit`) ;
  - un NaN ou un champ manquant donne une erreur de décodage, comme les autres messages ;
  - `focus` dans l'état, pour chacun de ces cas :
    - `auto` → `{"mode":"auto"}` ;
    - `searching` → `{"mode":"searching"}` ;
    - `locked(0.42)` → `{"mode":"locked","value":0.42}` ;
    - `manual(0.3)` → `{"mode":"manual","value":0.3}` ;
    - `unavailable(.videoStopped)` → `{"mode":"unavailable","reason":"videoStopped"}` ;
  - champ absent (ancien ptzd) → `nil`, et le reste de l'état reste lisible ;
  - mode inconnu (`{"mode":"futur"}`) → `nil`, sans erreur pour tout l'état ;
  - `encodeIfPresent` : un état sans `focus` n'écrit pas la clé.

  Lancer `(cd Packages/NacelleProtocol && swift test)` : échec de compilation attendu (cas absents). Commiter les tests avec les signatures vides qui les font compiler (plans-djoko, règle 4), puis vérifier qu'ils sont rouges.
- [x] **Étape 2 : code.** Dans `Messages.swift` :
  - `ClientMessage.focusAt(x: Double, y: Double)` : point dans l'image entière, 0…1, origine en haut à gauche ;
  - `ClientMessage.focusManual(value: Double)` : 0 = loin, 1 = près ;
  - `ClientMessage.focusAuto` ;
  - `public enum FocusState: Equatable, Sendable` avec `auto`, `searching`, `locked(Double)`, `manual(Double)` et `unavailable(FocusUnavailableReason)` ;
  - `public enum FocusUnavailableReason: String, Codable, Sendable` avec `noCamera`, `videoStopped`, `noDetail` et `privacy`. `noDetail` et `videoStopped` restent publiés jusqu'au prochain ordre ou à la relecture qui voit l'autofocus revenu ;
  - `StateSnapshot.focus: FocusState?`, paramètre `focus: FocusState? = nil` en dernier ;
  - `FocusFailureText.noDetail` = « Mise au point impossible sur cette zone. » et `FocusFailureText.videoStopped` = « Mise au point au toucher indisponible : vidéo arrêtée sur le Mac. », les textes de la spec § 4.6.

  Dans `Codec.swift` : `FocusState` se code en objet `{mode, value?, reason?}`, et un décodage raté donne `nil` (`try?`), comme `autoExposure`.
- [x] **Étape 3 : vert et lecteurs.**
  - `(cd Packages/NacelleProtocol && swift test)` : tout vert, et le nombre de tests est en hausse.
  - `(cd mac/ptzd && swift build)` : il échoue sur l'aiguillage de `PTZController.handle`. Ajouter alors un cas provisoire qui renvoie `(.badMessage, "Mise au point pas encore disponible.")`, que la tâche 5 remplace.
  - `(cd mac/app/PTZBotKit && swift test)` : vert.
  - App iOS : compiler (commande relevée en tête de tâche).
- [x] **Étape 4 : commit.** « Protocole : messages et état de la mise au point au toucher ».

### Tâche 2 : mise au point UVC

**Fichiers :** `CameraDevice.swift`, `UVCPayload.swift`, `UVCCamera.swift`, `UVCDebugCommand.swift`, `FakeCamera.swift`, `UVCPayloadTests.swift`.

- [x] **Étape 1 : tests rouges** (`UVCPayloadTests`) :
  - `focusAbsolute(37)` → `[0x25, 0x00]` ;
  - borné à 0…100 : -5 → 0, 300 → 100 ;
  - `decodeFocusAuto([1])` → vrai, `[0]` → faux ;
  - les sélecteurs valent 0x06 et 0x08.
- [x] **Étape 2 : code.**
  - Ajouter au protocole `CameraDevice` :
    - `setFocus(_ value: Int) throws` : 0…100, UVC ;
    - `setFocusAuto(_ on: Bool) throws` ;
    - `readFocusAuto() throws -> Bool`.
  - Implémenter ces trois méthodes dans `UVCCamera` par `set`/`get` existants.
  - `FakeCamera` :
    - mémorise `focusValue`, `focusAuto` (vrai par défaut), `focusCommands: [FocusCommand]` (`.value(Int)`, `.auto(Bool)`) et `failFocusReads` ;
    - chaque ordre passe par `checkSingleDriver` ;
    - une méthode `revertToAuto()` simule la caméra qui reprend l'autofocus d'elle-même.

  Une caméra réelle refuse « Focus absolute » tant que « Focus auto » vaut 1 : l'ordre manuel envoie toujours `setFocusAuto(false)` d'abord. C'est supposé (norme UVC) et à confirmer au banc. L'essai du 07/12 envoyait `auto 0` en premier et ne l'a donc pas mesuré.
- [x] **Étape 3 : débogage.** `ptzd uvc focus get` imprime `focus=<n> auto=<0|1>`. `ptzd uvc focus auto` remet l'autofocus. `ptzd uvc focus <0-100>` envoie l'autofocus à 0, puis la valeur. Mettre à jour `usage` et `arity` : la forme `focus` prend un argument, texte ou nombre. Pas de test : c'est une commande de banc, lancée par le contrôleur avec Djoko.
- [x] **Étape 4 : vérifier.** `(cd mac/ptzd && swift test)` : vert, avec les tests neufs comptés. Commit « ptzd : mise au point UVC (Focus absolute et Focus auto) ».

### Tâche 3 : netteté et balayage enchaîné (PTZCore, pur)

**Fichiers :** `Sharpness.swift`, `FocusSweep.swift`, `SharpnessTests.swift`, `FocusSweepTests.swift`.

**`Sharpness`** (fonctions pures, `Sendable`, sans isolation) :
- `zone(center:frameWidth:frameHeight:)` : un carré de 10 % de la largeur, centré sur le point, décalé pour rester dans l'image (jamais rogné) ;
- `measure(luma:width:height:bytesPerRow:zone:)` : réduit la zone par moyenne de blocs à l'échelle 640 × 360 (facteur `width / 640`, arrondi, au moins 1), puis rend la variance du laplacien à 4 voisins sur les points intérieurs, comme `nettete.py` et `mesure-focus.c`. Les chiffres de l'essai restent ainsi comparables aux seuils.

**`FocusSweep`** (`@MainActor`, `Scheduler` injecté, caméra par fermetures `setFocus`) :
- constantes : `step = 5`, `orderInterval = 0.066`, `chainDelay = 0.37`, `tail = 0.15` (attente après le dernier ordre, en plus du retard), `minPeak = 10`, `minContrast = 1.3` (seuils supposés, réglés au banc) ;
- `start()` : ordre 0, puis 5, 10, … 100, un toutes les `orderInterval` ; chaque ordre est daté par `scheduler.now` ;
- `measure(time:sharpness:)` : rattache la mesure à l'ordre actif à `time - chainDelay` ; une mesure datée d'avant le premier ordre plus `chainDelay` est écartée, ce sont les images d'avant ;
- fin, `tail` après le dernier ordre plus `chainDelay` :
  - courbe = médiane par réglage ;
  - pic = maximum affiné par une parabole sur ses deux voisins, puis arrondi et borné à 0…100 ;
  - échec `noDetail` si le pic est sous `minPeak`, ou si le rapport du pic à la médiane de la courbe est sous `minContrast` ;
  - échec `videoStopped` si moins de la moitié des réglages ont reçu une mesure ;
- `cancel()` : plus aucun ordre ni rappel, minuteries annulées ;
- résultat par fermeture : `.locked(value: Int, measures: Int, duration)` ou `.failed(reason)`. La pose de la valeur finale revient au contrôleur.

- [x] **Étape 1 : tests rouges.** `SharpnessTests` :
  - un damier net donne plus qu'un damier flou (moyenne 3 × 3), lui-même plus qu'une surface unie (≈ 0) ;
  - une zone au bord est décalée, pas rognée, et garde la même taille ;
  - une image 1920 × 1080 et sa réduction exacte en 640 × 360 donnent la même mesure à 1 % près ;
  - `bytesPerRow` plus grand que `width` (rembourrage de VideoToolbox) ne change pas la mesure.

  `FocusSweepTests`, avec un modèle de caméra fabriqué (pic gaussien connu, retard réel variable de 340 à 400 ms, une image toutes les 33 ms) :
  - `findsNearPeak` (pic à 42, largeur 4) → valeur dans 40…44 ;
  - `findsFarPeak` (pic à 11, largeur 12) → 8…14 ;
  - `orderCadence` : 21 ordres, 0 à 100, espacés de 66 ms ;
  - `discardsOldFrames` : des images d'avant ne déplacent pas le pic ;
  - `flatZoneFails` → `noDetail` ;
  - `noFramesFails` → `videoStopped` ;
  - `cancelStopsOrders` : aucun ordre ni résultat après `cancel()` (`FakeScheduler.pendingCount == 0`) ;
  - `durationUnderTarget` : du premier ordre au résultat, moins de 2,0 s en temps simulé ;
  - `latencyMismatch` : avec un retard réel de 400 ms pour 370 supposés, le pic reste à ±3 (essai 2).
- [x] **Étape 2 : code.**
- [x] **Étape 3 : mutations** (tests-djoko, règle 3). Commiter d'abord le travail, puis vérifier `git diff --stat` vide. Muter, une à la fois :
  - retirer la parabole ;
  - ignorer `chainDelay` ;
  - ne pas écarter les images d'avant ;
  - inverser le test de contraste ;
  - laisser partir un ordre après `cancel` ;
  - prendre la moyenne au lieu de la médiane.

  Chacune doit faire échouer au moins un test nommé.
- [x] **Étape 4 : vérifier et commiter.** `(cd mac/ptzd && swift test)`. Commit « ptzd : netteté d'une zone et balayage enchaîné ».

### Tâche 4 : lecteur du flux local (`FocusVideo`)

**Fichiers :** `Package.swift`, `Sources/FocusVideo/*.swift`, `Tests/FocusVideoTests/*`, `Sources/ptzd/FocusVideoCommand.swift`.

**À vérifier sur la machine avant le TDD** (plans-djoko, règle 1) :
1. Relever la structure réelle du flux de go2rtc, sans enregistrer d'image : `curl -s --max-time 3 'http://127.0.0.1:1984/api/stream.mp4?src=obsbot' -o <scratchpad>/flux.mp4`, puis lister les boîtes de premier niveau par un petit script (type, taille). Attendu : `ftyp`, `moov`, puis des paires `moof` + `mdat`. Noter si `trun` porte les tailles par échantillon et si `avcC` est dans `moov`. Le fichier relevé contient l'image de Djoko : il reste dans le scratchpad et se supprime après le relevé (corbeille).
2. Produire la fixture synthétique avec les mêmes réglages que go2rtc (`-c:v h264_videotoolbox -realtime 1 -g 30 -bf 0`, 640 × 360, 2 s, `testsrc2`), en mp4 fragmenté comme go2rtc (`-movflags frag_keyframe+empty_moov+default_base_moof`). Vérifier que sa liste de boîtes a la même forme que le relevé ; sinon, ajuster les options. Commiter la commande dans un commentaire du test, et le fichier dans `Tests/FocusVideoTests/Resources/mire.mp4` (quelques dizaines de Ko ; `ffprobe` doit montrer `testsrc2`, sans métadonnée personnelle).

**Composants :**
- `FMP4Demuxer` (pur, `Sendable`) : accepte des morceaux d'octets dans n'importe quel découpage, et rend :
  - les paramètres SPS et PPS de `avcC`, et la longueur des préfixes NAL ;
  - les échantillons (octets AVCC, image clé ou non).

  Il refuse une boîte de plus de 8 Mo, garde contre un flux hostile ou corrompu, et rend une erreur au lieu de planter.
- `H264Decoder` : `CMVideoFormatDescriptionCreateFromH264ParameterSets`, puis `VTDecompressionSession` en sortie `kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange`. Chaque image décodée remonte avec son plan Y (adresse, largeur, hauteur, `bytesPerRow`). Le décodeur se recrée quand les paramètres changent.
- `Go2rtcVideoReader` : il implémente le protocole `FocusVideoSource`, défini dans PTZCore à la tâche 5 (ou dès maintenant, s'il est réduit à son interface). Il :
  - ouvre l'URL bâtie depuis `PTZConfig.go2rtcAPI` et `streamName` (`/api/stream.mp4?src=<nom encodé>`) avec `URLSession` et un délégué de données ;
  - mesure la zone courante sur chaque image, sur la file du décodeur ;
  - publie `(temps monotone d'arrivée, netteté)` au fil principal, ainsi que l'état `opening`, `streaming(firstFrameDelay)` ou `stopped(reason)` ;
  - se rouvre 1 s après une fin ou une erreur tant qu'il est voulu ouvert : 1 s, puis 5 s, et un échec journalisé par minute au plus ;
  - `stop()` annule la tâche et vide le décodeur.

  La zone se change à tout moment ; une zone nulle ne mesure rien et ne fait que décoder.
- `ptzd focus-video [secondes] [x y]` : ouvre le lecteur seul, sans le service, et imprime :
  - le délai de la première image ;
  - la cadence et la netteté médiane de la zone ;
  - le processeur du processus (`getrusage`).

  Avec `--retard`, il envoie aussi des ordres UVC 0 ↔ 50, six sauts, et imprime le délai de chaque changement de netteté de l'image entière, au premier franchissement de 10 % comme `analyse-flux.py`. Il remet l'autofocus à la fin. C'est la commande qui remesure le retard au banc.

- [x] **Étape 1 : relevés ci-dessus**, notés dans le registre de l'espace du plan.
- [x] **Étape 2 : tests rouges.**
  - `FMP4DemuxerTests` :
    - fixture entière, puis découpée en morceaux de 1, 7 et 4 096 octets → mêmes échantillons ;
    - nombre d'images = 60 (2 s à 30 im/s, à vérifier par `ffprobe -count_frames`) ;
    - première image clé ;
    - boîte tronquée → rien de faux ;
    - boîte de 9 Mo annoncée → erreur.
  - `H264DecoderTests` : 60 images décodées de 640 × 360 ; luminance de la mire non uniforme (`Sharpness` > 0). Attente bornée à 5 s.
  - `Go2rtcVideoReaderTests`, avec un `URLProtocol` de test qui sert la fixture, sans réseau :
    - `streams` : 60 mesures et un état `streaming` ;
    - `reopenAfterEnd` : rouverture après la fin, avec une horloge injectée pour le délai ;
    - `stopCancelsTask` : plus aucune mesure après `stop`, et pas de seconde tâche ;
    - `urlHasNoCredentials` : URL sans `user` ni `password`, hôte 127.0.0.1 ;
    - `zoneChangeApplies`.
- [x] **Étape 3 : code.**
- [x] **Étape 4 : vérifier et commiter.**
  - `(cd mac/ptzd && swift test)`, en comptant les suites par cible : la nouvelle cible `FocusVideoTests` doit apparaître.
  - Commit « ptzd : lecteur du flux local de go2rtc (mp4 fragmenté, VideoToolbox) ».

### Tâche 5 : contrôleur de la mise au point et câblage

**Fichiers :** `FocusController.swift`, `PTZController.swift`, `PTZDaemon.swift`, `FocusCommand.swift`, `FocusControllerTests.swift`, `FakeFocusVideo.swift` ; `WebSocketServer.swift` relu seulement.

**`FocusVideoSource`** (PTZCore, `@MainActor`) : `open()`, `close()`, `zone`, `onMeasure`, `onStatus`. Il n'est ouvert que si (`remoteClients > 0` ou une recherche est en cours), ou dans les 30 s qui suivent.

**`FocusController`** (`@MainActor`) :
- états : `auto`, `searching`, `locked(value)`, `manual(value)`, `unavailable(reason)` ; publiés en 0…1 (valeur / 100) ;
- `focusAt(x, y, client)` :
  - refus `cameraAbsent` sans caméra ; refus `privacyActive` si la vie privée n'autorise pas le mouvement (fermeture `canOrder`, branchée sur `privacy.allowsTracking`) ;
  - sinon : annule la recherche en cours, ouvre le lecteur s'il est fermé, pose la zone et lance `FocusSweep` dès la première mesure (lecteur déjà ouvert : tout de suite) ;
  - sans image 3 s après le lancement : échec `videoStopped` ;
- fin de recherche : `setFocusAuto(false)` puis `setFocus(valeur)`, état `locked`, une ligne de journal (point, mesures, valeur, durée, issue). En échec : `setFocusAuto(true)`, état `unavailable(raison)`, et `uvcFailed` au client avec `FocusFailureText` ;
- `focusManual(v)` : annule la recherche, `setFocusAuto(false)`, `setFocus(round(v × 100))`, état `manual` ;
- `focusAuto` : annule, `setFocusAuto(true)`, état `auto` ;
- `remoteClientsChanged(n)` : `n > 0` ouvre le lecteur et annule le délai de 30 s ; `n == 0` arme 30 s, au bout desquels la recherche est annulée, l'autofocus remis et le lecteur fermé ;
- vie privée : à la demande d'entrée (`privacyRequested`), la recherche s'annule et l'autofocus est remis **avant** que l'entrée ne parte (même endroit que `exposure.abandonSession()`), puis l'état est `unavailable(.privacy)` tant qu'elle dure, et `auto` à la fin (`privacyEnded`) ;
- relecture : hors `auto`, toutes les 10 s, `readFocusAuto()`. À vrai, état `auto` et journal « La caméra a repris l'autofocus. ». Relue aussi au branchement, à la sortie de veille et à la sortie de la vie privée. Une lecture qui échoue garde l'état ;
- démarrage (`start`) : `setFocusAuto(true)` si la caméra est là. Au branchement : relecture ;
- arrêt (`shutdown`) : annule tout et remet l'autofocus. Appelé par le gestionnaire de SIGTERM (nouveau, `DispatchSource.makeSignalSource`, puis `exit(0)`) et par la fin du parent (`ParentWatcher`), avant `exit(0)`.

**`PTZController`** :
- `handle` aiguille `focusAt`, `focusManual` et `focusAuto` vers `FocusController` et remplace le cas provisoire de la tâche 1 ;
- `publish` ajoute `focus` ;
- `remoteClientsChanged`, `systemWoke`, `cameraPresenceChanged`, la demande de vie privée et `privacyEnded` le préviennent.

**`ptzd focus`** (`FocusCommand`, sur le modèle de `PairCommand`) : `ptzd focus at <x> <y>`, `ptzd focus manual <0-1>`, `ptzd focus auto`, `ptzd focus watch`. La commande envoie par `ws://127.0.0.1:<port>`, puis imprime chaque changement de `focus` avec l'heure locale, jusqu'à `locked`, `unavailable`, ou 10 s.

- [x] **Étape 1 : tests rouges** (`FocusControllerTests`, `FakeCamera`, `FakeScheduler`, `FakeFocusVideo` qui livre des mesures d'un modèle de caméra fabriqué). Les trajets, en nommant pour chacun le fait qui arrive en dernier (tests-djoko, règle 11) :
  - `focusAtLocks` : lecteur ouvert, `searching` puis `locked(0.40)` ; ordres `auto(false)` puis `value(40)` en dernier ;
  - `focusAtColdOpensReader` : lecteur fermé, ouverture, puis départ à la première mesure ;
  - `noFrames` : aucune mesure en 3 s → `unavailable(.videoStopped)`, autofocus remis, `uvcFailed` avec le texte partagé ;
  - `flatZone` → `noDetail` ;
  - `newPointWins` : un second `focusAt` à mi-balayage ; aucun ordre de la première recherche ensuite, résultat de la seconde ;
  - `manualReplacesLock`, `autoClearsLock` ;
  - `refusedDuringPrivacy` : `privacyActive`, aucun ordre à la caméra ;
  - `privacyDuringSearch` : entrée demandée en plein balayage ; recherche annulée, `auto(true)` avant tout ordre de vie privée (ordre relevé dans `FakeCamera` et `FakeAIRunner`) ;
  - `lastIPhoneLeaves` : `locked`, puis 0 iPhone et 30 s → `auto(true)`, lecteur fermé ;
  - `iphoneReturnsInTime` : 0 iPhone, 20 s, un iPhone revient, 30 s de plus → toujours `locked`, lecteur ouvert ;
  - `zeroAtStartWithoutLock` : 0 iPhone en `auto` → lecteur fermé après 30 s, aucun ordre ;
  - `cameraRevertedToAuto` : `locked`, `FakeCamera.revertToAuto()`, 10 s → `auto` publié ;
  - `rereadFailureKeepsState` ;
  - `presenceChangeRereads` : débranchement → `unavailable(.noCamera)` ; branchement → relecture et `auto` ;
  - `startupSetsAuto` ;
  - `shutdownSetsAuto` : `shutdown()` en plein balayage → `auto(true)` en dernier ordre.

  Pour chacun, mutation rapide de la protection (tests-djoko, règle 16).
- [x] **Étape 2 : code et câblage.** Puis `ptzd focus` et le gestionnaire de SIGTERM.
- [x] **Étape 3 : vérifier et commiter.**
  - `(cd mac/ptzd && swift test)` et `(cd Packages/NacelleProtocol && swift test)` : comptes de tests par cible, aucun avertissement (`swift build 2>&1 | grep -c warning:` → 0).
  - Commit « ptzd : mise au point au toucher (recherche, verrou, 30 s sans iPhone, vie privée) ».

### Tâche 6 : relecture, banc avec Djoko, report

- [x] **Étape 1 : relecture du prototype** (verification-djoko). Un relecteur Sonnet, sur une copie détachée au commit de la tâche 5, reçoit le diff `main..feat/mise-au-point` et les points de vigilance. Contrôles de risque nommés (plans-djoko, règle 7) :
  - comptage des appels UVC par `FakeCamera` sur les trajets de la vie privée ;
  - lecture de toutes les sorties de `FocusController.focusAt` et de ses appelants ;
  - `FMP4Demuxer` face à un flux tronqué.

  Rapport dans `.superpowers/sdd/mise-au-point-phase-1/revue.md`.
- [x] **Étape 2 : version de banc.** Construire PTZBot depuis la copie de travail, comme le banc de la caméra coincée : `.superpowers/camera-coincee/construire-banc.sh`, à rapprocher d'abord des changements faits depuis (plans-djoko, règle 13). Elle se range sous `~/Library/Caches/ptzbot-build/mise-au-point`. Djoko quitte PTZBot et lance la version de banc.
- [x] **Étape 3 : banc** (spec § 9, phase 1), Djoko prévenu avant chaque passage qui bouge l'objectif :
  1. `ptzd uvc focus get`, puis `ptzd uvc focus 50` **sans** `auto 0` préalable : la caméra accepte-t-elle l'ordre en autofocus ? Le noter, car la tâche 2 envoie toujours `auto 0` d'abord.
  2. `ptzd focus-video 10` : première image, cadence, processeur. Puis `--retard` : retard du lecteur de ptzd, comparé à 370 ms. Si l'écart dépasse 40 ms, régler `chainDelay` et refaire les tests de la tâche 3.
  3. Tasse devant, Djoko derrière : `ptzd focus at <tasse>` puis `ptzd focus at <visage>`, cinq fois chacun, lecteur ouvert. Lancer avant `ptzd focus watch` en tâche de fond, ou une première recherche, pour que le lecteur soit ouvert. Mesurer la durée par le journal, et le plan net par une image prise avec `mesure-focus` (`image`) après chaque recherche. Regarder au moins une image par passage, et relever pan et tilt au début et à la fin.
  4. Une recherche lecteur fermé : durée attendue ≈ 3,5 s.
  5. Maison ouverte sur l'iPhone pendant une recherche : aucune coupure (regard de Djoko, daté).
  6. PTZBot quitté pendant un verrou : `ptzd uvc focus get` après coup doit dire `auto=1`.
  7. Échec : viser un mur uni, attendre `unavailable(noDetail)` et l'autofocus remis.

  Une question par message à Djoko, en alternatives, avec un passage témoin (tests-djoko, règle 18).
- [x] **Étape 4 : arbitrages dans la spec.** Valeurs réglées (`chainDelay`, seuils), résultats du banc, écarts. Case « Phase 1 » cochée après le banc.
- [x] **Étape 5 : report sur `main`.** Rebaser ou fusionner `main` (d'autres sessions y poussent), relancer les vérifications, faire une relecture finale par Opus, puis pousser selon CLAUDE.md. L'entrée des notes de version reste sans numéro : la version (1.3.0) et la publication se décident avec Djoko.
- [ ] **Étape 6 : clôture** (plans-djoko, règle 20) :
  1. case de la feuille de route et contrôle Jalons ;
  2. inventaire de l'arbre ignoré de la copie ;
  3. remontée et copie soumises à Djoko ;
  4. suppression de l'espace SDD dans un appel à part.
