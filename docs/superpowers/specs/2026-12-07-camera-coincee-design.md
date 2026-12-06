# Caméra coincée tête baissée : gardien de ptzd et bouton Recentrer

Date : 07/12/2026. Spec courte (changement borné), validée en conversation avec Djoko : façon 2 retenue.

## Feuille de route

- [ ] Phase 1 : gardien, bouton Recentrer et journal horodaté (prototype, relecture, banc)

## 1. Intention

De temps en temps, la Tiny 2 reste tournée à environ 90°, tête baissée, et montre son propre pied. Elle reste inutilisable au lancement d'un appel FaceTime. Aujourd'hui, Djoko n'a que deux recours : ouvrir l'app iOS, ou tourner la nacelle à la main, ce qui force sur ses moteurs.

Voulu :
- ptzd remarque une caméra coincée et la remet en service tout seul, comme le ferait une caméra d'origine ;
- un bouton **Recentrer** dans le panneau fait la même chose à la demande ;
- chaque intervention laisse une trace horodatée, pour que la prochaine panne dise sa cause.

**Anti-buts** :
- réveiller une caméra que l'utilisateur a mise en vie privée ;
- se battre avec le suivi IA, ou avec un geste du joystick en cours ;
- empêcher la caméra de dormir quand personne ne s'en sert.

## 2. Constats

| Fait | Statut |
|---|---|
| La pose décrite est la pose de veille de la Tiny 2 : état brut 3, tangage 85°. | Constaté le 19/10 (spec nacelle § 6.5 bis) et le 07/12 (`.superpowers/essai-mise-au-point/veille-constats.md`). |
| Sans flux, la caméra s'endort seule au bout de 60 à 90 s (réglage lu : 120 s). | Constaté le 07/12. |
| Un flux ouvert sans SDK la réveille et la remet à 0°/0° en moins de 3 s, depuis une veille entrée à 0°/0°. | Constaté le 07/12, deux fois. |
| Un « suivi on » envoyé pendant la veille, puis un flux : réveil, et le suivi prend la main. Pas de pose retournée. | Constaté le 07/12. |
| `cameraSetDevRunStatusR(Run)` réveille, et `gimbalRstPosR` remet la nacelle à 0°/0° (codes 0, angles relus). | Constaté le 07/12. |
| Lire l'état et l'angle (`privacy status` d'obsbot-ai) prend 1 à 5 ms pour l'état, 50 à 100 ms pour l'angle, et ne réveille pas la caméra. | Constaté le 19/10. |
| go2rtc précharge le flux (`preload:` dans le yaml de PTZBot) : tant qu'il tourne, la caméra est ouverte en continu. | Constaté dans `Go2RTCConfig.swift`. |
| La cause de la panne réelle (état lu, angles, ce qui précède) n'est pas connue. Pistes : une veille du Mac (go2rtc arrêté avant la veille depuis la 1.2.1), une position de départ penchée, une veille longue. | Supposé. Le journal de ptzd n'a pas d'heures. |
| macOS signale qu'une app utilise la caméra (`kCMIODevicePropertyDeviceIsRunningSomewhere`), sans accès caméra pour ptzd. | Supposé, à mesurer au début du prototype. |

Comme la cause est inconnue, le gardien juge **l'état constaté** de la caméra, pas un scénario.

## 3. Approches

1. **Couper la veille automatique** (`cameraSetSuspendTimeU(0)`). Écartée : la caméra ne dormirait plus jamais, et rien ne garantit que la veille soit la seule cause.
2. **Un gardien dans ptzd** qui relit l'état et l'angle, puis réveille et recentre une caméra coincée. **Retenue par Djoko.**
3. Le même gardien, à 30 s seulement. Écartée : FaceTime pourrait rester bloqué jusqu'à 30 s.

## 4. Le gardien (ptzd)

**Quand il lit** (`privacy status` sur l'utilitaire résident) :
- toutes les **10 s** (mon choix, voir § 2 : le préchargement de go2rtc rend le signal « une app ouvre la caméra » muet tant que go2rtc tourne) ;
- tout de suite :
  - à la connexion d'un client (iPhone ou panneau) ;
  - au réveil du Mac ;
  - au branchement de la caméra ;
  - quand une app commence à utiliser la caméra, si macOS le signale (utile quand go2rtc est éteint).

**Quand il ne lit pas et n'agit pas** :
- la vie privée est voulue ou en cours de bascule (le réconciliateur de la vie privée reste seul maître) ;
- un ordre de position ou de zoom est parti dans les 5 dernières secondes ;
- l'utilitaire n'est pas prêt (pas de SDK, mise à jour) : le bouton reste possible par UVC, voir § 5.

**Ce qu'il juge** :
- **endormie** : état 3, alors que quelqu'un se sert de la caméra (go2rtc activé, un client connecté, ou une app qui l'utilise). Sans aucun usage, elle peut dormir : rien n'est fait ;
- **coincée éveillée** : état 1 et tangage ≥ 80° (la pose de veille), hors de tout ordre récent.

**Ce qu'il fait** :
1. Endormie : réveil (`Run`, l'ordre déjà utilisé par la sortie de vie privée). Relecture à 3 s.
2. Toujours en pose de veille (≥ 80°) et suivi IA coupé : recentrage. Suivi IA activé : la réapplication du suivi existante fait le reste, sans recentrage.
3. Au plus une intervention par période de 10 s. Deux échecs de suite : une note dans le panneau, « La caméra ne se réveille pas : débranchez-la et rebranchez-la. » (en anglais et en français). La note s'efface au premier succès.

**Recentrage** : nouvel ordre `recenter` d'obsbot-ai (`gimbalRstPosR`). Sans SDK, repli sur la position absolue UVC 0°/0°, avec la vérification existante du pilote de mouvement. Le zoom n'est pas touché ; à vérifier au banc, car `gimbalRstPosR` pourrait le changer.

## 5. Le bouton Recentrer (panneau Mac)

- Une ligne « Position » dans la section Caméra, entre Suivi IA et Vie privée, avec un bouton **Recentrer** (« Recenter » en anglais). C'est la maquette montrée le 07/12.
- Effet : réveil si l'état lu est 3, puis recentrage (comme au § 4, étapes 1 et 2), même suivi IA activé. Le suivi reprend ensuite la personne, en 1 à 4 s d'après le spike.
- Grisé pendant la vie privée, caméra absente ou ptzd arrêté.
- Nouveau message du protocole `recenter`, accepté des clients authentifiés : l'app iOS pourra s'en servir plus tard.

## 6. Journal horodaté

- Chaque ligne de `ptzd.log` commence par l'heure locale (`2026-12-07 00:30:51`).
- Chaque intervention du gardien écrit une ligne : ce qui l'a déclenchée, l'état et les angles lus avant, l'ordre, puis l'état et les angles relus après.
- Aucune donnée réelle dans ces lignes : ni adresse, ni numéro de série.

## 7. Hors champ

- Le bouton dans l'app iOS : le message `recenter` le permet, l'interface viendra plus tard.
- La mise au point au toucher : elle a sa propre conception (appui long et badge, retenus le 07/12).
- La cause exacte : le journal du § 6 la donnera à la prochaine panne.

## 8. Risques

| Risque | Statut | Parade |
|---|---|---|
| Un recentrage contre un geste volontaire vers le bas (≥ 80°). | Supposé, rare. | 5 s de silence après tout ordre de position ; seuil à 80°, au-delà de toute prise de vue utile. |
| Le gardien et la vie privée se marchent dessus. | Supposé. | Le gardien ne fait rien dès que la vie privée est voulue ou en bascule ; ses ordres passent par la même file de l'utilitaire. |
| Le signal macOS « caméra utilisée » n'est pas lisible depuis ptzd. | Supposé. | Mesuré au début du prototype ; sans lui, les relectures à 10 s suffisent. |
| `gimbalRstPosR` change le zoom. | Supposé. | Vérifié au banc ; sinon, le zoom est renvoyé après. |

## 9. Banc (avec Djoko)

1. go2rtc en marche, caméra endormie de force (`Sleep`) : réveil par le gardien en 10 s au plus, ligne au journal.
2. Caméra éveillée mise en pose de veille (état 1, ≥ 80°) : recentrage, ligne au journal.
3. Vie privée activée : aucune intervention pendant 2 minutes.
4. Bouton Recentrer, suivi coupé puis activé.
5. Mac en veille 10 minutes, réveil, puis FaceTime : image utilisable en 10 s au plus.
