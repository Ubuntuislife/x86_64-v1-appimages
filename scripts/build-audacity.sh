#!/usr/bin/env bash
# scripts/build-audacity.sh
# Compilation et empaquetage d'Audacity en AppImage x86-64-v1 stricte.
# Conforme à AGENTS.md : drapeaux v1, -j2, paquets système Ubuntu 22.04,
# audit verify-v1.sh avant empaquetage.
#
# Usage : ./scripts/build-audacity.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# shellcheck source=scripts/common-env.sh
source "${SCRIPT_DIR}/common-env.sh"

WORK_DIR="/tmp/work"
APPDIR="${WORK_DIR}/AppDir"
BUILD_DIR="${WORK_DIR}/build"
PREFIX_DIR="${WORK_DIR}/prefix"
DIST_DIR="${REPO_ROOT}/dist"

echo "::group::0. Préparation du runner"
free_disk_space
setup_appimage_tools
rm -rf "${WORK_DIR}"
mkdir -p "${WORK_DIR}" "${DIST_DIR}"
echo "::endgroup::"

echo "::group::1. Dépendances système (Ubuntu 22.04, paquets apt uniquement)"
sudo apt-get update
DEBIAN_FRONTEND=noninteractive sudo apt-get install -y --no-install-recommends \
    build-essential cmake ninja-build git wget pkg-config file binutils python3 \
    libgtk-3-dev libglib2.0-dev libgdk-pixbuf-2.0-dev libpango1.0-dev libcairo2-dev \
    libx11-dev libxext-dev libxfixes-dev libxrender-dev libxi-dev libxrandr-dev \
    libxcursor-dev libxinerama-dev \
    libasound2-dev libjack-jackd2-dev libpulse-dev portaudio19-dev libportmidi-dev \
    libflac-dev libflac++-dev libogg-dev libvorbis-dev libopus-dev libopusfile-dev \
    libmp3lame-dev libmpg123-dev libid3tag0-dev libmad0-dev libtwolame-dev \
    libsoundtouch-dev libsoxr-dev vamp-plugin-sdk libportsmf-dev \
    rapidjson-dev libwavpack-dev \
    lv2-dev liblilv-dev libsuil-dev libserd-dev libsord-dev libsratom-dev \
    libsqlite3-dev libexpat1-dev uuid-dev zlib1g-dev liblzma-dev \
    libjpeg-dev libpng-dev libtiff-dev \
    libavcodec-dev libavformat-dev libavutil-dev libavdevice-dev \
    libswscale-dev libswresample-dev
echo "::endgroup::"

echo "::group::2. wxWidgets 3.2 GTK3 depuis les sources"
# Ubuntu 22.04 ne fournit que wx 3.0.5, trop ancien pour Audacity 3.x
# (règle 3 d'AGENTS.md : compilation locale avec les drapeaux v1).
WX_VERSION="3.2.8"
cd "${WORK_DIR}"
wget -q "https://github.com/wxWidgets/wxWidgets/releases/download/v${WX_VERSION}/wxWidgets-${WX_VERSION}.tar.bz2"
tar -xjf "wxWidgets-${WX_VERSION}.tar.bz2"
cd "wxWidgets-${WX_VERSION}"
./configure --prefix="${PREFIX_DIR}" \
    --with-gtk=3 \
    --without-sdl \
    --disable-webview \
    --without-opengl \
    --disable-mediactrl \
    --with-libnotify=no
make -j"${JOBS}"
make install
echo "::endgroup::"

echo "::group::3. libsndfile 1.2 depuis les sources"
# Le paquet jammy (1.0.31) n'embarque pas le support Opus ; on fournit 1.2.x.
SNDFILE_VERSION="1.2.2"
cd "${WORK_DIR}"
wget -q "https://github.com/libsndfile/libsndfile/releases/download/${SNDFILE_VERSION}/libsndfile-${SNDFILE_VERSION}.tar.xz"
tar -xJf "libsndfile-${SNDFILE_VERSION}.tar.xz"
cmake -S "libsndfile-${SNDFILE_VERSION}" -B "libsndfile-${SNDFILE_VERSION}/build" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_FLAGS="${CFLAGS}" \
    -DCMAKE_INSTALL_PREFIX="${PREFIX_DIR}" \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DBUILD_SHARED_LIBS=On \
    -DBUILD_PROGRAMS=Off \
    -DBUILD_EXAMPLES=Off \
    -DENABLE_MPEG=On \
    -DBUILD_TESTING=Off
cmake --build "libsndfile-${SNDFILE_VERSION}/build" -j"${JOBS}"
cmake --install "libsndfile-${SNDFILE_VERSION}/build"
echo "::endgroup::"

echo "::group::4. Dernière release stable 3.x d'Audacity"
# La pipeline est basée sur wxWidgets : elle cible la dernière release stable
# de la branche 3.x. Audacity 4.x (réécriture Qt 6.10) n'est pas compilable
# sur ubuntu-22.04 dans le budget -j2 / 350 min (Qt 6.10 absent d'apt jammy).
TAG="$(wget -qO- "https://api.github.com/repos/audacity/audacity/releases?per_page=100" \
    | python3 -c '
import json, re, sys
releases = json.load(sys.stdin)
for r in releases:
    if r["prerelease"] or r["draft"]:
        continue
    if re.fullmatch(r"Audacity-3\.[0-9]+\.[0-9]+", r["tag_name"]):
        print(r["tag_name"])
        break
else:
    sys.exit(1)
')"
echo "Tag détecté : ${TAG}"
cd "${WORK_DIR}"
git clone --depth 1 --branch "${TAG}" --recurse-submodules --shallow-submodules \
    "https://github.com/audacity/audacity.git" "${WORK_DIR}/audacity"
echo "::endgroup::"

echo "::group::5. Configuration CMake (x86-64-v1)"
export PATH="${PREFIX_DIR}/bin:${PATH}"
export PKG_CONFIG_PATH="${PREFIX_DIR}/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
export LD_LIBRARY_PATH="${PREFIX_DIR}/lib:${LD_LIBRARY_PATH:-}"

cmake -S "${WORK_DIR}/audacity" -B "${BUILD_DIR}" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_FLAGS="${CFLAGS}" \
    -DCMAKE_CXX_FLAGS="${CXXFLAGS}" \
    -DCMAKE_EXE_LINKER_FLAGS="${LDFLAGS}" \
    -DCMAKE_INSTALL_PREFIX="${APPDIR}/usr" \
    -DCMAKE_PREFIX_PATH="${PREFIX_DIR}" \
    -Daudacity_conan_enabled=Off \
    -Daudacity_use_ffmpeg=loaded \
    -Daudacity_has_networking=Off \
    -Daudacity_has_crashreports=Off \
    -Daudacity_has_updates_check=Off \
    -Daudacity_has_sentry_reporting=Off \
    -Daudacity_has_vst3=Off \
    -Daudacity_lib_preference=system \
    -DwxWidgets_ROOT_DIR="${PREFIX_DIR}" \
    -DwxWidgets_CONFIG_EXECUTABLE="${PREFIX_DIR}/bin/wx-config"
echo "::endgroup::"

echo "::group::6. Compilation (-j ${JOBS})"
cmake --build "${BUILD_DIR}" -j"${JOBS}"
cmake --install "${BUILD_DIR}"
echo "::endgroup::"

echo "::group::7. Audit x86-64-v1 de l'AppDir (obligatoire avant empaquetage)"
"${SCRIPT_DIR}/verify-v1.sh" "${APPDIR}"
echo "::endgroup::"

echo "::group::8. Empaquetage AppImage avec linuxdeploy"
DESKTOP_FILE="$(find "${APPDIR}/usr/share/applications" -name '*.desktop' | head -n1)"
ICON_FILE="$(find "${APPDIR}/usr/share/icons" -name 'audacity*.svg' | head -n1)"
[ -z "${ICON_FILE}" ] && ICON_FILE="$(find "${APPDIR}/usr/share/icons" -name 'audacity*.png' | sort -V | tail -n1)"
# linuxdeploy ne gère pas les Exec=env VAR=val ... : simplifier en Exec=audacity %F
sed -i -E 's|^Exec=env([[:space:]]+[A-Za-z_]+=[^[:space:]]+)*[[:space:]]+|Exec=|' "${DESKTOP_FILE}"
grep '^Exec=' "${DESKTOP_FILE}"
echo "Desktop : ${DESKTOP_FILE}"
echo "Icône   : ${ICON_FILE}"
export VERSION="${TAG#Audacity-}"
(
    cd "${DIST_DIR}" && \
    APPIMAGE_EXTRACT_AND_RUN=1 \
    LD_LIBRARY_PATH="${PREFIX_DIR}/lib:${LD_LIBRARY_PATH:-}" \
    "${LINUXDEPLOY}" \
        --appdir "${APPDIR}" \
        -d "${DESKTOP_FILE}" \
        -i "${ICON_FILE}" \
        --output appimage
)

# linuxdeploy laisse un AppRun symlink sans LD_LIBRARY_PATH : les modules
# (mod-flac, mod-opus...) ne trouvent alors pas leurs codecs bundlés dans
# usr/lib (leur RUNPATH ne couvre que lib/audacity). On extrait l'AppImage,
# on remplace l'AppRun par un script qui exporte LD_LIBRARY_PATH, puis on
# re-empaquette avec appimagetool.
EXTRACT_DIR="${WORK_DIR}/extract"
rm -rf "${EXTRACT_DIR}"
mkdir -p "${EXTRACT_DIR}"
cd "${EXTRACT_DIR}"
APPIMAGE_EXTRACT_AND_RUN=1 "${DIST_DIR}/Audacity-${VERSION}-x86_64.AppImage" --appimage-extract > /dev/null
cat > "${EXTRACT_DIR}/squashfs-root/AppRun" <<'__APPRUN__'
#!/bin/sh
APPDIR="$(dirname "$(readlink -f "$0")")"
export LD_LIBRARY_PATH="${APPDIR}/usr/lib:${APPDIR}/usr/lib/audacity"
exec "${APPDIR}/usr/bin/audacity" "$@"
__APPRUN__
chmod +x "${EXTRACT_DIR}/squashfs-root/AppRun"
# linuxdeploy laisse des répertoires en 0700 : appimagetool échoue dessus
chmod -R a+rX "${EXTRACT_DIR}/squashfs-root"
rm -f "${DIST_DIR}/Audacity-${VERSION}-x86_64.AppImage"
APPIMAGE_EXTRACT_AND_RUN=1 "${APPIMAGETOOL}" \
    "${EXTRACT_DIR}/squashfs-root" "${DIST_DIR}/Audacity-${VERSION}-x86_64.AppImage"
echo "::endgroup::"

echo "::group::9. Audit final (bibliothèques bundlées incluses)"
# linuxdeploy bundle des bibliothèques système Ubuntu (baseline x86-64)
# contenant du SIMD à dispatch runtime (ifunc) : le code AVX/AES-NI n'est
# jamais exécuté sur un CPU x86-64-v1. On les exclut explicitement de
# l'échec (l'audit reste strict pour tout ce que nous compilons).
VERIFY_V1_DISPATCH_OK="libmpg123.so.0 libgcrypt.so.20 libdeflate.so.0 libFLAC.so.8 libsoxr.so.0 libjpeg.so.8" \
    "${SCRIPT_DIR}/verify-v1.sh" "${APPDIR}"
echo "::endgroup::"

echo "AppImage générée :"
ls -lh "${DIST_DIR}"/*.AppImage
