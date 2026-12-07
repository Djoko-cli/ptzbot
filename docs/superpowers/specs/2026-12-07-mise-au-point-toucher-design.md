# Mise au point au toucher (PTZBot iOS et ptzd)

Date : 07/12/2026. Conception validée en conversation avec Djoko (05/11, puis 07/12).

## Feuille de route

- [ ] Phase 1 : mesures et socle ptzd (mise au point UVC, lecteur du flux local, recherche par contraste, messages du protocole)
- [ ] Phase 2 : app iOS (appui long, carré jaune, badge « VERROUILLAGE AF », réglette et son réglage)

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
| La netteté par zone (variance du laplacien sur la luminance) distingue deux plans : le plan flou tombe à 1 à 13 % de sa netteté maximale. | Constaté le 05/11, sur des images brutes lues par ffmpeg (avfoundation), pas sur le flux H.264 de go2rtc. Sur le flux encodé : supposé, premier essai de la phase 1. |
| Latence de la chaîne caméra, encodeur, go2rtc, lecteur de ptzd : inconnue. | Supposé, mesurée par le premier essai de la phase 1 ; elle dit quelle image reflète quelle position de l'objectif. |
| L'app iOS affiche l'image entière, sans rognage (`videoContentMode = .scaleAspectFit`, `VideoZoom.swift`). | Constaté dans le code. |
| En autofocus, la position relue par le SDK est périmée (elle rend la dernière valeur manuelle). | Constaté le 05/11. |
| La plage, le pas et l'unité de « Focus absolute » en UVC (GET_MIN, GET_MAX, GET_RES) : inconnus. | Supposé, à lire en phase 1. |
| Temps de déplacement de l'objectif entre deux réglages : inconnu. | Supposé, à mesurer en phase 1 ; il fixe la durée de la recherche. |
| go2rtc encode en H.264 (`h264_videotoolbox`), une image clé par seconde, sans image B, et son API écoute sur 127.0.0.1 sans mot de passe ; le flux est préchargé. | Constaté (`Go2RTCConfig.swift`). |
| Quand go2rtc est éteint, il n'y a pas de flux local à lire. | Constaté (même fichier). |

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

**Mise au point UVC** : nouveaux ordres « Focus absolute » et « Focus auto » dans `UVCCamera` / `UVCPayload`, à côté de la position et du zoom. La plage UVC est lue à la caméra (GET_MIN, GET_MAX) et ramenée à 0…1 pour le protocole (0 = loin, 1 = près). **Repli** (mon choix) : si la caméra ignore ces ordres en UVC, la mise au point passe par le SDK (`obsbot-ai`, `cameraSetFocusAbsolute`, prouvé le 05/11), derrière la même interface ; sans SDK, la fonction est indisponible.

**État réel** : ptzd relit « Focus auto » à chaque relecture du gardien de la caméra coincée (10 s) et après chaque événement (réveil du Mac, branchement, sortie de la vie privée) ; l'état publié suit la lecture, jamais l'ordre seul. En autofocus, la position relue n'est pas fiable (constaté le 05/11) : seul le mode compte.

**Démarrage et arrêt de ptzd** (mon choix) : autofocus remis au démarrage et à l'arrêt propre, pour qu'un Mac quitté ne laisse jamais la caméra figée.

**Lecteur du flux** : pendant une recherche seulement, ptzd lit le flux de go2rtc sur 127.0.0.1 et décode les images avec VideoToolbox. Le choix entre RTSP local et une sortie HTTP de l'API revient au constructeur, avec trois contraintes : aucun mot de passe dans une adresse ni dans le journal ; une première image utilisable dans la seconde (image clé chaque seconde) ; le lecteur se ferme quelques secondes après la recherche.

**Recherche** :
- zone jugée : le carré, environ 10 % de la largeur de l'image, autour du point ;
- balayage grossier sur toute la plage, puis fin autour du meilleur ; chaque mesure attend que l'objectif soit arrivé (délai mesuré en phase 1) et écarte les images d'avant ;
- échec si la meilleure netteté reste sous un seuil mesuré en phase 1, ou si le flux ne donne pas d'image ;
- à la fin : mise au point manuelle à la meilleure valeur, état publié « verrouillée ».

**Arbitrage** :
- la vie privée prime : une recherche en cours s'arrête, la caméra revient à l'autofocus, les ordres de mise au point reçoivent `privacyActive` ;
- une seule recherche à la fois ; le dernier appui gagne ;
- le gardien de la caméra coincée et le suivi IA continuent ; un suivi qui déplace la caméra pendant une recherche peut fausser la mesure : c'est accepté (le verrou se refait d'un appui) ;
- plus aucun iPhone authentifié connecté pendant 30 s : retour à l'autofocus ; un iPhone qui revient avant annule le délai.
- la raison « vidéo arrêtée sur le Mac » vient de l'échec d'ouverture du lecteur ; ptzd ne sonde pas go2rtc d'avance, et l'app ne masque pas l'appui long à cause de go2rtc (mon choix). Elle ne le masque que face à un ptzd trop ancien.

**Journal** : une ligne horodatée par recherche (point, nombre de mesures, meilleure valeur, durée, issue).

## 6. Protocole (`NacelleProtocol`)

- Messages client : `focusAt(x, y)` (point dans l'image entière, 0…1), `focusManual(value)` (0…1), `focusAuto`.
- État publié : `focus` = `auto`, `searching`, `locked(value)`, `manual(value)` ou `unavailable(raison)` ; champ optionnel, comme `autoExposure`, pour qu'un ancien client l'ignore.
- Un ptzd plus ancien qui ne connaît pas ces messages : l'app masque l'appui long et la réglette.

## 7. Risques

| Risque | Statut | Parade |
|---|---|---|
| L'objectif met longtemps à bouger : la recherche dépasse 2 s. | Supposé. | Mesure en phase 1 ; moins de pas, ou recherche grossière plus large ; la spec est corrigée avec Djoko si la cible tombe. |
| La plage UVC diffère de celle du SDK (0 à 100). | Supposé. | Lecture à la caméra en phase 1. |
| Décoder le flux charge le Mac. | Supposé, faible : quelques secondes de décodage matériel. | Lecteur ouvert seulement pendant la recherche ; mesure du processeur en phase 1. |
| La mise au point UVC contrarie go2rtc (flux coupé, image figée). | Supposé. | Essai en phase 1, Maison ouverte pendant la recherche. |
| Le suivi IA bouge la caméra pendant la recherche. | Supposé. | Accepté (§ 5) ; à observer au banc. |

## 8. Ce qui reste au constructeur

L'algorithme exact (pas, nombre d'images par mesure, seuil), le choix RTSP ou HTTP pour le flux local, la forme des messages dans le codec, la disposition fine de la réglette, les animations exactes du carré dans les limites du § 4.

## 9. Bancs (avec Djoko)

- **Phase 1, premier essai, avec point de décision** (mon choix, après la relecture de constructeur) : sur le vrai flux de go2rtc, mesurer que la netteté distingue encore les deux plans, la latence de la chaîne et le temps de l'objectif, puis estimer la durée d'une recherche. Si la cible de 2 s ne tient pas, ou si la netteté ne distingue plus les plans, revenir vers Djoko avant tout le reste.
- **Phase 1, ensuite** : plage UVC lue, ordres UVC essayés (sinon repli SDK) ; recherche lancée par une commande de débogage de ptzd sur deux plans éclairés (tasse devant, Djoko derrière), cinq fois sur chaque plan, durée et plan net relevés par l'image ; Maison ouverte pendant la recherche, sans coupure.
- **Phase 2** : sur l'iPhone, à la maison puis en 4G : appui long sur chaque plan, badge, retour à l'auto par le badge, par le « A » et par la fermeture de l'app (FaceTime ensuite, en autofocus) ; zoom de l'affichage à 3× ; vie privée ; réglette affichée et masquée.
