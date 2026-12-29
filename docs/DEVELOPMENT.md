<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="media/tab-development-dark.svg"><img src="media/tab-development-light.svg" alt="Skolary – Entwicklung" width="900"></picture></p>

# Entwicklung

## Lokaler Build

Voraussetzungen: Flutter 3.50.1 / Dart 3.14.0, Android SDK und JDK 17 für Android sowie Visual Studio mit C++-Desktop-Workload für Windows.

Im Quellcodeverzeichnis ausführen:

    powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/Validate.ps1

Ein generischer Android-Testbuild mit synthetischen Daten lässt sich folgendermaßen erstellen. Für den exakten b107-Quellstand den Tag stable-b107 auschecken; dies ist keine Freigabe für eine neue Distribution:

    flutter build apk --release --target-platform=android-arm64 --dart-define=SKOLARY_TESTER_BUILD=true

## Eigene Bereitstellung

Für ein Deployment eine eigene autorisierte Entra-App-Registrierung und Tenant-Konfiguration verwenden. Die Vorlage scripts/skolary-deployment.example.json nach config/skolary-deployment.json kopieren (von Git ausgeschlossen) und die Beispielkennungen durch die eigenen ersetzen. Die Candidate-Skripte unterstützen eine explizite Deployment-Konfiguration.

Die serverseitige Zulassung benötigt eine entsprechende verifizierte Client-Bindung und Authority-Konfiguration. Die Beispielkennungen ermöglichen keinen Zugang zur bestehenden Schulbereitstellung. Private Schlüssel, Kontodatensätze und Service-Zugangsdaten gehören nicht ins Repository. Für unabhängig gepflegte Releases separate Signierungs- und Update-Infrastruktur verwenden.

[Beibehaltene Drittanbieter-Lizenztexte](../THIRD_PARTY_NOTICES.md)


## Quellstände und Maintenance

- release/b83-source: archivierter nativer Quellstand zu v1.0.3+83.
- release/b84-source: ursprünglicher korrespondierender PWA-Quellstand v1.0.4+84 (14.12.2026), unverändert archiviert.
- release/b84-source-a05: exakter korrespondierender Quellstand der PWA b84 nach A-05 (15.12.2026). Public main enthält zusätzlich die korrigierte öffentliche Negativtest-Fixture und Dokumentation; native Pakete wurden nicht neu gebaut.
- stable-b107 und pilot-b107: korrespondierender Quellcommit `e23a7112fc7e57b09d47f3230ed21b815d3cd472` für die veröffentlichten nativen b107-Pakete und PWA b107.
- main: gepflegter öffentlicher Quellstand mit separater Plattformversionierung. Historische Release-Tags und der signierte native Katalog bleiben unverändert.
- Keine automatische Produktivveröffentlichung aus einem öffentlichen Checkout.

## Öffentliche Validierung (Windows PowerShell)

Voraussetzungen: exakt Flutter 3.50.1 / Dart 3.14.0 gemäß scripts/skolary-sdk.json, Git, Node.js (getestet mit 24.22.3), Windows PowerShell 5.1. Android-/Windows-Toolchains sind für entsprechende native Builds erforderlich. Die Flutter-SDK-bin-Mappe muss vor cache/dart-sdk/bin im PATH stehen; beide sind erforderlich für den SQLite-Web-Worker. Verwende kurze Arbeits- und Ausgabeordner.

    powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/Validate.ps1

Der Validator prüft die gepinnte Toolchain, Quellformat, Wrapper, Assets, Konfiguration, Installer, explizite synthetische Node-Tests, den kompilierten Web-Writer-Gate-Test, Analyzer, vollständige Flutter-Regression und Signature-V3-Feature-on-Tests. -NoPub nur nach erfolgreicher Dependency-Auflösung; der Lockfile-Hash muss unverändert bleiben. Drei erwartete Skips, mindestens 1233 reguläre Tests und mindestens 47 V3-Tests (historisch 53 bestanden). Logs und Hashmanifest stehen im angegebenen OutputRoot.

PUBLIC_VALIDATION_OK / Public_Validation_Status.txt bezeichnet ausschließlich öffentliche Entwicklungsvalidierung. Das ist keine Produktionsfreigabe. Drei rein interne Diagnose-Tests samt zugehöriger Diagnosekomponenten sind absichtlich nicht enthalten. Die internen Release-Gates (einschließlich dieser Tests, realer Provider-/Geräteprüfungen, Signierung, Freigabe und Deployment-Evidence) werden getrennt geführt. Keine fehlenden öffentlichen Tests werden stillschweigend übersprungen.

Für die PWA enthalten scripts/Build-PrivateWebPreview.ps1, scripts/web-auth-preview/ und scripts/web-private-preview/ die relevanten Build- und Laufzeitquellen. Verwende die Deployment-Beispielkonfiguration mit eigenen autorisierten Registrierungen und die dokumentierten lokalen Testmodi; echte Schulkonfiguration, private Schlüssel, private Freigabedatensätze und Betriebsdaten sind nicht Teil des Quellstands. Die JStudios-Produktionsfreigabe ist kein öffentliches Build-Ziel.

Die Versionsübersicht und docs/public-release.json führen die nativen Download-Artefakte auf b107; docs/pwa-release.json führt die Web-Version separat ebenfalls auf b107. Der Präsentationsgenerator aktualisiert nur den nativen markierten Release-Bereich; die PWA-Zeile ist separat.

### Web-Build nachvollziehen (lokale Compile-Prüfung)

Die Web-Build-Skripte des Release-Quellstands bleiben erhalten. Für eine
isolierte Compile-Prüfung auf einem frischen Checkout ohne vorhandene lokale
Deployment-Konfiguration die Beispielkonfiguration kopieren und ausschließlich
synthetische Kennungen verwenden. Keine echten Konten verwenden und die
Compile-Prüfung nicht auf einem öffentlichen Origin bereitstellen.

    New-Item -ItemType Directory -Force config | Out-Null
    if (!(Test-Path config/skolary-deployment.json)) {
      Copy-Item scripts/skolary-deployment.example.json config/skolary-deployment.json
    }
    powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/Build-PrivateWebPreview.ps1 -PilotCompileCheck -OutputRoot C:/SkolaryBuild

Dies ist ein lokaler Testbuild, nicht das produktive Release-Artefakt.
Die historische produktive b84-Konfiguration aktivierte den Stable-Web-Writer und das
parallele Signaturportal über den separat geprüften Release-Pfad; die
korrespondierenden Build-Skripte und Feature-Flags sind enthalten. Für eigene
Dienste sind eigene autorisierte Registrierungen, Schlüssel und Vertrauensanker
erforderlich. Der interne JStudios-Freigabedatensatz und Zugangsdaten werden
nicht veröffentlicht. Die aufgelösten Web-/Worker-Abhängigkeiten und
WASM-/Worker-Digests des produktiven Builds stehen in
[Web Dependency Evidence](reproducibility/b84-web-dependencies.json).
Diese Datei ist eine normalisierte, portable Aufzeichnung der damaligen
Lockfiles ohne lokalen Pfad, keine Zusage bitidentischer Neubauten.


### A-05 source offer (Web only)

The reviewed Web build accepts -CorrespondingSourceCommit, the exact
40-character public commit of the complete corresponding source. It
generates the HTML source/ZIP offer before static-cache integrity hashing
and injects the same immutable reference into the Web-only source buttons.
For a local compile, supply the public source checkout's git rev-parse HEAD.
A production build additionally requires the existing private release gates
and verification that the corresponding source is anonymously available.
A-05 was deployed as PWA version 1.0.4+84. The current published release is 1.1.1+107 (stable-b107). The original b84 source branch remains unchanged. The frozen A-05 branch is the exact corresponding source; use maintained main for the updated public validation fixture.
