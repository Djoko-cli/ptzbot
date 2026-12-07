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
| macOS signale qu'une app utilise la caméra (`kCMIODevicePropertyDeviceIsRunningSomewhere`), sans accès caméra pour ptzd. | Constaté le 07/12 : lu depuis un processus sans accès caméra, 0 puis 1 puis 0 autour d'une capture de la caméra intégrée (témoin, sans mouvement de la Tiny 2). La Tiny 2 se reconnaît par son identifiant de modèle (VendorID 13668, ProductID 65272). |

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
- **3 s** après qu'une app commence à utiliser la caméra (utile quand go2rtc est éteint). *Arbitrage du prototype* : le délai laisse la caméra se réveiller d'elle-même, comme elle le fait en moins de 3 s ; la ligne du journal dit alors si elle l'a fait, au lieu d'attribuer chaque réveil au gardien.

Ses ordres (lecture, réveil, recentrage) passent par la file de l'utilitaire, au rang de la vie privée et dans l'ordre d'arrivée, avec une condition relue au moment de partir. Une entrée en vie privée attend au pire un de ces ordres, puis garde le chemin rapide (`privacy on`, ordre natif) : le réveil et le recentrage rendent la main tout de suite et la caméra bouge ensuite d'elle-même (durées à mesurer au banc). Le repli à −70° par UVC n'est jamais pris pendant un ordre du gardien, car il partirait pendant que la caméra se réveille ou remonte d'elle-même. Une demande de vie privée arrête l'intervention en cours, et le repli UVC du recentrage relit la vie privée avant chaque envoi. Une intervention sans réponse est relâchée après 30 s. Le gardien est armé par le signal d'usage de macOS, que ptzd lui donne toujours au démarrage.

**Quand il ne lit pas et n'agit pas** :
- la vie privée est voulue ou en cours de bascule (le réconciliateur de la vie privée reste seul maître) ;
- un ordre de position ou de zoom est parti dans les 5 dernières secondes ;
- l'utilitaire n'est pas prêt (pas de SDK, mise à jour) : le bouton reste possible par UVC, voir § 5.

**Ce qu'il juge** :
- **endormie** : état 3, alors que quelqu'un se sert de la caméra (go2rtc activé, un client connecté, ou une app qui l'utilise). Sans aucun usage, elle peut dormir : rien n'est fait. *Arbitrage du prototype* : « go2rtc activé » se lit par le même signal macOS (son ffmpeg garde la caméra ouverte), et « un client connecté » ne compte que les iPhone, car la connexion du panneau reste toujours ouverte. Un signal macOS illisible compte comme « personne » : la caméra peut dormir ;
- **coincée éveillée** : état 1 et tangage ≥ 80° (la pose de veille), hors de tout ordre récent.

**Ce qu'il fait** :
1. Endormie : réveil (`Run`, l'ordre déjà utilisé par la sortie de vie privée). Relecture à 3 s.
2. Toujours en pose de veille (≥ 80°) et suivi IA coupé : recentrage. Suivi IA activé : la réapplication du suivi existante fait le reste, sans recentrage. *Arbitrage de la relecture* : si la caméra est encore dans la pose de veille à l'intervention suivante, le gardien recentre quand même ; le suivi reprend ensuite la personne, comme après le bouton.
3. Au plus une intervention par période de 10 s (comptée du début de la lecture). Deux échecs de suite : une note dans le panneau, « La caméra ne se réveille pas : débranchez-la et rebranchez-la. » (en anglais et en français). Tant que la note est affichée, le gardien ne retente qu'une fois par minute, avec une seule ligne de journal par essai (décision de Djoko, relecture finale). La note s'efface au premier succès, au rebranchement, ou quand plus personne ne se sert de la caméra.

**Recentrage** : nouvel ordre `recenter` d'obsbot-ai (`gimbalRstPosR`). Sans SDK, repli sur la position absolue UVC 0°/0°, avec la vérification existante du pilote de mouvement. Le zoom n'est pas touché ; à vérifier au banc, car `gimbalRstPosR` pourrait le changer.

## 5. Le bouton Recentrer (panneau Mac)

- Une ligne « Position » dans la section Caméra, entre Suivi IA et Vie privée, avec un bouton **Recentrer** (« Recenter » en anglais). C'est la maquette montrée le 07/12.
- Effet : réveil si l'état lu est 3, puis recentrage (comme au § 4, étapes 1 et 2), même suivi IA activé. Le suivi reprend ensuite la personne, en 1 à 4 s d'après le spike. Avec le SDK, un état illisible ne recentre pas à l'aveugle : le bouton répond « La caméra n'a pas pu être recentrée ». Sans SDK, repli sur la position absolue UVC.
- Grisé pendant la vie privée, caméra absente ou ptzd arrêté. Refusé aussi (« Vie privée active ») tant que le gardien n'a pas le droit d'agir : caméra peut-être en mode natif, vérification de la position rétablie.
- Nouveau message du protocole `recenter`, accepté des clients authentifiés : l'app iOS pourra s'en servir plus tard.

## 6. Journal horodaté

- Chaque ligne de `ptzd.log` commence par l'heure locale (`2026-12-07 00:30:51`).
- Chaque intervention du gardien écrit une ligne : ce qui l'a déclenchée, l'état et les angles lus avant, l'ordre, puis l'état et les angles relus après. Ces lignes commencent par « Gardien caméra », pour ne pas se confondre avec le gardien de go2rtc. Les relectures sans histoire n'écrivent rien ; un changement de verdict (endormie sans usage, état illisible, de nouveau éveillée) écrit une ligne, de même que le début et la fin d'un usage de la caméra.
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
| Le signal macOS « caméra utilisée » n'est pas lisible depuis ptzd. | Écarté : lisible sans accès caméra (mesuré le 07/12, § 2). | Sans lui (illisible), les relectures à 10 s suffisent et la caméra peut dormir. |
| `gimbalRstPosR` change le zoom. | Écarté au banc du 07/12 : zoom inchangé. | Aucune. |
| Une mise en veille par un moyen d'OBSBOT (voix, télécommande, OBSBOT Center), pendant que go2rtc garde la caméra ouverte, est défaite par le gardien dans les 10 s. | Accepté par Djoko le 07/12 (moyens de la Tiny 2 non vérifiés). | La voie de PTZBot pour endormir la caméra est la Vie privée, que le gardien respecte. |

## 9. Banc (avec Djoko)

1. go2rtc en marche, caméra endormie de force (`Sleep`) : réveil par le gardien en 10 s au plus, ligne au journal.
2. Caméra éveillée mise en pose de veille (état 1, ≥ 80°) : recentrage, ligne au journal.
3. Vie privée activée : aucune intervention pendant 2 minutes.
4. Bouton Recentrer, suivi coupé puis activé.
5. Mac en veille 10 minutes, réveil, puis FaceTime : image utilisable en 10 s au plus.

## 10. Résultats du banc (07/12/2026, 14 h 31 à 14 h 56, avec Djoko)

Version de banc construite depuis la branche, PTZBot de l'utilisateur quittée. Pas de veille du Mac (d'autres travaux le gardaient éveillé) ; pas d'ordre SDK hors de ptzd.

| Passage | Résultat |
|---|---|
| Témoins | Journal horodaté ; signal « une app utilise la caméra » à 1 avec go2rtc (préchargement), 0 sans ; obsbot-ai recompilé, `recenter` connu. |
| 1 (variante : go2rtc coupé, caméra endormie seule, puis un iPhone se connecte) | Sommeil propre vu 2 min après l'arrêt du flux (85°) ; réveil par le gardien dans la seconde de la connexion, relu éveillée 3 s après. |
| 2 (éveillée tête baissée) | Non vérifié au banc : pose impossible à commander (UVC ±70°). Couvert par les tests. |
| 3 (vie privée 2 min) | Aucune lecture ni aucun ordre du gardien. |
| 4 (bouton, suivi coupé puis actif) | Recentrage en moins d'une seconde, relu à 0° ; zoom inchangé (le risque du § 8 est levé) ; le suivi reprend la personne. |
| 5 (variante : go2rtc coupé, caméra endormie, FaceTime) | Image quasi immédiate : la caméra s'est réveillée seule, le gardien l'a lue éveillée et n'a rien fait. Le déclencheur « sortie de veille du Mac » reste non vérifié au banc (tests seulement). |

**Constat hors phase.** Pendant le banc, la caméra branchée sur le hub USB de l'écran a perdu son alimentation trois fois : trouvée éteinte au début, tombée en vie privée native avec le flux ouvert (puis boucle de redémarrages, arrêtée en quittant PTZBot), et redémarrée 8 s après un réveil, sans aucun ordre de ptzd. Hypothèse, non prouvée : une alimentation trop faible au changement d'état de la caméra. C'est une piste pour la panne d'origine, à diagnostiquer à part ; le journal horodaté en garde la trace.
