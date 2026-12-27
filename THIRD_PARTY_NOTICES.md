# Third-party notices

The original license and copyright texts in third_party_notices are
unchanged copies from the reviewed local dependency inventory, including
development dependencies. The Noto Sans font notice and OFL are additionally
kept alongside the font files. Third-party material retains its licenses.
Lerntoolbox: original development by Sebastian Schmidt; adaptation and
integration by JStudios, with permission for public GPLv3 distribution.
Morphe: acknowledged as inspiration, not a bundled dependency.
See the license texts and dependency manifests for component terms.

## PWA b84

The Web fixture adds sqflite_common_ffi_web 1.2.0, dev_build 1.2.3,
pool 1.5.3 and process_run 1.4.4+3; their unmodified upstream license
texts are included in third_party_notices/dart. The deployed SQLite
WebAssembly is the upstream sqlite3.dart release asset sqlite3-3.6.0/sqlite3.wasm
(SQLite public-domain core; see https://www.sqlite.org/copyright.html).
The Dart sqlite3 package resolved by the Flutter Web fixture is version 3.9.1;
do not conflate these two version numbers. The Web worker is built from
the sqflite_common_ffi_web package. The exact resolved package versions and
checksums, including worker build dependencies, are recorded in
docs/reproducibility/b84-web-dependencies.json. Source packages are
available from pub.dev; the WASM source project is
https://github.com/simolus3/sqlite3.dart/releases/tag/sqlite3-3.6.0.
These dependency records supplement, not replace, the upstream notices.

## Dashboard

[xtal_dashboard 0.7.1](third_party_notices/dart/xtal_dashboard/LICENSE) is distributed under the MIT license. Copyright (c) 2026 terashimako.
