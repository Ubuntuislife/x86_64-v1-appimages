#!/usr/bin/env bash
# scripts/verify-v1.sh
# Audit d'un AppDir : échoue si un binaire ELF 64-bit contient une
# instruction interdite sur x86-64-v1 (Intel Core 2 Duo P7450).
#
# Usage : ./scripts/verify-v1.sh <chemin/vers/AppDir>
# Exit 0 : aucun jeu d'instructions interdit détecté.
# Exit 1 : au moins une instruction interdite détectée (ou erreur).

set -euo pipefail

if [ $# -ne 1 ]; then
    echo "Usage : $0 <AppDir>" >&2
    exit 1
fi

APPDIR="$1"

if [ ! -d "${APPDIR}" ]; then
    echo "ERREUR : AppDir introuvable : ${APPDIR}" >&2
    exit 1
fi

command -v objdump >/dev/null 2>&1 || {
    echo "ERREUR : objdump introuvable (apt install binutils)" >&2
    exit 1
}

# Instructions interdites sur x86-64-v1 :
#  - SSE4.2 : crc32, pcmpestri, pcmpestrm, pcmpistri, pcmpistrm, pcmpgtq
#  - POPCNT : popcnt
#  - AVX/AVX2/FMA (préfixe VEX) : vmov*, vadd*, vmul*, vfmadd*
#  - AES-NI : aesenc
#  - SHA-NI : sha1rnds4
FORBIDDEN='crc32|pcmpestri|pcmpestrm|pcmpistri|pcmpistrm|pcmpgtq|popcnt|vmov|vadd|vmul|vfmadd|aesenc|sha1rnds4'

failures=0
checked=0

while IFS= read -r -d '' elf; do
    # Ne traiter que les ELF 64-bit x86-64
    header=$(file -b "${elf}" 2>/dev/null || true)
    case "${header}" in
        *"ELF 64-bit"*"x86-64"*) ;;
        *) continue ;;
    esac

    checked=$((checked + 1))
    # Ne conserver que la colonne mnemonique : retirer les annotations de
    # symboles <crc32@plt> (fonction zlib, legitime) et les commentaires #.
    hits=$(objdump -d "${elf}" 2>/dev/null \
        | sed -e 's/<[^>]*>//g' -e 's/#.*$//' \
        | grep -E "^[[:space:]]*[0-9a-f]+:[[:space:]]*([0-9a-f]{2} )+[[:space:]]*\b(${FORBIDDEN})" || true)
    if [ -n "${hits}" ]; then
        failures=$((failures + 1))
        echo "ÉCHEC : ${elf} contient des instructions interdites x86-64-v1 :"
        echo "${hits}" | head -20
        echo "..."
    fi
done < <(find "${APPDIR}" -type f -print0)

echo
echo "Binaires ELF 64-bit analysés : ${checked}"

if [ "${failures}" -gt 0 ]; then
    echo "RÉSULTAT : ÉCHEC — ${failures} binaire(s) incompatible(s) x86-64-v1." >&2
    exit 1
fi

echo "RÉSULTAT : OK — aucune instruction interdite détectée (compatible x86-64-v1)."
exit 0
