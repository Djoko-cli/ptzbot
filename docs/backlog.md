# Pour plus tard

Idées validées par l'usage, pas encore planifiées.

## Veille du Mac retardée par les captures ffmpeg de go2rtc (31/10/2026)

**Statut :** fait (05/11/2026), dans la 1.2.1. Banc des 01/11 et 05/11 (veille par le menu Pomme, puis 9 min de veille) : accusé de veille de PTZBot en 3,2 s puis 0,9 s ; plus aucun `ffmpeg timed out(30000 ms)` ni ligne PTZBot lente dans `pmset -g log` ; go2rtc gardé arrêté pendant les réveils sombres, relancé au vrai réveil (une veille demandée pendant le réveil est bien suivie) ; la caméra revient, la Webcam aussi dans Maison, le suivi IA reprend. Mesure de bout en bout : l'écart écran éteint → veille reste d'environ 29 s et le réveil sombre de 45 s, comme en 1.2.0 ; ffmpeg ne les fixait pas, la note de version le dit. La caméra se baisse pendant la veille (personne n'utilise son image) et se relève au lancement de go2rtc. Non essayé : capot fermé puis rouvert (le Mac sert capot fermé, sur un écran externe).

Diagnostic du 31/10 (lecture seule) : les deux producteurs `exec:` de go2rtc (capture vidéo et capture du micro, ffmpeg avfoundation) tournent en permanence, car Scrypted reste branché. **Chaque veille du Mac est retardée de 30 s** : `pmset -g log` montre, dans « Delays to Sleep notifications », le plus souvent exactement deux `ffmpeg timed out(30000 ms)` (ffmpeg n'acquitte jamais l'annonce de veille, macOS attend 30 s avant de passer outre). **Des ffmpeg s'accumulent** : à la veille la capture se fige (la caméra quitte le bus USB), go2rtc relance une paire de ffmpeg toutes les 30 s (`[exec] timeout`), qui restent bloqués pendant les réveils sombres ; go2rtc ne leur envoie que SIGTERM (`killsignal=15`), qu'un ffmpeg figé ignore, et le ménage du gardien les retire après 180 s et deux passages. On en a vu jusqu'à 12 dans une veille, avec l'alerte « Des captures ffmpeg sont bloquées ». `killtimeout` (SIGKILL) est exclu : jamais de SIGKILL sur un ffmpeg qui capture (spec B3 § 3.2).

Conception validée par Djoko (spec B3 § 15), prototypée sur la branche `fix/veille-go2rtc` pour la 1.2.1 : avant la veille, l'app arrête go2rtc par son superviseur (`pauseForSleep` : le gardien reçoit SIGTERM, go2rtc arrête ses ffmpeg, puis 4 SIGTERM à 1 s aux restants) et n'acquitte la veille qu'une fois le gardien sorti, **au plus tard après 20 s** ; au vrai réveil seulement (écrans allumés depuis 5 s), elle relance go2rtc (`resumeAfterSleep`), avec une nouvelle vérification toutes les 30 s pendant un réveil sombre. La Webcam est absente de Maison pendant la veille, comme avant. Les étapes s'écrivent dans `go2rtc.log` (`HH:mm:ss PTZBot : …`). Relecture du prototype : une caméra USB pas encore revenue à la reprise laissait go2rtc en échec (« Caméra OBSBOT absente ») ; la préparation réessaie désormais `cameraMissing` et `microphoneMissing` toutes les 2 s, 15 fois, avec son propre compte (la moitié « caméra » de l'entrée « `noPID` ou caméra absente au démarrage de session »).

Banc prévu : plus de `ffmpeg timed out(30000 ms)` dans `pmset -g log`, les lignes `PTZBot : …` autour d'une veille, d'un réveil sombre et d'un vrai réveil, la reconnexion de Scrypted, un capot fermé puis rouvert.

## Sensibilité du joystick

Un réglage dans l'app (par exemple lente, normale, rapide, ou un curseur) qui met à l'échelle les vitesses envoyées à `ptzd`. Le plafond reste celui de `ptzd` (pan 80, tilt 120).


## Une seule adresse pour le Mac

Ne plus saisir le nom Tailscale : l'app pourrait retenir l'adresse Tailscale du Mac reçue à l'appairage, ou joindre l'IP locale du Mac en 4G par le routage de sous-réseau de Tailscale (à vérifier : comment ce trafic arrive à `ptzd`, et TLS côté app pour cette adresse).

## Exposition automatique

**Statut :** fait (21/10/2026), dans la 1.2.0 (spec § 6.11) : par le SDK (`cameraSetExposureAbsolute`), l'utilitaire étant toujours chargé depuis la 1.1.1.

Un bouton dans l'app iOS, et dans le panneau du Mac, pour l'exposition automatique, à côté du bouton d'enregistrement. Le SDK OBSBOT expose le mode d'exposition (`cameraSetExposureModeR`), l'exposition sur le visage (`cameraSetFaceAER`), le verrouillage (`cameraSetAELockR`) et la correction d'exposition (`cameraSetPAEEvBiasR`). À vérifier d'abord : la commande UVC standard du mode d'exposition (`CT_AE_MODE`), que `ptzd` envoie déjà par IOKit pour la nacelle, éviterait le SDK et ses 4,2 s de lancement. Comportement voulu par Majid : **activé**, la caméra est en exposition automatique continue ; **désactivé**, elle revient au réglage fait dans OBSBOT Center. Il faut donc lire et retenir le réglage en place (mode, valeurs manuelles, correction) avant d'activer, puis le remettre à la désactivation, y compris après un redémarrage de `ptzd`.

## Licence de redistribution du SDK OBSBOT

Après B2, quand l'app sera présentable : demander à OBSBOT une licence pour **livrer `libdev.dylib` en binaire dans PTZBot.app**. L'app est gratuite et open source, et les en-têtes ne seraient pas redistribués. Avec cette licence, l'image disque marcherait dès l'installation, sans étape manuelle, et la question de livrer `obsbot-ai` dans B2 serait réglée.

À demander précisément :
- l'autorisation de re-signer la bibliothèque, ou de la charger avec la signature de l'éditeur ;
- l'attribution ;
- les versions et les mises à jour ;
- un éventuel usage commercial.

Garder l'installation manuelle par l'app comme repli. Claude peut rédiger la demande en brouillon ; Majid l'envoie.

## Rotation de obsbot-ai.log

Le journal `obsbot-ai.log` (sortie du SDK et de `obsbot-ai`, dans le dossier des journaux de `ptzd`) grossit sans limite. Depuis le mode résident, le SDK reste chargé jusqu'à 10 minutes après chaque activité : son bruit peut croître plus vite qu'avant. À mesurer au banc (croissance sur 10 minutes de mode résident) ; si elle est nette, faire tourner le fichier à une taille maximale (par exemple 1 Mo, en gardant une ou deux copies), au lancement de l'utilitaire plutôt qu'en cours d'exécution, pour ne pas couper une ligne que le SDK est en train d'écrire.

## Silence de comblement à la minuterie de ClipRecorder

Les fragments MP4 de l'enregistrement iOS ne se ferment que si la piste son avance. Sans son du tout (flux sans piste audio, interruption audio en cours d'enregistrement), le filet de sécurité des fragments ne joue plus : la finalisation normale reste complète, mais une app tuée ou une finalisation ratée perd ce qui suit la perte du son. Correction : la minuterie de `ClipRecorder` écrit elle-même du silence quand le son a plus de 0,5 s de retard, jusqu'à 0,25 s avant la dernière image, ancré sur `sessionStart`. Puis un mini-banc de synchronisation (claquement de mains) pour vérifier que le son réel reprend sans décalage.

## Voix de l'iPhone dans les vidéos du bouton rec

Pendant un enregistrement (bouton rec de l'app iOS), ajouter à la vidéo la voix captée par le micro de l'iPhone quand on maintient le bouton « parler » (spec `2026-10-09-parler-ios-design.md`), à la source, en plus du son de la caméra. Aujourd'hui, la voix n'y arrive qu'indirectement, par le haut-parleur du Mac capté par le micro de la caméra. À trancher : mixer les deux sons dans une seule piste AAC ou garder deux pistes, et le recalage dans le temps entre le micro de l'iPhone et le son reçu.

## Pincer pour zoomer sur la vidéo (app iOS)

**Statut :** fait (21/10/2026), dans la 1.2.0 : zoom de l'affichage jusqu'à 8×, déplacement à un doigt (image zoomée) ou deux doigts, double tap pour revenir à 1×, indicateur du facteur.

Un geste de pincement à deux doigts sur la vidéo pour zoomer **l'affichage seul**, sur l'iPhone (décision de Majid le 09/10) : un zoom numérique de la vue, sans ordre à la caméra, donc sans effet sur HomeKit ni sur les enregistrements. Avec un glissement à deux doigts pour se déplacer dans l'image zoomée, et un double tap pour revenir à l'image entière. Sans conflit avec le joystick ni avec le tap du mode épuré.

## Échec périmé dans l'état de talkd (relecture finale du 12/10, M1)

Un `failure` écrit par un ancien talkd (port occupé, puis Talkback éteint) reste dans `talkd-state.json` : aucun talkd ne réécrit le fichier tant que l'agent est désinscrit. Au rallumage, le panneau affiche « Arrêté : le port UDP est déjà utilisé » avant que le nouveau talkd ait démarré, et la relance automatique des 4 s ne se fait pas (elle ne vise que « Démarrage… »). Correction possible : ignorer un état dont `since` précède la dernière inscription, ou effacer le fichier à l'extinction. Cas rare : il faut un port occupé juste avant.

## PTZBot iOS sur TestFlight, puis l'App Store (décision de Majid, 12/10/2026)

Sous-projet à part, après le Developer ID (1.0.7) et B3. Certificat « Apple Distribution » et profil App Store créés par Xcode (signature automatique), fiche de l'app dans App Store Connect. Étape 1 : TestFlight pour les appareils de Majid (testeurs internes, sans relecture d'Apple). Étape 2, si décidée : App Store public, avec relecture d'Apple (l'app dépend d'un Mac et d'une OBSBOT : vidéo de démonstration probable), politique de confidentialité en ligne, étiquettes de confidentialité, déclaration de chiffrement (exemption standard TLS/WebRTC), question du nom et de la marque vis-à-vis d'OBSBOT.

## Utilitaire de capture de PTZBot (après B3, décision de Majid du 12/10/2026)

L'essai du 12/10 a montré que macOS attribue l'accès à la caméra au programme qui l'ouvre (ffmpeg de Homebrew), et non à PTZBot : la demande porte le nom « ffmpeg », et revient après chaque `brew upgrade ffmpeg`. Évolution proposée : un petit utilitaire signé dans PTZBot remplace les deux ffmpeg de capture (AVFoundation pour l'image et le son, VideoToolbox pour le H.264 matériel, AudioToolbox pour l'AAC), et écrit son flux sur sa sortie standard pour go2rtc (`exec:`). ffmpeg ne sert plus qu'à la conversion Opus, sans accès à la caméra. Avant tout, un essai de 5 minutes : un utilitaire rangé dans l'app est-il présenté sous le nom de l'app, ou sous le sien ? Le vrai travail est de retrouver la robustesse du pipeline actuel (son sans dérive, images clés, latence, caméra débranchée, coreaudiod).

## Publication : profil de notarisation vérifié d'avance, et une seconde tentative (13/10/2026)

Le 13/10 à 00:21, la répétition de la 1.1.0 a échoué à la notarisation : `notarytool` a répondu « No Keychain password item found for profile: djoko-notarisation » après dix minutes de tests et de compilation. Le profil n'avait pas été effacé : il est rangé dans le trousseau iCloud, sa lecture a échoué une fois (la synchronisation du trousseau iCloud était en activité à ce moment-là), et elle fonctionnait de nouveau une heure plus tard, sans que rien ait changé. **Cause trouvée** : l'économiseur d'écran démarre après 20 min d'inactivité, avec un verrouillage immédiat. Or le profil n'est lisible que session déverrouillée, et la répétition tournait depuis plus de 20 min sans que Majid touche au Mac. À faire : `publier.sh` lance la publication sous `caffeinate -d` (pas de mise en veille de l'écran, donc ni économiseur ni verrouillage) ; dans `outils/publication.py` : vérifier le profil dès le début (`notarytool history --keychain-profile …`), avant les tests et la compilation ; et si la soumission répond « No Keychain password item found », attendre quelques secondes et réessayer une fois avant d'échouer.

**Mise à jour du 13/10 (publication de la 1.1.0)** : `caffeinate -d` ne suffit pas. Il empêche la veille de l'écran, mais pas l'économiseur, qui a de nouveau verrouillé la session après 20 min et fait échouer la notarisation (code 69). Ce qui a marché : vérifier le profil avant de commencer (`notarytool history`), puis déclarer une activité de l'utilisateur toutes les minutes pendant toute la publication (`while true; do caffeinate -u -t 60; done` en arrière-plan), en plus de `caffeinate -di`. À intégrer dans `publier.sh`.

**Autre leçon du 13/10** : une copie neuve, sans cache, passe par des chemins que les répétitions ne voient jamais (téléchargement de go2rtc dans `build-helpers.sh`, où `"$GO2RTC_VERSION…"` cassait la compilation sous Xcode). À ajouter : une répétition depuis un clone neuf avant chaque publication, ou un test qui refuse dans les scripts un `$VAR` collé à un caractère non ASCII.

## Test « Ports réels » instable (13/10/2026)

**Statut :** fait (13/10/2026). Cause relevée : juste après la fermeture d'un serveur d'essai, la sonde reçoit `EADDRINUSE` pendant moins d'une milliseconde quand les suites qui lancent des programmes (lanceur launchd, supervision de ptzd, SDK) tournent en même temps. Correction : suite sérialisée, port vu libre avant l'essai, attente bornée de la libération.

Le test « Ports réels » de `Go2RTCPreparerTests` (PTZBotKit) échoue environ une fois sur dix dans la suite complète, déjà avant le lanceur launchd. Il ouvre de vrais ports : une course avec un autre test, ou un port éphémère repris entre deux étapes, est probable. À rendre déterministe.

## Lanceur launchd de go2rtc : suites de la relecture du 13/10

- **Attente de déchargement hors du MainActor** (I2 b) : quand un travail d'une session tuée vit encore, `LaunchdProcessLauncher` attend son déchargement sur le MainActor, 20 s au plus. Cas rare (le gardien sort dès que PTZBot meurt), mais l'interface se fige pendant ce temps. Correction : décharger pendant la préparation de go2rtc, hors du MainActor.
- **ffmpeg qui ignore SIGTERM** : vérifier, avec un faux go2rtc dont l'enfant ignore SIGTERM, que launchd ne le tue pas à la sortie du gardien ni au `bootout` (`AbandonProcessGroup` vrai), et chercher « stray » dans le journal de launchd.

## Onglet « SDK OBSBOT » : deux boutons pour les outils de développement (13/10/2026)

Quand les outils de développement d'Apple manquent, l'onglet montre deux boutons qui les installent : celui de la ligne d'état (repris de l'ancienne ligne du panneau) et celui du contenu (repris de l'ancienne fenêtre « SDK OBSBOT »). En garder un seul.


## Mineurs des relectures de B3 (13/10/2026)

Constats mineurs de la relecture finale n° 2 de `feat/b3` et des relectures précédentes, non corrigés pour la 1.1.0. Réglés pour la 1.1.0, donc absents de cette liste : la documentation de l'accès à la caméra, les tests « Ports réels » et le lien « Installer le SDK… » du panneau.

- **Fenêtre Réglages : hauteur relue au petit bonheur** (`mac/app/PTZBot/SettingsWindowController.swift`, `contentChanged`, `scheduleFit` et `fit`). La fermeture reçue de `onGeometryChange` jette la hauteur mesurée (`_ in`), et `fit` relit `fittingSize` dans une `Task`, jusqu'à cinq fois, parfois avant la mise en page : après l'apparition de l'encart d'import, d'un message d'erreur ou la fin d'une installation du SDK, la fenêtre garde sa hauteur (bas coupé ou vide). Correctif : transmettre la hauteur reçue (`{ height in controller?.contentChanged(of: tab, height: height) }`) et calculer le cadre à partir d'elle, largeur fixe de 460 ; plus de nouvel essai ni de `fittingSize`.
- **Fermer la fenêtre ne remet peut-être pas l'onglet SDK à zéro** (`mac/app/PTZBot/SDKView.swift`, `onDisappear`, et `SettingsWindowController.swift`, sans délégué de fenêtre). Avec `isReleasedWhenClosed = false`, SwiftUI ne garantit pas `onDisappear` : une archive choisie puis non autorisée reste affichée à la réouverture, avec un dossier d'extraction peut-être purgé. Correctif : `NSWindowDelegate.windowWillClose` → `if sdk.phase != .installing { sdk.reset() }`. Vérifier d'abord au banc : choisir une archive, fermer, rouvrir.
- **Libellés de la barre d'outils à la volée** (`SettingsWindowController.swift`, `refreshTitles`). Le code met bien à jour `NSTabViewItem.label` et `image` au changement de langue, mais rien ne prouve que `NSTabViewController` répercute ces changements sur les `NSToolbarItem` déjà créés. À vérifier au banc, fenêtre ouverte, en changeant la langue dans « Général » ; sinon, mettre à jour `toolbar.items[i].label` ou recréer les éléments.
- **Petit écran : onglet « Caméra » sans défilement ni limite de hauteur** (`SettingsWindowController.swift`, `fit` ne borne pas le cadre à `screen.visibleFrame` ; `mac/app/PTZBot/CameraSettingsView.swift`, hauteur fixe et fenêtre non redimensionnable). Avec l'encart d'import, l'onglet dépasse vraisemblablement un écran de 13 pouces : « Appliquer » et « Reprendre » sortent de l'écran. Correctif : mesurer d'abord, puis borner la hauteur à `visibleFrame` et placer la page dans un `ScrollView` au-delà.
- **Refus de l'accès à la caméra au nom de PTZBot** (`mac/app/PTZBotKit/Sources/PTZBotKit/Go2RTCPreparer.swift`, `CaptureDevices.swift`). La liste des caméras de PTZBot déclenche une demande d'accès au nom de PTZBot (banc du 13/10). Si elle est refusée, la liste peut devenir vide et go2rtc reste en « Caméra OBSBOT absente », sans nouvel essai ni renvoi vers la confidentialité (non vérifiable sur le Mac de Majid, qui a déjà accordé l'accès). Correctif : si la liste est vide et que `AVCaptureDevice.authorizationStatus(for: .video)` vaut `.denied`, rendre le blocage « Accès à la caméra refusé », avec le bouton déjà présent vers `Privacy_Camera` ; sinon, vérifier sur une session de test (ou `tccutil reset Camera` pour PTZBot seulement, avec l'accord de Majid) ce que montrent l'onglet et le panneau. Corriger aussi le commentaire de `CaptureDevices.swift`, qui dit que lister les appareils ne demande aucune autorisation.
- **Gardien : un SIGTERM entre `SIG_IGN` et l'inscription est perdu** (`mac/gardien/Sources/GardienCore/Gardien.swift`, début de `run`). Pour chaque signal, `signal(SIG_IGN)` précède l'inscription `EVFILT_SIGNAL`, et le commentaire dit pourtant qu'aucun ne peut se perdre. Sous launchd, un `bootout` peut tomber dans cette fenêtre. Correctif : inscrire d'abord, ignorer ensuite ; un signal reçu entre les deux tue alors le gardien avant tout lancement.
- **Sortie spontanée de go2rtc : les enfants hors de son groupe ne reçoivent rien** (`Gardien.swift`, `beginStop` et `noteChildren` : le relevé des enfants n'a lieu que dans `beginStop`, sur le délai dépassé et sur l'échec de kevent). Si go2rtc plante ou sort sur une erreur sans avoir reçu de signal, un ffmpeg lancé dans son propre groupe devient orphelin sans SIGTERM. Le cas n'existe que si go2rtc pose `Setpgid` (non vérifié) ; le test « sort de lui-même » ne couvre que le même groupe. Correctif : relever les enfants périodiquement, par un `EVFILT_TIMER` toutes les 2 s dans la boucle kqueue. **Statut :** fait (31/10/2026), dans la 1.2.0 (spec B3 § 3.2) : les enfants sont relevés à chaque passage du ménage (60 s) ; un ffmpeg lancé dans la dernière minute est repris par son empreinte, comme orphelin, au lancement suivant du gardien.
- **`noPID` ou caméra absente au démarrage de session : go2rtc reste en échec sans nouvel essai** (`mac/app/PTZBotKit/Sources/PTZBotKit/LaunchdProcessLauncher.swift`, `noPID` ; `Go2RTCSupervisor.swift`, traitement de `.blocked`, où seul `portBusy` est retenté ; `Go2RTCPreparer.swift`, `cameraMissing` et `microphoneMissing`). À l'ouverture de session, launchd peut mettre plus de 2 s à montrer le PID, ou la caméra n'est pas encore énumérée : l'état reste `failed(.launch)` ou « Caméra OBSBOT absente », et la caméra HomeKit reste coupée jusqu'à une bascule à la main. Correctif : traiter `.launch(noPID)` comme un arrêt inattendu (relance à 1 s, comptée dans les 5), ou retenter `cameraMissing` et `microphoneMissing` comme `portBusy`, avec le même compteur, au moins au premier lancement de la session. **Caméra et micro : prototypés pour la 1.2.1** (branche `fix/veille-go2rtc`, spec B3 § 15) : nouveaux essais toutes les 2 s, 15 fois, à chaque lancement, avec un compte à part de celui du port. **Caméra rallumée après les 30 s d'essais : faite (07/12/2026)**, après le banc du 07/12 (PTZBot lancé caméra éteinte, échec « absente » définitif) : `CaptureDeviceWatcher` écoute `AVCaptureDevice.wasConnectedNotification` et relance go2rtc depuis l'échec « absente » ; pendant cet échec, la pause de veille s'arme aussi (pas de relance au réveil sombre). Banc du 07/12, 18 h 38 : go2rtc relancé 3 s après le retour de la caméra, sans geste. **Statut :** fait (07/12/2026), dans la 1.3.0, pour la caméra et le micro. Reste `noPID`.
- **Le gardien attend encore les ffmpeg quand le superviseur l'arrête** (`Gardien.swift`, `orphanWait` de 5 s ; `Go2RTCSupervisor.swift`, `killDelay` de 15 s). Le pire cas du gardien (10 s pour go2rtc, puis 5 s pour les ffmpeg) atteint exactement `killDelay` : le superviseur peut envoyer SIGKILL au gardien pendant l'attente. Sans danger (les ffmpeg ont déjà reçu SIGTERM), mais le journal perd la ligne « laissé en vie » et l'arrêt est compté comme réussi. Correctif : porter `killDelay` à 16 s, ou ramener `orphanWait` à 4 s, puis aligner le délai de sécurité de « Quitter » et le § 13 de la spec. **Statut :** fait (31/10/2026), dans la 1.2.0 : `killDelay` porté à 16 s ; le gardien sort en 15 s au pire.
- **Lanceur launchd : un `bootout` tardif peut décharger le nouveau travail** (`LaunchdProcessLauncher.swift`, `cleanUp` ; `Go2RTCSupervisor.swift`, chien de garde après `.unkillable`). Quand le chien de garde abandonne un gardien que le `LaunchdJob` surveille encore, le rallumage fait sortir l'ancien ; son `processGone` s'exécute après le `bootstrap` du nouveau, lit le `print` du nouveau travail et le décharge (SIGTERM, plist supprimée, relance à 1 s). Correctif : un numéro de lancement dans le lanceur, partagé avec `JobContext` par un `Mutex` : le `cleanUp` d'un travail dépassé ne fait ni `bootout` ni suppression de plist.
- **Lanceur launchd : deux PTZBot se partagent le label** (`mac/app/PTZBot/PTZBotApp.swift`, `removeLeftoverInBackground` ; `LaunchdProcessLauncher.swift`, `unloadLeftover`). Un build de banc avec go2rtc éteint décharge le go2rtc vivant de l'app installée, qui relance au bout de 1 s ; avec go2rtc allumé des deux côtés, chaque `launch` décharge le travail de l'autre si la préparation passe. Correctif : ne retirer un travail resté chargé que si `print` ne montre pas de `pid` ; refuser avec un message clair si le gardien chargé vit encore et que son `--parent` est un processus vivant autre que `getpid()`.
- **Lanceur launchd : `SystemLaunchctl` attend sans délai, sur le MainActor** (`mac/app/PTZBotKit/Sources/PTZBotKit/LegacyAgent.swift`). Un `launchctl` qui ne rend pas la main fige l'app, et la borne de 2 s de `waitForGardien` ne tient plus, chaque sondage pouvant lui-même bloquer. Correctif : `finished.wait(timeout: .now() + 5)`, puis `process.terminate()` et un échec ; ajouter un test `@MainActor` de `SystemLaunchctl` avec `/usr/bin/true`.
- **Lanceur launchd : `bootstrap` juste après un `bootout`** (`LaunchdProcessLauncher.swift`). L'erreur 5 (« Input/output error ») est connue tant que launchd n'a pas fini de démonter le service ; `isLoaded` la couvre en grande partie. Correctif : deux ou trois nouveaux essais espacés de 200 ms sur un échec de `bootstrap`. L'erreur 5 est aussi celle d'une plist en quarantaine : un `xattr` de la plist le confirme ou l'écarte.
- **Plantage de go2rtc : faux rapport de plantage au nom du gardien** (`mac/gardien/Sources/gardien/main.swift`). Si go2rtc meurt par SIGSEGV, SIGABRT ou SIGBUS, le gardien se renvoie ce signal à lui-même et crée un rapport de plantage au nom de « gardien ». Correctif : pour ces signaux, `exit(128 + n)` ; garder la réémission pour SIGTERM, SIGINT et SIGKILL.
- **Deux boucles de lecture du panneau** (`mac/app/PTZBotKit/Sources/PTZBotKit/Go2RTCMonitor.swift`, `scheduleNextPoll` et `beginWatching`). Si le panneau se ferme puis se rouvre pendant une lecture en cours, la tâche en vol relance `scheduleNextPoll()` en même temps que `beginWatching()` : l'API et `ps` sont lus deux fois toutes les 2 s jusqu'à la fermeture suivante. Correctif : un numéro de séance, comme `generation` dans le superviseur.
- **Mot de passe RTSP retiré à chaque lancement tant que le yaml n'existe pas** (`mac/app/PTZBotKit/Sources/PTZBotKit/Go2RTCImport.swift`). Un nouvel utilisateur lit son mot de passe dans Réglages › Caméra, le recopie dans Homebridge et quitte sans allumer go2rtc : au lancement suivant, il a changé. Correctif : écrire le yaml, ou retenir le mot de passe, dès le premier tirage ; sinon, le dire dans l'onglet.
- **Orphelins invisibles au détecteur de coreaudiod** (`mac/app/PTZBotKit/Sources/PTZBotKit/Go2RTCHealth.swift`). Le détecteur ne compte que les descendants du gardien. Correctif : compter aussi les ffmpeg avfoundation de PPID 1 dont la sortie est `rtsp://127.0.0.1:<port RTSP>/` (signature de go2rtc), comme l'ancien watchdog.
- **`go2rtc.log` grandit sans limite** (niveau info, plus les lignes du gardien), comme `ptzd.log`. À surveiller au banc ; une rotation simple au lancement (au-delà de 10 Mo, renommer en `.1`) suffirait. **Statut :** fait (22/12/2026) pour `go2rtc.log`, pour la prochaine version (spec B3 § 16) ; `ptzd.log` grandit toujours sans limite.

## ffmpeg accrochés à une caméra débranchée, go2rtc vivant (13/10/2026)

**Statut :** fait (31/10/2026), dans la 1.2.0 (spec B3 § 3.2) : le gardien relève toutes les 60 s les ffmpeg de capture ; un ffmpeg de plus de 180 s, sans connexion établie vers le port RTSP à deux passages de suite, reçoit 4 SIGTERM à 1 s d'intervalle, jamais de SIGKILL. À l'arrêt de go2rtc, 4 SIGTERM à 1 s. Les orphelins d'un go2rtc précédent sont reconnus par l'empreinte exacte de leur source. Une alerte « Des captures ffmpeg sont bloquées » les distingue du blocage de coreaudiod. Validé au banc le 30/10 (orphelins, suspension) et le 31/10 (« Quitter » avec des ffmpeg figés).

Relevé par la session go2rtc (banc de débranchement du 09/10) : quand la caméra USB disparaît, go2rtc 1.9.14 relance la capture mais laisse en vie les deux anciens ffmpeg, accrochés au périphérique disparu, leur socket 8554 en CLOSED. Ils ne sortent qu'après plus de 3 SIGTERM (« hard exiting » de ffmpeg). Le gardien ne les voit pas : il n'agit qu'après la sortie de go2rtc, et n'envoie alors qu'un SIGTERM. Pistes : un nettoyage périodique des ffmpeg du groupe de go2rtc sans socket 8554 établie (SIGTERM répétés, jamais SIGKILL), ou plusieurs SIGTERM espacés à l'arrêt. À vérifier au banc de débranchement (essai encore ouvert dans le plan B3).

Conseil de la session go2rtc (règle de l'ancien watchdog, éprouvée le 09/10) : une vérification toutes les 5 min, dans le superviseur ou le gardien. Pour chaque ffmpeg du groupe de go2rtc, qui sort en RTSP vers `127.0.0.1:8554/<md5>`, vieux d'au moins 180 s, sans aucune connexion TCP 8554 `ESTABLISHED` (`lsof -nP -a -p PID -iTCP:8554` ; vu en CLOSED ou CLOSE_WAIT) : revérifier l'état, puis un SIGTERM par passage, jamais de SIGKILL. ffmpeg sort de lui-même au-delà de 3 signaux, soit environ 15 min après la première détection ; on peut resserrer à 3 ou 4 SIGTERM espacés de quelques secondes, mais seul le rythme de 5 min a été validé. Ne jamais viser un ffmpeg encore connecté. Code et tests de référence : les scripts de l'ancien watchdog de la session go2rtc (`list_avf_ffmpeg`, `rtsp_state`, `decide`, `terminate`).

## Voix de PTZBot iOS vers talkd par le backchannel de go2rtc (13/10/2026)

**Statut :** fait (31/10/2026), sans option de la génération (décision de Djoko du 31/10) : la voix de la Webcam dans Maison passe par le mode `udp://<IPv4 du Mac>:1986` du plugin Scrypted « go2rtc Intercom », qui envoie à talkd le même PCM que le `returnAudioTarget` de Homebridge (16 kHz, paquets de 640 octets) ; la voix de l'iPhone passe par ptzd depuis la 1.0.3. PTZBot, son yaml et go2rtc ne changent pas. La Webcam a quitté Homebridge pour Scrypted le 31/10.

La spec haut-parleur (§ 5.6) prévoyait une source `exec` avec `#backchannel=1` dans le flux `obsbot`, qui relaie la voix vers `udp://127.0.0.1:1986`. Le yaml est maintenant généré par PTZBot, qui ne connaît pas cette option ; seule voie actuelle : le « fichier personnalisé », qui retire tout le reste à la génération. Proposé : une option de la génération (Réglages › Caméra), puisque talkd est déjà dans l'app. Évolution de la spec B3, à décider.

Conseil de la session go2rtc : une option de la génération plutôt que le fichier personnalisé, soit une entrée de plus dans le flux `obsbot` : `exec:<ffmpeg> -f <format reçu> -i - -f s16le -ar 16000 -ac 1 udp://127.0.0.1:1986?pkt_size=640#backchannel=1#audio=<codec>`. Le format et le codec exacts sont à lire dans `pkg/pcm` de go2rtc 1.9.14 (`NewBackchannel`). Ce ffmpeg ne lit qu'un tuyau : il ne crée aucun client CoreAudio.

Second usage (28/10/2026) : faire passer la Webcam de Homebridge à Scrypted, pour retirer Camera-ffmpeg de Homebridge. Le haut-parleur de la Webcam dans Maison demande alors ce même backchannel vers talkd, donc la même option de la génération. Décision de Djoko du 28/10 : la Webcam reste dans Homebridge tant que l'option n'existe pas. Le plugin Scrypted « Intercom », déjà construit par la session go2rtc NAS pour d'autres caméras, devrait resservir tel quel pour relayer la voix de Maison vers ce backchannel.

## Vie privée V2 : OBSBOT Center et session du SDK toujours ouverte (19/10/2026)

Depuis la 1.1.1, ptzd garde l'utilitaire obsbot-ai chargé tant qu'il tourne avec le SDK, pour que l'entrée en vie privée prenne toujours le chemin rapide (décision de Djoko). Aucun mécanisme ne libère la session du SDK quand une autre app, OBSBOT Center par exemple, veut la caméra : il n'existe qu'un avertissement dans le journal. À vérifier au banc : OBSBOT Center reste-t-il utilisable PTZBot ouvert ? Sinon, prévoir une libération de la session (sur demande dans le panneau, ou à la détection d'OBSBOT Center), avec une vie privée qui reste protégée par l'inclinaison pendant ce temps.

## App iOS sans anglais (19/10/2026)

L'app iOS n'a pas de catalogue de textes : tous ses textes sont des littéraux français, dont ceux de la vie privée V2. Ajouter un catalogue (`Localizable.xcstrings`) avec l'anglais, comme sur Mac.

## Mineurs de la vie privée V2 (19/10/2026)

Constats mineurs de la relecture finale de `feat/vie-privee-v2` (m4, m6 à m9) et constats laissés ouverts par les relectures précédentes. Aucun n'est dangereux : les exigences (un seul pilote, retour à la position d'avant, affichage vrai, aucune sortie sans ordre) tiennent. m1 à m3 (docs) et m5 (`recordedPipes` réservé aux tests) sont réglés.

- **Relance silencieuse en boucle quand le SDK ne trouve pas la caméra** (m4 ; `mac/ptzd/Sources/PTZCore/ResidentAIRunner.swift`, `warmWatchdog` et la pause `noPrewarmUntil` ; `mac/ptzd/Sources/PTZCore/PTZController.swift`, `keepAIWarm`). Caméra présente en UVC mais introuvable pour le SDK (OBSBOT Center exclusif, SDK lent au démarrage de la vidéo) : toutes les 60 à 120 s, un utilitaire est lancé, cherche 10 s, puis sort en « introuvable ». Sans ordre en cours, ptzd n'écrit rien : seul `obsbot-ai.log` grossit. Correctif : une ligne au journal de ptzd à la première mort « introuvable » sans ordre, et au retour du « ready », avec une pause qui s'allonge (60 s, 5 min, 15 min).
- **Le toujours chaud n'est testé contre la pause du vrai lanceur qu'en partie** (m6 ; `mac/ptzd/Tests/PTZCoreTests/ResidentAIRunnerTests.swift`, `PTZControllerTests.swift`). `warmWatchdog` passe par le faux, qui n'a pas de `noPrewarmUntil`. Test à ajouter avec `keepWarm` et un contrôleur réel : utilitaire tué après « ready » sans avoir servi, aucune relance avant 60 s, relance au contrôle suivant.
- **Marge de 0,5 s inutile avant la reprotection rapide** (m7, vp5 M2 ; `mac/ptzd/Sources/PTZCore/PrivacyReconciler.swift`, bloc `afterWake` de `reconcile`). Après un réveil par un autre moyen, `afterWake` impose `riseMargin` même quand le chemin rapide n'envoie aucun ordre de position : la caméra filme 0,5 s de plus. Correctif : sauter la pause quand `fallbackCause() == nil`. Non fait ici : il touche la cadence de la séquence de réveil, à rejouer au banc.
- **Lecture UVC à la déconnexion d'un client pendant le mode natif** (m8, vp3 m7 ; `mac/ptzd/Sources/PTZCore/PTZController.swift`, `clientDisconnected` ; `mac/ptzd/Sources/PTZCore/MotionDriver.swift`, `clientDisconnected` et `stop`). L'iPhone pilote, active la vie privée, puis ferme l'app : `stop()` relit la position (`GET_CUR`) pendant le mode natif. Ce n'est pas un ordre (`lastSent == .stop` après l'arrêt de l'entrée), sauf si cet arrêt avait été refusé. Correctif : si `privacy.isActive`, seulement vider `lastMover`. Non fait ici : hors mode natif, l'arrêt doit rester possible (arrêt refusé, relance de l'arrêt), il faut donc distinguer le mode natif de l'inclinaison seule.
- **Pendant la sortie, l'affichage dit « objectif détourné »** (m9, vp2 m8 ; `mac/ptzd/Sources/PTZCore/PrivacyReconciler.swift`, `requestExit`, lignes 95-117 ; textes Mac et iOS). Dès que `privacy off` part, `mode == .tilt` et `reason == nil`, alors que la caméra remonte et filme à nouveau environ 0,3 s avant que ptzd lève la vie privée. Demandé par l'utilisateur et très court : acceptable. Une raison « sortie en cours » serait plus juste (nouvelle valeur de `PrivacyReason`, protocole et textes des deux apps).
- **Sortie native coupée par un débranchement : abandonnée sans réponse** (vp M3 ; `mac/ptzd/Sources/PTZCore/PTZController.swift`, `cameraPresenceChanged` et `privacy.abandonSession`). Au rebranchement, la vie privée est réappliquée : c'est sûr, mais la demande de sortie se perd sans un mot. Correctif : renvoyer `cameraAbsent` au demandeur.
- **Nouvel essai de la coupure du suivi IA (3 s) pendant le mode natif** (vp5 M3 ; `mac/ptzd/Sources/PTZCore/ControlTaker.swift`, `retryDelay`). Avec le chemin rapide, la caméra est en mode natif depuis environ 0,3 s quand le nouvel essai part : un ordre au SDK pendant le mode natif peut la réveiller. Rattrapé par `controlFinished` (relecture immédiate, reprotection), donc sans mensonge durable. À surveiller au banc avec le suivi IA allumé à l'entrée ; sinon n'envoyer ce nouvel essai que si la caméra n'est pas (peut-être) en mode natif.
- **Tests manquants de l'entrée et de la sortie rapides** (vp5 M6 a, c, d ; `mac/ptzd/Tests/PTZCoreTests/PrivacyReconcilerTests.swift`). (a) Entrée rapide avec le suivi IA allumé et l'utilitaire chaud : `tracking(false)` puis `privacy(true)` dans la file, aucun ordre UVC. (c) Zoom relu à ±1 (quantification) : renvoi superflu, non couvert. (d) `fastExitWitnessDisagrees` ne couvre que l'inclinaison ; rien pour un pan changé.

## Mineurs de l'exposition automatique (20/10/2026)

Constats mineurs de la relecture de `feat/expo-auto` laissés ouverts. Réglés (donc absents d'ici) : C1, I1, I2, M1 à M6 de la relecture. Restent les essais de banc B1 à B11 de la relecture, à faire avec une ligne de journal ptzd et obsbot-ai.log à l'écran.

- **Un échec d'exposition est muet sur l'iPhone** (M7 ; `ios/Nacelle/PTZ/PTZClient.swift`, `ios/Nacelle/App/AppModel.swift`). L'app ne garde que le code d'erreur de ptzd, pas son texte : quand l'activation ou le retour échoue, l'interrupteur repasse simplement à son état réel, sans message. Acceptable pour le prototype ; afficher le texte de ptzd (`ExposureFailureText`) dans le bandeau, comme les autres échecs.
- **Sémantique de `err 2` après `exposure set`** (M8 ; `mac/ptzd/Sources/PTZCore/ExposureReconciler.swift`, `applyAuto`). L'activation traite `sdkError` comme un refus certain et efface l'origine. Si le SDK rendait une erreur alors que le réglage a été appliqué, la caméra resterait en automatique sans retour possible. À confirmer au banc (B3) que `RM_RET_OK` ou l'erreur correspond bien à « appliqué » ou « pas appliqué », par une relecture après l'ordre ; rien à coder avant ce constat.
- **Le choix en attente ne survit pas à un redémarrage de ptzd** (suite de M2 ; `ExposureReconciler.persist`). Une activation demandée pendant la vie privée, ou avant la lecture du réglage, n'est écrite dans `state.json` qu'avec l'origine : un redémarrage de ptzd dans l'intervalle l'oublie, et l'interrupteur redit « désactivé ». Sûr (la caméra n'a pas bougé) mais pas fidèle à la demande ; un champ « activation en attente » dans `state.json` la retiendrait.

## Optimisations de latence du flux vidéo (demande de Djoko, 21/10/2026)

Réduire le délai entre la scène et l'image, dans l'app iOS (WebRTC) comme dans HomeKit (Scrypted depuis le 31/10, Homebridge avant).

**Prévu pour la 1.3.0** (décision de Djoko du 31/10/2026 : la 1.2.0 part sans la latence). La branche locale `feat/latence-ios` garde un diagnostic caché dans les réglages de l'app iOS (variantes, SDP, délais de `getStats`), pour la mesure.
- **Mesurer d'abord**, « de verre à verre » : la caméra filme un chronomètre affiché à l'écran du Mac, et l'iPhone ou Maison montre le même chronomètre filmé. Une photo des deux donne l'écart. Mesurer chaque maillon (capture et encodage ffmpeg, go2rtc, réseau local et Tailscale, lecture iOS, Homebridge).
- **Pistes côté capture** (yaml généré par PTZBot) : taille et cadence des images clés (`-g`), mode temps réel de VideoToolbox, profil et niveau H.264, `-fflags nobuffer`/`-flags low_delay` (déjà là), files d'attente (`-thread_queue_size`), débit et tampon (`-maxrate`, `-bufsize`).
- **Pistes côté go2rtc et WebRTC** : tampon de gigue et délai de lecture de WebRTC sur iOS (extension `playout-delay`), transport RTSP interne en TCP ou UDP, synchronisation du son qui peut retarder l'image.
- **Pistes côté HomeKit** : copie du flux H.264 au lieu d'un réencodage par Homebridge (camera-ffmpeg), tampons de son ffmpeg de Homebridge. Les réglages de Homebridge restent faits par Djoko.
- Chaque gain est mesuré avant et après, sans dégrader la stabilité (coreaudiod, ffmpeg accrochés) ni la qualité du son.

## Suivi IA perdu après une veille prolongée du Mac (demande de Djoko, 24/10/2026)

**Statut :** fait (31/10/2026), dans la 1.2.0 (spec nacelle § 6.4 bis) : le choix du suivi IA est retenu (`state.json`) et réappliqué au démarrage, au rebranchement, au réveil du Mac (après une lecture) et à la sortie de la vie privée ; relecture toutes les 30 s par l'utilitaire du SDK. Décision de Djoko du 31/10 : la relecture est symétrique, un suivi coupé hors de PTZBot (geste de la main, OBSBOT Center) après une lecture active est adopté comme coupé, au lieu d'être relancé ; seul un suivi perdu après un événement est relancé. Validé au banc (rebranchement, vie privée, joystick, suspension), puis sur la caméra le 31/10 avec la version de répétition 1.2.0 (345) : la coupure par geste de la main tient (« coupé hors de PTZBot (lu coupé après une lecture active), choix retenu « coupé » », puis plus aucune relance pendant 7 min).

Constat de Djoko : après une longue veille du Mac, le suivi IA ne revient pas, alors qu'il était activé avant la veille. La caméra a sans doute été réinitialisée (bus USB suspendu ou caméra rebranchée), et ptzd ne la remet pas en suivi : au branchement, il oublie le dernier ordre (`control.forget()`), au lieu de le réappliquer.

À faire :
- **retenir l'état voulu du suivi IA** (activé ou non), comme pour la vie privée et l'exposition auto, et le réappliquer au réveil du Mac (`SystemWakeWatcher`), au rebranchement de la caméra et au démarrage de ptzd, sauf si la vie privée est voulue ;
- **ajouter une relecture périodique** de l'état réel du suivi par l'utilitaire du SDK (toujours chargé depuis la 1.1.1), par exemple toutes les 30 s, sur le modèle de la relecture de la vie privée : si le suivi est voulu mais lu coupé, le relancer ; vérifier d'abord quel champ du SDK donne le mode IA de la Tiny 2 ;
- passer par la même file que la vie privée et l'exposition, la vie privée restant prioritaire ;
- au banc : veille du Mac d'une heure ou plus, suivi activé avant ; puis caméra débranchée et rebranchée, suivi activé.

## Caméra coincée tête baissée : gardien de ptzd et bouton Recentrer (demande de Djoko, 07/12/2026)

**Statut :** fait (07/12/2026), dans la 1.3.0, publiée le 08/12/2026 (décision de Djoko du 07/12 : pas de publication à part, la 1.3.0 attendait les autres sujets de ce backlog). Spec `docs/superpowers/specs/2026-12-07-camera-coincee-design.md`, banc § 10. Suites ouvertes : la caméra perd son alimentation sur le hub USB de l'écran (constat du banc, piste pour la cause de la panne) ; go2rtc qui restait sur « Caméra OBSBOT absente » quand la caméra revenait après plus de 30 s d'absence : corrigé dans la 1.3.0 (note de version, « Vidéo en direct et Maison repart quand la caméra revient »).

## Toucher pour faire la mise au point (app iOS, demande de Djoko, 02/11/2026)

**Statut :** fait (08/12/2026), dans la 1.3.0, publiée le 08/12/2026 : spec `docs/superpowers/specs/2026-12-07-mise-au-point-toucher-design.md`, phases 1 (ptzd) et 2 (app iOS) passées au banc (passage en 4G reporté par Djoko). Risque ouvert : l'autofocus figé, entrée ci-dessous.

Un toucher sur la vidéo de PTZBot iOS pour faire la mise au point sur ce point de l'image, comme dans l'app Appareil photo : un repère carré à l'endroit touché, puis la caméra fait le point. Sans conflit avec le joystick, le tap du mode épuré, le double tap et le pincement du zoom de l'affichage (geste à choisir : appui long, ou toucher en mode dédié).

Ce que le SDK offre, lu le 02/11 (à confirmer sur la caméra) :
- sur la Tiny 2 : la position du moteur de mise au point, avec l'autofocus actif ou coupé, et la mise au point sur visage ;
- la sélection d'une cible par un point ou un cadre de l'image n'existe que pour la Tail 2 et les modèles suivants, pas pour la Tiny 2.

À faire :
- **chercher d'abord une vraie mise au point sur une zone** pour la Tiny 2 : commandes UVC (région d'autofocus), OBSBOT Center, versions plus récentes du SDK ;
- à défaut, proposer à Djoko une approximation : toucher un visage pour la mise au point sur visage, ou une mise au point manuelle réglée par un curseur, avec retour à l'autofocus ;
- passer par ptzd, dans la même file que la vie privée, l'exposition et le suivi IA ; la vie privée reste prioritaire ;
- tenir compte du zoom de l'affichage : convertir le point touché dans les coordonnées de l'image entière.

## Autofocus de la caméra figé après un retour à l'autofocus (banc du 08/12/2026)

Au banc de la phase 2 de la mise au point au toucher, l'autofocus est resté figé deux fois après un retour à l'autofocus de ptzd (« Focus auto » relu à 1, l'image ne suit plus) ; seul un débranchement de la caméra l'a levé. Quatorze essais à un seul facteur ne l'ont pas reproduit (ordre UVC, durée en manuel, suivi IA, vie privée, fermeture de l'app, capture qui démarre) : intermittent, cause inconnue. Risque accepté par Djoko le 08/12 (spec, § 7).

À la prochaine occurrence, **avant de débrancher** :
- relire `ptzd uvc focus get` (version installée de PTZBot, `Contents/Helpers/ptzd`) et l'heure ;
- relever les journaux de ptzd et de go2rtc (`~/Library/Logs/obsbot-nacelle/`) sur les cinq minutes d'avant, et les gestes faits avant (appuis, fermeture de l'app, FaceTime, Maison) ;
- essayer l'autofocus par le SDK (l'instrument `obsbot-ai focus-auto` du banc, gardé hors du dépôt dans `.superpowers/autofocus-fige/`, avec le registre du banc et les scripts de suivi) et regarder si l'image suit ;
- puis seulement débrancher la caméra.

Pistes non éprouvées : un état du micrologiciel venu d'une chute d'alimentation (hub de l'écran, note de la caméra coincée) ; une combinaison de gestes plus longue que ceux rejoués.

## Plantage de go2rtc à la fermeture du lecteur de ptzd (08/12/2026)

Au banc du 08/12, au moment où ptzd fermait son lecteur du flux local (`/api/stream.mp4`, 30 s après le départ du dernier iPhone), go2rtc 1.9.14 a planté (« panic: runtime error: invalid memory address or nil pointer dereference », dans l'écriture du flux mp4 vers le client qui part) ; PTZBot l'a relancé en 1 s, la vidéo de Maison s'est coupée le temps de la reprise. Vu une fois sur les fermetures de la journée.

À faire :
- d'abord la version : comparer go2rtc 1.9.14 à la dernière publiée et chercher ce plantage dans son journal des changements et ses tickets ;
- sinon, côté ptzd : une fermeture qui ne laisse pas go2rtc écrire vers une connexion fermée (à concevoir, après lecture du code de go2rtc) ;
- go2rtc ne se change qu'avec l'accord de Djoko.

## Noms des services dans la barre des menus de PTZBot (demande de Djoko, 02/11/2026)

**Statut :** fait (07/12/2026), dans la 1.3.0, publiée le 08/12/2026 : fusionné sur main le 07/12/2026 (`aa77d95`, 477 tests et compilation de l'app verts). Largeur mesurée : le titre le plus long, « Vidéo en direct et Maison », fait 154 pt pour au moins 168 pt disponibles. Reste le coup d'œil au banc, en français et en anglais.

Le panneau de la barre des menus nomme deux lignes par le nom technique du service (`PanelView.swift`) : « Service ptzd » et « go2rtc ». Les remplacer par ce que fait le service, en français et en anglais (`Localizable.xcstrings`).

Libellés choisis par Djoko le 05/11/2026 :
- **ptzd** devient « Pilotage de la caméra » : les réglages du Mac lui-même (exposition, suivi IA, vie privée) passent aussi par ptzd, pas seulement l'iPhone, donc « Contrôle à distance » disait moins que ce qu'il fait ;
- **go2rtc** devient « Vidéo en direct et Maison » : plus court pour une ligne de menu, et « Maison » est le nom que l'utilisateur voit chez Apple, HomeKit étant le nom technique ;
- **Talkback** garde son nom.

À faire :
- appliquer les mêmes noms aux messages qui citent le service (« ptzd ne répond pas », « go2rtc s'arrête sans cesse : ouvrez le journal », etc.), en gardant le nom technique là où il aide au diagnostic : journal, info-bulle de la ligne ;
- traductions anglaises du même sens ;
- vérifier la largeur du panneau avec les nouveaux libellés, en français et en anglais.

## go2rtc relance ffmpeg sans fin quand la caméra est débranchée (constat du 22/12/2026)

**Statut :** correctif prêt le 22/12/2026 (spec B3 § 16), pour la prochaine version ; reste le banc (débrancher la caméra go2rtc en marche, puis la rebrancher).

Caméra absente du bus USB depuis le 19/12, go2rtc en marche : le NAS redemandait le flux toutes les 10 s environ, et chaque demande lançait un ffmpeg voué à l'échec ; `go2rtc.log` a atteint 48 Mo.

Suites, hors de PTZBot ou à étudier :
- espacer les nouvelles demandes côté NAS ;
- relever l'état du bus USB au moment où la caméra disparaît (piste : le hub de l'écran, voir la caméra coincée).
- alimentation (31/12/2026) : le port de l'écran donne 5 V et 0,9 A (relevé par Djoko), la Tiny 2 est donnée pour 5 V et 0,8 A (fiche d'OBSBOT) : la marge est mince. Elle est de plus reliée en USB 2 (480 Mb/s, constaté), où la norme ne garantit que 0,5 A ; on ne sait pas si le port bride alors le courant. Cause des coupures toujours supposée : essai à une variable, la caméra sur une autre alimentation, avec les gestes du banc du 07/12.

## Raccourci clavier pour Recentrer, et libellé « NVR » (demande de Djoko, 30/12/2026)

**Statut :** codé le 30/12/2026, pour la prochaine version ; reste le banc, commun avec celui de la caméra débranchée.

- **Raccourci global** de « Recentrer », choisi dans Réglages › Général, vide au départ, rappelé à côté du bouton du panneau. `RegisterEventHotKey` (Carbon) : la seule voie sans l'autorisation « Accessibilité ». Pas de bibliothèque : les textes suivent la langue choisie dans PTZBot.
- macOS accepte d'enregistrer un raccourci qu'il utilise déjà, ⌘Espace compris (constaté, macOS 27.2) : PTZBot compare lui-même à `CopySymbolicHotKeys`. Cette liste ne dit pas tout (⌃⌘Q, ⌃⌘F, ⌥⌘H y manquent) : une petite liste de raccourcis communs aux apps la complète. Le raccourci d'une autre app, lui, ne se voit pas : les deux réagissent.
- **« Vidéo en direct et Maison » devient « Vidéo en direct et NVR »** : PTZBot envoie l'image à l'iPhone et à l'enregistreur, qui la donne à Maison. L'info-bulle le dit ; « NVR » remplace aussi « HomeKit » dans la confirmation de « Quitter » et dans l'avertissement d'« Appliquer ». De même dans les demandes d'accès à la caméra et au micro (31/12/2026).

## Image « Vie privée activée » dans le flux vidéo (demande de Djoko, 31/12/2026)

**Statut :** codé le 31/12/2026, refait le 01/01/2027 (spec B3 § 17 et § 18), pour la prochaine version ; reste le banc, commun avec les deux sujets précédents.

La caméra se réveillait pendant la vie privée à chaque réorganisation des écrans du Mac : elle est maintenant fermée, avec son micro, tant que la vie privée est demandée, et ptzd relit son état dès que les écrans changent.
