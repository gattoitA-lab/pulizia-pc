# Pulizia PC

Sito GitHub Pages + programma Windows per due cose:

1. **Pulire il disco** dai file che Windows rigenera da solo (temporanei, cache dei browser, anteprime, aggiornamenti già installati, cestino).
2. **Trovare i driver vecchi** e aprire il canale giusto per aggiornarli (Windows Update o catalogo Microsoft).

Il programma **non** cancella file di sistema: ha una lista bianca chiusa di cartelle e una lista di blocchi (`System32`, `WinSxS`, `DriverStore`, `Program Files`, cartelle personali). Tutto ciò che non è nella lista bianca viene saltato.

## Struttura

```
index.html                  sito (una pagina)
scarica/PuliziaPC.exe       programma compilato (23 KB)
scarica/PuliziaPC-sorgente.cs  copia del sorgente per chi vuole leggerlo
scarica/SHA256.txt          impronta del file
src/Program.cs              sorgente C#
build.ps1                   compila l'exe con csc.exe di Windows
```

## Compilare

Serve solo Windows con .NET Framework 4 (presente su Windows 10 e 11). Nessun SDK da installare.

```powershell
powershell -ExecutionPolicy Bypass -File build.ps1
```

Lo script compila, calcola lo SHA-256 e aggiorna `scarica/SHA256.txt`. Se il file cambia, aggiorna l'impronta anche in `index.html`.

## Uso del programma

```
PuliziaPC.exe            menu: analizza / pulisci / driver
PuliziaPC.exe --driver   solo il controllo driver
```

Per pulire anche `C:\Windows\Temp` e la cache di Windows Update serve l'amministratore: clic destro sull'exe → *Esegui come amministratore*.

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

Su Android un'app non può cancellare i file delle altre app (dalla versione 11 ogni app ha la sua cartella chiusa) e non può sostituire i driver, che stanno in una partizione firmata di sola lettura. Servirebbe il root, con la garanzia persa e il rischio di bloccare il telefono. La pagina del sito spiega questo nella sezione "Perché non c'è un APK".
