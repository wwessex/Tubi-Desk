# Build Tubi Desk for Windows

The Windows app uses C# 14 and .NET 10 LTS, WinUI 3, Windows App SDK 2.7.0 and the Microsoft Edge WebView2 Evergreen Runtime. The repository retains the separate SwiftUI and WebKit app for macOS.

## Requirements

- Windows 11 x64 or ARM64, build 22000 or newer. Use a currently supported Windows 11 version for testing and distribution.
- .NET 10 SDK, PowerShell 7, Python 3 and Node.js 22 or newer for the development checks.
- Microsoft Edge WebView2 Evergreen Runtime for the current Windows architecture. Use Microsoft’s [WebView2 downloads](https://developer.microsoft.com/microsoft-edge/webview2/) if the runtime is missing.

For IDE development, open `Windows/TubiDesk.Windows.sln` in Visual Studio 2026 with WinUI tooling and select **x64** or **ARM64**. To build the unpackaged development app from the command line, run this from the repository root.

```powershell
./script/build_and_run.ps1 verify
```

The `verify` mode builds and checks for the executable. Use the default mode only on a Windows desktop where launching an app is authorised. The development profile is under `%LOCALAPPDATA%\TubiDesk`. MSIX uses the package’s local data directory.

## Build and test on macOS

Install or use the .NET 10 SDK. The library, backup and infrastructure projects can be built and tested from macOS. Run the native macOS suite with `make test` using the Swift toolchain bundled with Xcode.

```bash
(
  cd Windows
  dotnet test --project tests/TubiDesk.Core.Tests/TubiDesk.Core.Tests.csproj
  dotnet test --project tests/TubiDesk.Integration.Tests/TubiDesk.Integration.Tests.csproj
)
node --test Windows/tests/browser.test.cjs
python3 Windows/scripts/validate-resources.py
```

The WinUI XAML compiler, Windows Runtime and MSIX tooling require Windows. Refer to [Testing](TESTING.md) for the interactive checks and [Release](RELEASE.md) for signed packaging.
