#!/usr/bin/env bash
# scripts/common-env.sh
# Environnement commun pour la compilation d'AppImages x86-64-v1 strictes.
# Source ce fichier depuis chaque workflow / étape :
#   source "$(dirname "$0")/scripts/common-env.sh"

set -euo pipefail

# ------------------------------------------------------------------
# Cible : x86-64-v1 strict (Intel Core 2 Duo P7450)
# Supporté  : SSE, SSE2, SSE3, SSSE3, SSE4.1
# Interdit  : SSE4.2, POPCNT, AVX, AVX2, FMA, AES-NI, SHA-NI
# ------------------------------------------------------------------

export ARCH="x86_64"

V1_CFLAGS="-O2 -pipe -march=x86-64 -msse4.1 -mno-sse4.2 -mno-popcnt -mno-avx -mno-avx2"

export CFLAGS="${V1_CFLAGS}"
export CXXFLAGS="${V1_CFLAGS} -std=c++17"
export CPPFLAGS="${CPPFLAGS:-}"

# Drapeaux explicites pour CMake (à passer en -D ou dans une toolchain)
export CMAKE_C_FLAGS="${V1_CFLAGS}"
export CMAKE_CXX_FLAGS="${V1_CFLAGS} -std=c++17"

export LDFLAGS="-Wl,-O1,--as-needed"

# Parallélisme limité : les runners GitHub Actions n'ont pas assez de RAM
# pour -j$(nproc) sur les gros projets C++ (erreurs OOM / killed cc1plus).
export JOBS=2
export MAKEFLAGS="-j${JOBS}"
export CMAKE_BUILD_PARALLEL_LEVEL="${JOBS}"

# Empaquetage : les AppImage ne se montent pas sur les runners sans FUSE,
# on force l'extraction et l'exécution directe.
export APPIMAGE_EXTRACT_AND_RUN=1

# ------------------------------------------------------------------
# free_disk_space : libère ~25-30 Go sur les runners ubuntu-22.04/24.04
# avant une compilation ou un téléchargement volumineux.
# ------------------------------------------------------------------
free_disk_space() {
    echo "::group::free_disk_space"
    df -h / | tail -n1 || true
    sudo rm -rf /usr/share/dotnet || true
    sudo rm -rf /usr/local/lib/android || true
    sudo rm -rf /opt/ghc || true
    sudo rm -rf /opt/hostedtoolcache/CodeQL || true
    echo "::endgroup::"
    df -h / | tail -n1 || true
}

# ------------------------------------------------------------------
# setup_appimage_tools : télécharge les outils d'empaquetage dans
# $HOME/tools et les exécute avec APPIMAGE_EXTRACT_AND_RUN=1.
# ------------------------------------------------------------------
TOOLS_DIR="${HOME}/tools"
LINUXDEPLOY="${TOOLS_DIR}/linuxdeploy-x86_64.AppImage"
LINUXDEPLOY_QT="${TOOLS_DIR}/linuxdeploy-plugin-qt-x86_64.AppImage"
APPIMAGETOOL="${TOOLS_DIR}/appimagetool-x86_64.AppImage"

setup_appimage_tools() {
    echo "::group::setup_appimage_tools"
    mkdir -p "${TOOLS_DIR}"

    if [ ! -x "${LINUXDEPLOY}" ]; then
        wget -q -O "${LINUXDEPLOY}" \
            "https://github.com/linuxdeploy/linuxdeploy/releases/download/continuous/linuxdeploy-x86_64.AppImage"
        chmod +x "${LINUXDEPLOY}"
    fi

    if [ ! -x "${LINUXDEPLOY_QT}" ]; then
        wget -q -O "${LINUXDEPLOY_QT}" \
            "https://github.com/linuxdeploy/linuxdeploy-plugin-qt/releases/download/continuous/linuxdeploy-plugin-qt-x86_64.AppImage"
        chmod +x "${LINUXDEPLOY_QT}"
    fi

    if [ ! -x "${APPIMAGETOOL}" ]; then
        wget -q -O "${APPIMAGETOOL}" \
            "https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage"
        chmod +x "${APPIMAGETOOL}"
    fi

    export APPIMAGE_EXTRACT_AND_RUN=1
    export PATH="${TOOLS_DIR}:${PATH}"
    echo "Outils disponibles :"
    ls -l "${TOOLS_DIR}"
    echo "::endgroup::"
}
