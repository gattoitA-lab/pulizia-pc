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
