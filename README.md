# Skolary by JStudios - Public Beta

Skolary is an independent application for personal school organization.
Android, Windows and the browser are supported development targets.

The source license is GPL-3.0-only. See COPYING, LICENSE.md, NOTICE.md and TRADEMARKS.md. Third-party licenses remain applicable.

Public source access and the existing hosted school pilot are separate.
The pilot requires a centrally approved Microsoft school member account.
The software is not an official school system. Do not send real school
records or credentials in issue reports.

Target public repository: https://github.com/byJStudios/Skolary
Hosted application: https://skolary-jstudios.pages.dev/private-preview/

## Building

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
