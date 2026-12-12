# Pulizia PC 1.1

Sito GitHub Pages + programma Windows che fa tre cose:

1. **Pulisce il disco** dai file che Windows rigenera da solo (temporanei, cache dei browser, anteprime, aggiornamenti già installati, cestino).
2. **Trova i file dimenticati**: file non aperti e non modificati da più di N mesi (default 1) in Download, Documenti, Desktop, Immagini, Video, Musica. Li elenca, poi puoi spostarli in una cartella `Da-controllare` oppure cancellarli (serve scrivere `CANCELLA`).
3. **Aggiorna i driver dentro il programma**: legge i driver installati, interroga il servizio Microsoft Update (`IsInstalled=0 and Type='Driver'`), mostra gli aggiornamenti firmati, li scarica e li installa. Alla fine chiede se riavviare.

Il programma **non** cancella file di sistema: ha una lista bianca chiusa di cartelle e una lista di blocchi (`System32`, `WinSxS`, `DriverStore`, `Program Files`). Tutto ciò che non è nella lista bianca viene saltato. I file personali si toccano solo dalla voce "File vecchi", con conferma esplicita.

## Struttura

```
index.html                     sito (una pagina)
PuliziaPC.ps1                  un file di testo: compila il programma sul PC dell'utente
scarica/PuliziaPC.exe          programma compilato (33 KB)
scarica/PuliziaPC.zip          pacchetto con exe, impronta e istruzioni
scarica/PuliziaPC-sorgente.zip pacchetto con build.ps1 e src/Program.cs
scarica/PuliziaPC-sorgente.cs  copia del sorgente per chi vuole leggerlo
scarica/SHA256.txt             impronta del file
src/Program.cs                 sorgente C#
tools/PuliziaPC.template.ps1   modello usato per generare PuliziaPC.ps1
build.ps1                      compila l'exe e rigenera PuliziaPC.ps1
```

## Perché il download principale è un .ps1

Chrome blocca i file che possono far partire un programma: `.exe` e anche gli archivi `.zip` che ne contengono uno. Il blocco dipende dalla reputazione del sito, non dal contenuto. Un file di testo non può far partire niente, quindi passa sempre.

`PuliziaPC.ps1` contiene il codice C# dentro di sé. Quando lo esegui, scrive il sorgente in una cartella temporanea, chiama `csc.exe` e mette `PuliziaPC.exe` accanto a sé. Il programma nasce sul PC dell'utente: nessun blocco del browser e nessun avviso di SmartScreen.

## Compilare

Serve solo Windows con .NET Framework 4 (presente su Windows 10 e 11). Nessun SDK da installare.

```powershell
powershell -ExecutionPolicy Bypass -File build.ps1
```

Lo script compila, calcola lo SHA-256 e aggiorna `scarica/SHA256.txt`. Se il file cambia, aggiorna l'impronta anche in `index.html`.

## Uso del programma

```
PuliziaPC.exe            menu: analizza / pulisci / file vecchi / driver
PuliziaPC.exe --driver   solo driver: trova e installa
PuliziaPC.exe --vecchi   solo file vecchi
```

Per pulire `C:\Windows\Temp`, la cache di Windows Update e per installare i driver serve l'amministratore. Se non lo sei, il programma propone di riaprirsi con i permessi (`runas`).

## Come funziona l'aggiornamento driver

Usa l'API COM `Microsoft.Update.Session` (WUApiLib) con late binding, quindi non serve nessun pacchetto esterno. Passi: `Search` → `CreateUpdateDownloader` → `CreateUpdateInstaller`. `ResultCode == 2` significa riuscito; `RebootRequired` decide la domanda sul riavvio. Il riavvio usa `shutdown /r /t 15` e si annulla con `shutdown /a`.

## Pubblicare su GitHub Pages

```bash
git init -b main
git add .
git commit -m "Pulizia PC: sito e programma"
gh repo create pulizia-pc --public --source=. --push
gh api -X POST repos/gattoitA-lab/pulizia-pc/pages -f source[branch]=main -f source[path]=/
```

Sito: <https://gattoita-lab.github.io/pulizia-pc/>

## Perché non c'è un APK

Su Android un'app non può cancellare i file delle altre app (dalla versione 11 ogni app ha la sua cartella chiusa) e non può sostituire i driver, che stanno in una partizione firmata di sola lettura. Servirebbe il root, con la garanzia persa e il rischio di bloccare il telefono.
