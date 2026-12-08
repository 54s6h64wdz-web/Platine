# Platine N — app iOS native (SwiftUI)

Projet Xcode séparé de la PWA (la PWA reste à la racine du dépôt, l'app hybride dans `ios/`).
Copie de sauvegarde de `~/iOS App Dev/PlatineNative`.

- `DeckCore.swift` : moteur audio temps réel (scratch lissé, boucle, bascule de version en fondu)
- `Deck.swift` : chargement, mémoire des versions décodées d'avance, réglages par son
- `PlayerView.swift`, `ContentView.swift`, `Visuals.swift`, `Theme.swift` : interface
- `Library.swift`, `Names.swift` : dossiers, projets et versions
- `gen_icon.py` : génère l'icône 1024 px
