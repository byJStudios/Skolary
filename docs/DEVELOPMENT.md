<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="media/tab-development-dark.svg"><img src="media/tab-development-light.svg" alt="Skolary – Entwicklung" width="900"></picture></p>

# Entwicklung

## Lokaler Build

Voraussetzungen: Flutter 3.50.1 / Dart 3.14.0, Android SDK und JDK 17 für Android sowie Visual Studio mit C++-Desktop-Workload für Windows.

Im Quellcodeverzeichnis ausführen:

    powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File scripts/Validate.ps1

Ein Android-Testbuild mit synthetischen Daten lässt sich folgendermaßen erstellen:

    flutter build apk --release --target-platform=android-arm64 --dart-define=SKOLARY_TESTER_BUILD=true

## Eigene Bereitstellung

Für ein Deployment eine eigene autorisierte Entra-App-Registrierung und Tenant-Konfiguration verwenden. Die Vorlage scripts/skolary-deployment.example.json nach config/skolary-deployment.json kopieren (von Git ausgeschlossen) und die Beispielkennungen durch die eigenen ersetzen. Die Candidate-Skripte unterstützen eine explizite Deployment-Konfiguration.

Die serverseitige Zulassung benötigt eine entsprechende verifizierte Client-Bindung und Authority-Konfiguration. Die Beispielkennungen ermöglichen keinen Zugang zur bestehenden Schulbereitstellung. Private Schlüssel, Kontodatensätze und Service-Zugangsdaten gehören nicht ins Repository. Für unabhängig gepflegte Releases separate Signierungs- und Update-Infrastruktur verwenden.

[Beibehaltene Drittanbieter-Lizenztexte](../THIRD_PARTY_NOTICES.md)

## Öffentliche Validierung und Quellstände

Aktueller öffentlicher Anwendungsquellstand: v1.0.3+83. Der unveränderte
native Release-Quellstand liegt unter release/b83-source; die öffentliche
Validierung wird auf main gepflegt. Die produktive PWA läuft separat auf
v1.0.4+84. Der korrespondierende PWA-Quellstand ist noch in Freigabeprüfung.

Für die öffentliche Validierung Windows PowerShell 5.1, Git, Node.js
(getestet mit 24.22.3) und die exakt gepinnte Flutter/Dart-Toolchain
gemäß scripts/skolary-sdk.json verwenden. Der Validator löst die
Dependencies auf, prüft den unveränderten Lockfile-Hash, Format, Analyzer,
die expliziten öffentlichen synthetischen Node-Tests, vollständige
Flutter-Regression und Signature-V3-Feature-on-Tests. Mindestens 1231
reguläre Tests, drei erwartete Skips und mindestens 47 V3-Tests.
-NoPub nur nach bereits erfolgreicher Dependency-Auflösung verwenden.

PUBLIC_VALIDATION_OK und Public_Validation_Status.txt sind öffentliche
Entwicklungsnachweise, keine produktiven Release-Freigaben. Die drei
internen Diagnose-Tests für Zulassung, Auth-Probe und Signature-CAS sowie
deren Komponenten werden nicht öffentlich verteilt. Die verpflichtenden
internen Gates bleiben separat bestehen. Alle öffentlich gelisteten Tests
müssen vorhanden sein und bestehen.

Native Installationspakete, Release-Tags und der signierte OTA-Katalog
sind unverändert. Der Präsentationsgenerator aktualisiert den markierten
nativen Release-Block; die PWA-Information steht separat.
