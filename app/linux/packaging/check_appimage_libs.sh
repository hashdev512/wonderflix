#!/usr/bin/env bash
# Controlla che l'AppImage trovi tutte le sue librerie su un desktop minimale
# di altre distribuzioni (spec §8.2): se ne manca una, l'app si ferma prima di
# main() senza una finestra né un messaggio.
#
# Uso (da app/, dopo build_appimage.sh):
#   bash linux/packaging/check_appimage_libs.sh dist/WonderFlix-X.Y.Z-x86_64.AppImage [arch] [fedora]
# Senza distribuzioni le prova tutte e due. Serve docker (senza sudo).
#
# L'AppImage si estrae (--appimage-extract) e ldd gira, dentro un container
# archlinux:latest o fedora:latest, su usr/bin/wonderflix, usr/bin/lib/*.so e
# usr/lib/*.so*. Nel container c'è solo il "desktop minimale", cioè quello che
# ogni desktop ha già:
#  - GTK 3 (con GLib, Cairo, Pango, GDK-Pixbuf, ATK, HarfBuzz, fontconfig,
#    libepoxy, libwayland, libxkbcommon e X11 che si porta dietro);
#  - Mesa e libglvnd (libGL, libEGL, libgbm, libdrm);
#  - libva e il loader di Vulkan;
#  - PipeWire (libpipewire), ALSA e libpulse (il client di PipeWire/PulseAudio).
# Niente libsecret, libnotify, libmpv, ffmpeg o JACK: o sono nell'AppImage, o
# l'app non deve averne bisogno. Una riga "not found" fa fallire il controllo,
# con l'elenco delle librerie mancanti.
set -euo pipefail

die() {
  echo "errore: $*" >&2
  exit 1
}

APPIMAGE="${1:-}"
[[ -n "$APPIMAGE" && -f "$APPIMAGE" ]] ||
  die "uso: $0 <file .AppImage> [arch] [fedora]"
shift
DISTROS=("$@")
((${#DISTROS[@]} > 0)) || DISTROS=(arch fedora)
command -v docker >/dev/null || die "manca docker"

APPIMAGE="$(readlink -f "$APPIMAGE")"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/wonderflix-libs.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# Si estrae senza FUSE: il runtime statico sa farlo da solo.
(cd "$WORK" && "$APPIMAGE" --appimage-extract >/dev/null)
[[ -x "$WORK/squashfs-root/usr/bin/wonderflix" ]] ||
  die "estrazione non riuscita: manca usr/bin/wonderflix"

# Il controllo dentro il container: elenca "<file>: <libreria>" per ogni
# libreria che ldd non trova. libapp.so (lo snapshot di Dart) non ha
# dipendenze.
read -r -d '' CHECK <<'EOF' || true
set -euo pipefail
missing=""
while IFS= read -r -d '' elf; do
  [[ "$(basename "$elf")" == "libapp.so" ]] && continue
  lines="$(ldd "$elf" 2>&1 | grep 'not found' || true)"
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    missing+="${elf#/app/}: $(sed 's/^[[:space:]]*//' <<<"$line")"$'\n'
  done <<<"$lines"
done < <(find /app/usr/bin/wonderflix /app/usr/bin/lib /app/usr/lib -maxdepth 1 \
  -type f \( -name wonderflix -o -name '*.so' -o -name '*.so.*' \) -print0)
if [[ -n "$missing" ]]; then
  echo "librerie mancanti:"
  printf '%s' "$missing" | sed 's/^/  /'
  echo "da sole:"
  printf '%s' "$missing" | sed -E 's/^[^:]*: ([^ ]+).*/  \1/' | sort -u
  exit 1
fi
echo "tutte le librerie trovate"
EOF

failed=()
for distro in "${DISTROS[@]}"; do
  case "$distro" in
    arch)
      image="archlinux:latest"
      install="pacman -Syu --noconfirm --needed gtk3 mesa libglvnd libva vulkan-icd-loader pipewire alsa-lib libpulse"
      ;;
    fedora)
      image="fedora:latest"
      install="dnf install -y -q --setopt=install_weak_deps=False gtk3 mesa-libGL mesa-libEGL mesa-libgbm libglvnd-glx libglvnd-egl libva vulkan-loader pipewire-libs alsa-lib pulseaudio-libs"
      ;;
    *) die "distribuzione sconosciuta: $distro (arch o fedora)" ;;
  esac
  echo "== $distro ($image) =="
  # Lo script del controllo arriva come argomento ($0 del bash interno): lo
  # stdin resta libero per il gestore dei pacchetti.
  # L'output dell'installazione si mostra solo se fallisce.
  if ! docker run --rm -v "$WORK/squashfs-root:/app:ro" "$image" \
    bash -c "{ $install; } >/tmp/install.log 2>&1 || { cat /tmp/install.log; exit 1; }
      exec bash -c \"\$0\"" "$CHECK"; then
    failed+=("$distro")
  fi
done

((${#failed[@]} == 0)) || die "librerie mancanti su: ${failed[*]}"
