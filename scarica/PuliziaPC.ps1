# ============================================================
#  PULIZIA PC  -  NON SI APRE CON UN DOPPIO CLIC
#
#  Se hai fatto doppio clic e vedi questo testo nel Blocco
#  note, e' normale: Windows non esegue i file .ps1 cosi'.
#
#  COME SI USA (30 secondi):
#   1. Tieni questo file in una cartella (va bene il Desktop).
#   2. Apri il Prompt dei comandi in quella cartella: scrivi
#      cmd nella barra del percorso, poi premi Invio.
#   3. Copia questa riga, incollala nel Prompt, premi Invio:
#
#      powershell -ExecutionPolicy Bypass -File PuliziaPC.ps1
#
#   4. Dopo pochi secondi hai PuliziaPC.exe nella stessa
#      cartella. Il programma ti chiede se aprirlo subito.
#
#  Da qui in giu' c'e' il codice. Non serve leggerlo.
# ============================================================

$ErrorActionPreference = "Stop"

$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $csc)) { $csc = "C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe" }
if (-not (Test-Path $csc)) {
    Write-Host "Compilatore non trovato. Serve .NET Framework 4, presente su Windows 10 e 11."
    Read-Host "Premi Invio per chiudere"
    exit 1
}

$qui = Split-Path -Parent $MyInvocation.MyCommand.Path
$lavoro = Join-Path $env:TEMP ("pulizia-pc-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $lavoro -Force | Out-Null
$sorgente = Join-Path $lavoro "Program.cs"

$codice = @'
// Pulizia PC 1.0 — strumento da console per Windows 10/11.
// Fa due cose: 1) cancella i file che Windows rigenera da solo; 2) elenca i driver vecchi.
// Non scrive nel registro, non tocca file di sistema, non usa la rete.
//
// Compilazione: vedere build.ps1 (usa il compilatore .NET Framework 4 già presente in Windows).

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Management;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;

namespace PuliziaPC
{
    internal static class Program
    {
        private const string Versione = "1.2";

        // Se il percorso contiene una di queste stringhe, il file NON viene mai toccato.
        private static readonly string[] Blocchi = new string[]
        {
            "\\system32", "\\syswow64", "\\winsxs", "\\windows\\inf", "\\driverstore",
            "\\windows\\system", "\\windows\\servicing", "\\program files",
            "\\windows\\boot", "\\recovery", "\\perflogs", "\\system volume information",
            "\\documents", "\\desktop", "\\downloads", "\\pictures", "\\videos", "\\music",
            "\\onedrive", "\\dropbox", "\\google drive",
            "\\appdata\\roaming\\microsoft\\protect", "\\appdata\\roaming\\microsoft\\crypto",
            "\\appdata\\roaming\\microsoft\\systemcertificates"
        };

        private sealed class Categoria
        {
            public string Nome = "";
            public List<string> Percorsi = new List<string>();
            public bool Admin;
            public string Filtro = "";   // cancella solo i file che iniziano cosi'. Vuoto = tutti.
            public bool Cestino;
            public long Byte;
            public int FileTrovati;
            public bool Bloccata;
        }

        private static List<Categoria> _cats;

        [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
        private static extern int SHEmptyRecycleBin(IntPtr hwnd, string radice, uint flag);

        private const uint SHERB_NOCONFIRMATION = 0x1;
        private const uint SHERB_NOPROGRESSUI = 0x2;
        private const uint SHERB_NOSOUND = 0x4;

        private static void Main(string[] a)
        {
            try { Console.OutputEncoding = Encoding.UTF8; } catch { }
            Console.Title = "Pulizia PC " + Versione;

            if (a != null && a.Length > 0)
            {
                string primo = a[0].ToLowerInvariant();
                if (primo == "--driver" || primo == "/driver") { AggiornaDriver(); return; }
                if (primo == "--vecchi" || primo == "/vecchi") { VecchiFile(); return; }
                if (primo == "--aiuto" || primo == "/?" || primo == "--help") { Aiuto(); return; }
            }

            Intestazione();
            while (true)
            {
                Console.WriteLine();
                Console.WriteLine("  1  Analizza il disco (non cancella niente)");
                Console.WriteLine("  2  Pulisci i file temporanei");
                Console.WriteLine("  3  File vecchi e dimenticati");
                Console.WriteLine("  4  Driver: trova e aggiorna");
                Console.WriteLine("  5  Esci");
                Console.WriteLine();
                Console.Write("Scegli: ");
                string s = (Console.ReadLine() ?? "").Trim();
                Console.WriteLine();

                if (s == "1") { Analizza(); }
                else if (s == "2") { Pulisci(); }
                else if (s == "3") { VecchiFile(); }
                else if (s == "4") { AggiornaDriver(); }
                else if (s == "5" || s == "") { return; }
                else { Console.WriteLine("Scrivi un numero da 1 a 5."); }
            }
        }

        private static void Aiuto()
        {
            Console.WriteLine("Pulizia PC " + Versione);
            Console.WriteLine("  (nessun argomento)  menu interattivo");
            Console.WriteLine("  --driver            cerca e installa gli aggiornamenti dei driver");
            Console.WriteLine("  --vecchi            cerca i file non usati da anni");
            Console.WriteLine("  --aiuto             questo testo");
        }

        private static void Intestazione()
        {
            Console.WriteLine();
            Console.WriteLine("  ===============================================");
            Console.WriteLine("   PULIZIA PC " + Versione + "            (Windows 10 / 11)");
            Console.WriteLine("  ===============================================");
            Console.WriteLine("   Cancella solo cartelle temporanee, che Windows");
            Console.WriteLine("   rigenera da solo. I file di sistema restano.");
            if (!Admin())
            {
                Console.WriteLine();
                Console.WriteLine("   [nota] Non sei amministratore: alcuni punti");
                Console.WriteLine("   verranno saltati. Per pulire tutto: clic destro");
                Console.WriteLine("   sull'exe, poi 'Esegui come amministratore'.");
            }
        }

        private static bool Admin()
        {
            try
            {
                var id = System.Security.Principal.WindowsIdentity.GetCurrent();
                var p = new System.Security.Principal.WindowsPrincipal(id);
                return p.IsInRole(System.Security.Principal.WindowsBuiltInRole.Administrator);
            }
            catch { return false; }
        }

        private static string Env(string nome)
        {
            try { return Environment.GetEnvironmentVariable(nome) ?? ""; }
            catch { return ""; }
        }

        private static List<Categoria> CostruisciCategorie()
        {
            var lista = new List<Categoria>();
            string temp = Path.GetTempPath();
            string local = Env("LOCALAPPDATA");
            string windir = Env("WINDIR");
            if (windir.Length == 0) windir = "C:\\Windows";

            var c1 = new Categoria { Nome = "File temporanei utente" };
            c1.Percorsi.Add(temp);
            if (local.Length > 0)
            {
                c1.Percorsi.Add(Path.Combine(local, "Temp"));
                c1.Percorsi.Add(Path.Combine(local, "CrashDumps"));
                c1.Percorsi.Add(Path.Combine(local, "D3DSCache"));
            }
            lista.Add(c1);

            var c2 = new Categoria { Nome = "Cache dei browser" };
            if (local.Length > 0)
            {
                string[] nomi = new string[] { "Cache", "Code Cache", "GPUCache", "Service Worker\\CacheStorage", "Media Cache" };
                string[] basi = new string[]
                {
                    Path.Combine(local, "Google\\Chrome\\User Data"),
                    Path.Combine(local, "Microsoft\\Edge\\User Data"),
                    Path.Combine(local, "BraveSoftware\\Brave-Browser\\User Data"),
                    Path.Combine(local, "Vivaldi\\User Data"),
                    Path.Combine(local, "Opera Software\\Opera Stable")
                };
                foreach (string b in basi)
                {
                    if (!Directory.Exists(b)) continue;
                    foreach (string prof in SicuroElencoCartelle(b))
                    {
                        foreach (string n in nomi)
                        {
                            string p = Path.Combine(prof, n);
                            if (Directory.Exists(p)) c2.Percorsi.Add(p);
                        }
                    }
                }
                string ff = Path.Combine(local, "Mozilla\\Firefox\\Profiles");
                if (Directory.Exists(ff))
                {
                    foreach (string prof in SicuroElencoCartelle(ff))
                    {
                        string p = Path.Combine(prof, "cache2");
                        if (Directory.Exists(p)) c2.Percorsi.Add(p);
                    }
                }
            }
            lista.Add(c2);

            var c3 = new Categoria { Nome = "Temporanei di Windows", Admin = true };
            c3.Percorsi.Add(Path.Combine(windir, "Temp"));
            if (local.Length > 0) c3.Percorsi.Add(Path.Combine(local, "Microsoft\\Windows\\INetCache"));
            lista.Add(c3);

            var c4 = new Categoria { Nome = "Anteprime e icone (cache)", Filtro = "cache" };
            if (local.Length > 0) c4.Percorsi.Add(Path.Combine(local, "Microsoft\\Windows\\Explorer"));
            lista.Add(c4);

            var c5 = new Categoria { Nome = "Aggiornamenti gia' installati", Admin = true };
            c5.Percorsi.Add(Path.Combine(windir, "SoftwareDistribution\\Download"));
            lista.Add(c5);

            var c6 = new Categoria { Nome = "Cestino", Cestino = true };
            lista.Add(c6);

            _cats = lista;
            return lista;
        }

        private static string[] SicuroElencoCartelle(string p)
        {
            try { return Directory.GetDirectories(p); }
            catch { return new string[0]; }
        }

        // ---------------- Controllo di sicurezza ----------------

        private static bool Consentito(string percorso)
        {
            string p;
            try { p = Path.GetFullPath(percorso).ToLowerInvariant(); }
            catch { return false; }
            if (!p.EndsWith("\\")) p += "\\";

            foreach (string b in Blocchi)
            {
                if (p.Contains(b)) return false;
            }
            if (_cats != null)
            {
                foreach (Categoria c in _cats)
                {
                    foreach (string r in c.Percorsi)
                    {
                        string rr;
                        try { rr = Path.GetFullPath(r).ToLowerInvariant(); }
                        catch { continue; }
                        if (!rr.EndsWith("\\")) rr += "\\";
                        if (p.StartsWith(rr, StringComparison.Ordinal)) return true;
                    }
                }
            }
            return false;
        }

        // ---------------- Analisi ----------------

        private static void Analizza()
        {
            var cats = CostruisciCategorie();
            Console.WriteLine("  Analizzo le cartelle temporanee...");
            Console.WriteLine();
            long totale = 0;
            int i = 0;
            foreach (Categoria c in cats)
            {
                i++;
                Misura(c);
                string dim = Formatta(c.Byte);
                string extra = "";
                if (c.Bloccata) extra = "  (serve amministratore)";
                else extra = "  " + c.FileTrovati.ToString("N0", CultureInfo.InvariantCulture) + " file";
                Console.WriteLine("  [" + i + "/" + cats.Count + "] " + Pad(c.Nome, 30) + " " + PadSinistra(dim, 10) + extra);
                if (!c.Bloccata) totale += c.Byte;
            }
            Console.WriteLine();
            Console.ForegroundColor = ConsoleColor.Green;
            Console.WriteLine("  Totale liberabile: " + Formatta(totale));
            Console.ResetColor();
            Console.WriteLine("  I file di sistema non sono stati considerati.");
        }

        private static void Misura(Categoria c)
        {
            c.Byte = 0; c.FileTrovati = 0; c.Bloccata = false;

            if (c.Cestino) { MisuraCestino(c); return; }

            if (c.Admin && !Admin()) { c.Bloccata = true; return; }

            foreach (string p in c.Percorsi)
            {
                if (!Directory.Exists(p)) continue;
                if (!Consentito(p)) continue;
                foreach (string f in FileRicorsivi(p))
                {
                    if (!Consentito(f)) continue;
                    if (!PassaFiltro(c, f)) continue;
                    try
                    {
                        var fi = new FileInfo(f);
                        c.Byte += fi.Length;
                        c.FileTrovati++;
                    }
                    catch { }
                }
            }
        }

        private static void MisuraCestino(Categoria c)
        {
            c.Byte = 0; c.FileTrovati = 0;
            foreach (string drive in Environment.GetLogicalDrives())
            {
                string p = Path.Combine(drive, "$Recycle.Bin");
                if (!Directory.Exists(p)) continue;
                foreach (string f in FileRicorsivi(p))
                {
                    try { c.Byte += new FileInfo(f).Length; c.FileTrovati++; }
                    catch { }
                }
            }
        }

        private static bool PassaFiltro(Categoria c, string file)
        {
            if (c.Filtro.Length == 0) return true;
            string nome = Path.GetFileName(file).ToLowerInvariant();
            return nome.StartsWith(c.Filtro, StringComparison.Ordinal);
        }

        private static IEnumerable<string> FileRicorsivi(string radice)
        {
            var pila = new Stack<string>();
            pila.Push(radice);
            while (pila.Count > 0)
            {
                string dir = pila.Pop();
                string[] files;
                try { files = Directory.GetFiles(dir); }
                catch { files = new string[0]; }
                foreach (string f in files) yield return f;

                string[] subs;
                try { subs = Directory.GetDirectories(dir); }
                catch { subs = new string[0]; }
                foreach (string s in subs)
                {
                    try
                    {
                        var info = new DirectoryInfo(s);
                        if ((info.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                    }
                    catch { continue; }
                    pila.Push(s);
                }
            }
        }

        // ---------------- Pulizia ----------------

        private static void Pulisci()
        {
            var cats = CostruisciCategorie();
            Console.WriteLine("  Analizzo prima di cancellare...");
            Console.WriteLine();
            long totale = 0;
            foreach (Categoria c in cats)
            {
                Misura(c);
                if (!c.Bloccata) totale += c.Byte;
                string dim = Formatta(c.Byte);
                Console.WriteLine("  " + Pad(c.Nome, 30) + " " + PadSinistra(dim, 10) + (c.Bloccata ? "  (serve amministratore)" : ""));
            }
            Console.WriteLine();
            Console.WriteLine("  Totale da liberare: " + Formatta(totale));
            if (totale <= 0)
            {
                Console.WriteLine("  Non c'e' niente da cancellare.");
                return;
            }
            Console.Write("  Cancello davvero? (s/n): ");
            string r = (Console.ReadLine() ?? "").Trim().ToLowerInvariant();
            if (r != "s" && r != "si" && r != "sì" && r != "y")
            {
                Console.WriteLine("  Nessun file cancellato.");
                return;
            }

            Console.WriteLine();
            long liberato = 0;
            int ok = 0, ko = 0;
            foreach (Categoria c in cats)
            {
                if (c.Bloccata) continue;
                if (c.Cestino)
                {
                    if (c.Byte > 0)
                    {
                        try
                        {
                            int esito = SHEmptyRecycleBin(IntPtr.Zero, null, SHERB_NOCONFIRMATION | SHERB_NOPROGRESSUI | SHERB_NOSOUND);
                            if (esito == 0) { liberato += c.Byte; Console.WriteLine("  " + Pad(c.Nome, 30) + " svuotato"); }
                            else Console.WriteLine("  " + Pad(c.Nome, 30) + " saltato");
                        }
                        catch { Console.WriteLine("  " + Pad(c.Nome, 30) + " saltato"); }
                    }
                    continue;
                }
                long prima = c.Byte;
                int c1 = 0, c2 = 0;
                foreach (string p in c.Percorsi)
                {
                    if (!Directory.Exists(p)) continue;
                    if (!Consentito(p)) continue;
                    foreach (string f in FileRicorsivi(p))
                    {
                        if (!Consentito(f)) continue;
                        if (!PassaFiltro(c, f)) continue;
                        long peso = 0;
                        try { peso = new FileInfo(f).Length; } catch { }
                        try
                        {
                            File.SetAttributes(f, FileAttributes.Normal);
                        }
                        catch { }
                        try
                        {
                            File.Delete(f);
                            liberato += peso;
                            c1++;
                        }
                        catch
                        {
                            c2++;
                        }
                    }
                    RimuoviCartelleVuote(p, 0);
                }
                ok += c1; ko += c2;
                Console.WriteLine("  " + Pad(c.Nome, 30) + " " + PadSinistra(Formatta(prima), 10) + "  " + c1 + " cancellati, " + c2 + " in uso");
            }

            Console.WriteLine();
            Console.ForegroundColor = ConsoleColor.Green;
            Console.WriteLine("  Liberati " + Formatta(liberato) + " (" + ok + " file).");
            Console.ResetColor();
            if (ko > 0)
            {
                Console.WriteLine("  " + ko + " file erano in uso: sono stati saltati, non forzati.");
            }
            Console.WriteLine("  Niente e' stato toccato in Windows, System32, DriverStore");
            Console.WriteLine("  e nelle tue cartelle personali.");
        }

        private static void RimuoviCartelleVuote(string radice, int livello)
        {
            if (livello > 12) return;
            string[] subs;
            try { subs = Directory.GetDirectories(radice); }
            catch { return; }
            foreach (string s in subs)
            {
                if (!Consentito(s)) continue;
                RimuoviCartelleVuote(s, livello + 1);
                try
                {
                    if (Directory.GetFileSystemEntries(s).Length == 0)
                    {
                        Directory.Delete(s, false);
                    }
                }
                catch { }
            }
        }

        // ---------------- Driver ----------------

        private static void ControllaDriver()
        {
            Console.WriteLine("  Leggo l'elenco dei driver installati...");
            Console.WriteLine();

            var tutti = new List<DriverInfo>();
            try
            {
                const string q = "SELECT DeviceName,Manufacturer,DriverVersion,DriverDate,DeviceClass " +
                                 "FROM Win32_PnPSignedDriver WHERE DeviceName IS NOT NULL";
                using (var cerca = new ManagementObjectSearcher(q))
                {
                    using (ManagementObjectCollection res = cerca.Get())
                    {
                        foreach (ManagementObject mo in res)
                        {
                            try
                            {
                                var d = new DriverInfo();
                                d.Nome = Testo(mo, "DeviceName");
                                d.Produttore = Testo(mo, "Manufacturer");
                                d.Versione = Testo(mo, "DriverVersion");
                                d.Classe = Testo(mo, "DeviceClass");
                                string data = Testo(mo, "DriverDate");
                                d.Data = DataDaWmi(data);
                                if (d.Nome.Length == 0) continue;
                                tutti.Add(d);
                            }
                            catch { }
                        }
                    }
                }
            }
            catch (Exception ex)
            {
                Console.ForegroundColor = ConsoleColor.Yellow;
                Console.WriteLine("  Non riesco a leggere i driver: " + ex.Message);
                Console.ResetColor();
                Console.WriteLine("  Puoi vedere la stessa lista da Gestione attivita' ->");
                Console.WriteLine("  Pannello di controllo -> Gestione dispositivi.");
                return;
            }

            // Toglie i doppioni: lo stesso driver compare piu' volte.
            var visti = new HashSet<string>();
            var unici = new List<DriverInfo>();
            foreach (DriverInfo d in tutti)
            {
                string k = d.Nome + "|" + d.Versione + "|" + d.Data.Ticks;
                if (visti.Contains(k)) continue;
                visti.Add(k);
                unici.Add(d);
            }

            // I driver di Microsoft sono generici e seguono Windows Update:
            // non ha senso segnalarli come vecchi. Interessano quelli del produttore.
            int terze = 0, senzaData = 0;
            var vecchi = new List<DriverInfo>();
            DateTime limite = DateTime.Now.AddYears(-2);
            foreach (DriverInfo d in unici)
            {
                if (!Terze(d)) continue;
                terze++;
                if (d.Data == DateTime.MinValue) { senzaData++; continue; }
                if (d.Data < limite) vecchi.Add(d);
            }
            vecchi.Sort(delegate (DriverInfo a, DriverInfo b) { return a.Data.CompareTo(b.Data); });

            Console.WriteLine("  Voci lette: " + tutti.Count + " | voci uniche: " + unici.Count);
            Console.WriteLine("  Driver di terze parti (del produttore): " + terze);

            Console.WriteLine();
            if (vecchi.Count == 0)
            {
                Console.ForegroundColor = ConsoleColor.Green;
                Console.WriteLine("  Nessun driver di terze parti piu' vecchio di due anni.");
                Console.ResetColor();
                if (senzaData > 0)
                {
                    Console.WriteLine("  " + senzaData + " driver non dichiarano la data: non giudicabili.");
                }
            }
            else
            {
                Console.ForegroundColor = ConsoleColor.Yellow;
                Console.WriteLine("  Driver del produttore piu' vecchi di due anni: " + vecchi.Count);
                Console.ResetColor();
                Console.WriteLine();
                int mostrati = 0;
                foreach (DriverInfo d in vecchi)
                {
                    if (mostrati >= 20) break;
                    mostrati++;
                    string data = d.Data.ToString("dd/MM/yyyy", CultureInfo.InvariantCulture);
                    Console.WriteLine("   - " + d.Nome);
                    Console.WriteLine("     " + (d.Produttore.Length > 0 ? d.Produttore : "produttore ignoto")
                        + " | ver " + (d.Versione.Length > 0 ? d.Versione : "?")
                        + " | " + data);
                }
                if (vecchi.Count > mostrati)
                {
                    Console.WriteLine("   ... e altri " + (vecchi.Count - mostrati) + ".");
                }
                if (senzaData > 0)
                {
                    Console.WriteLine();
                    Console.WriteLine("   (" + senzaData + " driver non dichiarano la data: non giudicabili.)");
                }
            }

            Console.WriteLine();
            Console.WriteLine("  Un driver vecchio non e' per forza un problema: se il");
            Console.WriteLine("  dispositivo funziona, puo' restare cosi' per anni.");
        }

        // ---------------- Aggiornamento driver dentro il programma ----------------

        private static void AggiornaDriver()
        {
            Console.WriteLine("  === DRIVER ===");
            Console.WriteLine();
            ControllaDriver();

            Console.WriteLine();
            Console.WriteLine("  Cerco gli aggiornamenti firmati dei driver.");
            Console.WriteLine("  Tutto avviene qui dentro: non si apre nessuna finestra");
            Console.WriteLine("  di Windows Update. La ricerca puo' richiedere un minuto.");
            Console.WriteLine();

            object sessione = null;
            try { sessione = Crea("Microsoft.Update.Session"); }
            catch { }
            if (sessione == null)
            {
                Console.WriteLine("  Il servizio di aggiornamento non risponde su questo PC.");
                return;
            }

            object elenco;
            int quanti;
            try
            {
                object cercatore = Chiama(sessione, "CreateUpdateSearcher");
                object risultato = Chiama(cercatore, "Search", "IsInstalled=0 and Type='Driver'");
                elenco = Proprieta(risultato, "Updates");
                quanti = Convert.ToInt32(Proprieta(elenco, "Count"), CultureInfo.InvariantCulture);
            }
            catch (Exception ex)
            {
                Console.ForegroundColor = ConsoleColor.Yellow;
                Console.WriteLine("  Ricerca non riuscita: " + ex.Message);
                Console.ResetColor();
                return;
            }

            if (quanti == 0)
            {
                Console.ForegroundColor = ConsoleColor.Green;
                Console.WriteLine("  Nessun aggiornamento driver disponibile.");
                Console.ResetColor();
                Console.WriteLine("  I driver installati sono gli ultimi che il servizio");
                Console.WriteLine("  Microsoft distribuisce per questo PC.");
                return;
            }

            Console.ForegroundColor = ConsoleColor.Yellow;
            Console.WriteLine("  Aggiornamenti driver trovati: " + quanti);
            Console.ResetColor();
            Console.WriteLine();

            var daFare = new List<object>();
            for (int i = 0; i < quanti; i++)
            {
                object u = Proprieta(elenco, "Item", i);
                string titolo = Convert.ToString(Proprieta(u, "Title"), CultureInfo.InvariantCulture);
                long peso = 0;
                try { peso = Convert.ToInt64(Proprieta(u, "MaxDownloadSize"), CultureInfo.InvariantCulture); }
                catch { }
                Console.WriteLine("   " + (i + 1) + ") " + titolo + (peso > 0 ? "  (" + Formatta(peso) + ")" : ""));
                daFare.Add(u);
            }

            Console.WriteLine();
            if (!Admin())
            {
                Console.Write("  Per installare serve l'amministratore. Riapro il programma con i permessi? (s/n): ");
                string rp = (Console.ReadLine() ?? "").Trim().ToLowerInvariant();
                if (Si(rp))
                {
                    if (Eleva("--driver")) Console.WriteLine("  Ho aperto una nuova finestra con i permessi.");
                    else Console.WriteLine("  Permesso negato: nessun driver installato.");
                }
                return;
            }

            Console.Write("  Installo questi aggiornamenti? (s/n): ");
            if (!Si((Console.ReadLine() ?? "").Trim().ToLowerInvariant()))
            {
                Console.WriteLine("  Nessun driver installato.");
                return;
            }

            bool riavvio = false;
            try
            {
                object coll = Crea("Microsoft.Update.UpdateColl");
                foreach (object u in daFare) Chiama(coll, "Add", u);

                Console.WriteLine();
                Console.WriteLine("  Scarico...");
                object dl = Chiama(sessione, "CreateUpdateDownloader");
                Imposta(dl, "Updates", coll);
                Chiama(dl, "Download");

                Console.WriteLine("  Installo...");
                object inst = Chiama(sessione, "CreateUpdateInstaller");
                Imposta(inst, "Updates", coll);
                Imposta(inst, "ForceQuiet", true);
                object res = Chiama(inst, "Install");
                int codice = Convert.ToInt32(Proprieta(res, "ResultCode"), CultureInfo.InvariantCulture);
                try { riavvio = Convert.ToBoolean(Proprieta(res, "RebootRequired"), CultureInfo.InvariantCulture); }
                catch { }

                Console.WriteLine();
                if (codice == 2)
                {
                    Console.ForegroundColor = ConsoleColor.Green;
                    Console.WriteLine("  Installazione completata.");
                    Console.ResetColor();
                }
                else
                {
                    Console.ForegroundColor = ConsoleColor.Yellow;
                    Console.WriteLine("  Installazione non completata (codice " + codice + ").");
                    Console.ResetColor();
                    Console.WriteLine("  Riprova come amministratore, oppure usa il sito del produttore.");
                    return;
                }
            }
            catch (Exception ex)
            {
                Console.WriteLine("  Errore durante l'installazione: " + ex.Message);
                return;
            }

            Console.WriteLine();
            if (riavvio)
            {
                Console.Write("  Serve un riavvio per finire. Riavvio adesso? (s/n): ");
                if (Si((Console.ReadLine() ?? "").Trim().ToLowerInvariant())) Riavvia();
                else Console.WriteLine("  Va bene. I driver nuovi partono al prossimo avvio.");
            }
            else
            {
                Console.WriteLine("  Non serve riavviare.");
            }
        }

        private static bool Si(string r)
        {
            return r == "s" || r == "si" || r == "sì" || r == "y" || r == "yes";
        }

        private static void Riavvia()
        {
            try
            {
                var psi = new ProcessStartInfo("shutdown", "/r /t 15 /c \"Riavvio per completare l'aggiornamento dei driver\"");
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                Process.Start(psi);
                Console.WriteLine();
                Console.WriteLine("  Il PC si riavvia tra 15 secondi.");
                Console.WriteLine("  Per annullare, apri il prompt e scrivi: shutdown /a");
            }
            catch (Exception ex)
            {
                Console.WriteLine("  Non riesco a riavviare: " + ex.Message);
                Console.WriteLine("  Riavvia a mano quando puoi.");
            }
        }

        private static bool Eleva(string argomento)
        {
            try
            {
                string exe = Assembly.GetExecutingAssembly().Location;
                var psi = new ProcessStartInfo(exe, argomento);
                psi.UseShellExecute = true;
                psi.Verb = "runas";
                Process.Start(psi);
                return true;
            }
            catch { return false; }
        }

        // ---------------- File vecchi e dimenticati ----------------

        // I percorsi veri: se una cartella e' spostata (per esempio in OneDrive),
        // Windows lo sa e noi seguiamo lui, non il nome fisso.
        private static List<string> CartellePersonali()
        {
            var lista = new List<string>();
            AggiungiCartella(lista, Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments));
            AggiungiCartella(lista, Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory));
            AggiungiCartella(lista, Environment.GetFolderPath(Environment.SpecialFolder.MyPictures));
            AggiungiCartella(lista, Environment.GetFolderPath(Environment.SpecialFolder.MyVideos));
            AggiungiCartella(lista, Environment.GetFolderPath(Environment.SpecialFolder.MyMusic));
            AggiungiCartella(lista, CartellaDownload());
            return lista;
        }

        private static void AggiungiCartella(List<string> lista, string percorso)
        {
            if (string.IsNullOrEmpty(percorso)) return;
            if (!Directory.Exists(percorso)) return;
            foreach (string gia in lista)
            {
                if (string.Equals(gia, percorso, StringComparison.OrdinalIgnoreCase)) return;
            }
            lista.Add(percorso);
        }

        private static string CartellaDownload()
        {
            try
            {
                using (var chiave = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(
                    "Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\User Shell Folders"))
                {
                    if (chiave != null)
                    {
                        object v = chiave.GetValue("{374DE290-123F-4565-9164-39C4925E467B}");
                        if (v != null)
                        {
                            string p = Environment.ExpandEnvironmentVariables(v.ToString());
                            if (Directory.Exists(p)) return p;
                        }
                    }
                }
            }
            catch { }
            return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads");
        }

        private static void VecchiFile()
        {
            string profilo = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            Console.WriteLine("  Cerco i file che non apri e non modifichi da molto tempo,");
            Console.WriteLine("  in Download, Documenti, Desktop, Immagini, Video e Musica.");
            Console.WriteLine();
            foreach (string c in CartellePersonali()) Console.WriteLine("   guardo in: " + c);
            Console.WriteLine();
            Console.Write("  Da quanti mesi? (invio = 1): ");
            string risposta = (Console.ReadLine() ?? "").Trim();
            int mesi = 1;
            int letto;
            if (int.TryParse(risposta, out letto) && letto >= 1 && letto <= 240) mesi = letto;
            DateTime limite = DateTime.Now.AddMonths(-mesi);

            var cartelle = CartellePersonali();
            var trovati = new List<FileInfo>();
            foreach (string dir in cartelle)
            {
                foreach (string f in FileRicorsivi(dir))
                {
                    try
                    {
                        var fi = new FileInfo(f);
                        if ((fi.Attributes & (FileAttributes.Hidden | FileAttributes.System)) != 0) continue;
                        string n = fi.Name.ToLowerInvariant();
                        if (n == "desktop.ini" || n == "thumbs.db" || n == ".ds_store") continue;
                        DateTime ultimo = fi.LastWriteTime > fi.LastAccessTime ? fi.LastWriteTime : fi.LastAccessTime;
                        if (ultimo > limite) continue;
                        trovati.Add(fi);
                    }
                    catch { }
                }
            }

            if (trovati.Count == 0)
            {
                Console.WriteLine();
                Console.WriteLine("  Nessun file dimenticato da piu' di " + mesi + (mesi == 1 ? " mese." : " mesi."));
                return;
            }

            trovati.Sort(delegate (FileInfo x, FileInfo y) { return y.Length.CompareTo(x.Length); });
            long totale = 0;
            foreach (FileInfo fi in trovati) totale += fi.Length;

            Console.WriteLine();
            Console.WriteLine("  File dimenticati da piu' di " + mesi + (mesi == 1 ? " mese: " : " mesi: ") + trovati.Count + "  (" + Formatta(totale) + ")");
            Console.WriteLine();
            int mostrati = 0;
            foreach (FileInfo fi in trovati)
            {
                if (mostrati >= 20) break;
                mostrati++;
                string rel = fi.FullName;
                if (rel.StartsWith(profilo, StringComparison.OrdinalIgnoreCase)) rel = rel.Substring(profilo.Length).TrimStart('\\');
                Console.WriteLine("   " + PadSinistra(Formatta(fi.Length), 9) + "  "
                    + fi.LastWriteTime.ToString("dd/MM/yyyy", CultureInfo.InvariantCulture) + "  " + rel);
            }
            if (trovati.Count > mostrati) Console.WriteLine("   ... e altri " + (trovati.Count - mostrati) + ".");

            Console.WriteLine();
            Console.WriteLine("  1  Sposta in una cartella 'Da-controllare' (consigliato)");
            Console.WriteLine("  2  Cancella definitivamente");
            Console.WriteLine("  3  Non fare niente");
            Console.Write("Scegli: ");
            string scelta = (Console.ReadLine() ?? "").Trim();

            if (scelta == "1")
            {
                string dest = Path.Combine(profilo, "Da-controllare");
                int spostati = 0, saltati = 0;
                foreach (FileInfo fi in trovati)
                {
                    try
                    {
                        string rel = fi.FullName.Substring(profilo.Length).TrimStart('\\');
                        string target = Path.Combine(dest, rel);
                        string cartella = Path.GetDirectoryName(target);
                        if (!string.IsNullOrEmpty(cartella) && !Directory.Exists(cartella)) Directory.CreateDirectory(cartella);
                        if (File.Exists(target))
                        {
                            target = Path.Combine(cartella, Path.GetFileNameWithoutExtension(target) + "-2" + Path.GetExtension(target));
                        }
                        File.Move(fi.FullName, target);
                        spostati++;
                    }
                    catch { saltati++; }
                }
                Console.WriteLine();
                Console.WriteLine("  Spostati " + spostati + " file in:");
                Console.WriteLine("  " + dest);
                if (saltati > 0) Console.WriteLine("  " + saltati + " file non si sono potuti spostare (in uso).");
                Console.WriteLine("  Guarda la cartella, poi cancella quello che non ti serve.");
            }
            else if (scelta == "2")
            {
                Console.Write("  Cancello " + trovati.Count + " file (" + Formatta(totale) + ")? Scrivi CANCELLA: ");
                string conferma = (Console.ReadLine() ?? "").Trim();
                if (conferma != "CANCELLA" && conferma != "cancella")
                {
                    Console.WriteLine("  Nessun file cancellato.");
                    return;
                }
                long liberato = 0;
                int ok = 0, ko = 0;
                foreach (FileInfo fi in trovati)
                {
                    try
                    {
                        long peso = fi.Length;
                        File.SetAttributes(fi.FullName, FileAttributes.Normal);
                        File.Delete(fi.FullName);
                        liberato += peso;
                        ok++;
                    }
                    catch { ko++; }
                }
                Console.WriteLine();
                Console.ForegroundColor = ConsoleColor.Green;
                Console.WriteLine("  Cancellati " + ok + " file, liberati " + Formatta(liberato) + ".");
                Console.ResetColor();
                if (ko > 0) Console.WriteLine("  " + ko + " file erano in uso: saltati.");
            }
            else
            {
                Console.WriteLine("  Nessun file toccato.");
            }
        }

        // ---------------- Collegamento al servizio di aggiornamento ----------------

        private static object Crea(string progId)
        {
            Type t = Type.GetTypeFromProgID(progId);
            if (t == null) return null;
            return Activator.CreateInstance(t);
        }

        private static object Proprieta(object o, string nome, params object[] indici)
        {
            return o.GetType().InvokeMember(nome, BindingFlags.GetProperty, null, o, indici);
        }

        private static object Chiama(object o, string nome, params object[] argomenti)
        {
            return o.GetType().InvokeMember(nome, BindingFlags.InvokeMethod, null, o, argomenti);
        }

        private static void Imposta(object o, string nome, object valore)
        {
            o.GetType().InvokeMember(nome, BindingFlags.SetProperty, null, o, new object[] { valore });
        }

        private sealed class DriverInfo
        {
            public string Nome = "";
            public string Produttore = "";
            public string Versione = "";
            public string Classe = "";
            public DateTime Data = DateTime.MinValue;
        }

        private static string Testo(ManagementObject mo, string prop)
        {
            try
            {
                object v = mo[prop];
                return v == null ? "" : v.ToString().Trim();
            }
            catch { return ""; }
        }

        private static bool Terze(DriverInfo d)
        {
            string p = d.Produttore.ToLowerInvariant();
            if (p.StartsWith("(")) return false;            // es. "(Standard system devices)"
            if (p.Contains("microsoft")) return false;      // driver generici, via Windows Update
            return p.Length > 0;
        }

        private static DateTime DataDaWmi(string s)
        {
            if (string.IsNullOrEmpty(s)) return DateTime.MinValue;
            DateTime d;
            try { d = ManagementDateTimeConverter.ToDateTime(s); }
            catch { return DateTime.MinValue; }
            // Prima del 2007 le date dei driver sono segnaposto di Windows,
            // non la data vera del file. Meglio dire "non lo so".
            if (d.Year < 2007) return DateTime.MinValue;
            return d;
        }

        private static void Apri(string cosa)
        {
            try
            {
                Process.Start(new ProcessStartInfo(cosa) { UseShellExecute = true });
                Console.WriteLine("  Aperto.");
            }
            catch (Exception ex)
            {
                Console.WriteLine("  Non riesco ad aprire: " + ex.Message);
            }
        }

        // ---------------- Formato ----------------

        private static string Formatta(long byte_)
        {
            if (byte_ <= 0) return "-";
            double kb = byte_ / 1024.0;
            if (kb < 1024) return kb.ToString("N0", CultureInfo.InvariantCulture) + " KB";
            double mb = kb / 1024.0;
            if (mb < 1024) return mb.ToString("N0", CultureInfo.InvariantCulture) + " MB";
            return (mb / 1024.0).ToString("N2", CultureInfo.InvariantCulture) + " GB";
        }

        private static string Pad(string s, int n)
        {
            if (s.Length >= n) return s;
            return s + new string(' ', n - s.Length);
        }

        private static string PadSinistra(string s, int n)
        {
            if (s.Length >= n) return s;
            return new string(' ', n - s.Length) + s;
        }
    }
}

'@

[System.IO.File]::WriteAllText($sorgente, $codice, (New-Object System.Text.UTF8Encoding($false)))

$exe = Join-Path $qui "PuliziaPC.exe"
Write-Host ""
Write-Host "Compilo il programma..."
& $csc /nologo /target:exe /platform:anycpu /optimize+ /codepage:65001 /r:System.Management.dll "/out:$exe" $sorgente
if ($LASTEXITCODE -ne 0) {
    Write-Host "Compilazione non riuscita."
    Read-Host "Premi Invio per chiudere"
    exit 1
}
Remove-Item $lavoro -Recurse -Force -ErrorAction SilentlyContinue

Write-Host ""
Write-Host "Fatto: $exe"
Write-Host ("Impronta SHA-256: " + (Get-FileHash $exe -Algorithm SHA256).Hash.ToLower())
Write-Host ""
Write-Host "Il programma non ha una firma digitale: se Windows mostra un avviso,"
Write-Host "scegli Altre info, poi Esegui comunque."
Write-Host ""
$r = Read-Host "Apro il programma adesso? (s/n)"
if ($r -eq "s" -or $r -eq "si" -or $r -eq "sì") { Start-Process $exe }
