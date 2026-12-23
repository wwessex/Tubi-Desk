# Windows packaging and distribution

The Windows GitHub preview ships as separate x64 and ARM64 portable ZIPs. Each contains the self-contained WinUI app and a SHA-256 file is distributed alongside it. The Windows workflow also builds and inspects unsigned MSIX packages for CI.

For v1.19.3, the project version is `1.19.3` and the development MSIX identity version is `1.19.3.0`. The public Windows assets are the two portable ZIPs and their matching `.zip.sha256` files. Verify both archives against the [v1.19.3 checksums](../../README.md#downloads). Keep unsigned MSIX packages for local testing and CI.

Run the packaging script on Windows in PowerShell 7 with the .NET 10 SDK. The script uses the SDK selected by `Windows/global.json` and the Windows SDK packaging tools restored with the WinUI project.

```powershell
./Windows/scripts/package.ps1 -Architecture x64 -Format PortableZip
./Windows/scripts/package.ps1 -Architecture arm64 -Format PortableZip
```

Extract each `Tubi-Desk-<version>-windows-<architecture>.zip` into a writable folder. Compare its SHA-256 and launch `TubiDesk.Windows.exe` with the supporting files still beside it. The executable requires Microsoft Edge WebView2 Evergreen. The unpackaged app stores its data in `%LOCALAPPDATA%\TubiDesk`. To update, quit Tubi Desk, extract the new ZIP to a fresh folder and launch the new executable.

Build MSIX packages for installation and upgrade testing with the same script.

```powershell
./Windows/scripts/package.ps1 -Architecture x64
./Windows/scripts/package.ps1 -Architecture arm64
```

The expected filenames are `Tubi-Desk-<version>-windows-x64.msix` and `Tubi-Desk-<version>-windows-arm64.msix`. Each output includes a matching `.msix.sha256` file. Set an empty `-OutputDirectory` for each repeat build. The package includes the .NET and Windows App SDK runtimes. WebView2 Evergreen is a separate prerequisite provided by Microsoft.

## Signing and upgrades

The MSIX manifest identifies the development publisher as `CN=Tubi Desk Development`. Choose a production signing identity before publishing an MSIX. Set the manifest publisher to the exact signing certificate subject and maintain the same name, publisher and application ID across production upgrades. Match the project and manifest version numbers, and increment the MSIX version for every upgrade.

For an authorised signing run, use `-CertificateThumbprint` with a matching certificate in the Windows certificate store. The script checks for an embedded signature and runs Windows signature trust verification. Store certificate material and signing credentials outside this repository. Keep test signatures and CI artefacts separate from production downloads.

Exercise signed installation, upgrade and uninstall on both target architectures. Verify the checksum and publisher before installing the public MSIX. Open the signed package with Windows App Installer. If Windows reports that the publisher cannot be verified, obtain a package from a trusted release channel.

## Update checks

Windows checks stable releases for an exact Windows ZIP or MSIX for its running architecture and opens the verified repository release page. macOS uses its GitHub or Sparkle integration. Windows automatic installation requires a production signing and authenticated update channel.
