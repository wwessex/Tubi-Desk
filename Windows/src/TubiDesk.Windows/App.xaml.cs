using Microsoft.UI.Xaml;
using Local = global::Windows.Storage;

namespace TubiDesk.Windows;

public partial class App : Application
{
    private MainWindow? window;
    private FileStream? profileLock;

    public App() => InitializeComponent();

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        string root = HasPackageIdentity()
            ? Local.ApplicationData.Current.LocalFolder.Path
            : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "TubiDesk");
#if DEBUG
        if (Environment.GetEnvironmentVariable("TUBI_DESK_TEST_PROFILE") is { Length: > 0 } fixture)
            root = Path.GetFullPath(fixture);
#endif
        Directory.CreateDirectory(root);
        try
        {
            profileLock = new FileStream(Path.Combine(root, "profile.lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
        }
        catch (IOException)
        {
            Exit();
            return;
        }

        window = new MainWindow(new DeskServices(root));
        window.Closed += (_, _) => profileLock.Dispose();
        window.Activate();
    }
    private static bool HasPackageIdentity()
    {
        try { return global::Windows.ApplicationModel.Package.Current is not null; }
        catch (InvalidOperationException) { return false; }
        catch (System.Runtime.InteropServices.COMException ex) when (ex.HResult == unchecked((int)0x80073D54)) { return false; }
    }
}
