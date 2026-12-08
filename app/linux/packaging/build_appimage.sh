#!/usr/bin/env bash
# Costruisce l'AppImage di WonderFlix per Linux x86_64 (spec §8.1, §8.2).
#
# Uso (da app/, dopo la build release):
#   flutter build linux --release --dart-define-from-file=config/wonderflix.json
#   bash linux/packaging/build_appimage.sh X.Y.Z
#
# Produce dist/WonderFlix-X.Y.Z-x86_64.AppImage e il suo .sha256
# ("<hash>  <nome>", come l'exe e l'APK; lo legge parseSha256File).
#
# Serve sul sistema: curl, sha256sum, readelf, ldd, ldconfig, pkg-config
# (facoltativo) e libmpv. FUSE non serve: gli strumenti girano con
# --appimage-extract-and-run. desktop-file-validate e mksquashfs sono dentro
# appimagetool.
#
# ATTENZIONE: le librerie incluse (libmpv, ffmpeg, ...) sono quelle del sistema
# su cui gira lo script. Su CachyOS sono compilate per CPU recenti (repo znver4)
# e l'AppImage che ne esce serve solo a provare su quel PC. Quella da
# distribuire si costruisce in CI su Ubuntu 24.04.
set -euo pipefail

# --- Versioni fisse degli strumenti, con SHA-256 -----------------------------
# linuxdeploy: l'ultima release taggata. Il patchelf che contiene (0.15)
# rovina le librerie con la sezione .relr.dyn (Arch e derivate: dopo il cambio
# del RUNPATH danno "undefined symbol" o un crash di ld.so all'avvio), quindi
# gli si passa un patchelf più nuovo con la variabile PATCHELF. Niente build
# "continuous": cambia senza preavviso e lo SHA-256 non tornerebbe più.
LINUXDEPLOY_TAG="1-alpha-20251107-1"
LINUXDEPLOY_SHA256="c20cd71e3a4e3b80c3483cef793cda3f4e990aca14014d23c544ca3ce1270b4d"
# patchelf statico, dalle release di NixOS/patchelf.
PATCHELF_TAG="0.19.3"
PATCHELF_SHA256="38861b171079e440b25ac86483284f690d0ee7921dba98b0c8fe04a9b0a11667"
# appimagetool di AppImage/appimagetool (non il vecchio AppImageKit).
APPIMAGETOOL_TAG="1.9.1"
APPIMAGETOOL_SHA256="ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0"
# Il runtime statico di type2-runtime (musl, libfuse dentro): chi apre
# l'AppImage non ha bisogno di libfuse2. Senza --runtime-file appimagetool
# scaricherebbe la build "continuous", che cambia: qui si fissa una release.
RUNTIME_TAG="20251108"
RUNTIME_SHA256="2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d"

LINUXDEPLOY_URL="https://github.com/linuxdeploy/linuxdeploy/releases/download/${LINUXDEPLOY_TAG}/linuxdeploy-x86_64.AppImage"
APPIMAGETOOL_URL="https://github.com/AppImage/appimagetool/releases/download/${APPIMAGETOOL_TAG}/appimagetool-x86_64.AppImage"
RUNTIME_URL="https://github.com/AppImage/type2-runtime/releases/download/${RUNTIME_TAG}/runtime-x86_64"
PATCHELF_URL="https://github.com/NixOS/patchelf/releases/download/${PATCHELF_TAG}/patchelf-${PATCHELF_TAG}-x86_64.tar.gz"

APP_ID="it.wonderflix.WonderFlix"

die() {
  echo "errore: $*" >&2
  exit 1
}

# --- Argomenti e cartelle ----------------------------------------------------
VERSION="${1:-}"
[[ -n "$VERSION" ]] || die "uso: $0 X.Y.Z"
# X.Y.Z, con un suffisso facoltativo per le build di prova (es. 0.0.0-ci).
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$ ]] ||
  die "versione non valida: $VERSION (atteso X.Y.Z)"
[[ "$(uname -m)" == "x86_64" ]] || die "serve un sistema x86_64"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
cd "$APP_ROOT"

BUNDLE="build/linux/x64/release/bundle"
WORK="build/appimage"
TOOLS="$WORK/tools"
APPDIR="$WORK/WonderFlix.AppDir"
DIST="dist"
NAME="WonderFlix-${VERSION}-x86_64.AppImage"

[[ -x "$BUNDLE/wonderflix" ]] ||
  die "manca $BUNDLE/wonderflix: prima 'flutter build linux --release --dart-define-from-file=config/wonderflix.json'"

for cmd in curl sha256sum readelf ldd; do
  command -v "$cmd" >/dev/null || die "manca il comando $cmd"
done

# Le dipendenze si cercano solo nei percorsi del sistema, come sul PC di chi
# apre l'AppImage.
unset LD_LIBRARY_PATH

# Gli strumenti sono AppImage: si estraggono e si avviano senza FUSE. Si
# estraggono in build/appimage/tmp e non in /tmp, dove resterebbero (spesso è
# in RAM).
export APPIMAGE_EXTRACT_AND_RUN=1
export TMPDIR="$APP_ROOT/$WORK/tmp"
rm -rf "$TMPDIR"
mkdir -p "$TMPDIR"
trap 'rm -rf "$TMPDIR"' EXIT

# --- Strumenti ---------------------------------------------------------------
# Scarica $1 in $2 se manca o se il file c'è ma lo SHA-256 non torna, poi
# controlla lo SHA-256 ($3) e si ferma se è diverso.
fetch() {
  local url="$1" dest="$2" sha="$3"
  if [[ -f "$dest" ]] && echo "$sha  $dest" | sha256sum --check --status; then
    return
  fi
  echo "scarico $url"
  curl --fail --location --silent --show-error --retry 3 --output "$dest.part" "$url"
  if ! echo "$sha  $dest.part" | sha256sum --check --status; then
    rm -f "$dest.part"
    die "SHA-256 diverso per $url"
  fi
  mv "$dest.part" "$dest"
  chmod +x "$dest"
}

mkdir -p "$TOOLS"
LINUXDEPLOY="$TOOLS/linuxdeploy-x86_64.AppImage"
APPIMAGETOOL="$TOOLS/appimagetool-x86_64.AppImage"
RUNTIME="$TOOLS/runtime-x86_64"
fetch "$LINUXDEPLOY_URL" "$LINUXDEPLOY" "$LINUXDEPLOY_SHA256"
fetch "$APPIMAGETOOL_URL" "$APPIMAGETOOL" "$APPIMAGETOOL_SHA256"
fetch "$RUNTIME_URL" "$RUNTIME" "$RUNTIME_SHA256"
PATCHELF_ARCHIVE="$TOOLS/patchelf-${PATCHELF_TAG}-x86_64.tar.gz"
fetch "$PATCHELF_URL" "$PATCHELF_ARCHIVE" "$PATCHELF_SHA256"
PATCHELF_DIR="$TOOLS/patchelf-${PATCHELF_TAG}"
rm -rf "$PATCHELF_DIR"
mkdir -p "$PATCHELF_DIR"
tar -xzf "$PATCHELF_ARCHIVE" -C "$PATCHELF_DIR" ./bin/patchelf
# linuxdeploy usa questo patchelf al posto del suo.
export PATCHELF="$APP_ROOT/$PATCHELF_DIR/bin/patchelf"
"$PATCHELF" --version

# --- libmpv del sistema ------------------------------------------------------
# Col nome del soname (libmpv.so.2): linuxdeploy copia il file con quel nome.
LIBMPV=""
if command -v pkg-config >/dev/null && pkg-config --exists mpv; then
  candidate="$(pkg-config --variable=libdir mpv)/libmpv.so.2"
  if [[ -e "$candidate" ]]; then
    LIBMPV="$candidate"
  fi
fi
ldconfig_bin="$(command -v ldconfig || echo /sbin/ldconfig)"
# Il percorso di $1 (un soname) dalla cache di ldconfig, o niente. awk legge
# tutto senza "exit": uscendo prima chiuderebbe la pipe, ldconfig morirebbe di
# SIGPIPE e con pipefail lo script si fermerebbe senza un messaggio.
find_library() {
  "$ldconfig_bin" -p | awk -v name="$1" \
    '$1 == name && /x86-64/ && !found { print $NF; found = 1 }'
}
if [[ -z "$LIBMPV" ]]; then
  LIBMPV="$(find_library libmpv.so.2)"
fi
[[ -n "$LIBMPV" && -e "$LIBMPV" ]] || die "libmpv.so.2 non trovata (pacchetto libmpv-dev o mpv)"
echo "libmpv: $LIBMPV"

# --- AppDir ------------------------------------------------------------------
# Il bundle di Flutter va intero in usr/bin: wonderflix, lib/ (libflutter, i
# plugin, libapp.so) e data/. L'eseguibile ha RUNPATH $ORIGIN/lib e Flutter
# cerca data/ accanto all'eseguibile, quindi la struttura non cambia.
rm -rf "$APPDIR"
mkdir -p "$APPDIR/usr/bin" "$APPDIR/usr/lib"
cp -a "$BUNDLE/." "$APPDIR/usr/bin/"
# Il plugin FFI jni (dipendenza di altri pacchetti, serve solo su Android) si
# compila solo se CMake trova un JDK, come sui runner di GitHub, ed è legato a
# libjvm.so: linuxdeploy copierebbe la JVM (~20 MB). Su Linux nessuno lo
# carica (dlopen solo da Dart, solo su Android), quindi si toglie.
if [[ -e "$APPDIR/usr/bin/lib/libdartjni.so" ]]; then
  echo "tolgo libdartjni.so (plugin jni, solo Android)"
  rm -f "$APPDIR/usr/bin/lib/libdartjni.so"
fi

# --- Librerie della lista di esclusione da includere lo stesso ---------------
# libjack.so.0 è nella lista di esclusione di linuxdeploy (deve andare
# d'accordo col server JACK), ma libavdevice di Ubuntu (e di Arch) la chiede
# come NEEDED, e su Arch e Fedora minimali non c'è (con PipeWire arriva solo
# col pacchetto pipewire-jack): l'app non partirebbe. WonderFlix non usa mai
# JACK (l'audio va a PipeWire/PulseAudio), quindi la copia inclusa (con la sua
# libdb) serve solo a far caricare libavdevice. --library la copia anche se è
# esclusa. Il controllo con Arch e Fedora minimali è check_appimage_libs.sh.
FORCE_LIBRARIES=(libjack.so.0)
force_args=()
for soname in "${FORCE_LIBRARIES[@]}"; do
  lib_path="$(find_library "$soname")"
  if [[ -n "$lib_path" ]]; then
    force_args+=("--library=$lib_path")
  else
    echo "$soname non c'è sul sistema: non si include"
  fi
done

# --- Librerie con linuxdeploy ------------------------------------------------
# Escluse a mano, oltre alla lista di linuxdeploy (glibc, libGL/EGL, libgbm,
# X11/xcb, libwayland-client, libasound, libfontconfig/freetype/harfbuzz,
# libstdc++, libgcc_s, ...): vanno prese dal sistema (spec §8.2).
#  - GTK 3, GDK, GLib/GObject/GIO, Cairo, Pango, GDK-Pixbuf, ATK, HarfBuzz,
#    fontconfig, freetype: devono essere quelle del tema del desktop.
#  - libepoxy, libwayland-*, libxkbcommon: le usa GTK 3 (che sul sistema c'è
#    per forza) e sono legate ai driver grafici o al compositor.
#  - libsecret e libnotify NON sono escluse: sono client D-Bus (parlano col
#    Secret Service e col demone delle notifiche, protocolli stabili) e i
#    plugin di Flutter le chiedono come NEEDED. Se mancassero sul sistema
#    (Arch o Fedora minimali non le hanno sempre) l'app si fermerebbe prima di
#    main(), senza un messaggio; incluse, al massimo manca il servizio e l'app
#    lo dice.
#  - libva*, libdrm*, libvulkan*: devono andare d'accordo con i driver del
#    sistema, se no VA-API e Vulkan non partono.
#  - libstdc++ e libgcc_s: già nella lista di linuxdeploy, ripetute qui per
#    non dipendere da come è stata generata. Una libstdc++ inclusa più nuova di
#    quella del sistema va bene per l'app, ma i driver Mesa caricati nel
#    processo la vogliono del sistema; si usa sempre quella.
#  - le librerie del bundle di Flutter (libflutter_linux_gtk, i plugin,
#    libapp): sono già in usr/bin/lib e non vanno copiate una seconda volta.
EXCLUDE_PATTERNS=(
  'libgtk-3.so*' 'libgdk-3.so*' 'libgdk_pixbuf-2.0.so*'
  'libglib-2.0.so*' 'libgobject-2.0.so*' 'libgio-2.0.so*'
  'libgmodule-2.0.so*' 'libgthread-2.0.so*'
  'libcairo.so*' 'libcairo-gobject.so*'
  'libpango-1.0.so*' 'libpangocairo-1.0.so*' 'libpangoft2-1.0.so*'
  'libatk-1.0.so*' 'libatk-bridge-2.0.so*' 'libatspi.so*'
  'libharfbuzz*.so*' 'libfontconfig.so*' 'libfreetype.so*'
  'libepoxy.so*' 'libwayland-*.so*' 'libxkbcommon*.so*'
  'libva.so*' 'libva-*.so*' 'libdrm.so*' 'libdrm_*.so*' 'libvulkan.so*'
  'libstdc++.so*' 'libgcc_s.so*'
  'libflutter_linux_gtk.so' 'lib*_plugin.so' 'libapp.so'
)
exclude_args=()
for pattern in "${EXCLUDE_PATTERNS[@]}"; do
  exclude_args+=("--exclude-library=$pattern")
done

# I plugin hanno un RUNPATH assoluto verso linux/flutter/ephemeral della
# macchina di build. Con --deploy-deps-only linuxdeploy copia le loro
# dipendenze (libmpv per media_kit) in usr/lib e mette RUNPATH
# "$ORIGIN/../../lib:$ORIGIN": trovano libmpv in usr/lib e libflutter_linux_gtk
# accanto a sé. libapp.so (lo snapshot AOT di Dart) non ha dipendenze e non si
# tocca.
deps_only_args=()
for lib in "$APPDIR"/usr/bin/lib/*.so; do
  [[ "$(basename "$lib")" == "libapp.so" ]] && continue
  deps_only_args+=("--deploy-deps-only=$lib")
done

# linuxdeploy mette RUNPATH "$ORIGIN/../lib" a ogni ELF in usr/bin, e
# l'eseguibile perderebbe il suo $ORIGIN/lib. Le sue dipendenze sono tutte nel
# bundle o nel sistema, quindi durante linuxdeploy sta fuori dall'AppDir.
#
# NO_STRIP: le librerie dei pacchetti delle distribuzioni sono già senza
# simboli di debug; lo strip le riscriverebbe per niente (e quello dentro
# linuxdeploy si ferma sulle librerie con .relr.dyn).
mv "$APPDIR/usr/bin/wonderflix" "$WORK/wonderflix.tmp"
NO_STRIP=1 "$LINUXDEPLOY" --appimage-extract-and-run \
  --appdir="$APPDIR" \
  --library="$LIBMPV" \
  "${force_args[@]}" \
  "${deps_only_args[@]}" \
  "${exclude_args[@]}"
mv "$WORK/wonderflix.tmp" "$APPDIR/usr/bin/wonderflix"

# linuxdeploy segue le dipendenze con ldd, che elenca anche quelle delle
# librerie escluse: così arrivano in usr/lib pezzi di GTK (libcloudproviders,
# libtinysparql, ...) che nessuno carica da lì. Una libreria di usr/lib si
# carica solo se la chiede (NEEDED) un ELF che ha usr/lib nel RUNPATH: i file
# di usr/bin/lib o le altre librerie di usr/lib. Le librerie escluse vengono
# dal sistema e cercano le loro dipendenze nel sistema. Si tengono quindi solo
# quelle raggiungibili da usr/bin/lib passando per usr/lib; le altre si tolgono.
declare -A reachable=()
queue=()
for lib in "$APPDIR"/usr/bin/lib/*.so; do
  [[ "$(basename "$lib")" == "libapp.so" ]] || queue+=("$lib")
done
while ((${#queue[@]} > 0)); do
  current="${queue[0]}"
  queue=("${queue[@]:1}")
  while IFS= read -r needed; do
    if [[ -e "$APPDIR/usr/lib/$needed" && -z "${reachable[$needed]:-}" ]]; then
      reachable[$needed]=1
      queue+=("$APPDIR/usr/lib/$needed")
    fi
  done < <(readelf -d "$current" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p')
done
for lib in "$APPDIR"/usr/lib/*; do
  [[ -f "$lib" || -L "$lib" ]] || continue
  name="$(basename "$lib")"
  if [[ -z "${reachable[$name]:-}" ]]; then
    echo "tolgo $name: la chiedono solo librerie del sistema"
    rm -f "$lib"
  fi
done

# media_kit apre libmpv da Dart con dlopen("libmpv.so"), e solo dopo prova
# "libmpv.so.2". La ricerca usa il RUNPATH di libflutter_linux_gtk (dove sta la
# VM di Dart): senza questo link, su un sistema con /usr/lib/libmpv.so (es. il
# pacchetto mpv di Arch) si caricherebbe una seconda libmpv, quella del
# sistema, mentre il plugin video usa quella dell'AppImage. Col link, dlopen
# trova lo stesso file già caricato e lo riusa.
ln -sf libmpv.so.2 "$APPDIR/usr/lib/libmpv.so"

# --- File della radice -------------------------------------------------------
# Dopo linuxdeploy, che senza .desktop non tocca la radice.
install -m 755 "$SCRIPT_DIR/AppRun" "$APPDIR/AppRun"
install -D -m 644 "$SCRIPT_DIR/$APP_ID.desktop" "$APPDIR/usr/share/applications/$APP_ID.desktop"
install -m 644 "$SCRIPT_DIR/$APP_ID.desktop" "$APPDIR/$APP_ID.desktop"
install -D -m 644 assets/brand/app_icon.png "$APPDIR/usr/share/icons/hicolor/256x256/apps/$APP_ID.png"
install -m 644 assets/brand/app_icon.png "$APPDIR/$APP_ID.png"
ln -sf "$APP_ID.png" "$APPDIR/.DirIcon"

# --- Controlli sull'AppDir ---------------------------------------------------
# 1. Nessuna libreria vietata in usr/lib (spec §8.2, rischi §11).
FORBIDDEN_RE='^lib(gtk|gdk|glib|gobject|gio|gmodule|gthread|cairo|pango|atk|atspi|harfbuzz|fontconfig|freetype|epoxy|wayland|xkbcommon|va|drm|vulkan|GL|EGL|GLX|GLdispatch|gbm|stdc\+\+|gcc_s|c|m|dl|pthread|rt)([-_.0-9]|$)'
bundled="$(find "$APPDIR/usr/lib" -maxdepth 1 -name '*.so*' -printf '%f\n' | sort)"
[[ -n "$bundled" ]] || die "usr/lib è vuota: linuxdeploy non ha copiato libmpv"
forbidden="$(grep -E "$FORBIDDEN_RE" <<<"$bundled" || true)"
[[ -z "$forbidden" ]] || die "librerie vietate nell'AppImage:"$'\n'"$forbidden"

# 2. Ogni ELF trova tutte le dipendenze, e i plugin di media_kit prendono
#    libmpv dall'AppDir, non dal sistema.
appdir_abs="$(cd "$APPDIR" && pwd)"
while IFS= read -r -d '' elf; do
  readelf -h "$elf" >/dev/null 2>&1 || continue
  [[ "$(basename "$elf")" == "libapp.so" ]] && continue
  missing="$(ldd "$elf" 2>/dev/null | grep 'not found' || true)"
  [[ -z "$missing" ]] || die "dipendenze mancanti per $elf:"$'\n'"$missing"
  # Nessun RUNPATH assoluto rimasto dalla macchina di build.
  runpath="$(readelf -d "$elf" | sed -n 's/.*\(RUNPATH\|RPATH\).*\[\(.*\)\]/\2/p')"
  IFS=':' read -r -a entries <<<"$runpath"
  for entry in "${entries[@]}"; do
    [[ "$entry" == '$ORIGIN'* ]] || die "RUNPATH non relativo in $elf: $runpath"
  done
done < <(find "$APPDIR/usr" -type f \( -name 'wonderflix' -o -name '*.so*' \) -print0)
mpv_users=0
for plugin in "$APPDIR"/usr/bin/lib/*.so; do
  readelf -d "$plugin" | grep -q 'NEEDED.*\[libmpv\.so\.2\]' || continue
  mpv_users=$((mpv_users + 1))
  resolved="$(ldd "$plugin" 2>/dev/null | awk '$1 == "libmpv.so.2" { print $3 }')"
  [[ -n "$resolved" && "$(readlink -f "$resolved")" == "$(readlink -f "$appdir_abs/usr/lib/libmpv.so.2")" ]] ||
    die "$(basename "$plugin") non trova libmpv dentro l'AppDir (trovata: ${resolved:-nessuna})"
done
((mpv_users > 0)) || die "nessun plugin del bundle usa libmpv: controlla media_kit"

# --- AppImage ----------------------------------------------------------------
mkdir -p "$DIST"
rm -f "$DIST/$NAME" "$DIST/$NAME.sha256"
ARCH=x86_64 VERSION="$VERSION" "$APPIMAGETOOL" --appimage-extract-and-run \
  --no-appstream \
  --runtime-file "$RUNTIME" \
  "$APPDIR" "$DIST/$NAME"

printf '%s  %s' "$(sha256sum "$DIST/$NAME" | cut -d' ' -f1)" "$NAME" >"$DIST/$NAME.sha256"

# --- Riepilogo ---------------------------------------------------------------
echo
echo "Librerie incluse in usr/lib ($(wc -l <<<"$bundled")):"
sed 's/^/  /' <<<"$bundled"
echo
echo "AppImage: $APP_ROOT/$DIST/$NAME ($(du -h "$DIST/$NAME" | cut -f1))"
echo "SHA-256:  $(cat "$DIST/$NAME.sha256")"
