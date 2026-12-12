#!/bin/sh
# ============================================================
#  PULIZIA PC 1.0 per macOS e Linux
#
#  Pulisce cache, file temporanei e cestino dell'utente.
#  Non tocca mai il sistema: niente /usr, /etc, /var, /System,
#  /Library, le app installate o i tuoi documenti senza chiedere.
#
#  Uso:  sh pulizia.sh
# ============================================================

VERSIONE="1.0"
SISTEMA=$(uname -s 2>/dev/null)
[ -z "$SISTEMA" ] && SISTEMA="Sconosciuto"

# ---------- utilita' ----------

umano() {
  awk -v k="$1" 'BEGIN{
    if (k+0 <= 0) { print "-"; exit }
    if (k < 1024) { printf "%d KB\n", k; exit }
    mb = k / 1024
    if (mb < 1024) { printf "%.0f MB\n", mb; exit }
    printf "%.2f GB\n", mb / 1024
  }'
}

kb_di() {
  if [ -d "$1" ]; then
    du -sk "$1" 2>/dev/null | awk '{print $1}'
  else
    echo 0
  fi
}

# Legge una lista di percorsi separati da "a capo" e li stampa uno per riga.
per_riga() {
  IFS_OLD=$IFS
  IFS='
'
  for x in $1; do
    [ -n "$x" ] && printf '%s\n' "$x"
  done
  IFS=$IFS_OLD
}

somma_kb() {
  IFS_OLD=$IFS
  IFS='
'
  s=0
  for p in $1; do
    [ -z "$p" ] && continue
    k=$(kb_di "$p")
    [ -z "$k" ] && k=0
    s=$((s + k))
  done
  IFS=$IFS_OLD
  echo "$s"
}

si() {
  case "$1" in
    s|S|si|SI|sì|y|Y|yes) return 0 ;;
    *) return 1 ;;
  esac
}

riga() { printf '%s\n' "--------------------------------------------------------"; }

# ---------- percorsi ----------

cache_dirs() {
  if [ "$SISTEMA" = "Darwin" ]; then
    [ -d "$HOME/Library/Caches" ] && printf '%s\n' "$HOME/Library/Caches"
    [ -d "$HOME/.cache" ] && printf '%s\n' "$HOME/.cache"
  else
    [ -d "$HOME/.cache" ] && printf '%s\n' "$HOME/.cache"
  fi
}

temp_dirs() {
  if [ "$SISTEMA" = "Darwin" ]; then
    if [ -n "$TMPDIR" ] && [ -d "$TMPDIR" ]; then printf '%s\n' "$TMPDIR"; fi
  else
    [ -d /tmp ] && printf '%s\n' "/tmp"
  fi
}

cestino_dirs() {
  if [ "$SISTEMA" = "Darwin" ]; then
    [ -d "$HOME/.Trash" ] && printf '%s\n' "$HOME/.Trash"
  else
    [ -d "$HOME/.local/share/Trash/files" ] && printf '%s\n' "$HOME/.local/share/Trash/files"
    [ -d "$HOME/.local/share/Trash/info" ] && printf '%s\n' "$HOME/.local/share/Trash/info"
  fi
}

# Cartelle personali. Su Linux i nomi possono essere tradotti:
# xdg-user-dir li trova nella lingua del sistema.
cartelle_personali() {
  lista=""
  if command -v xdg-user-dir >/dev/null 2>&1; then
    for chiave in DOWNLOAD DOCUMENTS DESKTOP PICTURES VIDEOS MUSIC; do
      p=$(xdg-user-dir "$chiave" 2>/dev/null)
      if [ -n "$p" ] && [ -d "$p" ]; then
        lista="$lista
$p"
      fi
    done
  fi
  for nome in Downloads Documents Desktop Pictures Videos Music; do
    if [ -d "$HOME/$nome" ]; then
      lista="$lista
$HOME/$nome"
    fi
  done
  printf '%s' "$lista" | awk 'NF && !visto[$0]++'
}

# ---------- azioni ----------

analizza() {
  printf '\n  Analizzo, senza cancellare niente...\n\n'
  kc=$(somma_kb "$(cache_dirs)")
  kt=$(somma_kb "$(temp_dirs)")
  kr=$(somma_kb "$(cestino_dirs)")
  totale=$((kc + kt + kr))
  printf '  %-32s %10s\n' "Cache dell'utente" "$(umano "$kc")"
  printf '  %-32s %10s\n' "File temporanei" "$(umano "$kt")"
  printf '  %-32s %10s\n' "Cestino" "$(umano "$kr")"
  riga
  printf '  %-32s %10s\n' "Totale liberabile" "$(umano "$totale")"
  printf '\n  Le cartelle di sistema non sono state considerate.\n'
}

svuota_lista() {
  IFS_OLD=$IFS
  IFS='
'
  for d in $1; do
    [ -z "$d" ] && continue
    [ -d "$d" ] || continue
    case "$d" in
      /|/usr|/usr/*|/etc|/etc/*|/var|/var/*|/bin|/sbin|/opt|/System|/System/*|/Library|/Library/*|/Applications)
        printf '  salto %s (cartella di sistema)\n' "$d"
        continue
        ;;
    esac
    find "$d" -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null
  done
  IFS=$IFS_OLD
}

pulisci() {
  analizza
  printf '\n  Cancello cache, temporanei e cestino? (s/n): '
  read -r risposta
  if ! si "$risposta"; then
    printf '  Nessun file cancellato.\n'
    return
  fi

  printf '\n'
  svuota_lista "$(cache_dirs)"
  if [ "$SISTEMA" != "Darwin" ] && [ -d /tmp ]; then
    # In /tmp cancella solo i file tuoi, non quelli degli altri utenti.
    find /tmp -mindepth 1 -maxdepth 1 -user "$(id -u)" -exec rm -rf {} + 2>/dev/null
  elif [ "$SISTEMA" = "Darwin" ] && [ -n "$TMPDIR" ] && [ -d "$TMPDIR" ]; then
    find "$TMPDIR" -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null
  fi
  svuota_lista "$(cestino_dirs)"

  kc=$(somma_kb "$(cache_dirs)")
  kt=$(somma_kb "$(temp_dirs)")
  kr=$(somma_kb "$(cestino_dirs)")
  printf '\n  Fatto. Nelle stesse cartelle restano %s.\n' "$(umano $((kc + kt + kr)))"
  printf '  Erano tutti file rigenerabili: nessun documento toccato.\n'
}

# $1 = lista di cartelle, $2 = giorni. Stampa "byte<TAB>percorso".
elenco_vecchi() {
  IFS_OLD=$IFS
  IFS='
'
  for d in $1; do
    [ -z "$d" ] && continue
    [ -d "$d" ] || continue
    find "$d" -type f -mtime +"$2" 2>/dev/null
  done | while IFS= read -r f; do
    if [ "$SISTEMA" = "Darwin" ]; then
      b=$(stat -f '%z' "$f" 2>/dev/null)
    else
      b=$(stat -c '%s' "$f" 2>/dev/null)
    fi
    [ -n "$b" ] && printf '%s\t%s\n' "$b" "$f"
  done | sort -rn
  IFS=$IFS_OLD
}

file_vecchi() {
  printf '\n  Cerco i file che non modifichi da molto tempo in:\n'
  per_riga "$(cartelle_personali)" | while IFS= read -r d; do printf '   %s\n' "$d"; done
  printf '\n  Da quanti mesi? (invio = 1): '
  read -r mesi
  case "$mesi" in
    ''|*[!0-9]*) mesi=1 ;;
  esac
  [ "$mesi" -lt 1 ] && mesi=1
  if [ "$mesi" -eq 1 ]; then unita="mese"; else unita="mesi"; fi
  giorni=$((mesi * 30))

  cartelle=$(cartelle_personali)
  tutti=$(elenco_vecchi "$cartelle" "$giorni")
  quanti=$(printf '%s\n' "$tutti" | grep -c . 2>/dev/null)
  [ -z "$quanti" ] && quanti=0

  if [ "$quanti" -eq 0 ]; then
    printf '\n  Nessun file dimenticato da oltre %s %s.\n' "$mesi" "$unita"
    return
  fi

  byte=$(printf '%s\n' "$tutti" | awk -F'\t' '{s+=$1} END{print s+0}')
  printf '\n  File dimenticati da oltre %s %s: %s  (%s)\n\n' "$mesi" "$unita" "$quanti" "$(umano $((byte / 1024)))"
  printf '%s\n' "$tutti" | head -20 | while IFS='	' read -r b p; do
    printf '  %9s  %s\n' "$(umano $((b / 1024)))" "$p"
  done
  [ "$quanti" -gt 20 ] && printf '  ... e altri %s.\n' "$((quanti - 20))"

  printf '\n  1  Sposta in ~/Da-controllare (consigliato)\n'
  printf '  2  Cancella definitivamente\n'
  printf '  3  Non fare niente\n'
  printf '  Scegli: '
  read -r scelta

  case "$scelta" in
    1)
      dest="$HOME/Da-controllare"
      mkdir -p "$dest" 2>/dev/null
      printf '%s\n' "$tutti" | cut -f2- | while IFS= read -r p; do
        [ -z "$p" ] && continue
        nome=$(basename "$p")
        if [ -e "$dest/$nome" ]; then
          nome="$nome.2"
        fi
        mv "$p" "$dest/$nome" 2>/dev/null
      done
      conto=$(ls -1 "$dest" 2>/dev/null | wc -l | tr -d ' ')
      printf '\n  File spostati in %s\n' "$dest"
      printf '  Nella cartella ci sono %s file. Controlla, poi cancella quello che non serve.\n' "$conto"
      ;;
    2)
      printf '\n  Cancellare %s file (%s)? Scrivi CANCELLA: ' "$quanti" "$(umano $((byte / 1024)))"
      read -r conferma
      if [ "$conferma" != "CANCELLA" ]; then
        printf '  Nessun file cancellato.\n'
        return
      fi
      printf '%s\n' "$tutti" | cut -f2- | while IFS= read -r p; do
        [ -z "$p" ] && continue
        rm -f "$p" 2>/dev/null
      done
      printf '\n  Fatto. Liberati circa %s.\n' "$(umano $((byte / 1024)))"
      ;;
    *)
      printf '  Nessun file toccato.\n'
      ;;
  esac
}

aggiornamenti() {
  printf '\n  Driver e aggiornamenti di sistema.\n'
  if [ "$SISTEMA" = "Darwin" ]; then
    printf '  Su macOS i driver fanno parte degli aggiornamenti di Apple.\n\n'
    if command -v softwareupdate >/dev/null 2>&1; then
      softwareupdate -l 2>&1 | head -40
    else
      printf '  Non trovo il comando softwareupdate.\n'
    fi
    printf '\n  Per installare: Impostazioni di Sistema -> Generali -> Aggiornamento software.\n'
    return
  fi

  printf '  Su Linux i driver arrivano con gli aggiornamenti della distribuzione:\n'
  printf '  sono la stessa cosa. Ecco cosa e disponibile adesso.\n\n'

  if command -v apt >/dev/null 2>&1; then
    printf '  Distribuzione con apt (Debian, Ubuntu, Mint...):\n\n'
    apt list --upgradable 2>/dev/null | head -40
    printf '\n  Per installare: sudo apt update && sudo apt upgrade\n'
  elif command -v dnf >/dev/null 2>&1; then
    printf '  Distribuzione con dnf (Fedora, RHEL...):\n\n'
    dnf -q check-update 2>/dev/null | head -40
    printf '\n  Per installare: sudo dnf upgrade\n'
  elif command -v pacman >/dev/null 2>&1; then
    printf '  Distribuzione con pacman (Arch, Manjaro...):\n\n'
    if command -v checkupdates >/dev/null 2>&1; then
      checkupdates 2>/dev/null | head -40
    else
      pacman -Qu 2>/dev/null | head -40
      printf '\n  (Installa pacman-contrib per vedere anche i pacchetti nuovi.)\n'
    fi
    printf '\n  Per installare: sudo pacman -Syu\n'
  elif command -v zypper >/dev/null 2>&1; then
    printf '  Distribuzione con zypper (openSUSE):\n\n'
    zypper --non-interactive list-updates 2>/dev/null | head -40
    printf '\n  Per installare: sudo zypper update\n'
  elif command -v apk >/dev/null 2>&1; then
    printf '  Distribuzione con apk (Alpine):\n\n'
    apk version -l '<' 2>/dev/null | head -40
    printf '\n  Per installare: sudo apk upgrade\n'
  else
    printf '  Non riconosco il gestore di pacchetti di questa distribuzione.\n'
    printf '  Cerca "aggiornamenti" nelle impostazioni del sistema.\n'
  fi
}

# ---------- avvio ----------

printf '\n'
riga
printf '  PULIZIA PC %s        (%s)\n' "$VERSIONE" "$SISTEMA"
riga
printf '  Cancella solo cache, temporanei e cestino.\n'
printf '  Non tocca il sistema. I tuoi documenti si toccano\n'
printf '  solo dopo un elenco e una conferma.\n'

while : ; do
  printf '\n'
  printf '  1  Analizza (non cancella niente)\n'
  printf '  2  Pulisci cache, temporanei e cestino\n'
  printf '  3  File vecchi e dimenticati\n'
  printf '  4  Driver e aggiornamenti di sistema\n'
  printf '  5  Esci\n'
  printf '\n  Scegli: '
  read -r scelta
  case "$scelta" in
    1) analizza ;;
    2) pulisci ;;
    3) file_vecchi ;;
    4) aggiornamenti ;;
    5|'') printf '\n  Ciao.\n'; exit 0 ;;
    *) printf '  Scrivi un numero da 1 a 5.\n' ;;
  esac
done
