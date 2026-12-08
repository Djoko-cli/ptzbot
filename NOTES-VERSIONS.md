# Release notes · Notes de version

PTZBot for Mac. Each section has an **English** block, then a **Français** block; the same notes go to the GitHub
release and to the update window.

PTZBot pour Mac. Chaque section a un bloc **English**, puis un bloc **Français** ; les mêmes notes servent à la
version GitHub et à la fenêtre de mise à jour.

## 1.3.0

**English**

- **Focus on a point from the iPhone, as in the Camera app.** Touch and hold the video for half a second: a yellow square appears under your finger, the camera focuses on that spot in about 2 seconds and keeps it, with a yellow lock badge at the top. Touch the badge to go back to autofocus; the camera also goes back to autofocus 30 seconds after the last iPhone leaves. A manual focus slider, with an "A" button for autofocus, can be turned on in the app's Settings. The iPhone app is in French only for now.
- **Known issue:** twice in testing, after the camera went back to autofocus, its focus stayed frozen (the picture no longer refocused). Unplugging the OBSBOT camera and plugging it back in restores autofocus. The cause is being investigated.
- **PTZBot wakes up a camera stuck head down.** Now and then the Tiny 2 stayed turned down, filming its own base, even when a FaceTime call started. PTZBot now reads the camera's state every 10 seconds, and at once when an iPhone connects, when the Mac wakes up or when the camera is plugged in. If someone is using the camera (Live video and Home on, an iPhone connected, or an app such as FaceTime) and the camera is asleep, PTZBot wakes it; if it stays in its sleeping pose, head down, PTZBot brings it back to the centre, or lets AI tracking take over when tracking is on. A camera nobody uses is left asleep, and nothing is done while privacy is on. If the camera does not wake up twice in a row, the panel says "The camera won't wake up: unplug it and plug it back in." This needs the OBSBOT SDK.
- **A Recenter button.** A new **Position** line in the panel, between AI tracking and Privacy, with a **Recenter** button: it wakes the camera if needed and brings it back to the centre, even with AI tracking on (tracking then finds the person again). In testing, the camera was back in the centre in under a second, with the zoom unchanged. The button is greyed out while privacy is on or when the camera is missing. Without the OBSBOT SDK, it moves the camera back to the centre through its USB controls.
- **Live video and Home starts again when the camera comes back.** When PTZBot started with the OBSBOT camera off or unplugged, it tried for 30 seconds, then kept showing "OBSBOT camera not found" until you turned the line off and on, even once the camera was back. It now starts again by itself as soon as the camera or its microphone is plugged in (in about 3 seconds in testing). During a short wake-up of the Mac with the screen off, it still waits for the real wake-up.
- **The ptzd log gives the time of each line** (`~/Library/Logs/obsbot-nacelle/ptzd.log`), and each action on a stuck camera writes a line starting with "Gardien caméra": what triggered it, and the camera's state and angle before and after. The log stays in French.
- **The menu bar panel names the services by what they do.** "ptzd service" becomes **Camera control**, and "go2rtc" becomes **Live video and Home**; Talkback keeps its name. The messages under each line follow ("Camera control keeps stopping: open the log", "Video could not be started: …"), and so does the Devices window. The technical names stay where they help to find a problem: in the logs, in the tooltip of each line, and in the messages about ports and configuration files.

**Français**

- **La mise au point sur un point depuis l'iPhone, comme dans l'Appareil photo.** Un appui d'une demi-seconde sur la vidéo : un carré jaune paraît sous le doigt, la caméra fait la mise au point sur cette zone en 2 secondes environ et la garde, avec le badge jaune « VERROUILLAGE AF » en haut. Toucher le badge rend l'autofocus ; la caméra y revient aussi 30 secondes après le départ du dernier iPhone. Une réglette de mise au point manuelle, avec un bouton « A » pour l'autofocus, s'affiche depuis les Réglages de l'app.
- **Problème connu :** deux fois aux essais, après le retour de la caméra à l'autofocus, sa mise au point est restée figée (l'image ne refaisait plus la mise au point). Débrancher puis rebrancher la caméra OBSBOT rétablit l'autofocus. La cause est à l'étude.
- **PTZBot réveille une caméra coincée tête baissée.** De temps en temps, la Tiny 2 restait tournée vers le bas et filmait son propre pied, même au lancement d'un appel FaceTime. PTZBot lit désormais l'état de la caméra toutes les 10 secondes, et tout de suite quand un iPhone se connecte, quand le Mac sort de veille ou quand la caméra est branchée. Si quelqu'un se sert de la caméra (Vidéo en direct et Maison allumée, un iPhone connecté, ou une app comme FaceTime) et qu'elle dort, PTZBot la réveille ; si elle reste dans sa pose de veille, tête baissée, PTZBot la recentre, ou laisse le suivi IA reprendre la main quand il est activé. Une caméra dont personne ne se sert peut dormir, et rien n'est fait pendant la vie privée. Si la caméra ne se réveille pas deux fois de suite, le panneau affiche « La caméra ne se réveille pas : débranchez-la et rebranchez-la. » Il faut le SDK OBSBOT.
- **Un bouton Recentrer.** Une nouvelle ligne **Position** dans le panneau, entre Suivi IA et Vie privée, avec un bouton **Recentrer** : il réveille la caméra au besoin et la ramène au centre, même avec le suivi IA activé (le suivi retrouve ensuite la personne). Aux essais, la caméra est revenue au centre en moins d'une seconde, zoom inchangé. Le bouton est grisé pendant la vie privée ou quand la caméra est absente. Sans le SDK OBSBOT, il ramène la caméra au centre par ses commandes USB.
- **Vidéo en direct et Maison repart quand la caméra revient.** Quand PTZBot démarrait avec la caméra OBSBOT éteinte ou débranchée, il réessayait pendant 30 secondes, puis restait sur « Caméra OBSBOT absente » jusqu'à ce que vous éteigniez et rallumiez la ligne, même une fois la caméra revenue. Il repart désormais de lui-même dès que la caméra ou son micro est branché (en 3 secondes environ aux essais). Pendant un bref réveil du Mac écran éteint, il attend toujours le vrai réveil.
- **Le journal de ptzd donne l'heure de chaque ligne** (`~/Library/Logs/obsbot-nacelle/ptzd.log`), et chaque intervention sur une caméra coincée écrit une ligne qui commence par « Gardien caméra » : ce qui l'a déclenchée, puis l'état et l'angle de la caméra avant et après.
- **Le panneau de la barre des menus nomme les services par ce qu'ils font.** « Service ptzd » devient **Pilotage de la caméra**, et « go2rtc » devient **Vidéo en direct et Maison** ; Talkback garde son nom. Les messages sous chaque ligne suivent (« Le pilotage s'arrête sans cesse : ouvrez le journal », « La vidéo n'a pas pu être lancée : … »), comme la fenêtre Appareils. Les noms techniques restent là où ils aident à trouver un problème : dans les journaux, dans l'info-bulle de chaque ligne, et dans les messages sur les ports et les fichiers de configuration.

## 1.2.1

**English**

- **macOS no longer waits on the camera captures when the Mac goes to sleep.** go2rtc's two ffmpeg captures never answered the Mac's "going to sleep" notice, so macOS waited up to 30 seconds on them at every sleep. PTZBot now stops go2rtc just before the Mac sleeps (waiting 20 seconds at most, about 1 to 3 seconds in practice) and starts it again only when the Mac really wakes up, that is when the screen has been on for 5 seconds; during brief wake-ups with the screen off, nothing captures. This does not make the Mac fall asleep sooner: macOS still takes about 30 seconds after the screen turns off, as before. While the Mac sleeps, the camera is absent from the Home app and the OBSBOT camera lowers itself, since nothing uses its picture; it rises again when go2rtc starts, a few seconds after the Mac wakes up.
- **No more stuck ffmpeg captures after the Mac sleeps.** go2rtc no longer keeps restarting captures on a camera that has left the USB bus during sleep, so the "ffmpeg captures are stuck" alert no longer shows up after a sleep.
- **A camera that is slow to come back no longer leaves go2rtc stopped.** If the OBSBOT camera or microphone is not there yet when go2rtc starts (after the Mac wakes up, or when you log in), PTZBot tries again every 2 seconds for 30 seconds, instead of showing "OBSBOT camera missing" until you switch go2rtc off and on.

**Français**

- **macOS n'attend plus les captures de la caméra quand le Mac se met en veille.** Les deux captures ffmpeg de go2rtc n'acquittaient jamais l'annonce de mise en veille du Mac : macOS les attendait jusqu'à 30 secondes à chaque veille. PTZBot arrête désormais go2rtc juste avant la veille du Mac (20 secondes d'attente au plus, 1 à 3 secondes en pratique) et ne le relance qu'au vrai réveil, c'est-à-dire quand l'écran est allumé depuis 5 secondes ; pendant les brefs réveils écran éteint, rien ne capture. Le Mac ne s'endort pas plus vite pour autant : macOS prend toujours une trentaine de secondes après l'extinction de l'écran, comme avant. Pendant la veille, la caméra est absente de Maison et la caméra OBSBOT se baisse, puisque personne n'utilise son image ; elle se relève quand go2rtc repart, quelques secondes après le réveil.
- **Plus de captures ffmpeg bloquées après une veille.** go2rtc ne relance plus sans cesse des captures sur une caméra qui a quitté le bus USB pendant la veille : l'alerte « Des captures ffmpeg sont bloquées » n'apparaît plus après une veille.
- **Une caméra lente à revenir ne laisse plus go2rtc arrêté.** Si la caméra ou le micro OBSBOT n'est pas encore là au lancement de go2rtc (au réveil du Mac, ou à l'ouverture de session), PTZBot réessaie toutes les 2 secondes pendant 30 secondes, au lieu d'afficher « Caméra OBSBOT absente » jusqu'à ce que vous éteigniez et rallumiez go2rtc.

## 1.2.0

**English**

- **Privacy now turns off the camera's image and microphone.** Until now, privacy only turned the lens down; the picture and the sound kept going to HomeKit and to the iPhone app. With the OBSBOT SDK, the camera now goes straight into its own privacy mode, in one movement and in under a second: the picture is black and the sound is silent, everywhere, while the stream stays connected. When that cannot start right away (SDK not ready, camera just plugged in), the lens turns down at once first, as before.
- PTZBot reads the camera's real state: it only says "Image and microphone off" once the camera confirms it, and "Protection in progress" until then, or "Lens turned away" once the lens has been seen turned down. If the camera does not switch after a second try, privacy turns the lens down and says so.
- While privacy is on, PTZBot reads the camera's state again every 30 seconds, when an iPhone or the Mac app connects, and when the Mac wakes up: if the camera was woken another way (button, remote, OBSBOT app), privacy is applied again.
- If the camera's state cannot be read twice in a row while privacy is on, PTZBot stops saying "Image and microphone off": it shows "Protection in progress" and tries again with a fresh connection to the camera, until it can read the state.
- If the camera loses power while privacy is on, it comes back awake: the lens turns down at once, then the camera's privacy mode follows.
- When you turn privacy off, the camera wakes up and moves back by itself to where it was, in about two seconds. PTZBot then reads its position and zoom, and only sends them again if they differ (for example if the lens had been turned down first).
- PTZBot now keeps its OBSBOT helper loaded as long as it runs, so turning privacy on is almost instant, even after hours without touching the app. The exceptions are right after PTZBot starts, the camera is re-plugged, the Mac wakes up or the OBSBOT SDK is updated: the lens is then turned down first, for a few seconds, before the camera's privacy mode takes over.
- Without the OBSBOT SDK, privacy only turns the lens down, as before. A note under the switch in PTZBot says why the picture and the sound are not turned off (no SDK, SDK update in progress, or the camera did not switch), and so does the status banner of the updated iPhone app.
- After updating from 1.1.0, PTZBot recompiles its OBSBOT helper at first launch and then tells the service, which uses the new helper right away. If Apple's developer tools are missing, the note under **Privacy** asks you to install them, with a link.
- Quitting PTZBot does not wake the camera: privacy stays on, and at the next launch PTZBot reads the camera's state instead of moving it again.
- If the camera cannot leave privacy after two tries, privacy stays on and PTZBot tells you why; turning privacy off again tries again.
- Before going back to 1.1.0, turn privacy off: 1.1.0 does not know the camera's privacy mode.
- **Auto exposure.** A new **Auto exposure** switch in the PTZBot panel on the Mac, and a new button next to the record button in the iPhone app (same sun icon on both). Turned on, the camera adjusts its exposure by itself, continuously. Turned off, PTZBot puts back exactly the setting (shutter and mode) it read just before turning it on, without reading OBSBOT Center again: if you changed the setting there in the meantime, the earlier one comes back anyway. The gain set in OBSBOT Center is kept by the camera.
- PTZBot remembers your choice and that original setting, and applies it again when it starts, when the camera is plugged in again (the camera may have forgotten it) and after an update of the OBSBOT helper. If the camera's current setting cannot be read, auto exposure is not turned on and nothing changes.
- It goes through the OBSBOT SDK: without it, the switch is greyed out, with a note. It stays usable while privacy mode is on: your choice is kept and shown at once, but nothing is sent to the camera until privacy mode ends, so a sleeping camera is never woken.
- For the iPhone app to show the button, update PTZBot on the Mac first: with an older PTZBot, the button stays greyed out.
- Before going back to 1.1.0, turn auto exposure off: an older PTZBot does not know the setting to put back, and the camera would stay in auto exposure.
- **Pinch to zoom on the video (iPhone app).** Pinch with two fingers on the picture to zoom from 1× to 8×, centred between your fingers; once zoomed, slide one or two fingers to move around the picture, which never leaves the screen (with one finger on the whole picture, nothing moves); double-tap to come back to the whole picture. It only zooms the display: nothing is sent to the camera, so HomeKit, recordings and the Mac are unaffected. A small "2.4×" appears while you pinch, then fades. The joystick and the tap that hides the controls are unchanged (a tap is not a slide), except that the tap now waits a fraction of a second to tell it from a double-tap. The zoom goes back to 1× when the iPhone is turned or the app goes to the background; it stays as it is during privacy mode. With VoiceOver, the picture has a "Revenir à l'image entière" action.
- **AI tracking comes back after the Mac sleeps.** PTZBot now remembers whether AI tracking is on (switch in the apps, or turned off by the joystick) and turns it back on when the camera is plugged in again, when PTZBot starts, when the Mac wakes up, after privacy mode (once the camera is back in place) and after an update of the OBSBOT helper. It also reads the camera's real tracking state every 30 seconds (with the OBSBOT SDK): tracking turned on from the camera itself is kept, and tracking turned off from outside PTZBot (hand gesture, OBSBOT Center) while it was seen on is kept off, like with the joystick; tracking that should be on but was lost after an event (plug, wake-up, privacy mode, update) is turned back on. A tracking lost silently, with no such event, no longer comes back by itself. When the Mac wakes up, PTZBot reads the camera's state first and only turns tracking on if it was lost, so a camera that kept tracking is left alone. Tracking never comes back while the camera is still being put back in place after privacy mode. The switch no longer stays on "Unknown state" after the camera is plugged in again. Privacy mode still turns tracking off while it is on.
- **No more false "coreaudiod is not responding" alert after the Mac sleeps.** When the camera leaves the USB bus during sleep, go2rtc reports a timeout that used to raise the alert. PTZBot now checks coreaudiod itself before warning you, only warns after two failed checks in a row, and ignores a brief overlap of two video ffmpeg while they restart.
- **Stuck camera captures are cleaned up.** When the camera loses power while the Mac sleeps, go2rtc starts new captures on wake-up but used to leave the old ones running, stuck on the missing camera. PTZBot now finds them (more than 3 minutes old, no longer sending anything to go2rtc, seen twice a minute apart) and stops them gently; a capture that is still streaming is never touched. Leftover captures from an earlier PTZBot session are stopped too, and quitting PTZBot now stops every capture, even a stuck one.
- **The right alert for stuck captures.** In that case the panel used to say "coreaudiod is not responding" and offered a repair command that did not apply. PTZBot now checks coreaudiod first: if it answers, the panel says "ffmpeg captures are stuck", without a command (and "ffmpeg captures are stuck: open the log" if it lasts more than 5 minutes, when the cleanup does not succeed); the coreaudiod alert only comes after two failed checks in a row.

**Français**

- **La vie privée coupe désormais l'image et le micro de la caméra.** Jusqu'ici, elle ne faisait que baisser l'objectif : l'image et le son continuaient d'arriver dans HomeKit et dans l'app iPhone. Avec le SDK OBSBOT, la caméra passe désormais directement dans son propre mode vie privée, d'un seul mouvement et en moins d'une seconde : l'image est noire et le son muet, partout, alors que le flux reste connecté. Quand ce n'est pas possible tout de suite (SDK pas prêt, caméra tout juste branchée), l'objectif se baisse d'abord, comme avant.
- PTZBot lit l'état réel de la caméra : il n'affiche « Image et micro coupés » qu'une fois que la caméra le confirme, et « Protection en cours » jusque-là, ou « Objectif détourné » une fois l'objectif vu baissé. Si la caméra ne bascule pas après un second essai, la vie privée baisse l'objectif et le dit.
- Pendant la vie privée, PTZBot relit l'état de la caméra toutes les 30 secondes, quand un iPhone ou l'app Mac se connecte, et quand le Mac sort de veille : si la caméra a été réveillée par un autre moyen (bouton, télécommande, app OBSBOT), la vie privée est réappliquée.
- Si l'état de la caméra ne peut pas être lu deux fois de suite pendant la vie privée, PTZBot cesse d'afficher « Image et micro coupés » : il affiche « Protection en cours » et réessaie avec une connexion neuve à la caméra, jusqu'à pouvoir lire l'état.
- Si la caméra perd son alimentation pendant la vie privée, elle revient éveillée : l'objectif se baisse tout de suite, puis le mode vie privée de la caméra suit.
- Quand vous éteignez la vie privée, la caméra se réveille et revient d'elle-même où elle était, en deux secondes environ. PTZBot relit alors sa position et son zoom, et ne les renvoie que s'ils diffèrent (par exemple si l'objectif avait d'abord été baissé).
- PTZBot garde désormais son utilitaire OBSBOT chargé tant qu'il tourne : allumer la vie privée est presque instantané, même après des heures sans toucher à l'app. Les exceptions sont juste après le démarrage de PTZBot, un rebranchement de la caméra, une sortie de veille du Mac ou une mise à jour du SDK OBSBOT : l'objectif est alors d'abord baissé, pendant quelques secondes, avant que le mode vie privée de la caméra prenne le relais.
- Sans le SDK OBSBOT, la vie privée ne fait que baisser l'objectif, comme avant. Une note sous l'interrupteur dans PTZBot dit pourquoi l'image et le son ne sont pas coupés (pas de SDK, mise à jour du SDK en cours, ou caméra qui n'a pas basculé), de même que le bandeau d'état de l'app iPhone mise à jour.
- Après la mise à jour depuis la 1.1.0, PTZBot recompile son utilitaire OBSBOT au premier lancement, puis le signale au service, qui utilise aussitôt le nouvel utilitaire. Si les outils de développement d'Apple manquent, la note sous **Vie privée** vous invite à les installer, avec un lien.
- Quitter PTZBot ne réveille pas la caméra : la vie privée reste active, et au prochain lancement PTZBot lit l'état de la caméra au lieu de la faire bouger à nouveau.
- Si la caméra n'arrive pas à quitter la vie privée après deux essais, la vie privée reste active et PTZBot vous dit pourquoi ; éteindre de nouveau la vie privée fait un nouvel essai.
- Avant de revenir à la 1.1.0, éteignez la vie privée : la 1.1.0 ne connaît pas le mode vie privée de la caméra.
- **Exposition automatique.** Un nouvel interrupteur **Exposition auto** dans le panneau de PTZBot sur le Mac, et un nouveau bouton à côté du bouton d'enregistrement dans l'app iPhone (la même icône de soleil des deux côtés). Activé, la caméra règle seule son exposition, en continu. Désactivé, PTZBot remet exactement le réglage (obturation et mode) qu'il a lu juste avant l'activation, sans relire OBSBOT Center : si vous avez changé le réglage là-bas entre-temps, l'ancien revient quand même. Le gain réglé dans OBSBOT Center est conservé par la caméra.
- PTZBot retient votre choix et ce réglage d'origine, et les réapplique à son démarrage, quand la caméra est rebranchée (elle a pu l'oublier) et après une mise à jour de l'utilitaire OBSBOT. Si le réglage actuel de la caméra ne peut pas être lu, l'exposition automatique n'est pas activée et rien ne change.
- Elle passe par le SDK OBSBOT : sans lui, l'interrupteur est grisé, avec une note. Il reste utilisable pendant la vie privée : votre choix est retenu et affiché tout de suite, mais rien n'est envoyé à la caméra avant la fin de la vie privée, pour ne jamais réveiller une caméra endormie.
- Pour que l'app iPhone affiche le bouton, mettez d'abord PTZBot à jour sur le Mac : avec un PTZBot plus ancien, le bouton reste grisé.
- Avant de revenir à la 1.1.0, désactivez l'exposition auto : un PTZBot plus ancien ne connaît pas le réglage à remettre, et la caméra resterait en exposition automatique.
- **Pincer pour zoomer sur la vidéo (app iPhone).** Pincez l'image à deux doigts pour zoomer de 1× à 8×, centré entre vos doigts ; une fois zoomé, glissez à un ou deux doigts pour vous déplacer dans l'image, qui ne sort jamais de l'écran (à un doigt sur l'image entière, rien ne bouge) ; touchez deux fois pour revenir à l'image entière. Seul l'affichage est zoomé : rien n'est envoyé à la caméra, donc HomeKit, les enregistrements et le Mac ne changent pas. Un petit « 2,4× » apparaît pendant le geste, puis s'efface. Le joystick et le tap qui masque les commandes ne changent pas (un tap n'est pas un glissement), sauf que ce tap attend désormais une fraction de seconde pour se distinguer d'un double tap. Le zoom revient à 1× quand l'iPhone change d'orientation ou que l'app passe en arrière-plan ; il reste tel quel pendant la vie privée. Avec VoiceOver, l'image propose l'action « Revenir à l'image entière ».
- **Le suivi IA revient après une veille du Mac.** PTZBot retient désormais si le suivi IA est activé (interrupteur des apps, ou coupé par le joystick) et le rallume quand la caméra est rebranchée, au démarrage de PTZBot, à la sortie de veille du Mac, après la vie privée (une fois la caméra revenue en place) et après une mise à jour de l'utilitaire OBSBOT. Il relit aussi l'état réel du suivi toutes les 30 secondes (avec le SDK OBSBOT) : un suivi allumé depuis la caméra elle-même est gardé, et un suivi coupé hors de PTZBot (geste de la main, OBSBOT Center) alors qu'on l'avait vu allumé reste coupé, comme avec le joystick ; un suivi voulu mais perdu après un événement (branchement, réveil, vie privée, mise à jour) est rallumé. Un suivi perdu en silence, sans tel événement, ne revient plus tout seul. À la sortie de veille du Mac, PTZBot lit d'abord l'état de la caméra et ne rallume le suivi que s'il a été perdu : une caméra qui suivait encore n'est pas dérangée. Le suivi ne revient jamais pendant que la caméra est encore remise en place après la vie privée. L'interrupteur ne reste plus sur « État inconnu » après un rebranchement. La vie privée coupe toujours le suivi tant qu'elle est active.
- **Plus de fausse alerte « coreaudiod ne répond pas » après une veille du Mac.** Quand la caméra quitte le bus USB pendant la veille, go2rtc signale un délai dépassé qui déclenchait l'alerte. PTZBot vérifie maintenant coreaudiod lui-même avant de vous avertir, n'avertit qu'après deux vérifications ratées de suite, et ignore le bref chevauchement de deux ffmpeg vidéo pendant leur redémarrage.
- **Les captures bloquées de la caméra sont nettoyées.** Quand la caméra perd son alimentation pendant la veille du Mac, go2rtc relance de nouvelles captures au réveil mais laissait les anciennes en vie, figées sur la caméra disparue. PTZBot les repère maintenant (plus de 3 minutes, plus rien envoyé à go2rtc, vues deux fois à une minute d'écart) et les arrête en douceur ; une capture qui diffuse encore n'est jamais touchée. Les captures restées d'une session précédente de PTZBot sont arrêtées aussi, et quitter PTZBot arrête désormais toutes les captures, même bloquées.
- **La bonne alerte pour les captures bloquées.** Dans ce cas, le panneau affichait « coreaudiod ne répond pas » et proposait une commande de réparation qui ne s'appliquait pas. PTZBot vérifie maintenant coreaudiod d'abord : s'il répond, le panneau affiche « Des captures ffmpeg sont bloquées », sans commande (puis « Des captures ffmpeg sont bloquées : ouvrez le journal » au-delà de 5 minutes, quand le nettoyage n'aboutit pas) ; l'alerte coreaudiod ne vient qu'après deux vérifications ratées de suite.

## 1.1.0

**English**

- go2rtc is now part of PTZBot: turn on **go2rtc** in the panel (off by default) and PTZBot streams the camera to
  HomeKit and to the iPhone app while it is open. Its settings are in the new **Settings › Camera** tab, where an
  existing go2rtc configuration can be imported.
- go2rtc needs ffmpeg, which PTZBot does not include: install it with Homebrew (`brew install ffmpeg`).
- The first time, macOS may ask for camera access in the name of PTZBot (when PTZBot looks for the cameras listed in
  **Settings › Camera**), then for camera and microphone access in the name of "ffmpeg" (when go2rtc films): choose
  "Allow" every time, both are needed. The request in the name of "ffmpeg" comes back after Homebrew updates ffmpeg.
- When go2rtc is on, quitting PTZBot also stops the HomeKit camera; PTZBot asks for confirmation first.
- In the panel, each service shows a green dot when everything is normal; a status line appears only when something
  needs attention.
- Settings is now a window with tabs in its toolbar, with icons, like the settings of macOS: **General**, **Camera** and
  **OBSBOT SDK**. The window title follows the tab, its height adjusts smoothly, and the last tab you used is remembered.
- The OBSBOT SDK moves into **Settings › OBSBOT SDK**, which shows its state and holds everything the former **OBSBOT
  SDK** window did (choosing the archive, checks, authorization). The SDK line in the panel and the separate window are
  gone; when AI tracking is waiting for the SDK, an **Install SDK…** link under its switch opens that tab.
- go2rtc is now started by macOS (launchd) instead of as part of PTZBot: macOS no longer shows the green **Video
  Effects** button (portrait, backgrounds) in the menu bar while go2rtc is filming, and these effects cannot alter the
  HomeKit stream. go2rtc still stops with PTZBot, even if PTZBot crashes, and nothing is added to Login Items or to
  `~/Library/LaunchAgents`.

**Français**

- go2rtc fait désormais partie de PTZBot : allumez **go2rtc** dans le panneau (éteint par défaut), et PTZBot diffuse
  la caméra vers HomeKit et vers l'app iPhone tant qu'il est ouvert. Ses réglages sont dans le nouvel onglet
  **Réglages › Caméra**, où une configuration go2rtc existante peut être importée.
- go2rtc a besoin de ffmpeg, que PTZBot ne fournit pas : installez-le avec Homebrew (`brew install ffmpeg`).
- La première fois, macOS peut demander l'accès à la caméra au nom de PTZBot (quand PTZBot cherche les caméras listées
  dans **Réglages › Caméra**), puis l'accès à la caméra et au micro au nom de « ffmpeg » (quand go2rtc filme) :
  choisissez « Autoriser » à chaque fois, les deux sont nécessaires. La demande au nom de « ffmpeg » revient après une
  mise à jour de ffmpeg par Homebrew.
- Quand go2rtc est allumé, quitter PTZBot arrête aussi la caméra HomeKit ; PTZBot demande d'abord confirmation.
- Dans le panneau, chaque service montre une pastille verte quand tout est normal ; une ligne d'état n'apparaît que
  quand il faut y prêter attention.
- Les Réglages sont désormais une fenêtre à onglets dans sa barre d'outils, avec des icônes, comme les réglages de
  macOS : **Général**, **Caméra** et **SDK OBSBOT**. Le titre de la fenêtre suit l'onglet, sa hauteur s'ajuste en
  douceur, et le dernier onglet utilisé est retenu.
- Le SDK OBSBOT passe dans **Réglages › SDK OBSBOT**, qui montre son état et reprend tout ce que faisait l'ancienne
  fenêtre **SDK OBSBOT** (choix de l'archive, vérifications, autorisation). La ligne SDK du panneau et la fenêtre
  séparée disparaissent ; quand le suivi IA attend le SDK, un lien **Installer le SDK…** sous son interrupteur ouvre cet
  onglet.
- go2rtc est désormais lancé par macOS (launchd) et non plus comme une partie de PTZBot : macOS n'affiche plus le bouton
  vert « Effets vidéo » (portrait, arrière-plans) dans la barre des menus quand go2rtc filme, et ces effets ne peuvent
  pas altérer le flux HomeKit. go2rtc s'arrête toujours avec PTZBot, même si PTZBot plante, et rien n'est ajouté à
  « Ouverture » ni à `~/Library/LaunchAgents`.

## 1.0.7

**English**

- PTZBot is now signed with an Apple Developer ID and notarized by Apple: a freshly downloaded PTZBot opens without
  "Open Anyway". When updating from an earlier version, macOS says once that the app differs from the versions opened
  before and asks whether to open it: choose "Open Anyway". It may also ask again for access to the local network, and
  you may need to turn "Open at login" on again.
- The project moves to github.com/Djoko-cli/ptzbot; old links redirect there.
- Talkback: an update no longer turns Talkback on by itself when you had turned it off.

**Français**

- PTZBot est désormais signé avec un Developer ID d'Apple et notarisé par Apple : un PTZBot fraîchement téléchargé
  s'ouvre sans « Ouvrir quand même ». Depuis une version précédente, macOS dit une seule fois que l'app diffère des
  versions ouvertes jusque-là et demande s'il faut l'ouvrir : choisissez « Ouvrir quand même ». Il peut aussi
  redemander l'accès au réseau local, et il faudra peut-être réactiver « Ouvrir à la connexion ».
- Le projet passe à github.com/Djoko-cli/ptzbot ; les anciens liens y redirigent.
- Talkback : une mise à jour ne rallume plus Talkback de lui-même quand vous l'aviez éteint.

## 1.0.6

**English**

- Fixes an error that could appear in red under Talkback at each launch after updating from 1.0.4 ("Requestor lacks
  required entitlement"). Talkback itself kept working; the message no longer appears.

**Français**

- Corrige une erreur qui pouvait s'afficher en rouge sous Talkback à chaque lancement après une mise à jour depuis
  la 1.0.4 (« Requestor lacks required entitlement »). Talkback fonctionnait malgré tout ; le message n'apparaît plus.

## 1.0.5

**English**

- Talkback is now installed as a classic background agent (`~/Library/LaunchAgents`) instead of a login item
  registered with macOS. Updates no longer stop Talkback: after an update, PTZBot restarts `talkd` with the new
  version by itself. If Talkback was on, it stays on; nothing to do on your side.
- Talkback can no longer be turned on while PTZBot runs from a temporary location (Downloads or the disk image): move
  PTZBot to the Applications folder first.
- If you delete PTZBot while Talkback is on, see the README to remove the agent.

**Français**

- Talkback est désormais installé comme agent d'arrière-plan classique (`~/Library/LaunchAgents`) au lieu d'un
  élément d'ouverture inscrit auprès de macOS. Les mises à jour n'arrêtent plus Talkback : après une mise à jour,
  PTZBot relance de lui-même `talkd` dans sa nouvelle version. Si Talkback était allumé, il le reste ; rien à faire
  de votre côté.
- Talkback ne peut plus être allumé quand PTZBot tourne depuis un emplacement temporaire (Téléchargements ou image
  disque) : déplacez d'abord PTZBot dans le dossier Applications.
- Si vous supprimez PTZBot avec Talkback allumé, voyez le README pour retirer l'agent.

## 1.0.4

**English**

- The Talkback switch reacts at once: "Starting…" or "Stopping…" shows immediately while macOS registers the agent,
  and the panel no longer freezes.
- In the panel, "Playing" appears and disappears as soon as someone speaks. The talk button of the PTZBot iOS app
  follows Talkback being turned on or off within a fraction of a second.
- If macOS refuses to start Talkback right after it is turned on or after an update, PTZBot now registers it again by
  itself after a few seconds: no need to turn it off and on again.

**Français**

- L'interrupteur Talkback réagit tout de suite : « Démarrage… » ou « Arrêt… » s'affiche aussitôt pendant que macOS
  inscrit l'agent, et le panneau ne se fige plus.
- Dans le panneau, « En lecture » apparaît et disparaît dès qu'on parle. Le bouton pour parler de l'app PTZBot iOS
  suit l'allumage ou l'extinction de Talkback en une fraction de seconde.
- Si macOS refuse de lancer Talkback juste après son allumage ou après une mise à jour, PTZBot le réinscrit de
  lui-même au bout de quelques secondes : plus besoin de l'éteindre puis de le rallumer.

## 1.0.3

**English**

- Talk from the iPhone: with the updated PTZBot iOS app, hold the microphone button to speak through the Mac's
  built-in speakers, at home or away. PTZBot passes the voice to Talkback, which must be on.
- After this update, PTZBot re-registers the Talkback agent by itself at first launch: macOS no longer refuses the
  new version of `talkd`. Nothing to do on your side.

**Français**

- Parler depuis l'iPhone : avec l'app PTZBot iOS à jour, maintenez le bouton micro pour parler par les haut-parleurs
  intégrés du Mac, à la maison ou à distance. PTZBot transmet la voix à Talkback, qui doit être allumé.
- Après cette mise à jour, PTZBot réinscrit de lui-même l'agent Talkback au premier lancement : macOS ne refuse plus
  la nouvelle version de `talkd`. Rien à faire de votre côté.

## 1.0.2

**English**

- Talkback: the microphone button of the camera in the Home app now plays your voice on the Mac's built-in
  speakers, even when PTZBot is closed. Turn on "Talkback" in the panel, give your Homebridge host's address in
  `~/Library/Application Support/ObsbotNacelle/talkd.json` (see the README), then add the Homebridge line given
  there. While someone speaks, the speakers are raised to at least 30 % (or unmuted), then put back. Only your
  Homebridge host and the Mac itself are accepted; no microphone is opened and no sound is recorded.

**Français**

- Talkback : le bouton micro de la caméra dans l'app Maison fait désormais sortir votre voix par les haut-parleurs
  intégrés du Mac, même PTZBot fermé. Allumez « Talkback » dans le panneau, indiquez l'adresse de votre hôte Homebridge
  dans `~/Library/Application Support/ObsbotNacelle/talkd.json` (voir le README), puis ajoutez la ligne Homebridge
  donnée dans le README. Pendant la parole, les haut-parleurs sont remontés à 30 % au moins (ou sortis de la sourdine),
  puis remis comme avant. Seuls votre hôte Homebridge et le Mac lui-même sont acceptés ; aucun micro n'est ouvert
  et aucun son n'est enregistré.

## 1.0.1

**English**

- Instant AI tracking: once the OBSBOT SDK is loaded, turning tracking on or off takes effect within a few
  milliseconds instead of about four seconds. PTZBot keeps `obsbot-ai` running while an iPhone or the Mac is
  controlling the camera, and stops it after ten minutes without activity. The first order after opening the app
  can still take a few seconds, the time for the SDK to load; after that, it is immediate. PTZBot recompiles
  `obsbot-ai` by itself after this update, if the SDK is installed.
- The app now has an icon: the photo of the camera.

**Français**

- Suivi IA instantané : une fois le SDK OBSBOT chargé, allumer ou couper le suivi prend effet en quelques
  millisecondes, au lieu d'environ quatre secondes. PTZBot garde `obsbot-ai` en marche tant qu'un iPhone ou le Mac
  pilote la caméra, et l'arrête après dix minutes sans activité. Le premier ordre après l'ouverture de l'app peut
  encore prendre quelques secondes, le temps que le SDK se charge ; ensuite, c'est immédiat. PTZBot recompile
  `obsbot-ai` seul après cette mise à jour, si le SDK est installé.
- L'app a désormais une icône : la photo de la caméra.

## 1.0.0

**English**

- PTZBot for Mac now comes as a disk image: drag it into Applications. The first time, macOS asks you to confirm
  with "Open Anyway" in System Settings › Privacy & Security.
- Automatic updates with Sparkle, signed with an Ed25519 key: PTZBot checks at launch and every 24 hours, and
  installs when you quit or with "Install and Relaunch". "Check for Updates…" and "Settings…" are in the panel.
- The app speaks English and French, including the errors reported by ptzd. By default it follows macOS; the
  "Language" setting in Settings (Automatic, Français, English) lets you choose.
- obsbot-ai is no longer shipped: PTZBot compiles it on your Mac from the OBSBOT SDK you provide, with Apple's
  developer tools. If you installed the SDK with an earlier build, reinstall it from its archive or folder.

**Français**

- PTZBot pour Mac s'installe désormais depuis une image disque : glissez-le dans Applications. La première fois,
  macOS demande de confirmer par « Ouvrir quand même » dans Réglages Système › Confidentialité et sécurité.
- Mises à jour automatiques par Sparkle, signées par une clé Ed25519 : PTZBot cherche au lancement puis toutes les
  24 heures, et installe à la fermeture ou par « Installer et relancer ». « Rechercher les mises à jour… » et
  « Réglages… » sont dans le panneau.
- L'app parle français et anglais, erreurs de ptzd comprises. Par défaut, elle suit macOS ; le réglage « Langue »
  des Réglages (Automatique, Français, English) permet de choisir.
- obsbot-ai n'est plus livré : PTZBot le compile sur votre Mac à partir du SDK OBSBOT que vous fournissez, avec les
  outils de développement d'Apple. Si vous aviez installé le SDK avec une version précédente, réinstallez-le depuis
  son archive ou son dossier.
