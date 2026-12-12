# Pulizia PC 2.0

Sito GitHub Pages + applicazione Windows con finestra (WinForms). Tre funzioni:

1. **Pulisci**: cancella i file che Windows rigenera da solo (temporanei, cache dei browser, anteprime, aggiornamenti già installati, cestino).
2. **File vecchi**: elenca i file non aperti e non usati da più di N mesi (default 1) in Download, Documenti, Desktop, Immagini, Video, Musica. Poi li sposta in una cartella `Da-controllare` oppure li cancella, con conferma.
3. **Driver**: legge i driver installati, interroga il servizio Microsoft Update, mostra gli aggiornamenti firmati, li scarica e li installa. Alla fine chiede se riavviare.

Il programma **non** tocca le cartelle di sistema: c'è una lista bianca chiusa di cartelle e una lista di blocchi (`System32`, `WinSxS`, `DriverStore`, `Program Files`). I file personali si toccano solo dal pulsante File vecchi, dopo un elenco e una conferma.

## Struttura

```
index.html                     sito (una pagina)
PuliziaPC.ps1                  un file di testo: compila l'app sul PC dell'utente
scarica/PuliziaPC.exe          app compilata (37 KB, /target:winexe)
scarica/PuliziaPC.zip          pacchetto con exe, impronta e istruzioni
scarica/PuliziaPC-sorgente.zip pacchetto con build.ps1 e src/Program.cs
scarica/SHA256.txt             impronta del file
src/Program.cs                 sorgente C# (WinForms)
tools/PuliziaPC.template.ps1   modello usato per generare PuliziaPC.ps1
build.ps1                      compila l'exe e rigenera PuliziaPC.ps1 e i .zip
```

## Compilare

Serve solo Windows con .NET Framework 4 (presente su Windows 10 e 11). Nessun SDK da installare.

```powershell
powershell -ExecutionPolicy Bypass -File build.ps1
```

Il comando compila con `csc /target:winexe`, quindi l'app si apre come finestra e non come console. Lo script aggiorna anche lo SHA-256 e il peso dentro `index.html`.

## Perché il download principale è un .ps1

Chrome blocca i file che possono far partire un programma: `.exe` e anche gli archivi `.zip` che ne contengono uno. Il blocco dipende dalla reputazione del sito, non dal contenuto. Un file di testo passa sempre.

`PuliziaPC.ps1` contiene il codice C# dentro di sé. Quando lo esegui scrive il sorgente in una cartella temporanea, chiama `csc.exe` e mette `PuliziaPC.exe` accanto a sé. Il programma nasce sul PC dell'utente: nessun blocco del browser e nessun avviso di SmartScreen.

Windows non esegue i `.ps1` con un doppio clic: serve una volta sola il comando nel Prompt. Le prime righe del file lo spiegano.

## macOS e Linux

`portable/pulizia.sh` è uno script POSIX con le stesse funzioni dell'app, tranne l'aggiornamento automatico dei driver.

- **macOS**: pulisce `~/Library/Caches`, `$TMPDIR`, `~/.Trash`. I driver arrivano con gli aggiornamenti di Apple: lo script esegue `softwareupdate -l` e mostra la lista.
- **Linux**: pulisce `~/.cache`, i file dell'utente in `/tmp` e il cestino (`~/.local/share/Trash`). Riconosce `apt`, `dnf`, `pacman`, `zypper` e `apk` e mostra gli aggiornamenti disponibili. Su Linux i driver sono gli aggiornamenti della distribuzione.

Avvio su macOS e Linux:

```sh
chmod +x pulizia.sh
./pulizia.sh
```

Su macOS c'è anche `portable/PuliziaPC.command`: doppio clic e parte.

Provato con `sh -n` e con una HOME finta (analisi, file vecchi, spostamento, pulizia). Non provato su un Mac o su un Linux veri: qui c'è solo Windows.

## Pubblicare su GitHub Pages

```bash
git init -b main
git add .
git commit -m "Pulizia PC: sito e applicazione"
gh repo create pulizia-pc --public --source=. --push
gh api -X POST repos/gattoitA-lab/pulizia-pc/pages -f source[branch]=main -f source[path]=/
gh release create v1.2 scarica/PuliziaPC.exe scarica/PuliziaPC.zip scarica/PuliziaPC-sorgente.zip
```

Sito: <https://gattoita-lab.github.io/pulizia-pc/>

## Perché non c'è un APK

Su Android un'app non può cancellare i file delle altre app (dalla versione 11 ogni app ha la sua cartella chiusa) e non può sostituire i driver, che stanno in una partizione firmata di sola lettura. Servirebbe il root, con la garanzia persa e il rischio di bloccare il telefono.
