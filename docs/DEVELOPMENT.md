<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="media/tab-development-dark.svg"><img src="media/tab-development-light.svg" alt="Skolary – Entwicklung" width="900"></picture></p>

# Entwicklung

## Lokaler Build

Use Flutter 3.50.1 / Dart 3.14.0, an Android SDK and JDK 17 for Android;
Visual Studio with the C++ desktop workload for Windows. Run
flutter pub get, flutter analyze and flutter test from the source root.
A basic synthetic Android build can be compiled with:
flutter build apk --release --target-platform=android-arm64 --dart-define=SKOLARY_TESTER_BUILD=true

For a deployment, use your own authorized Entra registration and tenant
configuration. Copy scripts/skolary-deployment.example.json to the ignored
config/skolary-deployment.json and replace the example identifiers with
your own. Candidate scripts accept explicit deployment configuration.
Server admission requires a corresponding verified client binding and
authority configuration. Sample identifiers do not grant access to the
existing school deployment. Never commit private keys, account records
or service credentials. Use separate signing and update infrastructure
for independently maintained releases.

See THIRD_PARTY_NOTICES.md for the retained license texts.
