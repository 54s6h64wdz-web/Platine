# Platine — passage de relais pour Claude Code

Ce fichier est lu au début de chaque session. Il résume le projet, les règles de travail
et où on en est (9 décembre 2026, 3e session). Mets-le à jour à la fin de chaque session.

## Avec qui tu travailles

- Mounir (« genetic » à la SACEM), beatmaker sous FL Studio, conseiller chez Orange. Il n'est pas
  développeur : il comprend la structure, mais pas le code.
- Réponds **en français**, simplement, étape par étape. Quand il doit agir (Xcode, réglages), dis
  exactement où cliquer.
- Il teste sur son iPhone (« iMounir 18 Pro », iPhone 18 Pro, depuis le 19 déc. ; avant : « iMounir Air ») et envoie des captures. Ses retours sont courts :
  reformule ce que tu as compris si c'est ambigu, sinon fais.
- **Pas d'usine à gaz** (demande de Mounir, 9 déc.) : à chaque décision, préférer le plus léger — rien qui
  tourne en fond sans raison, pas d'animation continue inutile, pas de fichier ajouté dans ses dossiers.
  Repères : ~120 i/s pendant la lecture, processeur bas à l'arrêt, pas de chauffe, « Impact énergétique »
  faible dans Xcode (Debug navigator), peu de % dans Réglages → Batterie.
- **Ne jamais écraser le travail d'avant** : la PWA reste disponible à côté de l'app native.

## Les quatre versions de Platine

| Version | Où | État |
| --- | --- | --- |
| PWA (V1, la référence) | ce dépôt, racine : `index.html`, `sw.js`, `scratch-worklet.js` ; en ligne sur https://54s6h64wdz-web.github.io/Platine/ | Build 101 (5.7.1), stable |
| App Mac (Electron) | `mac/` ; `.dmg` dans la release `mac` du dépôt | 1.2.3, plus installée sur le Mac de Mounir (16 déc.) |
| App iOS hybride (la PWA dans une WKWebView) | `ios/` ; projet Xcode `~/iOS App Dev/Platine` | Mise de côté |
| **Platine N (iOS natif, SwiftUI)** | projet Xcode `~/iOS App Dev/PlatineNative` ; copie de sauvegarde dans `native/` | **En cours** |

Dépôt GitHub : `54s6h64wdz-web/Platine`. On pousse directement sur `main`.
Copie locale du dépôt : `~/iOS App Dev/Platine-GitHub` (créée le 8 déc., session 2). Pour sauvegarder :
`git pull`, recopier `PlatineNative/*.swift` dans `native/PlatineNative/` et `CLAUDE.md` à la racine,
commit. **Sauvegarde auto depuis le 10 déc.** : un crochet `.git/hooks/post-commit` (pas dans le dépôt) envoie chaque
commit sur GitHub en fond ; la clé GitHub de Mounir (jeton « Platine Mac », accès au seul dépôt Platine, Contents en
lecture/écriture) est dans le trousseau du Mac. Plus besoin de « Push origin ». Vérifier avec `git status -sb`
(pas de « ahead »). Si le jeton expire ou est refusé : Mounir en régénère un et relance `git push` dans le Terminal.
(`~/iOS App Dev/Platine` est le projet Xcode hybride, pas le dépôt.)
Pour lire le code de la V1 sans le dépôt : `curl` de https://54s6h64wdz-web.github.io/Platine/index.html.

### Règles de publication

- **PWA** : à chaque changement, monter ensemble `BUILD` dans `index.html`, `CACHE` dans `sw.js`
  et `version.json` (même numéro de build).
- **App Mac** : version dans `mac/preload.js` et `mac/package.json`.
- **Platine N** : le vrai projet est `~/iOS App Dev/PlatineNative`. Après chaque série de changements,
  recopier les sources dans `native/` du dépôt, puis commit (l'envoi sur GitHub est automatique). Messages de commit en français,
  qui disent ce qui change pour Mounir.
- **Après chaque série de changements qui compile : installer et lancer l'app sur l'iPhone** sans
  attendre qu'il le demande (demande de Mounir), si l'iPhone est connecté.
- **Documentation Notion à tenir à jour à chaque fonction ajoutée ou modifiée** (demande de Mounir, 10 déc.) :
  page « Documentation de Platine » (id `4320c1ea-99ce-81aa-957e-e96535317ab9`, sous « Platine — vers l'app native »).
  Sous-pages : 1. Le problème et l'idée (`4320c1ea-99ce-8112-9e0c-ecb6ee313a21`, récit de Mounir mis le 11 déc.),
  2. Cahier des charges (`4320c1ea-99ce-81e6-9992-f364ee6f4716`, ✅ fait / 🧪 à tester / ⏳ prévu),
  3. Fonctionnement (`4320c1ea-99ce-81e3-a9de-dda31c0e417c`), 4. Structure (`4320c1ea-99ce-81ab-875f-dbf5929ea0ac`),
  5. Journal (`4320c1ea-99ce-81a1-8259-db5b0e803e66`, le plus récent en haut), 6. Méthode (`4320c1ea-99ce-81e1-841a-c154a0a2eef0`).
  À chaque changement : Fonctionnement + une ligne datée au Journal (+ Cahier des charges si besoin) + date de mise à jour.
  Feuille de route Notion : `42c0c1ea-99ce-81c0-8b47-d4e807b503ae`.

## Les mots de Platine (décidés avec Mounir le 11 déc.)

- **Fichier** : un fichier audio du dossier iCloud (WAV, MP3…), la seule chose qui existe sur le disque. Onglets Dossiers et Tous.
- **Version** : un fichier rangé dans un projet. **Projet** : un morceau / une idée, qui regroupe ses versions.
- Règles : chaque fichier est dans un seul projet, toujours (seul = projet à une version). Les doublons (même audio, autre
  format) ne sont pas des versions. La favorite est la version jouée par défaut, toujours la première. Un fichier arrive dans
  un projet par son nom (auto), par une famille confirmée, ou à la main (« Ajouter à un projet »). La main gagne toujours.
- Dans l'interface, on ne dit plus « son » pour l'objet (« Modifier la version », « N fichiers », « N versions »).
  « Son » reste pour l'audio lui-même (« le son est coupé », « familles de sons »).

## Platine N : installer sur l'iPhone

- Compte Apple gratuit : l'app expire au bout de 7 jours, il faut la réinstaller depuis Xcode.
- Le projet utilise des dossiers synchronisés : un fichier `.swift` ajouté dans `PlatineNative/`
  est compilé tout seul, sans toucher au projet.
- La compilation en Debug est en `-O` (réglage `SWIFT_OPTIMIZATION_LEVEL`) pour que le son et
  l'interface soient fluides depuis Xcode.
- En ligne de commande : **ça marche** (vérifié le 8 déc., la signature passe par le compte Apple de
  Xcode). iPhone = `00008160-001154883E880036` (iMounir 18 Pro ; l'ancien iPhone Air était `00008150-001E18102620401C`), app = `com.genetic.PlatineNative`. Après l'installation :
  `xcrun devicectl device process launch --device <id> com.genetic.PlatineNative`.
  ```
  cd ~/iOS\ App\ Dev/PlatineNative
  xcodebuild -project PlatineNative.xcodeproj -scheme PlatineNative -destination 'platform=iOS,name=iMounir 18 Pro' -allowProvisioningUpdates build
  xcrun devicectl list devices
  xcrun devicectl device install app --device <id> <chemin du .app dans DerivedData>
  ```
  Si la signature échoue, demander à Mounir d'appuyer sur ▶ dans Xcode (appareil « iMounir 18 Pro »). Si xcodebuild dit « No Accounts » : Mounir se reconnecte dans Xcode → Réglages → Comptes
  (arrivé le 19 déc. après une mise à jour de Xcode). Un nouvel iPhone doit être ajouté avec `-allowProvisioningDeviceRegistration`,
  puis Mounir fait confiance au compte sur l'iPhone (Réglages → Général → VPN et gestion de l'appareil).
- Pour vérifier sans iPhone : simulateur « iPhone Air (27.2) ».
- Les aperçus Xcode (#Preview) ne marchent pas : le Debug est en `-O`. Pour voir un visuel, le copier
  dans un petit programme Mac (`swiftc`) qui fait un `ImageRenderer` → PNG (fait pour `AuraBackground`).

## Platine N : les fichiers

| Fichier | Rôle |
| --- | --- |
| `DeckCore.swift` | Moteur audio temps réel (fil audio) : lecture à toute vitesse avant/arrière, scratch qui suit le doigt (même lissage que `scratch-worklet.js`), plateau lourd, tape stop, boucle avec queue de reverb recollée, bascule de version en fondu de 12 ms, mute calé sur la mesure, position lissée pour l'écran. Reçoit des messages (boîte aux lettres + verrou) ; ne libère jamais de mémoire. |
| `Deck.swift` | La platine : décodage, mémoire des versions décodées d'avance (650 Mo max), réglages par son (`TrackSettings`), loop (A/B, downbeat en deux temps, mesures), BPM (nom, manuel, détecté), gain/normalisation, mute, écran verrouillé. |
| `Analysis.swift` | Portage de la V1 : enveloppe, `analyzeLoop` (downbeat + mesures en multiple de 4), longueur de queue, `detectTempo` (flux spectral, FFT Accelerate). |
| `Library.swift` | Dossiers iCloud (signets), scan, pochettes, regroupement en projets/versions, infos modifiées (`TrackMeta`), étoile, playlists (+ intelligentes). Pochettes : voir session 3. |
| `Names.swift` | Lecture des noms de fichiers (BPM, tonalité, « Artiste - Titre », versions). Testé par le banc d'essai `Tests/` (voir plus bas). |
| `Tags.swift` | Écrit titre, artiste, BPM, tonalité, pochette DANS les fichiers (MP3 : ID3v2 ; WAV : bloc « id3 » + LIST/INFO ; M4A : métadonnées iTunes, copie sans réencodage). Copie vérifiée (même durée) puis remplacement, date du fichier gardée. `Tagger` : quand écrire (réglage `Prefs.writeTags`, éteint par défaut ; bouton dans Modifier). |
| `PlayerView.swift` | Lecteur : disque (images en cache, seule l'impression tourne), forme d'onde, A · Downbeat · temps · B, transport, mute, feuille Edit (Vitesse/Volume/Loop), réglages de la platine. |
| `ContentView.swift` | Bibliothèque : Projets / Dossiers / Tous / Playlists, tris, menu « … », vue playlist, mini-lecteur. |
| `Edit.swift` | Modifier un son, ajuster la pochette sur le disque, recherche d'images Openverse, ajout à une playlist, playlist intelligente, Paramètres. |
| `Visuals.swift` | Ambiances Thermique / Chrome / pochette, grain, disque (base, reflets, ombre), impression du CD (textes en arc, logos L∞P DISC et LLL). Fond animé = copie des `@keyframes` de la V1 (`keyframes()` + `Pose`, tailles en vmin). |
| `Theme.swift` | Couleurs (`Theme.main` = couleur principale, choisie dans `Palette`), polices, petits composants, geste « retour par le bord gauche » (`edgeBack` : l'écran part à droite puis se ferme sans animation). |
| `Prefs.swift` | Paramètres de l'app et de la platine. |
| `Monitor.swift` | Moniteur : images/s, processeur, mémoire. |
| `VideoExport.swift` | Export vidéo 9:16 (1080 × 1920, 30 i/s, H.264 + AAC) : `VideoJob` (le son : loop en passages entiers, ou la durée voulue à travers la loop, ou le morceau entier), `VideoFrames` (une image : fond « Marée » — 4 nappes de couleur de l'ambiance, très floues, deux montent du bas avec les basses, deux descendent du haut avec le niveau du son —, grain très marqué tiré au hasard à chaque image, disque qui fait des tours entiers, forme d'onde qui défile, « powered by PLATINE », titre masqué par défaut, grain), `VideoExporter` (fichier), `VideoExportView` (écran). |
| `Tilt.swift` | **Expérimental** (Paramètres → Expérimental, éteint par défaut, `Prefs.tilt`). `Tilt` : inclinaison (CoreMotion 60 Hz, lecteur ou atelier ouvert seulement, coupé en Économie d'énergie / arrière-plan, position de repos qui se recale en ~8 s). `CDLight` : couche arc-en-ciel calculée par le shader `cdLight` sur le disque argent `DiscArt.plainBase` (`CDSurface`, `DiscBaseLayer` au lecteur). `PrintLayer` : impression qui tourne + reflet de l'autocollant (shader `stickerGloss`) quand il y a une pochette. `CDParam` : les 19 réglages en 5 groupes, valeurs dans `Prefs.cdVals` (dictionnaire, vide = départ). `CDLab` : écran « Atelier reflets » (curseurs en direct, « Copier les valeurs »). |
| `CDLight.metal` | `cdLight` : (1) reflets arrondis = diffraction (modèle de Jos Stam, spectre d'Alan Zucconi), (2) reflets droits = cônes arc-en-ciel depuis le centre dont l'angle s'ouvre/se ferme (inclinaison avant/arrière) et tourne (gauche/droite) ; couleur posée en alpha sur l'argent. `stickerGloss` : reflet de la même lampe sur l'autocollant imprimé (éclat net + halo satiné, Blinn-Phong). Compiler un `.metal` demande la « Metal Toolchain » de Xcode (téléchargée le 10 déc., 839 Mo). |
| `ProjectEdit.swift` | **Modifier le projet** (`ProjectEditView`) : nom (écrit dans le champ « Projet » de chaque son, vide = nom automatique), pochette (`CoverChooser`, commun avec Modifier un son), liste des versions avec Masquer (œil) et Sortir, « Remettre » tant que la feuille est ouverte. Pas de BPM (il change d'une version à l'autre). |
| `Families.swift` | **Familles de sons** : `SoundPrint` (empreinte d'un son : lecture mono 11 kHz par morceaux, séparation notes/batterie, 12 notes par temps, bouts de 2 mesures, ≈ 15 Ko en cache `Caches/Empreintes`), `Families` (analyse en fond après chaque synchro, 2 sons à la fois, coupée en arrière-plan et en Économie d'énergie ; comparaison refaite seulement si l'ensemble des empreintes change ; couples au-dessus de 3 écarts-types ; liens confirmés `platine.native.links` qui fusionnent les projets dans `Library.group` ; refus `platine.native.linksNo`). |
| `FamiliesView.swift` | Bandeau « N familles de sons trouvées » en haut des Projets, écran des suggestions (écouter, Relier, Pas lié, Séparer), ligne des Paramètres (`Prefs.families`, allumé par défaut). |
| `PlatineFile.swift` | Fichier `Platine.json` à la racine du dossier de sons, partagé entre l'iPhone et le Mac (voir session 4). |
| `KeyPiano.swift` | Bulle de la tonalité au lecteur : `RootNote.of` (tonalité → root note FL Studio pour jouer sur les blanches, C5 = 60), `KeyChip` (popover iOS, en verre sur iOS 26), `KeyBubble` (piano d'une octave, root allumée en citron). |
| `Artists.swift` | **Artistes** : `ArtistPicker` (pastilles des artistes choisis, recherche rapide parmi ceux déjà utilisés, « Ajouter « … » »), `ArtistsSheet` (toucher l'artiste au lecteur : ce son ou tout le projet), `VersionRename` (renommer une version), `Flow` (rangée de pastilles qui passe à la ligne). |
| `Mac.swift` | **Version Mac (Mac Catalyst)** : `Mac.on` (vrai seulement sur le Mac), taille mini de la fenêtre (900 × 640), `MacKeys` (espace = lecture / pause, ← / → = version précédente / suivante), `MacLook` + `macCard` (bibliothèque et lecteur = deux cartes arrondies de 12 pt sur fond noir, écart 8 pt, comme Spotify), `MacPlayerCard` (lecteur à droite ; séparation invisible qui montre un trait blanc au survol, la flèche de la souris devient ◁|▷ (`Mac.cursor` : NSCursor par le runtime ObjC, `pointerStyle` n'existe pas sur Catalyst), glisser = largeur de 360 pt à « fenêtre − 420 », double-clic = 440, clé `mac.playerW`), `Hosted` (le lecteur dans son propre `UIHostingController`). |
| `MirrorRec.swift` | **Vidéo miroir** (15 déc.) : lecteur → partager → « Vidéo miroir (caméra selfie) ». `MirrorRec` : caméra avant (`AVCaptureSession`, 720p, en miroir ; sens donné par `AVCaptureDevice.RotationCoordinator` pour l'aperçu et l'enregistrement, figé pendant une prise ; un angle fixe de 90° donnait une image couchée), écran bloqué en portrait pendant le mode (`Orientation.portraitOnly`, `AppDelegate`), disque argent sans autocollant au lecteur (`CameraMirror` = `AVCaptureVideoPreviewLayer` masqué par `DiscArt.plainBase`, impression sans pochette). « Enregistrer » lance la lecture et enregistre : le son qui sort de la platine (`Deck.tapOutput`, robinet sur `mainMixerNode`, jamais le micro ; moteur gardé éveillé), la caméra (`CamRecorder`, H.264) et la position du son 30 fois/s (minuterie en mode `.common`). Arrêt (ou 3 min) : vidéo fabriquée comme l'export (`VideoFrames.mirror` : reflet terni à 82 %, disque qui tourne comme il a tourné, scratch compris ; un saut > 0,5 s ne fait pas sauter le disque), `VideoExporter.encode` partagé. `MirrorResultView` : aperçu, partager, refaire. Essai sans caméra : `-PlatineMirrorTest` (simulateur, 8 s → `Documents/mirror-test.mp4`). Permission `NSCameraUsageDescription` dans `project.xcproj`. |
| `GeneticLogo.swift` | Logo GENETIC imprimé sur le CD (tracé + règle « mentionne genetic »). |
| `Bench.swift` | Banc de mesure, seulement avec l'argument `-PlatineBench` : 5 scènes de 24 s (bibliothèque, lecteur en pause, lecture, mini-lecteur…), son coupé, résultats dans `Documents/bench-<nom>.json` de l'app. |

Code de référence de la V1 dans `index.html` : `analyzeLoop`, `buildLoopBuffer`, `detectTempo`,
`onsetStrength`, `markAB`, `setDbMode`, `drawWave` (barres sur grille de temps), `DISC_UI`
(réglages platine), `backTarget` (retour bord gauche), gestes du disque (grand geste vers le bas).

## Mesurer les performances (banc de mesure)

```
xcrun xctrace record --template 'Time Profiler' --device 00008160-001154883E880036 --time-limit 135s \
  --output mesure.trace --launch -- com.genetic.PlatineNative -PlatineBench -PlatineBenchLabel nom
xcrun devicectl device copy from --device 00008160-001154883E880036 --domain-type appDataContainer \
  --domain-identifier com.genetic.PlatineNative --source Documents/bench-nom.json --destination nom.json
```
Essai de l'export vidéo sans toucher l'iPhone : lancer avec `-- -PlatineVideoTest` (10 s du premier projet
avec BPM), puis récupérer `Documents/video-test.mp4` et `video-test.txt` de la même façon.

Puis `xctrace export --xpath '/trace-toc/run[@number="1"]/data/table[@schema="time-profile"]'` pour voir
où part le processeur. (`--attach` ne trouve pas l'app : utiliser `--launch`.)

Résultats du 9 déc. (processeur moyen, 100 % = un cœur) :

| Scène | Avant | Après |
| --- | --- | --- |
| Bibliothèque, rien ne joue | 39 % | 0,7 % |
| Lecteur ouvert, en pause | 45 % | 9 % |
| Lecteur, lecture | 50 % | 19 % |
| Bibliothèque + mini-lecteur, lecture | 32 % | 7 % |
| Bibliothèque, en pause | 46 % | 1,5 % |

Images/s : 79–110 avant, 118–120 après. Mémoire dans la bibliothèque : 107 → 31 Mo.

## Pièges déjà rencontrés

- Un dégradé radial flou (`RadialGradient` + `.blur`) est dessiné par le processeur (CoreGraphics),
  et redessiné à chaque image dès qu'une vue animée le touche (ici le grain) : c'était 85 % du
  processeur de l'app. Le dessiner une fois en image (`ImageRenderer`, voir `LibraryAura.halo`).
- `TimelineView(.animation)` tourne à 120 i/s même quand rien ne bouge : lui passer `paused:`
  (`deck.animating`, mis à jour par le ticker du Deck ; `deck.kickUI()` pour réveiller).
- Dessiner du texte dans un `Canvas` à chaque image coûte cher : images gardées (`BarLabel`).

- Un `Canvas` dans un `TimelineView` ne se redessine que si sa closure capture une valeur qui
  change (passer le temps en paramètre).
- Pas d'animation implicite `repeatForever` sur un bouton : elle entraîne aussi sa position.
  Utiliser un `TimelineView` pour faire tourner une icône.
- `clipShape` coupe le fond au ras des zones sûres (bandes noires) : utiliser
  `.mask { … .ignoresSafeArea() }`.
- Forme d'onde : barres posées sur une grille de temps fixe, hauteur = crête de la tranche,
  sinon elle « vibre ».
- Fil audio : pas d'allocation ni de libération ; les tampons appartiennent à `PCM`
  (gardés 2 s après une bascule).
- Queue de la loop (`DeckCore.tailOn`) : recollée au début de la loop seulement après un vrai retour B → A
  (pas au lancement, ni après un seek, ni en arrivant de l'avant de A ; 13 déc., demande de Mounir). La vidéo la garde au départ
  (elle reboucle sans fin).
- Départ d'un morceau (`DeckCore.snap`, 16 déc., demande de Mounir) : nouveau morceau, autre version ou reparti du début =
  vitesse pleine d'un coup ; le tape start (rampe `kStart`) ne sert qu'à la reprise après une pause.
- Couleurs des reflets (`CDLight.metal`, `pastel`) : celles de l'ancien disque (lavande, cyan, menthe, jaune, rose, pas de rouge),
  à la place du spectre (16 déc.). Xcode 27.3 avait perdu la Metal Toolchain : `xcodebuild -downloadComponent MetalToolchain`.
- Nouveaux champs de réglages : toujours optionnels (`Codable` lit les anciens réglages sans erreur).
- Un geste attaché à une vue qu'on déplace avec `.offset` : mesurer en `coordinateSpace: .global`,
  sinon la translation est faussée par le déplacement lui-même.
- Fermer une feuille ou un plein écran après l'avoir fait glisser : `Transaction` avec
  `disablesAnimations`, sinon double animation (à droite puis vers le bas). Le lecteur a
  `.presentationBackground(.clear)` pour qu'on voie la bibliothèque derrière pendant le geste.
- Un mute ou un seek pendant que le moteur dort : appeler `wake()` (le moteur se met en veille
  après 30 s sans lecture).

## Où on en est

- Liste complète des fonctions de la V1 et état dans Platine N (Mounir la tient à jour) :
  https://claude.ai/artifact/95ftGYaXm1ifsDfSiyZWyn — 76 portées, 2 partielles, 6 inutiles sur iPhone.
- Tout ce qui a été porté le 8 décembre compile et s'installe, mais **reste à tester sur l'iPhone**,
  surtout : loop (A, B, Downbeat, queue recollée, 4 mesures), physique du disque et ses réglages,
  détection du tempo, pochettes (choisir, chercher, ajuster, fichier dans iCloud), playlists,
  Modifier, Paramètres, gestes (bord gauche, grand geste vers le bas sur le disque), mute.
- Dernières demandes faites : bouton mute (un toucher = coupé jusqu'à la mesure suivante avec
  anneau qui se vide, double toucher = tenu, fondu de 6 ms, zone muette visible sur la forme
  d'onde, logo haut-parleur barré).
- Session 2 (8 déc.) — à tester sur l'iPhone :
  - retour par le bord gauche : une seule animation (l'écran part à droite, la bibliothèque apparaît derrière) ;
  - feuille Edit : glisser à gauche/droite pour passer de Vitesse à Volume à Loop (pages) ; le bord
    gauche ne ferme la feuille que depuis Vitesse ;
  - fond du lecteur refait comme la V1 : bandes Thermique bien plus larges que l'écran (plus deux
    « cercles »), qui dérivent/tournent/respirent en 13 et 15,5 s ; Chrome a retrouvé ses deux nappes
    flottantes et son second dégradé qui va et vient ; les trois taches de couleur errent en 27 à 43 s
    (avant : 3 à 6 fois plus lent). Si Mounir veut encore « plus zoomé » : agrandir les tailles en vmin
    dans `AuraBackground` ;
  - menu d'un son ou d'un projet : appui long sur la ligne (les « … » sont retirés).
  - 2e retour de Mounir, corrigé : flash du lecteur à la fin du geste de retour (l'écran revenait
    à sa place une image avant de fermer) ; grand geste vers le bas aussi sur la forme d'onde
    (`waveMode` : le premier mouvement décide défiler ou fermer) ; forme d'onde sans aucun fond
    comme la V1 (loop = deux traits orange de 3 pt, mesures par-dessus les barres, début/fin du son,
    plus de teinte bleue à l'envers ni orange sur la zone muette) ; logo LOOP DISC redessiné comme
    la V1 (∞ penché, lettres étirées et penchées de 12°, reflet sur le petit disque).
  - 3e retour : ∞ du logo aplati (×0,76) et centré sur les lettres (texte posé sur sa ligne de base
    via `firstBaseline`) ; geste vers le bas plus tolérant : sens décidé dès 10 pt à ±45°, puis on suit
    le doigt même s'il dévie ; ferme si > 110 pt, ou lancé à > 600 pt/s, sauf si le doigt remontait.
  - 4e retour (« encore inconsistant ») : vraies causes trouvées. (1) Le disque et la forme d'onde
    mesuraient le doigt dans le lecteur qui descend (repère local décalé par `.offset`) : le chemin
    paraissait divisé par deux. Tout est maintenant mesuré en `.global`. (2) La rangée horizontale
    des versions captait le glissement. Le geste général est maintenant un `simultaneousGesture`
    (il laisse la main au disque, au défilement de la forme d'onde et au pincement).
    Seuils actuels : sens décidé à 8 pt, « vers le bas » jusqu'à ~55° de la verticale ; ferme
    dès 70 pt, ou > 350 pt/s, sauf si le doigt remonte. Disque : 1,5× vertical, 80 pt (45 pt vite).
    → Mounir : « ça a l'air bon ».
  - Version favorite : étoile au début de la rangée des versions du lecteur (la version jouée devient
    celle qui se lance par défaut) + appui long sur une pastille de version. Toujours aussi dans Modifier.
    L'identifiant d'un projet ne dépend plus de la favorite (`natural`), sinon l'ambiance changeait.
  - BPM : un son sans BPM dans son nom ne prend plus d'office celui des autres versions
    (`Track.bpmInherited`) : la détection auto se lance pour lui (affiché « ≈ ») ; le BPM des autres
    versions ne sert que si la détection est éteinte ou échoue. Les BPM hérités ne servent plus
    d'indice à `detectTempo`.
  - Accueil : tirer vers le bas n'est plus un « tirer pour rafraîchir » (`.refreshable` retiré) :
    au-delà de 64 pt (`onScrollGeometryChange`), une barre de recherche s'ouvre en haut avec le
    clavier, et la synchro se lance en fond. Recherche dans toute la bibliothèque : « Projets »
    (nom ou une de leurs versions) puis « Sons » (titre, dossier, BPM). Le champ de l'onglet Tous
    est retiré (remplacé par celle-ci). Vérifié au simulateur (bibliothèque vide), pas les résultats.
    Toucher n'importe où sous la barre range le clavier (`simultaneousGesture` de tap sur le contenu,
    hauteur mini = écran pour couvrir le vide) ; toucher la barre le fait revenir. Vérifié au simulateur.
    Faire défiler la liste range aussi le clavier dès le début du geste (`onScrollPhaseChange` →
    `.interacting`), sauf pendant le geste qui vient d'ouvrir la recherche (`pulled`). Vérifié au simulateur.
- Mounir relit l'historique pour retrouver d'anciennes demandes : les ajouter à la section
  « Demandes en dehors de la V1 » de la liste.

- Session 3 (9 déc.) — à tester sur l'iPhone :
  - **Banc d'essai des noms** : `Tests/noms.tsv` (≈130 noms : vrais noms d'origine de prods de rappeurs
    trouvés sur les « trackers » de fuites — Ye, Ken Carson —, habitudes courantes des beatmakers, cas de la
    bibliothèque de Mounir) avec le BPM, la tonalité et le projet attendus. Lancer `Tests/lancer.sh` (compile
    `Names.swift` sur le Mac) : 274/274. **À relancer après chaque changement de `Names.swift`**, et y ajouter
    les noms des packs de beatmakers que Mounir apportera.
  - `Names.swift` lit maintenant : BPM sans le mot « bpm » (« @140 », « (140) », « [140] », « Titre_140_Cmin »,
    « Titre - 140 - Gm », « 140 » collé à une tonalité) ; tonalités « Cmin / C minor / Cm / c#m / Bbm / CMIN »,
    en français (« Fa mineur », « do majeur », « La# min ») ; « _AM_ » ou « am » n'est plus une tonalité ;
    regroupement : « Copy of X », « X - Copie », « X (1) », « Artiste - Titre Master v2.0 » (on coupe au
    premier mot de version), « Rewind - 20260809-134550_bass » (pistes d'une même prise ensemble), noms par
    défaut (« New Recording », « Pattern », « Sans titre ») jamais regroupés.
  - Réglage « Modifier automatiquement les métadonnées » (Paramètres, éteint par défaut) : à chaque changement
    (Modifier, pochette, BPM tapé ou détecté), Platine écrit les infos dans le fichier. Bouton « Écrire les
    infos dans le fichier » dans Modifier (marche même réglage éteint). Testé sur des copies au Mac (WAV, MP3,
    M4A relus par AVFoundation, date gardée) ; pas encore sur l'iPhone ni dans FL Studio.

  - Icônes : 5 icônes fournies par Mounir (zip « Platine icones », 1024 px). Par défaut « Z6 » (aura claire,
    ∞ noir) dans `AppIcon`. Autres choisissables dans Paramètres → « Icône de l'app » (`IconPicker`, Edit.swift) :
    `AppIcon-Noir`, `AppIcon-Citron`, `AppIcon-NoirCitron`, `AppIcon-Platine`. Aperçus = images `Apercu-*`
    (240 px). Réglage du projet `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES` (dans `project.xcproj`).
    iOS affiche une alerte « Vous avez changé l'icône » à chaque changement (normal, impossible à enlever).

  - Accueil : le bouton synchro (flèches qui tournent) est remplacé par une loupe : elle remonte en haut et
    ouvre la recherche (la synchro se lance en fond, comme en tirant vers le bas). « Synchro… » reste écrit
    sous le titre. Vérifié au simulateur.
  - **10 déc. : Mounir n'aime pas la recherche en tirant vers le bas** → retirée. Tirer vers le bas = de nouveau
    « tirer pour rafraîchir » (`.refreshable`, la roue tourne jusqu'à la fin du scan). La recherche s'ouvre
    seulement avec la loupe (qui ne lance plus la synchro).
  - **Reflets qui suivent l'inclinaison** (10 déc., demande de Mounir) : pencher le téléphone fait tourner l'arc-en-ciel
    du CD au lecteur. Banc de mesure, téléphone posé : lecteur en pause 9,2 → 10 % (capteurs), le reste inchangé.
    Pas mesuré en bougeant le téléphone (seules deux images tournent : coût attendu faible).
    Retour de Mounir : « cool mais pas suffisamment wow, on n'a pas l'impression de tenir un CD » → passé en
    **Expérimental** dans Paramètres (éteint par défaut), latence réduite (60 Hz, lissage 0,6, zone morte 0,3°).
    Idée de Mounir : le « cône » arc-en-ciel (secteur partant du centre) qui s'élargit / se resserre et tourne avec
    l'inclinaison, et un espace de réglage sur l'iPhone pour affiner l'effet. Piste proposée : vrai calcul de
    diffraction d'un CD (Jos Stam, « Diffraction Shaders », SIGGRAPH 1999 ; GPU Gems ch. 8) en petit shader
    Metal SwiftUI (`.colorEffect`, iOS 17+) sur le disque, avec un écran « Atelier reflets » (curseurs en direct).
    **Fait le 10 déc.** : shader `cdLight` + Atelier reflets (Paramètres → Expérimental → Atelier reflets). Vu au
    simulateur (vrais tourbillons de CD, couleurs franches ; intensité de départ baissée à 0,6). Pas encore vu
    en main ni mesuré (le banc ne l'allume pas). Mounir va régler les curseurs et envoyer « Copier les valeurs ».
    Retour de Mounir : n'aime pas les reflets « arrondis » (réalistes mais moins satisfaisants que des reflets droits).
    Ses valeurs devenues celles de départ : spacing 750, orders 1, eye 900, lightH 930, lightAng 300, lightDist 250,
    gain -625, intensity 0,55, spec 0,55, smooth 0,4, base 0. Ajoutés : **reflets droits** (cônes, réglages
    wInt/wWidth/wWidthGain/wRot/wRotGain/wCount, vus au simulateur) et **reflet de l'autocollant** quand il y a une
    pochette (gloss/shine, même lampe ; pas vu : le simulateur n'a pas de son).
    2e réglage de Mounir (« c'est beaucoup mieux »), devenu le départ : wInt 0,45, wWidth 30, wWidthGain -0,75,
    wRot 135, wRotGain 60, wCount 2, intensity 0,55, spacing 750, orders 1, spec 0,55, gloss 0,20, shine 445, eye 840,
    lightH 830, lightAng 300, lightDist 250, gain -625, smooth 0,4, base 0. Bouton OK de l'atelier réparé (l'ombre
    du disque, plus grande que son cadre, passait par-dessus et captait le toucher : `allowsHitTesting(false)`).

  - Pochette dans les fichiers : le bouton de Modifier devient « Écrire les infos dans les N versions » et écrit
    chaque version du projet (son titre et son BPM, la même pochette pour toutes) ; changer la pochette avec le
    réglage allumé écrit aussi toutes les versions. La pochette est lue via NSFileCoordinator (téléchargée
    d'iCloud si besoin). Pas encore testé sur l'iPhone.

  - **Pochettes : plus aucun fichier image ajouté dans les dossiers** (demande de Mounir : « on va pas mettre
    le bordel dans les dossiers »). Une pochette choisie est gardée dans l'app (`Application Support/Pochettes`,
    table son → fichier `platine.native.covers`) et, réglage allumé, écrite dans les métadonnées de chaque version.
    À la synchro, Platine lit la pochette intégrée aux fichiers (`AudioTagFile.readCover`, cache dans
    `Caches/PochettesIntegrees`, clé chemin + taille) ; ordre : choisie dans l'app > ancien .jpg du dossier >
    intégrée au fichier. Les anciens « Nom du projet.jpg » restent lus (pas supprimés, c'est à Mounir de voir).
  - Paramètres → « Écrire tout » (sous le réglage des métadonnées) : écrit toute la bibliothèque, un fichier
    après l'autre, avec barre de progression et « Arrêter » ; les sons déjà à jour sont passés. Écriture en
    continu (un WAV de 64 Mo : 0,3 s au Mac, sans tout charger en mémoire). Testé sur des copies au Mac.

  - Bouton play (lecteur, mini-lecteur, lignes de projet) : plus de fondu. Style `Snap` (Theme.swift) :
    appuyé, il rétrécit à 93 % d'un coup, et l'icône play/pause change sans transition.

  - **Optimisation (banc de mesure, voir plus haut)** : halo de la bibliothèque en image fixe ; disque,
    forme d'onde et temps s'arrêtent quand rien ne bouge (`deck.animating`) ; grain fixe dans la
    bibliothèque et au lecteur en pause (bouge pendant la lecture) ; ambiance du lecteur à 30 i/s (dérives
    de 13 à 43 s, différence invisible) ; numéros de mesure en images. Aspect vérifié au simulateur.
  - **Export vidéo** (lecteur → bouton partager → « Vidéo pour les réseaux (9:16) ») : 30 s par défaut,
    réglable de 5 à 180 s, ou « Morceau entier ». Loop plus courte que la durée : un nombre entier de passages
    (le son ne s'arrête jamais, la vidéo reboucle sans coupure sur Instagram/TikTok, le disque fait des tours
    entiers). Loop plus longue : la durée voulue depuis l'endroit où on est, à travers la loop, fondu de 0,4 s
    à la fin. Sans loop : depuis la position actuelle. La lecture de la platine n'est pas arrêtée ; l'aperçu
    est muet. Fabrication très rapide sur l'iPhone Air (10 s de vidéo en 2 s, 117 s en 25 s).
    Testé sur l'iPhone avec `-PlatineVideoTest` (images et son vérifiés) ; l'écran d'export lui-même n'a pas
    encore été vu (pas de sons dans le simulateur). Exemple : `Tests/exemple-video.mp4` (pas dans le dépôt).
    2e retour : l'oscilloscope en anneau ne plaisait pas → retiré. Ajouts : forme d'onde qui défile sous le disque
    (niveau RMS, grille qui tombe juste : elle reboucle avec la vidéo), « powered by PLATINE » toujours en bas
    (très important pour Mounir), titre masqué par défaut (« Afficher le titre » dans l'écran d'export).
    Fond qui bouge avec la musique : 5 pistes sur le canvas https://claude.ai/artifact/WQ2DkuuPQ8dHaDJc21znCk,
    **Mounir a choisi B « Marée »** (« de loin le meilleur »). Codé : nappes en `CIGaussianGradient` (couleurs
    `amb.blobs`, fond `amb.base`), basses = passe-bas ~120 Hz, suiveurs vif/lent normalisés ; dérive latérale en
    nombre entier d'allers-retours ; avec une loop, les suiveurs font un tour d'avance pour que la fin enchaîne.
    **Le grain est impératif** (« quitte à le pousser plus loin ») : overlay 0,24 (fin) + soft light 0,12 (gros).
    L'efficacité compte moins ici (export, pas l'app) : 10 s de vidéo en 1,4 s.
    Choix « La vidéo commence au » : « Début du son » / « Début de la loop » (grisé sans loop ; par défaut la loop
    s'il y en a une). Plus de départ « là où j'en suis ». Caché quand « Morceau entier » est allumé.

  - **Essai « familles de sons »** (10 déc., idée de Mounir : relier loop → loop modifiée → instru → morceau avec voix,
    même avec des noms différents). Prototype Mac : `Tests/similarite.sh <dossier>` (compile `Tests/similarite/main.swift`
    avec `Names.swift`). Méthode : séparation notes/batterie (filtres médians), chroma 12 notes calé sur les temps (BPM du
    nom ou estimé, replié 85–170), morceaux de 2 mesures, 12 transpositions, « contenu dans » (chaque morceau du plus court
    cherché dans l'autre), score relatif (écarts-types par rapport aux autres sons de chacun). Variables : `TONAL` (0,08 :
    met de côté kick/snare/clap/charley seuls), `MUTUEL`. Sur sa bibliothèque (487 sons) : 9 s d'empreintes + 2 s de
    comparaisons au Mac. Retrouve de vraies familles aux noms différents (itscold → GUY2BEZBAR - Parisienne Blues,
    Zone → BOOBA WZ, Itsbeen → FINAL CUT 27, Forces → ORELSAN ALPHA, KingBell → projethella record yaourt…). Fausses
    alertes : surtout entre pistes séparées d'un seul instrument (lead, bell, voix, piano seul) avec une transposition.
    Pistes séparées d'un même projet (kick vs lead) : impossibles à relier par l'harmonie (normal). En attente : une vraie
    chaîne donnée par Mounir, puis intégration en suggestions à confirmer.
    **Intégré le 10 déc.** (« on va tenter dans le dur ») : `Families.swift` + `FamiliesView.swift`. Le code de l'app,
    passé sur le Mac avec sa bibliothèque, donne les mêmes familles que l'essai (473 sons utilisables, 8 s + 2 s au Mac).
    Écrans vus au simulateur (vides). Sur l'iPhone (10 déc., 21 h 17) : 491 sons analysés en ~1 min 45 la première
    fois, 473 utilisables, 235 couples au-dessus du seuil (mêmes résultats qu'au Mac), ≈ 33 suggestions entre projets
    différents. Chauffe non mesurée.
    **Réglé avec ses choix** (21 « Relier », 11 « Pas lié », lus dans les préférences de l'app sur l'iPhone) : deux règles
    dans `Families.compare` qui gardent les 21 et écartent les 11 : (1) les deux sons doivent avoir au moins 20 % d'énergie
    « notes » (`minPairTonal`, les refusés avaient des plucks courts, voix, coups à 0,09–0,19 ; les reliés ≥ 0,25) ;
    (2) un couple trouvé avec un pitch différent demande un score ≥ 4 (`shiftedZ` ; 8 refusés sur 11 étaient transposés,
    1 seul relié, à 4,6). Sur la bibliothèque : 59 rapprochements entre noms différents, tous plausibles. `Families.version`
    (« v2 ») force le recalcul. Pour régler encore : récupérer `Library/Preferences/com.genetic.PlatineNative.plist`
    (clés `platine.native.links`, `platine.native.linksNo`, `platine.native.pairs`).
    **Doublons** (10 déc., demande de Mounir) : même audio avec un autre nom ou une autre qualité (WAV / MP3 / AAC) → un seul
    affiché dans les versions du projet, le meilleur (`Library.quality` : étoile, puis WAV/AIFF/FLAC > AAC > MP3, puis débit,
    puis le plus récent). Les autres restent dans Dossiers et Tous. Les doublons se regroupent tout seuls dans un même projet,
    sans confirmation. Méthode (`SoundPrint.gap`) : énergie de 6 bandes (30 Hz–5,4 kHz) ≈ 10,8 fois/s, gardée dans l'empreinte
    (`.fp2`, ≈ 35 Ko) ; écart moyen en dB au meilleur décalage (±0,3 s) et au meilleur gain par bande ; doublon si ≤ 0,25 dB
    (`Families.dupGap`). Mesuré : copie 0, AAC 256k 0,03, 128k 0,08, 64k 0,3 ; autre mix / sans basse / filtré ≥ 0,36.
    Sur la bibliothèque : 36 couples de doublons, aucun faux. Prototype : scratchpad `dupcheck/`. Clé `platine.native.dupes`.
  - **Personnaliser un projet** (10 déc., demande de Mounir) : appui long sur un projet → « Modifier le projet » ; au lecteur,
    « Modifier » → « Ce son » / « Le projet ». Appui long sur une pastille de version : Masquer cette version, Sortir du projet
    (erreur), Modifier le projet. Dans Modifier un son : « Sortir de ce projet » (puis « Remettre »).
    Masquer (`Library.hiddenV`, clé `platine.native.hiddenVersions`) : la version quitte la rangée du projet, reste dans Dossiers
    et Tous ; jamais toutes masquées ; nom, BPM dominant et identité du projet calculés sur toutes les versions (masquer ne change
    ni le nom ni l'ambiance). Sortir (`Library.detach`, clé `platine.native.detached` son → jeton) : le son et ses doublons
    deviennent un projet à part, ne suivent plus les liens de familles ni les doublons ; les liens avec l'ancien projet sont
    défaits et les couples trouvés refusés (`Families.separate`) ; taper un « Projet » dans Modifier le range à nouveau.
    Testé au Mac sur la bibliothèque (masquer, tout masquer, sortir, renommer, sortir avec doublon).
    2e demande : dans la liste des versions, ▶ pour écouter (à la même mesure via `switchVersion` si une version du projet
    est chargée, sinon depuis le début), poignée ≡ pour l'ordre (glisser manuel, échange à mi-hauteur de ligne, `Library.order`,
    clé `platine.native.order`, ordre gardé partout : lecteur, lignes de projet), ★ pour la favorite (la démasque si besoin ;
    une favorite ne peut pas être masquée). Vu au simulateur avec 3 sons copiés dans « Sur mon iPhone › AUDIO TEST »
    (`File Provider Storage` du groupe `group.com.apple.FileProvider.LocalStorage`) : glisser, étoile, lecture OK.
    Étiquette de version : « ZOOMOUT(-200) » donnait « 200) », maintenant « -200 » (banc des noms 274/274). Sons pas encore téléchargés d'iCloud : sautés jusqu'à leur téléchargement.

  - **Liquid Glass** (10 déc., essai demandé par Mounir) : boutons ronds (`RoundIcon` : réglages, loupe, + teinté citron),
    mini-lecteur, boutons du haut du lecteur (∨, platine, partager, Modifier). Modificateur `glass(_:tint:)` et `GlassGroup`
    (Theme.swift) : verre sur iOS 26+, ancien fond sur iOS 18. Banc de mesure avant / après (+ Power Profiler) : aucune
    différence mesurable (processeur ±0,6 point, 120 i/s, batterie identique). Attention : une 1re mesure montrait des pics
    de 35 % dans la scène 4 qui venaient d'autre chose (absents à la 2e mesure) : toujours mesurer deux fois.
    Pour mesurer la batterie : modèle `Power Profiler` de xctrace, table `SystemPowerLevel` (%/h du téléphone entier).
    2e demande (« quasi tout sauf play/pause et suivant/précédent ») : A, B, Downbeat, retour arrière, loop orange, playlist,
    mute, Edit en verre (teinte orange / citron / rev quand allumé). **Bouton « répéter » du bas retiré** (doublon de la loop ;
    `Deck.repeatMode` reste à `.off`). Coût mesuré (7 passages du banc, chauffe 0) : lecture au lecteur 22–25 % → 27–30 %
    (≈ +4 points), le reste inchangé, 120 i/s ; batterie ≈ +1,6 %/h pendant la lecture. Pas dû à un bouton précis ni aux
    `GlassGroup` (retirés autour du temps et du transport, sans effet) : chaque verre sur le fond animé ajoute un peu.
    Si Mounir veut alléger : retirer le verre des boutons les moins utiles (retour arrière, playlist).
  - **Comparaison avec les concurrents** (10 déc., 23 h, iPhone Air, luminosité auto 19–24 %, écran du lecteur ouvert, en lecture,
    batterie du téléphone entier) : Platine (tout le verre) 13,6 %/h, Untitled 12,9 %/h (concurrent n° 1 selon Mounir),
    Spotify 10,2 %/h, écran d'accueil 4,5 %/h. Une mesure chacun (bruit ≈ ±1 %/h). Platine lit des fichiers locaux, les deux
    autres en streaming. Piste si besoin : limiter l'affichage à 60 i/s pendant la lecture (Platine force 120 i/s).
    Méthode : `xctrace record --template 'Power Profiler' --launch -- com.genetic.PlatineNative` (`--all-processes` et
    `--attach` refusés), Mounir change d'app à la minute ; la 1re minute ne donne aucune valeur (0) : la jeter.

- Session 4 (11 déc.) — à tester sur l'iPhone :
  - L'app s'appelle **« Platine »** sur l'écran d'accueil (plus « Platine N » ; demande de Mounir). Dans ces notes, « Platine N »
    désigne toujours la version iPhone native.
  - **Mute à l'appui long** (`MutePad`, PlayerView.swift) : coupé tant que le doigt reste posé (après 0,3 s, petite vibration),
    puis le son revient à la mesure suivante (`Deck.muteHoldBegin` / `muteHoldEnd`). Toucher et double toucher inchangés.
    Vu au simulateur (toucher et appui long ; le double toucher ne se teste pas avec l'outil).
  - Feuille Edit : plus de retour par le bord gauche, seulement le geste de haut en bas.
  - BPM détecté affiché sans « ≈ ».
  - Reflets à l'inclinaison **validés** : allumés par défaut (nouvelle clé `p.tilt2`), réglage dans Paramètres (plus « Expérimental »).
  - **Tonalité détectée** (`SoundPrint.key`, Families.swift) : l'empreinte garde 36 nombres en plus (12 notes sur tout le son, 12 à la
    basse 35–260 Hz, 12 sur la 1re mesure jouée) ; profils de Krumhansl ; si la tonalité « jumelle » (La min / Do maj) est proche,
    la basse et l'accord de départ décident, égalité → mineur. Affichée seulement si nette (`Families.keyMargin` 0,05) :
    ≈ 2 sons sur 3. Tests : accords générés 22/24 ; sur la bibliothèque, 90 % des paires de sons aux mêmes accords d'accord
    (70 % sans filtre). Aucun nom de fichier de Mounir n'a de tonalité : pas de vérité terrain, à confirmer à l'oreille.
    Tonalité du nom ou tapée > détectée. Affichée à côté du BPM (lecteur, lignes), pré-remplie dans Modifier, écrite dans les
    fichiers. Clés `platine.native.keys` / `keysSig` ; empreintes `.fp3` (160 octets d'en-tête), `Families.version` v4 (tout est
    réanalysé une fois, ~2 min sur l'iPhone). Banc : scratchpad `keycheck/` (copie `enum SoundPrint` de Families.swift).
  - La **liste des fonctions de la V1 est close** (« la version native est significativement meilleure, objectif accompli »).
    La V1 (PWA / app Mac Electron) reste en ligne et dans le dépôt ; le 16 déc. Mounir a retiré l'app Electron de son Mac (« je ne m'en servirai plus »).
  - **Prochaine étape (12 déc.) : version Mac native** en parallèle.
    **11 déc. : voie choisie par Mounir** (la moins chère) : 1) l'app iPhone telle quelle sur le Mac (« My Mac (Designed for iPad) »),
    puis 2) Mac Catalyst si ça lui plaît ; une app Mac 100 % native seulement si Catalyst ne suffit pas.
    Voie 1 essayée : ça marche (bibliothèque, pochettes, lecteur). En ligne de commande la signature échoue pour le Mac (« No Accounts »,
    Mac absent du profil) ; passer par Xcode (outils MCP xcode : `XcodeSwitchRunDestination` « My Mac (Designed for iPad) » puis
    `RunProject`), puis remettre la destination sur « iMounir 18 Pro ». Défauts vus : fenêtre en paysage 1024 × 800, le lecteur (pensé en
    portrait) est coupé en bas (lecture, transport, SPEED invisibles), l'en-tête de la bibliothèque reste visible au-dessus du lecteur.
    **Voie 2 faite le 11 déc. : Mac Catalyst** (même projet, mêmes fichiers ; réglages `SUPPORTS_MACCATALYST` YES et
    `DERIVE_MACCATALYST_PRODUCT_BUNDLE_IDENTIFIER` NO dans `project.xcproj` : même identifiant `com.genetic.PlatineNative`).
    **Installée dans `/Applications/Platine.app`** (depuis le 16 déc. ; avant : `Platine N.app`, à côté de l'app Electron de la V1, mise à la corbeille le 16 déc.,
    raccourci `~/Desktop/Platine`). Signée avec le certificat de développement, sans profil intégré : durée de vie à voir (7 jours ?).
    **Après chaque série de changements testée au Mac** : quitter « Platine », puis
    `ditto <DerivedData>/Build/Products/Debug-maccatalyst/PlatineNative.app "/Applications/Platine.app"` (après `rm -rf` de l'ancienne copie).
    Depuis le 13 déc., `xcodebuild … -destination 'platform=macOS,variant=Mac Catalyst' -allowProvisioningUpdates build` signe bien.
    Lancer : Xcode → destination « My Mac (Mac Catalyst) » → ▶ (outils MCP xcode : `XcodeSwitchRunDestination` puis `RunProject`),
    puis remettre « iMounir 18 Pro ». Compiler sans signer pour vérifier : `-destination 'platform=macOS,variant=Mac Catalyst'
    CODE_SIGNING_ALLOWED=NO`. Sur le Mac : **bibliothèque à gauche, lecteur en panneau de 440 pt à droite** (comme l'app Mac de la V1,
    demande de Mounir ; `ContentView.body`), ouvert dès qu'on lance un son, refermé par le bouton en haut à gauche du lecteur (le
    mini-lecteur revient) ; pas de geste vers le bas ni de bord gauche au Mac. Dossier iCloud Drive › AUDIO pris tout seul si aucun
    n'est choisi (`Roots.init`). Le lecteur passe en disposition « paysage » si sa place est plus large que haute. Vérifié sur le Mac :
    bibliothèque, panneau, lecture, espace = pause. `Deck.swift` importe `CoreAudio` (nécessaire au Mac).
    2e retour (11 déc.) : bande noire au-dessus du lecteur (le `.clipped()` coupait sous la barre de titre) → **carte arrondie**
    posée au-dessus de l'app (marges 10 pt, ombre), **poignée** pour la largeur ; bouton « ›› Rabattre » en haut à gauche du lecteur ;
    commandes du bas remontées (marge 22 pt au Mac). **Piège** : avec le lecteur dans la même vue que la bibliothèque, les `.sheet`
    de la bibliothèque (Paramètres, Modifier…) ne s'ouvraient plus du tout (rien dans la console) ; réglé en mettant le lecteur
    dans son propre `UIHostingController` (`Hosted`). Le plein écran du lecteur est coupé au Mac (`.constant(false)`).
    **Taille des caractères** (Paramètres, Petite 90 % / Normale / Grande 115 % / Très grande 130 %, clé `p.textScale`, propre à
    chaque appareil, pas dans Platine.json) : `Theme.fs` multiplie toutes les `.system(size:)` de l'interface (195 remplacées par
    un script) et `Theme.display` ; pas le disque, la vidéo ni l'Atelier reflets. Redessin en fermant Paramètres (`.id`).
    Vu au simulateur (130 % : onglets tronqués « Dossi… » sur iPhone) et au Mac (carte, poignée, Paramètres qui s'ouvrent).
    3e retour (inspiration Spotify Mac) : deux cartes arrondies sur fond noir, séparation visible seulement au survol.
    **Disque au Mac** : plus de plafond de 320 pt (`discMax`), `layoutPriority(1)` : il prend la place libre (72 pt d'air au-dessus et au-dessous, 72 % de la largeur max) et grandit
    quand on élargit le lecteur ou la fenêtre. iPhone inchangé. Vu au Mac (glisser la séparation → lecteur et disque plus grands).
    **Plus de barre de titre** (`Mac.setUpWindows` : `titleVisibility = .hidden`, barre d'outils vide `NSToolbar` en style `.unified`
    sans séparateur, `ignoresSafeArea(.top)` sur les cartes) : les boutons rouge / jaune / vert se posent dans la carte de la
    bibliothèque, alignés sur « Platine » (la barre d'outils les décale vers le bas et la droite ; avec `toolbar = nil` ils
    collaient au coin de la fenêtre).
  - **Fichier « Platine.json »** (11 déc., choix de Mounir : un seul fichier à la racine d'AUDIO) : `PlatineFile.swift`. Compte
    gratuit = pas de conteneur ni de clé-valeur iCloud, d'où un fichier visible. Contient les préférences partagées (liste `fixed` :
    infos modifiées, étoiles, playlists, liens et refus de familles, versions masquées, sorties, ordre, paramètres, Atelier reflets,
    réglages de la platine) + les réglages de chaque son (`platine.native.s.<chemin>`). Pas les caches, empreintes, tonalités
    détectées, dossiers choisis, pochettes choisies (fichiers image dans l'app : à voir avec le Mac). Format : `{ format: 1, by,
    updated, sections: { clé: { t, v } } }`, chemins écrits `{iCloud}/com~apple~CloudDocs/AUDIO/…` (chaque appareil remet son
    préfixe « …/Mobile Documents/ »), données JSON rangées `{ "$json": … }`. Fusion clé par clé, la plus récente gagne
    (`platine.native.syncStamps` / `syncHashes`). Quand : 3 s après un changement des préférences, après chaque synchro, au retour
    dans l'app. Une clé jamais réglée sur l'appareil n'écrase pas celle du fichier. Fichier illisible = rien n'est écrasé.
    Vérifié au simulateur (écriture, reprise d'un titre et d'une ambiance « venus du Mac », réglage changé → fichier à jour en 3 s)
    et sur l'iPhone (fichier arrivé sur le Mac par iCloud, 41 Ko). **La version Mac native devra lire/écrire ce même format.**

  - **Bulle de la tonalité** (11 déc.) : toucher la tonalité au lecteur → petite bulle en verre (popover iOS) avec un piano d'une
    octave, la root note en citron, « Root note FL Studio : B4 », « La mineur / Do majeur sur les touches blanches ». Calcul : on joue
    La mineur (ou Do majeur) sur les blanches ; décalage = tonique − La (ou Do), ramené à −5…+6 ; root = C5 − décalage (ex. Bb min →
    B4, F# min → D#5, E min → F5). Maquettes : https://claude.ai/artifact/WBo4fq5wdY5fujotBugLqR (Mounir a choisi le look 1,
    Liquid Glass). Vu au simulateur. Le geste exact dans FL Studio (clic droit sur une touche du clavier de la chaîne) n'est pas vérifié.

  - **Mute instantané** (11 déc., « le délai retire tout l'intérêt ») : le son est coupé dès que le doigt se pose
    (`Deck.mutePressBegin` / `mutePressEnd`). Au lever : court = coupé jusqu'à la mesure suivante ; deux touchers rapides = tenu ;
    toucher pendant un mute = son remis ; appui long (≥ 0,3 s) = le son revient à la mesure suivante. Pas testable au simulateur (pas de son).
    2e correction (« toujours un lag ») : le contact est lu directement par UIKit (`TouchDown`, `touchesBegan`) au lieu d'un geste
    SwiftUI (qui attendait de savoir à quel geste donner le doigt), et les blocs audio passent à ~5 ms
    (`setPreferredIOBufferDuration(0.005)`, au lieu de ~20 ms par défaut) : coupure entendue en ~10 ms au lieu de ~50–100 ms.
  - **Artistes** (11 déc.) : plusieurs artistes par son (`TrackMeta.artists`, l'ancien `artist` est lu puis remplacé). Au projet
    (Modifier le projet → « Artistes du projet », mis sur toutes les versions) et par version (Modifier un son, ou menu sur le nom
    d'une version dans Modifier le projet). Toucher l'artiste au lecteur → feuille « Artistes » (interrupteur « Toutes les versions »).
    Recherche rapide parmi les artistes déjà utilisés (les plus fréquents d'abord ; même nom à la casse près = un seul).
    Affichés : sous le titre (« Richie Beats & genetic »), sur le disque (centre et bord), mini-lecteur, lignes de projet, vidéo
    (« prod. … »), fichiers (« A, B & C ») ; recherche de la bibliothèque. Sans artiste : « genetic ».
  - **Renommer une version** (`TrackMeta.version`, `Project.names`, `p.label` / `p.vname`) : appui long sur une pastille au lecteur,
    menu du nom dans Modifier le projet, champ « Nom de la version » dans Modifier un son. Vide ou nom automatique = nom tiré du fichier.
    Vu au simulateur (feuille Artistes, disque, Modifier le projet, fenêtre Renommer).
  - 2e demande (« du clic inutile ») : dans Modifier le projet, chaque version montre ses artistes en petites pastilles (× retire,
    + ouvre l'ajout juste dessous, clavier ouvert, remonté au-dessus du clavier). Ajouter / retirer un artiste du projet le fait en
    direct sur chaque version (`spread` : une version qui avait la même liste suit, ordre compris ; sinon ajout / retrait seulement).
    Tout est enregistré d'un coup avec OK (Annuler = rien). Lignes de version passées à 80 pt ; la poignée d'ordre est grisée pendant
    un ajout. Vu au simulateur (retrait au projet → version à jour, + , ×, OK).
  - 3e demande (« l'espace est vraiment petit ») : chaque version est une carte (`rowH` 112) : en haut ▶, nom + fichier, ★, menu « … »
    (Renommer, Masquer/Afficher, Sortir du projet) ; en bas, les artistes sur toute la largeur (pastilles 32 pt qui défilent), bouton
    « + » fixé au bout de la ligne, sous le « … » (« + Artiste » quand la version n'en a pas, « Fermer » quand l'ajout est ouvert).
    Œil et « Sortir » ne sont plus des boutons visibles. Vu au simulateur avec 3 versions (projet de test « ZOOMOUT TEST »).
  - **Suivant / précédent par version** (11 déc., pour CarPlay) : ⏭ passe à la version suivante du projet (ordre choisi, versions
    masquées sautées), puis, après la dernière, au projet suivant de la file ; ⏮ (au-delà de 3 s : retour au début) remonte les
    versions puis arrive sur la DERNIÈRE version du projet d'avant. Les versions démarrent au début (pas à la même mesure).
    Si la file contient déjà chaque version (Tous, dossier), on la suit telle quelle (`Deck.neighbor`). Fin d'un son : même logique.
    Écran verrouillé / CarPlay : artiste = artistes du son, album = « nom de version · version 2/5 ».
    CarPlay sans autorisation Apple (« CarPlay audio entitlement », compte payant) : seulement l'écran « À l'écoute » (titre, artiste,
    album, pochette, lecture/pause, ⏮ ⏭, position). Une vraie app CarPlay (listes, boutons à nous) demande cette autorisation.
  - **Marqueurs** (11 déc.) : `Mark` (moment + nom) dans `TrackSettings.marks` (par version, synchronisé via Platine.json avec les
    réglages du son). Appui long sur la forme d'onde = marqueur à la tête de lecture (calé sur la mesure à moins d'un temps, sinon sur
    le temps ; pendant la lecture, recul de 0,45 s pour l'appui), ou modifier celui qui y est déjà. Feuille `MarkSheet` : noms récents
    (`platine.native.markNames`) puis Intro, Couplet, Refrain, Pré-refrain, Pont, Drop, Break, Outro ; un toucher suffit. Dessin :
    trait + fanion en haut de la forme d'onde (`MarkLabel`, images gardées). Toucher un fanion = on y va. Vu au simulateur.
  - **Couleur principale réglable** (11 déc., « trop proche de Spotify ») : `Theme.lime` renommé `Theme.main` (et `mainSub`), une
    seule définition : `Palette` (Theme.swift : Citron, Platine, Lavande, Ciel, Rose, Sable, Menthe — toutes claires, texte noir
    dessus). Paramètres → « Couleur principale » (`MainColorPicker`, aperçu), clé `p.mainColor` ; la bibliothèque se redessine en
    fermant les Paramètres (`.id(paint)`). Les icônes de l'app restent citron. Pour ajouter une teinte : une ligne dans `Palette`.
  - **Lecteur simplifié** (11 déc., 2e série) :
    - ⏭ / ⏮ entre versions d'un même projet = `switchVersion` (même endroit de la loop, vitesse gardée, lance la lecture) ;
      vers un autre projet, ou à la fin d'un son = depuis le début.
    - La **favorite est toujours la première** des versions (`Library.group` ; Modifier le projet : pas de poignée, personne ne passe devant).
    - **Ordre au lecteur** : appui long sur une pastille de version puis glisser à gauche / à droite (`onDrag` + `ChipDrop`, PlayerView.swift) :
      elle prend la place de celle qu'elle survole (`Library.setOrder`, même ordre partout). La favorite ne bouge pas. Vu au simulateur.
    - Marqueur : toujours au **début de la mesure** en cours (un appui à moins d'un tiers de temps avant la suivante compte pour elle).
      Option « déplacer » prévue plus tard.
    - Bouton Edit et bouton des réglages de la platine (en haut) **retirés** (les réglages de la platine restent dans Paramètres).
      `EditSheet(page:)` n'affiche plus qu'une page : `EditPage.speed` (toucher la valeur du − SPEED +), `.volume` (bouton haut-parleur
      en bas à droite : gain, Normaliser), `.tempo` (toucher le BPM, « BPM ? » s'il n'y en a pas : BPM, Tap, Détecter, ÷2 ×2, puis loop, mesures, downbeat).
    - `SpeedPad` : − / + = un demi-ton (Varispeed), affiche « +2 st » ou « 103,5 % ». **Courbe douce** dans `DeckCore` : un changement
      de vitesse pendant la lecture glisse en ~0,4 s (`gliding`, constante 0,13 s) au lieu de 30 ms. En mode Tempo, le changement reste net.
      **Reverse immédiat** (demande de Mounir) : quand le signe de la vitesse change, `v` prend la nouvelle valeur d'un coup (pas de courbe).
    - **Ajouter à un projet** (11 déc.) : `AttachView` (ProjectEdit.swift) : liste des projets (les plus proches d'abord : même BPM,
      moitié/double, même tonalité), recherche, ▶ pour écouter, confirmation. Depuis : appui long sur un projet (tout le projet = fusion)
      ou sur une ligne de Tous/Dossiers (ce fichier), lecteur → Modifier → « Ajouter le projet à un autre projet… », appui long sur une
      pastille → « Ajouter cette version à un autre projet… », Modifier la version (remplace l'ancien champ « Projet »).
      **Assimilation** (2e demande) : les versions ajoutées prennent l'identité du projet hôte : champ « Projet » vidé, artistes = ceux
      de la favorite de l'hôte, pochette = celle de l'hôte (même fichier choisi, ou copie de la pochette intégrée), écrits dans les
      fichiers si le réglage est allumé. Le BPM, la tonalité, le titre et les notes de chaque version restent. Sortir ne remet pas
      les anciens artistes ni l'ancienne pochette.
      Stockage : `Library.joins` ([fichier ajouté, favorite du projet d'arrivée], clé `platine.native.joins`, dans Platine.json),
      toujours suivis dans `Library.group` (même un fichier « sorti »). Le projet d'arrivée garde nom, identité (ambiance) et favorite :
      nom et `natural` calculés sans les fichiers ajoutés (`core`) ; les étoiles des fichiers ajoutés sont retirées. Une version seule
      d'un projet à plusieurs versions est d'abord sortie (`detach`). Annuler = « Sortir du projet » (`detach` retire ses ajouts et
      rattache à une autre version ceux qui pointaient sur lui). Vu au simulateur : version seule, projet entier, sortie, relance.
    - Pas de limiteur ni de compresseur dans l'app native (essayé puis retiré à la demande de Mounir : « s'il n'y en avait pas, ne le
      mets pas »). La sortie = son × gain × mute.

- **Ouvrir avec Platine** (16 déc., demande de Mounir) : `Info.plist` déclare les fichiers audio (`public.audio`, rang `Default`,
  ouverts sur place sans copie). `ContentView.openFile` (`.onOpenURL`) : un fichier de la bibliothèque est joué dans son projet (au
  lancement, on attend la fin de la lecture des dossiers, 8 s au plus), sinon il est joué seul (BPM et tonalité lus dans le nom).
  iPhone : iOS ne laisse pas choisir d'app par défaut pour l'audio ; dans Fichiers, toucher un son ouvre l'aperçu d'Apple avec un
  bouton « Platine » en bas, ou appui long → Ouvrir avec → Platine. Vu au simulateur (son du projet, son hors bibliothèque).
  Mac : Finder → Lire les informations → Ouvrir avec → Platine → Tout modifier (par type : .wav, .mp3…).

- **Glisser un son hors de Platine** (20 déc., Mac seulement, pour FL Studio) : `Mac.fileDrag` / `.macFileDrag` (Mac.swift).
  On attrape une ligne de Tous / Dossiers (ce fichier), une ligne de projet (la favorite) ou le titre au lecteur (la version jouée).
  Le fichier part sur place, sans copie (`registerFileRepresentation` openInPlace + `NSURL`) : le receveur voit `public.file-url` et
  `NSFilenamesPboardType` vers le vrai fichier d'iCloud Drive, comme un glisser depuis le Finder (vérifié avec une fenêtre d'essai).
  Pas sur l'iPhone (le menu par appui long reste). Les pastilles de version du lecteur gardent leur glisser pour l'ordre.

- **Logo GENETIC sur le CD** (26 déc., logo fourni par Mounir, `GENETIC-logo.svg`) : `GeneticLogo.swift` (tracé du SVG lu une fois en
  `Path`) ; imprimé en bas du disque, même encre que LOOP DISC et LLL (`PrintView.geneticLogo`), quand l'artiste, le titre / nom du
  projet ou le nom du fichier contient « genetic » (sans tenir compte de la casse). Un son sans artiste choisi compte comme
  « genetic ». Aussi dans la vidéo. Vu dans un rendu Mac de `PrintView` (avec pochette, sans pochette, sans « genetic »).

### Reste à faire

1. Police Unbounded (titres) : l'ajouter à l'app (fichier de police + Info.plist) ; Inter est
   déjà dans `fonts/` (en .woff, à convertir en .ttf/.otf pour iOS).
2. Bandeau d'attente pendant la synchro (comme la V1).
3. Vérifier la fluidité : le moniteur doit afficher ~120 i/s pendant la lecture ; sinon
   alléger l'ambiance animée (`AuraBackground`, 60 i/s en `drawingGroup`).
4. Fichier Platine.json : fait (session 4). Reste : pochettes choisies dans l'app (à partager avec le Mac).
5. Plus tard : version Mac native, disques et ambiances en plus, dons et achats cosmétiques
   (compte développeur payant), faire tester à des beatmakers (Richie Beats).

## Ailleurs

- Notion : page « Platine — vers l'app native » (feuille de route, modèle économique,
  idées cosmétiques, questions ouvertes, sponsors).
- Icône : depuis le 9 déc. (3e session), « Platine Z6 » fournie par Mounir (∞ noir sur aura claire),
  copiée telle quelle dans `AppIcon-1024.png` (1024 px, sans transparence) ; 4 autres au choix (voir plus haut). L'ancienne
  (CD centré) se régénère avec `native/gen_icon.py` et reste dans l'historique Git.
