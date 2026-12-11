<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="media/tab-development-dark.svg"><img src="media/tab-development-light.svg" alt="Skolary – Entwicklung" width="900"></picture></p>

# Entwicklung

## Lokaler Build

Voraussetzungen: Flutter 3.50.1 / Dart 3.14.0, Android SDK und JDK 17 für Android sowie Visual Studio mit C++-Desktop-Workload für Windows.

Im Quellcodeverzeichnis ausführen:

    flutter pub get
    flutter analyze
    flutter test

Ein Android-Testbuild mit synthetischen Daten lässt sich folgendermaßen erstellen:

    flutter build apk --release --target-platform=android-arm64 --dart-define=SKOLARY_TESTER_BUILD=true

## Eigene Bereitstellung

Für ein Deployment eine eigene autorisierte Entra-App-Registrierung und Tenant-Konfiguration verwenden. Die Vorlage scripts/skolary-deployment.example.json nach config/skolary-deployment.json kopieren (von Git ausgeschlossen) und die Beispielkennungen durch die eigenen ersetzen. Die Candidate-Skripte unterstützen eine explizite Deployment-Konfiguration.

Die serverseitige Zulassung benötigt eine entsprechende verifizierte Client-Bindung und Authority-Konfiguration. Die Beispielkennungen ermöglichen keinen Zugang zur bestehenden Schulbereitstellung. Private Schlüssel, Kontodatensätze und Service-Zugangsdaten gehören nicht ins Repository. Für unabhängig gepflegte Releases separate Signierungs- und Update-Infrastruktur verwenden.

[Beibehaltene Drittanbieter-Lizenztexte](../THIRD_PARTY_NOTICES.md)
