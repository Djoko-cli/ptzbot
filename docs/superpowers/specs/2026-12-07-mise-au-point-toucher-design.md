# Mise au point au toucher (PTZBot iOS et ptzd)

Date : 07/12/2026. Conception validée en conversation avec Djoko (05/11, puis 07/12).

## Feuille de route

- [x] Phase 1 : mesures et socle ptzd (mise au point UVC, lecteur du flux local, recherche par contraste, messages du protocole)
- [x] Phase 2 : app iOS (appui long, carré jaune, badge « VERROUILLAGE AF », réglette et son réglage)

## 1. Intention

Djoko veut faire la mise au point de la Tiny 2 depuis l'iPhone **comme dans l'app Appareil photo** : un appui long sur l'image, un carré jaune là où le doigt s'est posé, la caméra fait le point sur cette zone et le garde, avec le badge « VERROUILLAGE AF ». En plus, une réglette de mise au point manuelle avec un bouton « A », qu'il affiche ou masque dans les Réglages de l'app.

Pour Djoko, l'expérience native prime : l'interface reprend celle de l'Appareil photo, et la recherche doit être assez rapide pour ressembler à une mise au point, pas à un réglage.

**Buts** : viser un point de l'image ; garder la mise au point tant qu'on la veut ; revenir à l'autofocus d'un geste ; régler la distance à la main.

**Non-buts** : la mise au point depuis le panneau Mac ou Maison ; le verrouillage de l'exposition (AE), qui a son propre bouton ; la mise au point sur visage.

**Anti-buts** :
- une caméra laissée en mise au point figée pour FaceTime ou Maison après la fermeture de l'app ;
- un geste existant (toucher, double toucher, pincement, joystick) qui change de sens ;
- un pompage de plusieurs secondes à chaque appui.

## 2. Constats

| Fait | Statut |
|---|---|
| La Tiny 2 n'accepte aucune mise au point sur un point ou une zone : pas de « Region of Interest » UVC (`bmControls = 0x023e3e`), commande cachée du SDK `cameraSetUserFocusPos` acceptée puis ignorée, OBSBOT Center ne l'envoie pas à ce modèle. | Constaté le 05/11 (essai témoin, `.superpowers/center-2.0.14/recherche-mise-au-point.md`). |
| La caméra expose en UVC « Focus absolute » et « Focus auto ». | Constaté (`bmControls`, spike du 05/10). |
| Par le SDK, la mise au point manuelle va de 0 à 100 (pas 1). Au réglage 0, un visage à environ 2 m est net ; au réglage 50, une tasse à environ 30 cm. | Constaté le 05/11 (essai 3). |
| La netteté par zone (variance du laplacien sur la luminance) distingue deux plans : le plan flou tombe à 1 à 13 % de sa netteté maximale. | Constaté le 05/11 sur des images brutes ; constaté le 07/12 sur le flux H.264 de go2rtc (premier essai) : visage net à 12, tasse à 28, chacun à environ 30 % au réglage de l'autre. Un sujet proche a un pic étroit (logo net à 40, 5 % à 30 et 9 % à 50) : pas de 5 au plus. |
| Retard entre l'ordre et la première image changée, à 30 im/s en 1080p (caméra, encodeur, go2rtc, décodage) : 344 à 402 ms avec ffmpeg ; **325 à 339 ms avec le lecteur de ptzd** (constante `chainDelay` = 0,33 s). | Constaté le 07/12 (14 sauts avec ffmpeg, 6 avec `ptzd focus-video --retard`) ; non mesuré à 25 ou 15 im/s. |
| Lecteur de ptzd sur le vrai flux : première image 0,67 s après l'ouverture, 30 im/s, 3 % d'un cœur. | Constaté le 07/12 (`ptzd focus-video 10`). |
| Recherche au toucher par ptzd : 1,83 à 1,99 s lecteur ouvert, 2,5 à 2,8 s lecteur fermé ; dix recherches sur dix au bon plan (gourde à 25-26, visage à 5-6) ; une zone sans détail échoue en 1,9 s, autofocus remis. | Constaté au banc le 08/12 (`ptzd focus at`, images jugées). |
| Pendant une recherche, la vidéo de Maison continue (floue, puis nette). | Constaté au banc le 08/12 (regard de Djoko). |
| En autofocus, la Tiny 2 accepte un ordre « Focus absolute » (code 0, valeur relue) mais ne bouge pas l'objectif : couper « Focus auto » d'abord est nécessaire. | Constaté le 07/12. |
| L'app iOS affiche l'image entière, sans rognage (`videoContentMode = .scaleAspectFit`, `VideoZoom.swift`). | Constaté dans le code. |
| En autofocus, la position relue par le SDK est périmée (elle rend la dernière valeur manuelle). | Constaté le 05/11. |
| « Focus absolute » en UVC : 0 à 100, pas de 1, défaut 0 ; « Focus auto » défaut 1. Les ordres UVC sont suivis d'effet, sans ouverture exclusive, ptzd et go2rtc en marche. | Constaté le 07/12 (GET_MIN, GET_MAX, GET_RES, GET_DEF, essais). |
| L'objectif passe d'un réglage à l'autre en une image (33 ms au plus), même de 0 à 100. | Constaté le 07/12. |
| Un balayage enchaîné (un ordre toutes les 66 ms, chaque image rattachée à l'ordre envoyé 370 ms avant) trouve le même réglage net qu'un balayage lent, à ±3 près ; à ±3 du pic, la netteté reste à 86-100 %. | Constaté le 07/12 (essai 2 : pas de 5 en 66 ms, de 5 en 100 ms, de 10 en 100 ms). |
| Le flux mp4 de l'API de go2rtc donne sa première image 1,5 à 2 s après l'ouverture. | Constaté le 07/12 (ffmpeg). |
| Décodage du flux 1080p : environ 14 % d'un cœur en logiciel, 6 % par VideoToolbox (ffmpeg, réduction à 640 × 360 comprise). | Constaté le 07/12 ; à remesurer avec le lecteur de ptzd. |
| go2rtc encode en H.264 (`h264_videotoolbox`), une image clé par seconde, sans image B, et son API écoute sur 127.0.0.1 sans mot de passe ; le flux est préchargé. | Constaté (`Go2RTCConfig.swift`). |
| Quand go2rtc est éteint, il n'y a pas de flux local à lire. | Constaté (même fichier). |
| Rendu par l'ordre UVC « Focus auto », l'autofocus suit de nouveau la scène (objet de 30 cm à 1 m) dans quatorze essais ; deux fois, il est resté figé avec « Focus auto » relu à 1, et seul un débranchement de la caméra l'a levé (ni l'ordre UVC, ni l'autofocus du SDK). Cause inconnue : ni l'ordre UVC, ni la durée en manuel, ni le suivi IA, ni la vie privée, ni la fermeture de l'app, ni une capture qui démarre ne le reproduisent seuls. | Constaté au banc de la phase 2, le 08/12 (registre de la phase 2, `banc.md`). |
| La fermeture du lecteur de ptzd (`/api/stream.mp4`) a fait planter go2rtc 1.9.14 (accès mémoire invalide en écrivant vers le client qui part) ; PTZBot l'a relancé en 1 s. | Constaté une fois le 08/12 (journal de go2rtc). |

## 3. Approches

- **A. Netteté jugée sur le Mac, par ptzd**, qui lit le flux local de go2rtc. **Retenue par Djoko** : boucle courte, même vitesse à la maison et en 4G, l'iPhone n'envoie que le point touché.
- B. Netteté jugée sur l'iPhone, pas à pas par le réseau : écartée, chaque pas attend un aller-retour plus la latence vidéo (4 à 6 s de pompage).
- C. ptzd ouvre lui-même la caméra : écartée, second accès caméra et risque de changer le format réglé par ffmpeg (vidéo de Maison coupée).

## 4. Ce que perçoit l'utilisateur (exigences mesurables)

Sur la vidéo de l'app iOS :

1. **Appui long** (0,5 s, doigt immobile à moins de 10 pt) : le carré jaune apparaît sous le doigt **avant 100 ms** après la reconnaissance, un peu plus grand, puis se resserre. Il pulse pendant la recherche.
2. La recherche finit **en 2 s au plus** (cible ; la phase 1 mesure ce qui est possible et la spec est corrigée si la mesure la contredit). À la fin, le carré se fige et le badge **« VERROUILLAGE AF »** apparaît en haut, au centre, en jaune.
3. Le carré s'estompe 2 s plus tard ; le badge reste tant que la mise au point est verrouillée.
4. **Retour à l'autofocus** : toucher le badge, toucher le « A » de la réglette, ou **30 s** sans aucun iPhone connecté à ptzd (fermeture de l'app, perte du réseau ; choix de Djoko du 07/12). Le badge disparaît **avant 0,5 s** après la réponse de ptzd.
4 bis. **Le verrou tient quand l'image bouge** (choix de Djoko du 07/12, comme le verrouillage AE/AF de l'Appareil photo) : joystick, zoom de la caméra, Recentrer, suivi IA ne le libèrent pas. Seuls le badge, le « A », un nouvel appui long, la réglette ou les 30 s sans iPhone le changent. Si la caméra reprend l'autofocus d'elle-même (veille, sortie de la vie privée, redémarrage), la relecture de ptzd le voit et le badge disparaît.
5. Un nouvel appui long pendant une recherche l'annule et en lance une autre, au nouveau point.
6. **Échec** (zone sans détail, trop sombre, flux absent) : le carré clignote deux fois, puis la caméra revient à l'autofocus et une ligne s'affiche dans le bandeau d'état : « Mise au point impossible sur cette zone. » ou « Mise au point au toucher indisponible : vidéo arrêtée sur le Mac. ».
7. Le toucher simple (mode épuré), le double toucher (image entière) et le pincement gardent leur sens. Avec le zoom de l'affichage, le point touché est converti dans les coordonnées de l'image entière. Un appui long dans les bandes noires autour de l'image est ignoré (mon choix).
8. Pendant la vie privée : l'appui long et la réglette sont sans effet, comme le joystick (`privacyActive`).

**Apparence** (maquette validée le 07/12) :
- carré jaune système (`Color.yellow` d'iOS), environ 70 pt, cadre fin avec un petit trait au milieu de chaque côté ;
- badge jaune, texte foncé : « VERROUILLAGE AF » (l'app iOS n'a pas encore d'anglais, voir le backlog) ;
- réglette verticale jaune à gauche de celle du zoom : icône montagne en haut (loin), fleur en bas (près), bouton « A » au-dessus, entouré quand l'autofocus est actif.

**Réglette** :
- affichée seulement si le réglage « Réglette de mise au point » est activé dans les Réglages de l'app (désactivé par défaut) ;
- la bouger met la caméra en mise au point manuelle à cette valeur, remplace un verrou du toucher et affiche le badge ;
- elle suit la valeur trouvée par une recherche au toucher.

## 5. ptzd

**Mise au point UVC** : nouveaux ordres « Focus absolute » et « Focus auto » dans `UVCCamera` / `UVCPayload`, à côté de la position et du zoom. La plage UVC, 0 à 100 (GET_MIN et GET_MAX lus le 07/12), est fixée dans le code et ramenée à 0…1 pour le protocole (0 = loin, 1 = près) ; une valeur relue hors plage est bornée. Pas de repli par le SDK : la Tiny 2 suit les ordres UVC (essai du 07/12), et la fonction ne dépend donc pas d'`obsbot-ai`.

**État réel** : tant que la mise au point n'est pas automatique, ptzd relit « Focus auto » en UVC toutes les 10 s (au rythme du gardien, sans dépendre de lui ni d'`obsbot-ai`) et après chaque événement (réveil du Mac, branchement, sortie de la vie privée) ; l'état publié suit la lecture, jamais l'ordre seul. En autofocus, la position relue n'est pas fiable (constaté le 05/11, et en UVC le 07/12) : seul le mode compte.

**Démarrage et arrêt de ptzd** (mon choix) : autofocus remis au démarrage et à l'arrêt propre, pour qu'un Mac quitté ne laisse jamais la caméra figée.

**Lecteur du flux** (décision de Djoko du 07/12, après le premier essai) : ptzd lit le flux de go2rtc **tant qu'un iPhone authentifié est connecté**, et le ferme 30 s après le départ du dernier, avec le retour à l'autofocus. Une recherche demandée lecteur fermé (commande de débogage du Mac, ou première recherche après 30 s sans iPhone) l'ouvre, et elle dure alors environ 1 s de plus (2,5 à 2,8 s mesurés au banc du 08/12). Lecteur natif dans ptzd (mon choix de constructeur) : le mp4 fragmenté de l'API (`/api/stream.mp4`, 127.0.0.1, sans mot de passe) lu en HTTP, décodé par VideoToolbox, sans ffmpeg (PTZBot n'en fournit pas). Contraintes : aucun mot de passe dans une adresse ni dans le journal ; un flux coupé (go2rtc relancé, veille) se rouvre seul tant que la condition d'ouverture tient.

**Recherche** :
- zone jugée : le carré, environ 10 % de la largeur de l'image, autour du point ;
- balayage enchaîné sur toute la plage, par pas de 5, un ordre toutes les 66 ms (≈ 1,4 s) ; chaque image est rattachée à l'ordre envoyé un retard plus tôt (370 ms mesurés, constante réglable), puis le pic est affiné par une parabole ; durée attendue ≈ 1,9 s lecteur ouvert. L'image passe du net au flou pendant le balayage, comme l'Appareil photo qui cherche ;
- échec si la meilleure netteté reste sous un seuil (pic < 10, ou pic < 1,3 × la médiane de la courbe, à l'échelle 640 × 360 : une feuille blanche échoue, le bord d'un rideau au loin verrouille, banc du 08/12), ou si le flux ne donne pas d'image (rien en 3 s, ou moins de la moitié des réglages mesurés) ;
- à la fin : mise au point manuelle à la meilleure valeur, état publié « verrouillée ».

**Arbitrage** :
- la vie privée prime : une recherche en cours s'arrête, la caméra revient à l'autofocus, les ordres de mise au point reçoivent `privacyActive` ;
- une seule recherche à la fois ; le dernier appui gagne ;
- le gardien de la caméra coincée et le suivi IA continuent ; un suivi qui déplace la caméra pendant une recherche peut fausser la mesure : c'est accepté (le verrou se refait d'un appui) ;
- plus aucun iPhone authentifié connecté pendant 30 s : retour à l'autofocus ; un iPhone qui revient avant annule le délai.
- la raison « vidéo arrêtée sur le Mac » vient du lecteur : aucune image depuis son ouverture (ou depuis 3 s) quand la recherche démarre ; l'app ne masque pas l'appui long à cause de go2rtc (mon choix). Elle ne le masque que face à un ptzd trop ancien.

**Journal** : une ligne horodatée par recherche (point, nombre de mesures, meilleure valeur, durée du balayage, issue), et une ligne quand les 30 s sans iPhone rendent la caméra à l'autofocus.

## 6. Protocole (`NacelleProtocol`)

- Messages client : `focusAt(x, y)` (point dans l'image entière, 0…1), `focusManual(value)` (0…1), `focusAuto`.
- État publié : `focus` = `auto`, `searching`, `locked(value)`, `manual(value)` ou `unavailable(raison)` ; champ optionnel, comme `autoExposure`, pour qu'un ancien client l'ignore.
- Un ptzd plus ancien qui ne connaît pas ces messages : l'app masque l'appui long et la réglette.

## 7. Risques

| Risque | Statut | Parade |
|---|---|---|
| L'objectif met longtemps à bouger : la recherche dépasse 2 s. | Écarté le 07/12 : l'objectif bouge en une image ; le retard de la chaîne domine. | Balayage enchaîné ; ouverture du lecteur avant l'appui (décision de Djoko). |
| Le retard de la chaîne change avec la cadence (25 ou 15 im/s). Au-delà d'un demi-pas (33 ms) d'écart avec `chainDelay`, le pic trouvé glisse d'un réglage (5), soit une perte de netteté sensible de près. | Supposé pour les autres cadences ; la sensibilité est constatée en test (+40 ms → pic hors de ±3). | Banc à la cadence de Djoko (30 im/s) ; plus tard, si besoin, retard calibré à chaque recherche sur le premier saut. |
| Le décodage continu, tant qu'un iPhone est connecté, charge le Mac. | Supposé faible (6 % d'un cœur par VideoToolbox avec ffmpeg). | Mesure au banc avec le lecteur de ptzd. |
| La mise au point UVC contrarie go2rtc (flux coupé, image figée). | Supposé. | Essai en phase 1, Maison ouverte pendant la recherche. |
| Le suivi IA bouge la caméra pendant la recherche. | Supposé. | Accepté (§ 5) ; à observer au banc. |
| L'autofocus reste figé après un retour à l'autofocus (anti-but : caméra figée pour FaceTime ou Maison). | Constaté deux fois le 08/12, intermittent, cause inconnue (§ 2). | Risque ouvert, accepté par Djoko le 08/12 : protocole de relevé et instruments prêts (backlog) ; en attendant, débrancher la caméra rétablit l'autofocus. |
| La fermeture du lecteur de ptzd fait planter go2rtc 1.9.14 (vidéo de Maison coupée environ 1 s). | Constaté une fois le 08/12. | Tâche au backlog : version de go2rtc d'abord, puis fermeture du lecteur côté ptzd. |

## 8. Ce qui reste au constructeur

L'algorithme exact (pas, nombre d'images par mesure, seuil), le choix RTSP ou HTTP pour le flux local, la forme des messages dans le codec, la disposition fine de la réglette, les animations exactes du carré dans les limites du § 4.

## 9. Bancs (avec Djoko)

- **Phase 1, premier essai, avec point de décision** (mon choix, après la relecture de constructeur) : sur le vrai flux de go2rtc, mesurer que la netteté distingue encore les deux plans, la latence de la chaîne et le temps de l'objectif, puis estimer la durée d'une recherche. Si la cible de 2 s ne tient pas, ou si la netteté ne distingue plus les plans, revenir vers Djoko avant tout le reste.
- **Phase 1, premier essai : fait le 07/12** (`.superpowers/essai-mise-au-point/flux/resultats.md`, local) ; les deux critères tiennent, décision du lecteur prise avec Djoko.
- **Phase 1, banc fait le 08/12** (registre de la phase) : tous les passages ci-dessous tiennent ; retour à l'autofocus vérifié à 30 s sans iPhone et à l'arrêt de PTZBot (SIGTERM). Déroulé prévu :
- **Phase 1, ensuite** : retard et première image remesurés avec le lecteur de ptzd ; recherche lancée par une commande de débogage de ptzd sur deux plans éclairés (tasse devant, Djoko derrière), cinq fois sur chaque plan lecteur ouvert, et une fois lecteur fermé, durée et plan net relevés par l'image ; Maison ouverte pendant la recherche, sans coupure ; processeur du lecteur relevé.
- **Phase 2** : sur l'iPhone, à la maison puis en 4G : appui long sur chaque plan, badge, retour à l'auto par le badge, par le « A » et par la fermeture de l'app (FaceTime ensuite, en autofocus) ; zoom de l'affichage à 3× ; vie privée ; réglette affichée et masquée.
- **Phase 2, banc fait le 08/12 à la maison** (registre de la phase 2) : appui long sur deux plans (verrous 0,39 et 0,05, recherches de 1,83 à 1,86 s), carré, badge, retour par le badge et par le « A », réglette, zoom de l'affichage (point juste à environ 3×), vie privée, gestes d'avant inchangés (appui long dans une bande noire, doigt tenu puis pincement), paysage pendant un enregistrement : tous tenus. Fermeture de l'app puis FaceTime : autofocus revenu dans trois passages, resté figé dans deux (§ 2, § 7). Passage en 4G reporté par Djoko.
