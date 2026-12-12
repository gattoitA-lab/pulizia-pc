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
using System.Runtime.InteropServices;
using System.Text;

namespace PuliziaPC
{
    internal static class Program
    {
        private const string Versione = "1.0";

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
                if (primo == "--driver" || primo == "/driver") { ControllaDriver(); return; }
                if (primo == "--aiuto" || primo == "/?" || primo == "--help") { Aiuto(); return; }
            }

            Intestazione();
            while (true)
            {
                Console.WriteLine();
                Console.WriteLine("  1  Analizza il disco (non cancella niente)");
                Console.WriteLine("  2  Pulisci il disco");
                Console.WriteLine("  3  Controlla i driver");
                Console.WriteLine("  4  Esci");
                Console.WriteLine();
                Console.Write("Scegli: ");
                string s = (Console.ReadLine() ?? "").Trim();
                Console.WriteLine();

                if (s == "1") { Analizza(); }
                else if (s == "2") { Pulisci(); }
                else if (s == "3") { ControllaDriver(); }
                else if (s == "4" || s == "") { return; }
                else { Console.WriteLine("Scrivi 1, 2, 3 o 4."); }
            }
        }

        private static void Aiuto()
        {
            Console.WriteLine("Pulizia PC " + Versione);
            Console.WriteLine("  (nessun argomento)  menu interattivo");
            Console.WriteLine("  --driver            elenca i driver vecchi e apre Windows Update");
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
            Console.WriteLine("  Un driver si aggiorna solo dal canale giusto: Windows");
            Console.WriteLine("  Update, oppure il sito del produttore del PC.");
            Console.WriteLine();
            Console.WriteLine("  1  Apri Windows Update");
            Console.WriteLine("  2  Apri il catalogo driver Microsoft");
            Console.WriteLine("  3  Niente, torna al menu");
            Console.Write("Scegli: ");
            string s = (Console.ReadLine() ?? "").Trim();
            if (s == "1") Apri("ms-settings:windowsupdate");
            else if (s == "2") Apri("https://www.catalog.update.microsoft.com/");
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
