#!/usr/bin/env bash
# scripts/verify-v1.sh
# Audit d'un AppDir : échoue si un binaire ELF 64-bit contient une
# instruction interdite sur x86-64-v1 (Intel Core 2 Duo P7450).
#
# Usage : ./scripts/verify-v1.sh <chemin/vers/AppDir>
# Exit 0 : aucun jeu d'instructions interdit détecté.
# Exit 1 : au moins une instruction interdite détectée (ou erreur).
#
# Variable d'environnement VERIFY_V1_DISPATCH_OK : liste de noms de
# fichiers (séparés par des espaces) dont les instructions SIMD
# interdites sont signalées en AVERTISSEMENT et non en échec. Réservé
# aux bibliothèques système Ubuntu compilées pour la baseline x86-64
# avec dispatch runtime (ifunc) : le code AVX/AES-NI n'est jamais
# exécuté sur un CPU x86-64-v1 (ex. libmpg123, libgcrypt, libdeflate,
# libFLAC, libsoxr, libjpeg).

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
        base=$(basename "${elf}")
        if [ -n "${VERIFY_V1_DISPATCH_OK:-}" ] && printf '%s\n' ${VERIFY_V1_DISPATCH_OK} | grep -qFx "${base}"; then
            echo "AVERTISSEMENT (dispatch runtime, code mort sur x86-64-v1) : ${base}"
            continue
        fi
        failures=$((failures + 1))
        echo "ÉCHEC : ${elf} contient des instructions interdites x86-64-v1 :"
        # sed lit jusqu'au bout : pas de SIGPIPE sur le pipe avec head
        printf '%s\n' "${hits}" | sed -n '1,20p'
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
