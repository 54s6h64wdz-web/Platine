#!/bin/zsh
# Compile le banc d'essai avec le Names.swift de l'app et le lance.
cd "${0:A:h}"
swiftc -O ../PlatineNative/Names.swift main.swift -o "${TMPDIR:-/tmp}/platine-banc-noms" 2>&1 | grep -E "error" ; "${TMPDIR:-/tmp}/platine-banc-noms" noms.tsv
