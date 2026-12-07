cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "flutter_window.cpp"
  "main.cpp"
  "utils.cpp"
  "ota_inspection.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Flutter emits the base64-encoded Dart defines in its generated tool
# environment. Derive only the exact existing tester flag, without exposing
# or changing any other build settings or the executable/storage identity.
file(STRINGS "${FLUTTER_MANAGED_DIR}/ephemeral/generated_config.cmake"
  SKOLARY_DART_LINE REGEX "^[ \t]*\"DART_DEFINES=")
string(REGEX REPLACE "^[ \t]*\"DART_DEFINES=|\"$" "" SKOLARY_DART_VALUES "${SKOLARY_DART_LINE}")
string(REPLACE "," ";" SKOLARY_DART_VALUES "${SKOLARY_DART_VALUES}")
if("U0tPTEFSWV9URVNURVJfQlVJTEQ9dHJ1ZQ==" IN_LIST SKOLARY_DART_VALUES AND
   NOT "U0tPTEFSWV9TVEFCTEVfQlJBTkRJTkc9dHJ1ZQ==" IN_LIST SKOLARY_DART_VALUES)
  target_compile_definitions(${BINARY_NAME} PRIVATE "SKOLARY_BETA_BUILD")
endif()
if("U0tPTEFSWV9URVNURVJfQlVJTEQ9dHJ1ZQ==" IN_LIST SKOLARY_DART_VALUES AND
   "U0tPTEFSWV9PVEFfRU5BQkxFRD10cnVl" IN_LIST SKOLARY_DART_VALUES AND
   "U0tPTEFSWV9PVEFfV0lORE9XU19JTlNUQUxMX0hBTkRPRkY9dHJ1ZQ==" IN_LIST SKOLARY_DART_VALUES AND
   NOT "U0tPTEFSWV9OQVRJVkVfUElMT1RfSU5TUEVDVElPTj10cnVl" IN_LIST SKOLARY_DART_VALUES)
  target_compile_definitions(${BINARY_NAME} PRIVATE "SKOLARY_WINDOWS_OTA_HANDOFF")
  if("U0tPTEFSWV9PVEFfV0lORE9XU19NQU5JRkVTVF9UUlVTVD10cnVl" IN_LIST SKOLARY_DART_VALUES)
    target_compile_definitions(${BINARY_NAME} PRIVATE "SKOLARY_WINDOWS_MANIFEST_TRUST")
  endif()
endif()
unset(SKOLARY_DART_VALUES)
unset(SKOLARY_DART_LINE)

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib" "comctl32.lib" "wintrust.lib" "crypt32.lib" "bcrypt.lib" "version.lib" "shell32.lib" "ole32.lib" "uuid.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)
