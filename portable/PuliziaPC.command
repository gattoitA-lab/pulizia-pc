#!/bin/sh
# macOS: doppio clic su questo file apre il Terminale e avvia Pulizia PC.
# Se macOS dice che non hai i permessi, apri il Terminale in questa
# cartella e scrivi:  chmod +x PuliziaPC.command

cd "$(dirname "$0")" || exit 1
if [ ! -f ./pulizia.sh ]; then
  printf '\n  Manca il file pulizia.sh nella stessa cartella.\n'
  printf '  Metti i due file insieme e riprova.\n\n'
  read -r _
  exit 1
fi
exec sh ./pulizia.sh
