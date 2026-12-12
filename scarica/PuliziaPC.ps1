# ============================================================
#  PULIZIA PC  -  NON SI APRE CON UN DOPPIO CLIC
#
#  Se hai fatto doppio clic e vedi questo testo nel Blocco
#  note, e' normale: Windows non esegue i file .ps1 cosi'.
#
#  Questo file serve UNA VOLTA SOLA: crea il programma.
#  Dopo, il programma si apre con un doppio clic, come ogni
#  altra applicazione, e non serve piu' il prompt.
#
#  COME SI USA (30 secondi, una volta sola):
#   1. Tieni questo file in una cartella (va bene il Desktop).
#   2. Apri il Prompt dei comandi in quella cartella: scrivi
#      cmd nella barra del percorso, poi premi Invio.
#   3. Copia questa riga, incollala nel Prompt, premi Invio:
#
#      powershell -ExecutionPolicy Bypass -File PuliziaPC.ps1
#
#   4. Dopo pochi secondi hai PuliziaPC.exe nella stessa
#      cartella. Da quel momento: doppio clic su PuliziaPC.exe
#      e si apre la finestra del programma.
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
// Pulizia PC 2.0 - applicazione con finestra per Windows 10/11.
// Fa tre cose:
//   1. cancella i file che Windows rigenera da solo (temporanei, cache, cestino);
//   2. elenca i file non usati da piu' di N mesi e li sposta o li cancella su richiesta;
//   3. cerca e installa gli aggiornamenti firmati dei driver, poi chiede se riavviare.
// Non scrive nel registro, non usa la rete se non per il servizio di aggiornamento,
// e non tocca le cartelle di sistema (System32, WinSxS, DriverStore, Program Files).
//
// Compilazione: build.ps1 (usa csc.exe di .NET Framework 4, gia' presente in Windows).

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Management;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace PuliziaPC
{
    internal static class Program
    {
        internal const string Versione = "2.0";

        // Se il percorso contiene una di queste stringhe, il file NON viene mai toccato.
        private static readonly string[] Blocchi = new string[]
        {
            "\\system32", "\\syswow64", "\\winsxs", "\\windows\\inf", "\\driverstore",
            "\\windows\\system", "\\windows\\servicing", "\\program files",
            "\\windows\\boot", "\\recovery", "\\perflogs", "\\system volume information",
            "\\onedrive", "\\dropbox", "\\google drive",
            "\\appdata\\roaming\\microsoft\\protect", "\\appdata\\roaming\\microsoft\\crypto",
            "\\appdata\\roaming\\microsoft\\systemcertificates"
        };

        [STAThread]
        private static void Main()
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new Finestra());
        }

        // ---------------- Categorie di pulizia ----------------

        internal sealed class Categoria
        {
            public string Nome = "";
            public List<string> Percorsi = new List<string>();
            public bool Admin;
            public string Filtro = "";
            public bool Cestino;
            public long Byte;
            public int FileTrovati;
            public bool Bloccata;
        }

        [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
        private static extern int SHEmptyRecycleBin(IntPtr hwnd, string radice, uint flag);

        private const uint SHERB_NOCONFIRMATION = 0x1;
        private const uint SHERB_NOPROGRESSUI = 0x2;
        private const uint SHERB_NOSOUND = 0x4;

        private static List<Categoria> _cats;

        internal static List<Categoria> CostruisciCategorie()
        {
            var lista = new List<Categoria>();
            string temp = Path.GetTempPath();
            string local = Environment.GetEnvironmentVariable("LOCALAPPDATA") ?? "";
            string windir = Environment.GetEnvironmentVariable("WINDIR") ?? "C:\\Windows";

            var c1 = new Categoria { Nome = "File temporanei utente" };
            Aggiungi(c1.Percorsi, temp);
            if (local.Length > 0)
            {
                Aggiungi(c1.Percorsi, Path.Combine(local, "Temp"));
                Aggiungi(c1.Percorsi, Path.Combine(local, "CrashDumps"));
                Aggiungi(c1.Percorsi, Path.Combine(local, "D3DSCache"));
                Aggiungi(c1.Percorsi, Path.Combine(local, "Microsoft\\DirectX Shader Cache"));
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
                    foreach (string prof in ElencoCartelle(b))
                    {
                        foreach (string n in nomi)
                        {
                            string p = Path.Combine(prof, n);
                            if (Directory.Exists(p)) Aggiungi(c2.Percorsi, p);
                        }
                    }
                }
                string ff = Path.Combine(local, "Mozilla\\Firefox\\Profiles");
                if (Directory.Exists(ff))
                {
                    foreach (string prof in ElencoCartelle(ff))
                    {
                        string p = Path.Combine(prof, "cache2");
                        if (Directory.Exists(p)) Aggiungi(c2.Percorsi, p);
                    }
                }
            }
            lista.Add(c2);

            var c3 = new Categoria { Nome = "Temporanei di Windows", Admin = true };
            Aggiungi(c3.Percorsi, Path.Combine(windir, "Temp"));
            if (local.Length > 0) Aggiungi(c3.Percorsi, Path.Combine(local, "Microsoft\\Windows\\INetCache"));
            lista.Add(c3);

            var c4 = new Categoria { Nome = "Anteprime e icone", Filtro = "cache" };
            if (local.Length > 0) Aggiungi(c4.Percorsi, Path.Combine(local, "Microsoft\\Windows\\Explorer"));
            lista.Add(c4);

            var c5 = new Categoria { Nome = "Aggiornamenti gia' installati", Admin = true };
            Aggiungi(c5.Percorsi, Path.Combine(windir, "SoftwareDistribution\\Download"));
            lista.Add(c5);

            var c6 = new Categoria { Nome = "Cestino", Cestino = true };
            lista.Add(c6);

            // Segnalazioni errori di Windows (WER): solo i rapporti, non le impostazioni.
            string programdata = Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData);
            var c7 = new Categoria { Nome = "Segnalazioni errori Windows", Admin = true };
            if (!string.IsNullOrEmpty(programdata))
            {
                Aggiungi(c7.Percorsi, Path.Combine(programdata, "Microsoft\\Windows\\WER\\ReportQueue"));
                Aggiungi(c7.Percorsi, Path.Combine(programdata, "Microsoft\\Windows\\WER\\ReportArchive"));
                Aggiungi(c7.Percorsi, Path.Combine(programdata, "Microsoft\\Windows\\WER\\Temp"));
            }
            if (local.Length > 0)
            {
                Aggiungi(c7.Percorsi, Path.Combine(local, "Microsoft\\Windows\\WER\\ReportQueue"));
                Aggiungi(c7.Percorsi, Path.Combine(local, "Microsoft\\Windows\\WER\\ReportArchive"));
            }
            lista.Add(c7);

            // File di ottimizzazione recapito (Delivery Optimization).
            var c8 = new Categoria { Nome = "Ottimizzazione recapito", Admin = true };
            Aggiungi(c8.Percorsi, Path.Combine(windir,
                "ServiceProfiles\\NetworkService\\AppData\\Local\\Microsoft\\Windows\\DeliveryOptimization\\Cache"));
            lista.Add(c8);

            // Programmi scaricati (la vecchia cartella di Internet Explorer): solo file vecchi.
            var c9 = new Categoria { Nome = "Programmi scaricati (vecchi)", Admin = true };
            Aggiungi(c9.Percorsi, Path.Combine(windir, "Downloaded Program Files"));
            lista.Add(c9);

            _cats = lista;
            return lista;
        }

        private static void Aggiungi(List<string> lista, string percorso)
        {
            if (string.IsNullOrEmpty(percorso)) return;
            foreach (string gia in lista)
            {
                if (string.Equals(gia, percorso, StringComparison.OrdinalIgnoreCase)) return;
            }
            lista.Add(percorso);
        }

        private static string[] ElencoCartelle(string p)
        {
            try { return Directory.GetDirectories(p); }
            catch { return new string[0]; }
        }

        // ---------------- Controllo di sicurezza ----------------

        internal static bool Consentito(string percorso)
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

        internal static IEnumerable<string> FileRicorsivi(string radice)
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

        internal static void Misura(Categoria c)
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
                        c.Byte += new FileInfo(f).Length;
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
            return Path.GetFileName(file).ToLowerInvariant().StartsWith(c.Filtro, StringComparison.Ordinal);
        }

        internal static void PulisciCategoria(Categoria c, out long liberato, out int cancellati, out int inUso)
        {
            liberato = 0; cancellati = 0; inUso = 0;

            if (c.Cestino)
            {
                if (c.Byte <= 0) return;
                try
                {
                    int esito = SHEmptyRecycleBin(IntPtr.Zero, null, SHERB_NOCONFIRMATION | SHERB_NOPROGRESSUI | SHERB_NOSOUND);
                    if (esito == 0) liberato = c.Byte;
                }
                catch { }
                return;
            }

            foreach (string p in c.Percorsi)
            {
                if (!Directory.Exists(p)) continue;
                if (!Consentito(p)) continue;
                foreach (string f in FileRicorsivi(p))
                {
                    if (!Consentito(f)) continue;
                    if (!PassaFiltro(c, f)) continue;
                    long peso = 0;
                    try { peso = new FileInfo(f).Length; }
                    catch { }
                    try { File.SetAttributes(f, FileAttributes.Normal); }
                    catch { }
                    try
                    {
                        File.Delete(f);
                        liberato += peso;
                        cancellati++;
                    }
                    catch { inUso++; }
                }
                RimuoviCartelleVuote(p, 0);
            }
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
                    if (Directory.GetFileSystemEntries(s).Length == 0) Directory.Delete(s, false);
                }
                catch { }
            }
        }

        // ---------------- File vecchi ----------------

        internal static List<string> CartellePersonali()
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

        internal static List<FileInfo> CercaFileVecchi(int mesi)
        {
            DateTime limite = DateTime.Now.AddMonths(-mesi);
            var trovati = new List<FileInfo>();
            foreach (string dir in CartellePersonali())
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
            trovati.Sort(delegate (FileInfo x, FileInfo y) { return y.Length.CompareTo(x.Length); });
            return trovati;
        }

        // ---------------- Driver ----------------

        internal sealed class DriverInfo
        {
            public string Nome = "";
            public string Produttore = "";
            public string Versione = "";
            public DateTime Data = DateTime.MinValue;
        }

        internal static List<DriverInfo> DriverVecchi(out int totale, out int terze, out int senzaData)
        {
            totale = 0; terze = 0; senzaData = 0;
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
                                d.Data = DataDaWmi(Testo(mo, "DriverDate"));
                                if (d.Nome.Length == 0) continue;
                                tutti.Add(d);
                            }
                            catch { }
                        }
                    }
                }
            }
            catch { return new List<DriverInfo>(); }

            totale = tutti.Count;
            var visti = new HashSet<string>();
            var unici = new List<DriverInfo>();
            foreach (DriverInfo d in tutti)
            {
                string k = d.Nome + "|" + d.Versione + "|" + d.Data.Ticks;
                if (visti.Contains(k)) continue;
                visti.Add(k);
                unici.Add(d);
            }

            DateTime limite = DateTime.Now.AddYears(-2);
            var vecchi = new List<DriverInfo>();
            foreach (DriverInfo d in unici)
            {
                string p = d.Produttore.ToLowerInvariant();
                if (p.Length == 0 || p.StartsWith("(") || p.Contains("microsoft")) continue;
                terze++;
                if (d.Data == DateTime.MinValue) { senzaData++; continue; }
                if (d.Data < limite) vecchi.Add(d);
            }
            vecchi.Sort(delegate (DriverInfo a, DriverInfo b) { return a.Data.CompareTo(b.Data); });
            return vecchi;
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

        private static DateTime DataDaWmi(string s)
        {
            if (string.IsNullOrEmpty(s)) return DateTime.MinValue;
            DateTime d;
            try { d = ManagementDateTimeConverter.ToDateTime(s); }
            catch { return DateTime.MinValue; }
            if (d.Year < 2007) return DateTime.MinValue;
            return d;
        }

        // ---------------- Servizio di aggiornamento ----------------

        internal static object Crea(string progId)
        {
            Type t = Type.GetTypeFromProgID(progId);
            if (t == null) return null;
            return Activator.CreateInstance(t);
        }

        internal static object Proprieta(object o, string nome, params object[] indici)
        {
            return o.GetType().InvokeMember(nome, BindingFlags.GetProperty, null, o, indici);
        }

        internal static object Chiama(object o, string nome, params object[] argomenti)
        {
            return o.GetType().InvokeMember(nome, BindingFlags.InvokeMethod, null, o, argomenti);
        }

        internal static void Imposta(object o, string nome, object valore)
        {
            o.GetType().InvokeMember(nome, BindingFlags.SetProperty, null, o, new object[] { valore });
        }

        internal static List<object> CercaAggiornamentiDriver(out object sessione)
        {
            sessione = null;
            var lista = new List<object>();
            try
            {
                sessione = Crea("Microsoft.Update.Session");
                if (sessione == null) return lista;
                object cercatore = Chiama(sessione, "CreateUpdateSearcher");
                object risultato = Chiama(cercatore, "Search", "IsInstalled=0 and Type='Driver'");
                object elenco = Proprieta(risultato, "Updates");
                int n = Convert.ToInt32(Proprieta(elenco, "Count"), CultureInfo.InvariantCulture);
                for (int i = 0; i < n; i++) lista.Add(Proprieta(elenco, "Item", i));
            }
            catch { }
            return lista;
        }

        internal static int InstallaAggiornamenti(object sessione, List<object> aggiornamenti, out bool riavvio)
        {
            riavvio = false;
            object coll = Crea("Microsoft.Update.UpdateColl");
            foreach (object u in aggiornamenti) Chiama(coll, "Add", u);

            object dl = Chiama(sessione, "CreateUpdateDownloader");
            Imposta(dl, "Updates", coll);
            Chiama(dl, "Download");

            object inst = Chiama(sessione, "CreateUpdateInstaller");
            Imposta(inst, "Updates", coll);
            Imposta(inst, "ForceQuiet", true);
            object res = Chiama(inst, "Install");
            int codice = Convert.ToInt32(Proprieta(res, "ResultCode"), CultureInfo.InvariantCulture);
            try { riavvio = Convert.ToBoolean(Proprieta(res, "RebootRequired"), CultureInfo.InvariantCulture); }
            catch { }
            return codice;
        }

        // ---------------- Punti di ripristino e copie shadow -------------

        // Elenco delle copie shadow, dalla piu' recente alla piu' vecchia.
        internal static List<KeyValuePair<DateTime, ManagementObject>> CopieShadow(out bool letto)
        {
            letto = false;
            var elenco = new List<KeyValuePair<DateTime, ManagementObject>>();
            try
            {
                using (var cerca = new ManagementObjectSearcher("SELECT * FROM Win32_ShadowCopy"))
                {
                    using (ManagementObjectCollection res = cerca.Get())
                    {
                        foreach (ManagementObject mo in res)
                        {
                            DateTime quando = DateTime.MinValue;
                            try { quando = ManagementDateTimeConverter.ToDateTime(Convert.ToString(mo["InstallDate"], CultureInfo.InvariantCulture)); }
                            catch { }
                            elenco.Add(new KeyValuePair<DateTime, ManagementObject>(quando, mo));
                        }
                    }
                }
                letto = true;
            }
            catch { letto = false; }

            elenco.Sort(delegate (KeyValuePair<DateTime, ManagementObject> a, KeyValuePair<DateTime, ManagementObject> b)
            {
                return b.Key.CompareTo(a.Key);
            });
            return elenco;
        }

        // Cancella tutte le copie tranne la piu' recente (la prima dell'elenco).
        internal static void EliminaCopieVecchie(List<KeyValuePair<DateTime, ManagementObject>> elenco, out int fatte, out int errori)
        {
            fatte = 0;
            errori = 0;
            for (int i = 1; i < elenco.Count; i++)
            {
                try
                {
                    elenco[i].Value.Delete();
                    fatte++;
                }
                catch { errori++; }
            }
        }

        // ---------------- Utilita' ----------------

        internal static bool Admin()
        {
            try
            {
                var id = System.Security.Principal.WindowsIdentity.GetCurrent();
                var p = new System.Security.Principal.WindowsPrincipal(id);
                return p.IsInRole(System.Security.Principal.WindowsBuiltInRole.Administrator);
            }
            catch { return false; }
        }

        internal static bool Eleva()
        {
            try
            {
                string exe = Assembly.GetExecutingAssembly().Location;
                var psi = new ProcessStartInfo(exe);
                psi.UseShellExecute = true;
                psi.Verb = "runas";
                Process.Start(psi);
                return true;
            }
            catch { return false; }
        }

        internal static void Riavvia()
        {
            try
            {
                var psi = new ProcessStartInfo("shutdown", "/r /t 15 /c \"Riavvio per completare l'aggiornamento dei driver\"");
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                Process.Start(psi);
            }
            catch { }
        }

        internal static string Formatta(long byte_)
        {
            if (byte_ <= 0) return "-";
            double kb = byte_ / 1024.0;
            if (kb < 1024) return kb.ToString("N0", CultureInfo.InvariantCulture) + " KB";
            double mb = kb / 1024.0;
            if (mb < 1024) return mb.ToString("N0", CultureInfo.InvariantCulture) + " MB";
            return (mb / 1024.0).ToString("N2", CultureInfo.InvariantCulture) + " GB";
        }
    }

    // ==================== Finestra ====================

    internal sealed class Finestra : Form
    {
        private readonly TextBox _log;
        private readonly Label _stato;
        private readonly List<Button> _bottoni = new List<Button>();

        internal Finestra()
        {
            Text = "Pulizia PC " + Program.Versione;
            ClientSize = new Size(764, 648);
            MinimumSize = new Size(660, 600);
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = Color.FromArgb(248, 250, 253);
            Font = new Font("Segoe UI", 9f);
            try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }

            var titolo = new Label();
            titolo.Text = "Pulizia PC";
            titolo.Font = new Font("Segoe UI", 19f, FontStyle.Bold);
            titolo.ForeColor = Color.FromArgb(15, 32, 56);
            titolo.Bounds = new Rectangle(18, 12, 400, 40);
            Controls.Add(titolo);

            var sotto = new Label();
            sotto.Text = "Cancella solo i file che Windows rigenera. I file di sistema e i tuoi documenti restano intatti.";
            sotto.ForeColor = Color.FromArgb(90, 108, 132);
            sotto.Bounds = new Rectangle(21, 52, 700, 20);
            Controls.Add(sotto);

            AggiungiBottone("Analizza", 20, 88, 44, "Misura quanto spazio puoi liberare. Non cancella niente.", Analizza);
            AggiungiBottone("Pulisci", 196, 88, 44, "Cancella i file temporanei, dopo la tua conferma.", Pulisci);
            AggiungiBottone("File vecchi", 372, 88, 44, "Trova i file che non usi da piu' di un mese.", FileVecchi);
            AggiungiBottone("Driver", 548, 88, 44, "Cerca e installa gli aggiornamenti dei driver.", Driver);

            AggiungiBottone("Punti di ripristino", 20, 138, 36, "Cancella i punti di ripristino vecchi e tiene il piu' recente.", PuntiRipristino);
            AggiungiBottone("Programmi", 196, 138, 36, "Apre l'elenco dei programmi installati: da li' puoi disinstallare.", Programmi);
            AggiungiBottone("Pulizia disco", 372, 138, 36, "Apre la Pulizia disco di Windows per le voci che gestisce solo lei.", PuliziaDisco);

            _log = new TextBox();
            _log.Multiline = true;
            _log.ReadOnly = true;
            _log.ScrollBars = ScrollBars.Vertical;
            _log.BackColor = Color.White;
            _log.ForeColor = Color.FromArgb(24, 34, 48);
            _log.Font = new Font("Consolas", 9.5f);
            _log.Bounds = new Rectangle(20, 186, 724, 386);
            _log.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right | AnchorStyles.Bottom;
            Controls.Add(_log);

            _stato = new Label();
            _stato.Text = "Pronto.";
            _stato.ForeColor = Color.FromArgb(90, 108, 132);
            _stato.Bounds = new Rectangle(22, 584, 560, 20);
            _stato.Anchor = AnchorStyles.Left | AnchorStyles.Bottom;
            Controls.Add(_stato);

            var esci = new Button();
            esci.Text = "Chiudi";
            esci.Bounds = new Rectangle(634, 580, 110, 30);
            esci.Anchor = AnchorStyles.Right | AnchorStyles.Bottom;
            esci.FlatStyle = FlatStyle.System;
            esci.Click += delegate { Close(); };
            Controls.Add(esci);

            Log("Pulizia PC " + Program.Versione + " - finestra pronta.");
            if (!Program.Admin())
            {
                Log("Nota: non sei amministratore. Alcune cartelle verranno saltate.");
                Log("Per pulire tutto, chiudi e riapri il programma con 'Esegui come amministratore'.");
            }
            Log("");
        }

        private void AggiungiBottone(string testo, int x, int y, int altezza, string aiuto, Action azione)
        {
            var b = new Button();
            b.Text = testo;
            b.Bounds = new Rectangle(x, y, 160, altezza);
            b.Font = new Font("Segoe UI", altezza >= 42 ? 11f : 9.5f, FontStyle.Bold);
            b.FlatStyle = FlatStyle.System;
            var tip = new ToolTip();
            tip.SetToolTip(b, aiuto);
            b.Click += delegate { azione(); };
            Controls.Add(b);
            _bottoni.Add(b);
        }

        // ---- aiuti per il testo e le conferme ----

        private void Log(string riga)
        {
            if (InvokeRequired)
            {
                Invoke((Action<string>)delegate(string s) { Log(s); }, riga);
                return;
            }
            _log.AppendText(riga + Environment.NewLine);
        }

        private void Stato(string testo)
        {
            if (InvokeRequired)
            {
                Invoke((Action<string>)delegate(string s) { Stato(s); }, testo);
                return;
            }
            _stato.Text = testo;
        }

        private bool Chiedi(string testo, string titolo)
        {
            if (InvokeRequired) return (bool)Invoke((Func<bool>)delegate { return Chiedi(testo, titolo); });
            return MessageBox.Show(this, testo, titolo, MessageBoxButtons.YesNo, MessageBoxIcon.Question,
                MessageBoxDefaultButton.Button2) == DialogResult.Yes;
        }

        private DialogResult Scegli(string testo, string titolo)
        {
            if (InvokeRequired) return (DialogResult)Invoke((Func<DialogResult>)delegate { return Scegli(testo, titolo); });
            return MessageBox.Show(this, testo, titolo, MessageBoxButtons.YesNoCancel, MessageBoxIcon.Question,
                MessageBoxDefaultButton.Button3);
        }

        private void Avvisa(string testo, string titolo)
        {
            if (InvokeRequired) { Invoke((Action)delegate { Avvisa(testo, titolo); }); return; }
            MessageBox.Show(this, testo, titolo, MessageBoxButtons.OK, MessageBoxIcon.Information);
        }

        private void Errore(string testo)
        {
            if (InvokeRequired) { Invoke((Action)delegate { Errore(testo); }); return; }
            MessageBox.Show(this, testo, "Pulizia PC", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }

        private void Esegui(string nome, Action lavoro)
        {
            foreach (Button b in _bottoni) b.Enabled = false;
            Log("--- " + nome + " ---");
            Stato(nome + " in corso...");
            var t = new Thread(delegate()
            {
                try { lavoro(); }
                catch (Exception ex) { Log("Errore: " + ex.Message); }
                finally
                {
                    try
                    {
                        Invoke((Action)delegate
                        {
                            foreach (Button b in _bottoni) b.Enabled = true;
                            Stato("Pronto.");
                        });
                    }
                    catch { }
                }
            });
            t.IsBackground = true;
            t.Start();
        }

        // ---- Analizza ----

        private void Analizza()
        {
            Esegui("Analizza", delegate
            {
                var cats = Program.CostruisciCategorie();
                long totale = 0;
                int i = 0;
                foreach (Program.Categoria c in cats)
                {
                    i++;
                    Program.Misura(c);
                    string extra = c.Bloccata ? "(serve amministratore)" : Program.Formatta(c.Byte) + "  " + c.FileTrovati + " file";
                    Log("[" + i + "/" + cats.Count + "] " + c.Nome.PadRight(30, ' ') + " " + extra);
                    if (!c.Bloccata) totale += c.Byte;
                }
                Log("");
                Log("Totale liberabile: " + Program.Formatta(totale));
                Log("I file di sistema non sono stati considerati.");
                Stato("Analisi finita.");
            });
        }

        // ---- Pulisci ----

        private void Pulisci()
        {
            Esegui("Pulisci", delegate
            {
                var cats = Program.CostruisciCategorie();
                long totale = 0;
                int quanti = 0;
                foreach (Program.Categoria c in cats)
                {
                    Program.Misura(c);
                    if (c.Bloccata) continue;
                    Log("[ ] " + c.Nome.PadRight(30, ' ') + " " + Program.Formatta(c.Byte));
                    totale += c.Byte;
                    quanti += c.FileTrovati;
                }
                Log("");
                if (totale <= 0) { Log("Non c'e' niente da cancellare."); return; }

                if (!Chiedi("Posso cancellare " + Program.Formatta(totale) + " in " + quanti + " file?" +
                            Environment.NewLine + Environment.NewLine +
                            "Sono file che Windows ricrea da solo: temporanei, cache, cestino." +
                            Environment.NewLine + "Nessun documento, nessun file di sistema.", "Pulisci il disco"))
                {
                    Log("Nessun file cancellato.");
                    return;
                }

                long liberato = 0;
                int ok = 0, ko = 0;
                foreach (Program.Categoria c in cats)
                {
                    if (c.Bloccata) continue;
                    long l; int k1, k2;
                    Program.PulisciCategoria(c, out l, out k1, out k2);
                    liberato += l; ok += k1; ko += k2;
                    if (c.Byte > 0) Log("[x] " + c.Nome.PadRight(30, ' ') + " " + Program.Formatta(l) + "  " + k1 + " cancellati");
                }
                Log("");
                Log("Liberati " + Program.Formatta(liberato) + " in " + ok + " file.");
                if (ko > 0) Log(ko + " file erano in uso: saltati, non forzati.");
                Stato("Pulizia finita.");
                Avvisa("Fatto." + Environment.NewLine + Environment.NewLine +
                       "Spazio liberato: " + Program.Formatta(liberato) + Environment.NewLine +
                       "File cancellati: " + ok, "Pulizia finita");
            });
        }

        // ---- File vecchi ----

        private int ChiediMesi()
        {
            if (InvokeRequired) return (int)Invoke((Func<int>)ChiediMesi);
            using (var f = new Form())
            {
                f.Text = "File vecchi";
                f.FormBorderStyle = FormBorderStyle.FixedDialog;
                f.StartPosition = FormStartPosition.CenterParent;
                f.ClientSize = new Size(392, 150);
                f.MaximizeBox = false;
                f.MinimizeBox = false;
                f.Font = new Font("Segoe UI", 9f);

                var l = new Label();
                l.Text = "Considera dimenticati i file non aperti e non usati da piu' di:";
                l.Bounds = new Rectangle(16, 14, 360, 36);
                f.Controls.Add(l);

                var n = new NumericUpDown();
                n.Minimum = 1;
                n.Maximum = 240;
                n.Value = 1;
                n.Bounds = new Rectangle(16, 54, 80, 26);
                f.Controls.Add(n);

                var l2 = new Label();
                l2.Text = "mesi  (1 = un mese)";
                l2.Bounds = new Rectangle(106, 58, 180, 20);
                f.Controls.Add(l2);

                var ok = new Button();
                ok.Text = "Cerca";
                ok.DialogResult = DialogResult.OK;
                ok.Bounds = new Rectangle(210, 100, 78, 30);
                f.Controls.Add(ok);

                var no = new Button();
                no.Text = "Annulla";
                no.DialogResult = DialogResult.Cancel;
                no.Bounds = new Rectangle(296, 100, 78, 30);
                f.Controls.Add(no);

                f.AcceptButton = ok;
                f.CancelButton = no;
                if (f.ShowDialog(this) != DialogResult.OK) return 0;
                return (int)n.Value;
            }
        }

        private void FileVecchi()
        {
            int mesi = ChiediMesi();
            if (mesi <= 0) return;

            Esegui("File vecchi", delegate
            {
                List<FileInfo> trovati = Program.CercaFileVecchi(mesi);
                if (trovati.Count == 0)
                {
                    Log("Nessun file dimenticato da piu' di " + mesi + (mesi == 1 ? " mese." : " mesi."));
                    Avvisa("Nessun file dimenticato da piu' di " + mesi + (mesi == 1 ? " mese." : " mesi."),
                        "File vecchi");
                    return;
                }

                long totale = 0;
                foreach (FileInfo fi in trovati) totale += fi.Length;
                Log("File dimenticati da piu' di " + mesi + (mesi == 1 ? " mese" : " mesi") + ": " + trovati.Count +
                    "  (" + Program.Formatta(totale) + ")");
                int mostrati = 0;
                foreach (FileInfo fi in trovati)
                {
                    if (mostrati >= 25) break;
                    mostrati++;
                    Log("  " + Program.Formatta(fi.Length).PadLeft(9, ' ') + "  " +
                        fi.LastWriteTime.ToString("dd/MM/yyyy", CultureInfo.InvariantCulture) + "  " + fi.FullName);
                }
                if (trovati.Count > mostrati) Log("  ... e altri " + (trovati.Count - mostrati) + ".");

                DialogResult scelta = Scegli(
                    "Ho trovato " + trovati.Count + " file non usati da piu' di " + mesi +
                    (mesi == 1 ? " mese" : " mesi") + " (" + Program.Formatta(totale) + ")." +
                    Environment.NewLine + Environment.NewLine +
                    "Si' = sposta nella cartella Da-controllare (consigliato)" + Environment.NewLine +
                    "No = cancella definitivamente" + Environment.NewLine +
                    "Annulla = lascia tutto", "File vecchi");

                if (scelta == DialogResult.Cancel) { Log("Nessun file toccato."); return; }

                if (scelta == DialogResult.Yes)
                {
                    string profilo = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
                    string dest = Path.Combine(profilo, "Da-controllare");
                    int spostati = 0, saltati = 0;
                    foreach (FileInfo fi in trovati)
                    {
                        try
                        {
                            string rel = fi.FullName.StartsWith(profilo, StringComparison.OrdinalIgnoreCase)
                                ? fi.FullName.Substring(profilo.Length).TrimStart('\\')
                                : fi.Name;
                            string target = Path.Combine(dest, rel);
                            string cartella = Path.GetDirectoryName(target);
                            if (!string.IsNullOrEmpty(cartella) && !Directory.Exists(cartella)) Directory.CreateDirectory(cartella);
                            if (File.Exists(target))
                                target = Path.Combine(cartella, Path.GetFileNameWithoutExtension(target) + "-2" + Path.GetExtension(target));
                            File.Move(fi.FullName, target);
                            spostati++;
                        }
                        catch { saltati++; }
                    }
                    Log("");
                    Log("Spostati " + spostati + " file in " + dest);
                    if (saltati > 0) Log(saltati + " file non si sono potuti spostare (in uso).");
                    Avvisa("Ho spostato " + spostati + " file in:" + Environment.NewLine + dest +
                           Environment.NewLine + Environment.NewLine +
                           "Guarda la cartella, poi cancella quello che non ti serve.", "File vecchi");
                    return;
                }

                if (!Chiedi("Cancellare " + trovati.Count + " file (" + Program.Formatta(totale) + ")?" +
                            Environment.NewLine + Environment.NewLine +
                            "Questa operazione non si puo' annullare: i file non vanno nel cestino.", "Conferma"))
                {
                    Log("Nessun file cancellato.");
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
                Log("");
                Log("Cancellati " + ok + " file, liberati " + Program.Formatta(liberato) + ".");
                if (ko > 0) Log(ko + " file erano in uso: saltati.");
                Avvisa("Cancellati " + ok + " file." + Environment.NewLine +
                       "Spazio liberato: " + Program.Formatta(liberato), "File vecchi");
            });
        }

        // ---- Punti di ripristino e copie shadow ----

        private void PuntiRipristino()
        {
            Esegui("Punti di ripristino", delegate
            {
                bool letto;
                List<KeyValuePair<DateTime, ManagementObject>> copie = Program.CopieShadow(out letto);

                if (!letto)
                {
                    Log("Non riesco a leggere i punti di ripristino con questo permesso.");
                    if (!Program.Admin() &&
                        Chiedi("Per leggere e cancellare i punti di ripristino serve l'amministratore." + Environment.NewLine +
                               "Riapro il programma con i permessi?", "Punti di ripristino"))
                    {
                        if (Program.Eleva()) Invoke((Action)Close);
                        else Errore("Permesso negato.");
                    }
                    else
                    {
                        Avvisa("Windows non lascia leggere i punti di ripristino senza amministratore." + Environment.NewLine +
                               "Chiudi il programma e riaprilo con 'Esegui come amministratore'.", "Punti di ripristino");
                    }
                    return;
                }

                if (copie.Count == 0)
                {
                    Log("Non ci sono punti di ripristino o copie shadow.");
                    Avvisa("Non ci sono punti di ripristino o copie shadow da cancellare.", "Punti di ripristino");
                    return;
                }

                Log("Punti di ripristino e copie shadow trovati: " + copie.Count);
                int mostrati = 0;
                foreach (KeyValuePair<DateTime, ManagementObject> c in copie)
                {
                    if (mostrati >= 6) break;
                    mostrati++;
                    Log("  " + (c.Key == DateTime.MinValue
                        ? "data ignota"
                        : c.Key.ToString("dd/MM/yyyy HH:mm", CultureInfo.InvariantCulture)));
                }

                if (copie.Count <= 1)
                {
                    Log("C'e' una sola copia: la tengo.");
                    Avvisa("C'e' una sola copia: la tengo, non cancello niente.", "Punti di ripristino");
                    return;
                }

                if (!Program.Admin())
                {
                    if (Chiedi("Per cancellare i punti di ripristino serve l'amministratore." + Environment.NewLine +
                               "Riapro il programma con i permessi?", "Punti di ripristino"))
                    {
                        if (Program.Eleva()) Invoke((Action)Close);
                        else Errore("Permesso negato.");
                    }
                    return;
                }

                if (!Chiedi("Cancello " + (copie.Count - 1) + " copie e tengo la piu' recente?" + Environment.NewLine +
                            Environment.NewLine +
                            "Libera spazio sul disco. Dopo, Windows non potra' piu' riportare" + Environment.NewLine +
                            "il PC a un punto precedente. Un punto nuovo lo crea Windows da solo.", "Punti di ripristino"))
                {
                    Log("Nessuna copia cancellata.");
                    return;
                }

                int fatte, errori;
                Program.EliminaCopieVecchie(copie, out fatte, out errori);
                Log("");
                Log("Copie cancellate: " + fatte + " | non riuscite: " + errori + ".");
                Avvisa("Ho cancellato " + fatte + " copie." + Environment.NewLine +
                       "Ho tenuto la piu' recente." + Environment.NewLine + Environment.NewLine +
                       (errori > 0 ? errori + " copie non si sono potute cancellare." : "Nessun errore."),
                       "Punti di ripristino");
            });
        }

        // ---- Programmi installati e Pulizia disco di Windows ----

        private void Programmi()
        {
            try
            {
                var psi = new ProcessStartInfo("appwiz.cpl");
                psi.UseShellExecute = true;
                Process.Start(psi);
                Log("Ho aperto l'elenco dei programmi installati.");
                Log("Scegli un programma che non usi, poi premi Disinstalla.");
            }
            catch (Exception ex)
            {
                Errore("Non riesco ad aprire l'elenco dei programmi: " + ex.Message);
            }
        }

        private void PuliziaDisco()
        {
            try
            {
                string windows = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
                string unita = Path.GetPathRoot(windows);
                var psi = new ProcessStartInfo("cleanmgr.exe", "/d " + unita.TrimEnd('\\'));
                psi.UseShellExecute = true;
                Process.Start(psi);
                Log("Ho aperto la Pulizia disco di Windows.");
                Log("Metti la spunta sulle voci e premi OK.");
                Log("Le voci che solo Windows sa gestire: Pacchetti driver di dispositivo,");
                Log("Antivirus Microsoft Defender, File di risorse di lingua.");
            }
            catch (Exception ex)
            {
                Errore("Non riesco ad aprire Pulizia disco: " + ex.Message);
            }
        }

        // ---- Driver ----

        private void Driver()
        {
            Esegui("Driver", delegate
            {
                int totale, terze, senzaData;
                List<Program.DriverInfo> vecchi = Program.DriverVecchi(out totale, out terze, out senzaData);
                Log("Dispositivi con driver firmato: " + totale + " | driver del produttore: " + terze);
                if (vecchi.Count == 0)
                {
                    Log("Nessun driver del produttore piu' vecchio di due anni.");
                }
                else
                {
                    Log("Driver del produttore piu' vecchi di due anni: " + vecchi.Count);
                    int mostrati = 0;
                    foreach (Program.DriverInfo d in vecchi)
                    {
                        if (mostrati >= 12) break;
                        mostrati++;
                        Log("  " + d.Data.ToString("dd/MM/yyyy", CultureInfo.InvariantCulture) + "  " + d.Nome +
                            "  (ver " + d.Versione + ")");
                    }
                    if (vecchi.Count > mostrati) Log("  ... e altri " + (vecchi.Count - mostrati) + ".");
                }
                if (senzaData > 0) Log("(" + senzaData + " driver non dichiarano la data.)");

                Log("");
                Log("Cerco gli aggiornamenti firmati. Puo' richiedere un minuto...");
                object sessione;
                List<object> agg = Program.CercaAggiornamentiDriver(out sessione);
                if (sessione == null)
                {
                    Errore("Il servizio di aggiornamento di Windows non risponde su questo PC.");
                    return;
                }
                if (agg.Count == 0)
                {
                    Log("Nessun aggiornamento driver disponibile.");
                    Avvisa("Nessun aggiornamento driver disponibile." + Environment.NewLine + Environment.NewLine +
                           "I driver installati sono gli ultimi che il servizio Microsoft" + Environment.NewLine +
                           "distribuisce per questo PC.", "Driver");
                    return;
                }

                Log("Aggiornamenti driver trovati: " + agg.Count);
                var elenco = new StringBuilder();
                int i = 0;
                foreach (object u in agg)
                {
                    i++;
                    string titolo = Convert.ToString(Program.Proprieta(u, "Title"), CultureInfo.InvariantCulture);
                    Log("  " + i + ") " + titolo);
                    if (i <= 12) elenco.AppendLine(" - " + titolo);
                }
                if (agg.Count > 12) elenco.AppendLine(" - ... e altri " + (agg.Count - 12));

                if (!Program.Admin())
                {
                    if (Chiedi("Ho trovato " + agg.Count + " aggiornamenti driver." + Environment.NewLine + Environment.NewLine +
                               "Per installarli serve l'amministratore." + Environment.NewLine +
                               "Riapro il programma con i permessi?", "Driver"))
                    {
                        if (Program.Eleva()) { Invoke((Action)Close); }
                        else Errore("Permesso negato.");
                    }
                    return;
                }

                if (!Chiedi("Installo questi " + agg.Count + " aggiornamenti?" + Environment.NewLine + Environment.NewLine +
                            elenco.ToString(), "Driver"))
                {
                    Log("Nessun driver installato.");
                    return;
                }

                Log("");
                Log("Scarico e installo...");
                Stato("Installo i driver...");
                bool riavvio;
                int codice = Program.InstallaAggiornamenti(sessione, agg, out riavvio);
                if (codice != 2)
                {
                    Log("Installazione non completata (codice " + codice + ").");
                    Errore("L'installazione non e' andata a buon fine (codice " + codice + ")." + Environment.NewLine +
                           "Riprova come amministratore.");
                    return;
                }

                Log("Installazione completata.");
                if (riavvio)
                {
                    if (Chiedi("Driver installati." + Environment.NewLine + Environment.NewLine +
                               "Serve un riavvio per finire. Riavvio adesso?" + Environment.NewLine +
                               "(Puoi annullare con: shutdown /a)", "Riavvio"))
                    {
                        Program.Riavvia();
                        Log("Riavvio tra 15 secondi. Per annullare: shutdown /a");
                        Avvisa("Il PC si riavvia tra 15 secondi." + Environment.NewLine +
                               "Per annullare, apri il prompt e scrivi: shutdown /a", "Riavvio");
                    }
                    else
                    {
                        Log("Riavvio rimandato: i driver nuovi partono al prossimo avvio.");
                    }
                }
                else
                {
                    Avvisa("Driver installati. Non serve riavviare.", "Driver");
                }
            });
        }
    }
}

'@

[System.IO.File]::WriteAllText($sorgente, $codice, (New-Object System.Text.UTF8Encoding($false)))

# Icona del programma, dentro questo stesso file.
$icona = Join-Path $lavoro "icona.ico"
[System.IO.File]::WriteAllBytes($icona, [Convert]::FromBase64String(@'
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Df8uJQ3/LiUN/y4lDf8uJQ3/LiUN/y4mDf8vJg3/LyYN/y8nDf8vJw3/LycN/y8oDf8wKA3/MCgN/zApDf8wKQ3/MCkN/zEqDf8xKg7/MSoO/zIrDv8yKw7/MisO/zIrDv80Lg//WWwj75rUQ1ug2UIbcZEuoEJHGf8pHwz/Kh8M/yofDP8qIAz/KiAM/yogDP8qIQz/KyEM/yshDP8rIgz/KyIM/ysiDP8sIwz/LCMN/ywjDf8tJA3/LSQN/y0kDf8tJA3/LiUN/y4lDf8uJQ3/LiUN/y4lDf8uJg3/LyYN/y8mDf8vJw3/LycN/y8nDf8vKA3/MCgN/zAoDf8wKQ3/MCkN/zApDf8xKg3/MSoO/zEqDv8yKw7/MisO/zIrDv8yKw7/Q0UW/2uJKrSk4EU7XXMl1y8nDv8pHgz/KR8M/yofDP8qHwz/KiAM/yogDP8qIAz/KiEM/yshDP8rIQz/KyIM/ysiDP8rIgz/LCMM/ywjDf8sIw3/LSQN/y0kDf8tJA3/LSQN/y4lDf8uJQ3/LiUN/y4lDf8uJQ3/LiYN/y8mDf8vJg3/LycN/y8nDf8vJw3/LygN/zAoDf8wKA3/MCkN/zApDf8wKQ3/MSoN/zEqDv8xKg7/MisO/zIrDv8yKw7/MisO/1xwIeqTx0FhTlgd/ykeDP8pHgz/KR4M/ykfDP8qHwz/Kh8M/yogDP8qIAz/KiAM/yohDP8rIQz/KyEM/ysiDP8rIgz/KyIM/ywjDP8sIw3/LCMN/y0kDf8tJA3/LSQN/y0kDf8uJQ3/LiUN/y4lDf8uJQ3/LiUN/y4mDf8vJg3/LyYN/y8nDf8vJw3/LycN/y8oDf8wKA3/MCgN/zApDf8wKQ3/MCkN/zEqDf8xKg7/MSoO/zIrDv8yKw7/MisO/0xVG/98pDSHRksZ/ykeDP8pHgz/KR4M/ykeDP8pHwz/Kh8M/yofDP8qIAz/KiAM/yogDP8qIQz/KyEM/yshDP8rIgz/KyIM/ysiDP8sIwz/LCMN/1RkIf9mgin/XHAk/zg2Ev8tJA3/LiUN/y4lDf8uJQ3/LiUN/y4lDf8uJg3/LyYN/y8mDf8vJw3/LycN/y8nDf8vKA3/MCgN/zAoDf8wKQ3/MCkN/zApDf8xKg3/MSoO/zEqDv8yKw7/MisO/0RIF/91lzGWQEMY/ykeDP8pHgz/KR4M/yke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
'@))

$exe = Join-Path $qui "PuliziaPC.exe"
Write-Host ""
Write-Host "Compilo il programma..."
& $csc /nologo /target:winexe /platform:anycpu /optimize+ /codepage:65001 /r:System.Management.dll /r:System.Windows.Forms.dll /r:System.Drawing.dll "/win32icon:$icona" "/out:$exe" $sorgente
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
Write-Host "Da adesso in poi: doppio clic su PuliziaPC.exe e si apre la finestra."
Write-Host ""
$r = Read-Host "Apro il programma adesso? (s/n)"
if ($r -eq "s" -or $r -eq "si" -or $r -eq "sì" -or $r -eq "") { Start-Process $exe }
