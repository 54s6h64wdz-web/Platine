#!/bin/zsh
# Essai « sons de la même famille » : compile avec le Names.swift de l'app et lance sur un dossier.
# ./similarite.sh ~/Library/Mobile\ Documents/com~apple~CloudDocs/AUDIO [sortie.txt]
cd "${0:A:h}"
swiftc -O ../PlatineNative/Names.swift similarite/main.swift -o "${TMPDIR:-/tmp}/platine-similarite" 2>&1 | grep -E "error" ; "${TMPDIR:-/tmp}/platine-similarite" "$@"
