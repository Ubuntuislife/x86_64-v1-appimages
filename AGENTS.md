# Règles du dépôt — AppImages x86-64-v1 strict

Ce dépôt produit des AppImages compatibles avec les processeurs x86-64-v1 uniquement.
Machine de référence : Intel Core 2 Duo P7450 (SSSE3 et SSE4.1 supportés ;
SSE4.2, POPCNT, AVX, AVX2 **interdits**).

## 1. Drapeaux de compilation obligatoires

Toute compilation (C, C++, CMake, Meson, configure, cargo, etc.) doit utiliser :

```
-O2 -pipe -march=x86-64 -msse4.1 -mno-sse4.2 -mno-popcnt -mno-avx -mno-avx2
```

- `-march=x86-64` : ligne de base générique x86-64 (v1), jamais `x86-64-v2` ni `native`.
- `-msse4.1` : autorisé (le P7450 le supporte).
- `-mno-sse4.2 -mno-popcnt -mno-avx -mno-avx2` : interdictions explicites,
  à réappliquer même si une dépendance réactive ces extensions.
- Ne jamais utiliser `-march=native`, `-mtune=native` sur un runner, ni
  `-march=x86-64-v2`/`-march=x86-64-v3`.
- Pour CMake, repasser les drapeaux via `CMAKE_C_FLAGS` / `CMAKE_CXX_FLAGS`
  (voir `scripts/common-env.sh`), pas seulement via l'environnement.
- Pour Meson : `-Dc_args=... -Dcpp_args=... -Dc_link_args=... -Dcpp_link_args=...`.

## 2. Parallélisme limité à -j2

Les runners GitHub Actions ont une RAM limitée : toute compilation doit être
lancée avec `-j2` (`make -j2`, `cmake --build build -j2`, `ninja -j2`,
`meson compile -j2`, `cargo build -j 2`). Ne jamais utiliser `$(nproc)`.
Avant une compilation lourde, appeler `free_disk_space()` (voir
`scripts/common-env.sh`) pour libérer l'espace disque du runner.

## 3. Priorité aux paquets système Ubuntu 22.04

- Privilégier les paquets `apt` de Ubuntu 22.04 (jamals) : `build-essential`,
  `cmake`, `ninja-build`, `qtbase5-dev`, etc.
- **Interdire** les binaires tiers précompilés susceptibles d'être compilés en
  x86-64-v2/v3 : Conan (désactiver si présent), Conda/Mamba, wheels Python v2,
  binaires statiques téléchargés depuis des releases GitHub.
- **Exception outillée (Qt >= 6.8 pour Audacity 4.x)** : le framework muse
  exige Qt >= 6.8 (`find_package(Qt6 6.8 REQUIRED)`). Les binaires
  officiels Qt >= 6.7 (aqtinstall) sont compilés x86-64-v2 (POPCNT/SSE4.2
  câblés, aucun dispatch runtime) et sont donc **INTERDITS** : confirmé
  par audit (7 libQt6* en échec). Utiliser le Qt 6.8 **système de Debian
  13 (trixie)**, compilé baseline x86-64-v1 par Debian, dans un conteneur
  `debian:trixie` (le pipeline entier tourne dedans, cf. règle 7).
- Les outils de build (gcc, CMake, conteneur) ne sont jamais bundlés dans
  l'AppImage : leur baseline CPU est sans effet sur le produit final.
- Si une bibliothèque n'existe pas en paquet système, la compiler depuis les
  sources avec les drapeaux de la section 1, dans le runner, avec `-j2`.
- Toute dépendance téléchargée doit être auditée avec `scripts/verify-v1.sh`
  sur ses binaires ELF avant empaquetage.

## 4. Audit systématique de l'AppDir avant empaquetage

Avant tout appel à `linuxdeploy` / `appimagetool` :

1. Construire l'`AppDir` complet (binaires, bibliothèques, ressources, `.desktop`,
   icônes, `AppRun`).
2. Lancer `scripts/verify-v1.sh <AppDir>` : le script parcourt tous les ELF
   64-bit avec `objdump -d` et échoue (exit 1) au moindre jeu d'instructions
   interdit (SSE4.2, POPCNT, AVX/AVX2, AES-NI, SHA-NI, FMA…).
3. L'empaquetage n'est autorisé que si `verify-v1.sh` retourne 0.
   Une AppImage qui échoue l'audit ne doit jamais être publiée.

   **Exception documentée (dispatch runtime)** : les bibliothèques
   système Ubuntu (jammy) sont compilées pour la baseline x86-64 avec
   dispatch CPU à l'exécution (ifunc). Leur code AVX/AES-NI présent dans
   le désassemblage n'est jamais exécuté sur un CPU x86-64-v1
   (ex. `libmpg123.so.0`, `libgcrypt.so.20`, `libdeflate.so.0`). Pour
   l'audit *post-empaquetage* uniquement, ces bibliothèques peuvent être
   listées dans `VERIFY_V1_DISPATCH_OK` (elles sont alors signalées en
   AVERTISSEMENT). Exemples vérifiés (paquets jammy) : `libmpg123.so.0`,
   `libgcrypt.so.20`, `libdeflate.so.0`, `libFLAC.so.8` (libflac8),
   `libsoxr.so.0` (libsoxr0), `libjpeg.so.8` (libjpeg-turbo8). S'ajoutent
   les bibliothèques bundlées par `muse_deps` (pipeline Audacity 4.x),
   upstream avec détection CPU runtime : `libFLAC.so.12.1.0`
   (`FLAC__cpu_info`), `libopus.so.0.10.1` (RTCD `opus_select_arch`),
   `libmpg123.so` (`getcpuflags`). L'audit
   reste strict (échec) pour tout ce que le dépôt compile lui-même, et pour tout binaire dont l'origine n'est pas
   un paquet système Ubuntu vérifié ou une bibliothèque upstream
   à dispatch runtime documentée.

## 5. Outils d'empaquetage

- Utiliser `setup_appimage_tools()` de `scripts/common-env.sh` pour récupérer
  `linuxdeploy`, `linuxdeploy-plugin-qt` et `appimagetool` dans `$HOME/tools`,
  toujours avec `APPIMAGE_EXTRACT_AND_RUN=1` (les AppImage ne se montent pas
  sur les runners).
- `LD_LIBRARY_PATH` et `PATH` doivent pointer vers les outils extraits.
- Ne jamais laisser linuxdeploy écrire directement l'AppImage finale :
  utiliser `--output appdir`, puis écrire un **AppRun script** qui exporte
  `LD_LIBRARY_PATH` (et `QT_PLUGIN_PATH`/`QML2_IMPORT_PATH` pour Qt) avant
  `exec` du binaire, puis empaqueter avec `appimagetool`. Un AppRun symlink
  nu (comportement par défaut de linuxdeploy) ne définit aucun
  `LD_LIBRARY_PATH` : les modules chargés à l'exécution (dlopen) ne
  trouvent pas leurs dépendances bundlées dans `usr/lib` (cause des
  popups « Impossible de charger le module mod-flac/mod-opus »).

## 7. Pipelines Audacity

- `scripts/build-audacity.sh` + `.github/workflows/build-audacity.yml` :
  dernière stable 3.x (wxWidgets), déps wx/libsndfile compilées localement.
- `scripts/build-audacity4.sh` + `.github/workflows/build-audacity4.yml` :
  dernière stable 4.x (Qt 6), mode `app-portable` de la CI officielle.
  Le job hôte (ubuntu-22.04) nettoie le disque puis exécute tout le
  pipeline dans un conteneur `debian:trixie` monté sur le dépôt : Qt 6.8
  système Debian (baseline v1), gcc-14 + CMake des dépôts trixie, root
  direct (pas de sudo), `dist/` écrit dans le dépôt monté pour l'artéfact.
  **Interdit** : aqtinstall / binaires Qt officiels (x86-64-v2).


## 6. Checklist d'une nouvelle recette

- [ ] `source scripts/common-env.sh` en début de job/étape
- [ ] `free_disk_space()` exécutée avant la compilation
- [ ] Drapeaux de la section 1 appliqués à tous les sous-projets
- [ ] Build avec `-j2` (`$JOBS`)
- [ ] Dépendances : paquets `apt` Ubuntu 22.04 uniquement (pas de Conan/Conda/wheels)
- [ ] `scripts/verify-v1.sh <AppDir>` passe (exit 0) avant `appimagetool`
- [ ] Artefact testé si possible avec `qemu`/`sde` ou sur machine v1 réelle
