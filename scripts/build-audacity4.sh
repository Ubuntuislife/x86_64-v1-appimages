#!/usr/bin/env bash
# scripts/build-audacity4.sh
# Compilation et empaquetage d'Audacity 4.x (Qt 6) en AppImage x86-64-v1 stricte.
# Conforme à AGENTS.md : drapeaux v1, -j2, nettoyage disque, audit
# verify-v1.sh avant et après empaquetage.
#
# Spécificités 4.x (reproduction de la CI officielle audacity/audacity) :
#   - Qt >= 6.10 requis par le framework muse (qt_standard_project_setup
#     REQUIRES 6.10) : absent d'apt jammy, installé via aqtinstall (binaires
#     officiels Qt 6.11.2, compatibles x86-64-v1 — vérifiés par l'audit).
#   - gcc-13 (PPA ubuntu-toolchain-r) et CMake >= 3.24 (Kitware APT).
#   - muse_deps compile les dépendances depuis les sources (règle 3).
#
# Usage : ./scripts/build-audacity4.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# shellcheck source=scripts/common-env.sh
source "${SCRIPT_DIR}/common-env.sh"

WORK_DIR="/tmp/work"
APPDIR="${WORK_DIR}/AppDir"
BUILD_DIR="${WORK_DIR}/build"
DIST_DIR="${REPO_ROOT}/dist"
QT_VERSION="6.11.2"
# aqt sélectionne l'arch linux_gcc_64 (nommage Qt >= 6.11) mais installe
# toujours dans le dossier gcc_64 (nommage historique du dépôt Qt).
QT_ARCH="linux_gcc_64"
QT_DIR="${HOME}/Qt/${QT_VERSION}/gcc_64"

echo "::group::0. Préparation du runner"
free_disk_space
setup_appimage_tools
rm -rf "${WORK_DIR}"
mkdir -p "${WORK_DIR}" "${DIST_DIR}"
echo "::endgroup::"

echo "::group::1. Dépendances système (Ubuntu 22.04, paquets apt uniquement)"
sudo apt-get update
DEBIAN_FRONTEND=noninteractive sudo apt-get install -y --no-install-recommends \
    build-essential ninja-build git wget curl pkg-config file binutils \
    python3 python3-pip m4 gettext uuid-dev xkb-data \
    libasound2-dev libjack-jackd2-dev libpulse-dev libudev-dev \
    libfontconfig1-dev libfreetype6-dev libgl1-mesa-dev libegl1-mesa-dev \
    libnss3-dev libsndfile1-dev libssl-dev libcups2 libdbus-1-3 \
    libxcomposite-dev libxcursor-dev libxi-dev libxkbcommon-x11-0 \
    libxkbcommon-dev libxrandr2 libxtst-dev libdrm-dev \
    libxcb-icccm4 libxcb-image0 libxcb-keysyms1 libxcb-randr0 \
    libxcb-render-util0 libxcb-xinerama0 libxcb-xkb-dev libxcb-shape0 \
    libxcb-cursor0 \
    libvulkan-dev \
    libavcodec-dev libavformat-dev libavutil-dev libswscale-dev
echo "::endgroup::"

echo "::group::2. Toolchain : gcc-13 (PPA ubuntu-toolchain-r) et CMake >= 3.24 (Kitware)"
sudo add-apt-repository -y ppa:ubuntu-toolchain-r/test || true
sudo apt-get update
if DEBIAN_FRONTEND=noninteractive sudo apt-get install -y --no-install-recommends gcc-13 g++-13; then
    CC=/usr/bin/gcc-13
    CXX=/usr/bin/g++-13
else
    echo "gcc-13 indisponible, repli sur le gcc par défaut de jammy"
    CC=/usr/bin/gcc
    CXX=/usr/bin/g++
fi
echo "CC=${CC}  CXX=${CXX}  ($(${CC} --version | head -1))"
sudo apt-get install -y --no-install-recommends ca-certificates gnupg
wget -qO- https://apt.kitware.com/keys/kitware-archive-latest.asc \
    | gpg --dearmor - | sudo tee /usr/share/keyrings/kitware-archive-keyring.gpg > /dev/null
echo "deb [signed-by=/usr/share/keyrings/kitware-archive-keyring.gpg] https://apt.kitware.com/ubuntu/ jammy main" \
    | sudo tee /etc/apt/sources.list.d/kitware.list > /dev/null
sudo apt-get update
DEBIAN_FRONTEND=noninteractive sudo apt-get install -y --no-install-recommends cmake
cmake --version | head -1
ninja --version
echo "::endgroup::"

echo "::group::3. Qt ${QT_VERSION} via aqtinstall (binaires officiels, modules requis par muse)"
python3 -m pip install --user --quiet aqtinstall
python3 -m aqt install-qt linux desktop "${QT_VERSION}" "${QT_ARCH}" \
    -O "${HOME}/Qt" \
    -m qt5compat qtnetworkauth qtshadertools qtwebsockets qtgraphs qtquick3d
export PATH="${QT_DIR}/bin:${PATH}"
export CMAKE_PREFIX_PATH="${QT_DIR}${CMAKE_PREFIX_PATH:+:${CMAKE_PREFIX_PATH}}"
QMAKE="${QT_DIR}/bin/qmake6"
[ -x "${QMAKE}" ] || QMAKE="${QT_DIR}/bin/qmake"
"${QMAKE}" --version
df -h / | tail -1
echo "::endgroup::"

echo "::group::4. Dernière release stable 4.x d'Audacity"
TAG="$(wget -qO- "https://api.github.com/repos/audacity/audacity/releases?per_page=100" \
    | python3 -c '
import json, re, sys
releases = json.load(sys.stdin)
for r in releases:
    if r["prerelease"] or r["draft"]:
        continue
    if re.fullmatch(r"Audacity-4\.[0-9]+\.[0-9]+", r["tag_name"]):
        print(r["tag_name"])
        break
else:
    sys.exit(1)
')"
echo "Tag détecté : ${TAG}"
git clone --depth 1 --branch "${TAG}" --recurse-submodules --shallow-submodules \
    "https://github.com/audacity/audacity.git" "${WORK_DIR}/audacity"
echo "::endgroup::"

echo "::group::5. Configuration CMake (x86-64-v1, mode app-portable)"
export CC CXX
cmake -S "${WORK_DIR}/audacity" -B "${BUILD_DIR}" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_FLAGS="${CFLAGS}" \
    -DCMAKE_CXX_FLAGS="${CXXFLAGS}" \
    -DCMAKE_EXE_LINKER_FLAGS="${LDFLAGS}" \
    -DCMAKE_INSTALL_PREFIX="${APPDIR}/usr" \
    -DCMAKE_PREFIX_PATH="${QT_DIR}${CMAKE_PREFIX_PATH:+:${CMAKE_PREFIX_PATH}}" \
    -DCMAKE_SKIP_RPATH=ON \
    -DAU4_BUILD_MODE=release \
    -DAU4_BUILD_CONFIGURATION=app-portable \
    -DMUSE_APP_INSTALL_SUFFIX=4portable \
    -DCMAKE_BUILD_NUMBER=1 \
    -DAU4_REVISION="${TAG}" \
    -DMUSE_ENABLE_UNIT_TESTS=OFF \
    -DMUSE_MODULE_DIAGNOSTICS_CRASHPAD_CLIENT=OFF
echo "::endgroup::"

echo "::group::6. Compilation (-j ${JOBS})"
cmake --build "${BUILD_DIR}" -j"${JOBS}"
cmake --install "${BUILD_DIR}" --strip
echo "::endgroup::"

echo "::group::7. Audit x86-64-v1 de l'AppDir (obligatoire avant empaquetage)"
# muse_deps bundlé : libFLAC 1.4.x, libopus et libmpg123 contiennent des
# chemins AVX2/FMA/SSE4.2 activés uniquement par détection CPU runtime
# (FLAC__cpu_info / opus_select_arch / getcpuflags) : code mort sur v1.
VERIFY_V1_DISPATCH_OK="libFLAC.so.12.1.0 libopus.so.0.10.1 libmpg123.so" \
    "${SCRIPT_DIR}/verify-v1.sh" "${APPDIR}"
echo "::endgroup::"

echo "::group::8. Empaquetage AppImage avec linuxdeploy (+ plugin Qt)"
DESKTOP_FILE="$(find "${BUILD_DIR}" -maxdepth 1 -name '*.desktop' | head -n1)"
[ -z "${DESKTOP_FILE}" ] && DESKTOP_FILE="$(find "${APPDIR}/usr/share/applications" -name '*.desktop' | head -n1)"
ICON_FILE="$(find "${APPDIR}/usr/share/icons" -name '*.svg' | head -n1)"
[ -z "${ICON_FILE}" ] && ICON_FILE="$(find "${APPDIR}/usr/share/icons" -name '*.png' | sort -V | tail -n1)"
[ -z "${DESKTOP_FILE}" ] && { echo "ERREUR : desktop file introuvable"; exit 1; }
[ -z "${ICON_FILE}" ] && { echo "ERREUR : icône introuvable"; exit 1; }
grep '^Exec=' "${DESKTOP_FILE}" || true
echo "Desktop : ${DESKTOP_FILE}"
echo "Icône   : ${ICON_FILE}"

BIN_NAME="$(basename "$(find "${APPDIR}/usr/bin" -type f -name 'audacity*' | head -n1)")"
echo "Binaire : ${BIN_NAME}"

export VERSION="${TAG#Audacity-}"
(
    cd "${DIST_DIR}" && \
    APPIMAGE_EXTRACT_AND_RUN=1 \
    QMAKE="${QMAKE}" \
    LD_LIBRARY_PATH="${APPDIR}/usr/lib:${QT_DIR}/lib:${LD_LIBRARY_PATH:-}" \
    "${LINUXDEPLOY}" \
        --appdir "${APPDIR}" \
        -d "${DESKTOP_FILE}" \
        -i "${ICON_FILE}" \
        --plugin qt \
        --output appimage
)

# AppRun script : linuxdeploy laisse un symlink sans environnement ; les
# libs Qt/plugins déployés par plugin-qt et les libs bundlées dans usr/lib
# doivent être résolues via LD_LIBRARY_PATH (SKIP_RPATH=ON côté build).
# On extrait l'AppImage produite, on remplace l'AppRun, puis on re-empaquette.
EXTRACT_DIR="${WORK_DIR}/extract"
rm -rf "${EXTRACT_DIR}"
mkdir -p "${EXTRACT_DIR}"
cd "${EXTRACT_DIR}"
# linuxdeploy nomme l'AppImage d'après le desktop file (pas prévisible) :
# détection dynamique du fichier produit.
PRODUCED_APPIMAGE="$(find "${DIST_DIR}" -maxdepth 1 -name '*.AppImage' | head -n1)"
[ -z "${PRODUCED_APPIMAGE}" ] && { echo "ERREUR : AppImage non produite par linuxdeploy"; exit 1; }
echo "AppImage linuxdeploy : ${PRODUCED_APPIMAGE}"
APPIMAGE_EXTRACT_AND_RUN=1 "${PRODUCED_APPIMAGE}" --appimage-extract > /dev/null
cat > "${EXTRACT_DIR}/squashfs-root/AppRun" <<'__APPRUN__'
#!/bin/sh
APPDIR="$(dirname "$(readlink -f "$0")")"
export LD_LIBRARY_PATH="${APPDIR}/usr/lib"
export QT_PLUGIN_PATH="${APPDIR}/usr/plugins"
export QML2_IMPORT_PATH="${APPDIR}/usr/qml"
exec "${APPDIR}/usr/bin/AUDACITY_BIN_NAME" "$@"
__APPRUN__
sed -i "s|AUDACITY_BIN_NAME|${BIN_NAME}|g" "${EXTRACT_DIR}/squashfs-root/AppRun"
chmod +x "${EXTRACT_DIR}/squashfs-root/AppRun"
# linuxdeploy laisse des répertoires en 0700 : appimagetool échoue dessus
chmod -R a+rX "${EXTRACT_DIR}/squashfs-root"
# Ne garder que l'AppImage finale (AppRun corrigé) dans dist/
rm -f "${PRODUCED_APPIMAGE}" "${DIST_DIR}/Audacity4-${VERSION}-x86_64.AppImage"
APPIMAGE_EXTRACT_AND_RUN=1 "${APPIMAGETOOL}" \
    "${EXTRACT_DIR}/squashfs-root" "${DIST_DIR}/Audacity4-${VERSION}-x86_64.AppImage"
echo "::endgroup::"

echo "::group::9. Audit final (bibliothèques bundlées incluses)"
VERIFY_V1_DISPATCH_OK="libmpg123.so libmpg123.so.0 libgcrypt.so.20 libdeflate.so.0 libFLAC.so.8 libFLAC.so.12.1.0 libopus.so.0.10.1 libsoxr.so.0 libjpeg.so.8" \
    "${SCRIPT_DIR}/verify-v1.sh" "${APPDIR}"
echo "::endgroup::"

echo "AppImage générée :"
ls -lh "${DIST_DIR}"/*.AppImage
