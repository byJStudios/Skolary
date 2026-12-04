// Read-only / private-copy fixture. Never call Launch; no fixture executable runs.
#include "../windows/runner/ota_inspection.h"
#include <filesystem>
#include <fstream>
#include <iostream>
#include <stdexcept>

int wmain(int argc, wchar_t** argv) {
  if (argc != 9) return 2;
  const std::wstring path = argv[1], pin = argv[2];
  const std::wstring wide_digest = argv[3];
  std::string digest;
  for (auto c : wide_digest) {
    if (c > 127) return 2;
    digest.push_back(static_cast<char>(c));
  }
  const long long bytes = std::stoll(argv[4]);
  const unsigned int major = std::stoul(argv[5]), minor = std::stoul(argv[6]),
      patch = std::stoul(argv[7]), build = std::stoul(argv[8]);
  const auto copy = std::filesystem::path(path).parent_path() / L"Skolary-Setup.exe";
  std::unique_ptr<OtaWindowsPrepared> prepared;
  int count = 0;
  auto check = [&](bool ok, const char* message) {
    if (!ok) throw std::runtime_error(message);
    ++count;
    std::cout << "PASS " << message << std::endl;
  };
  auto prepare = [&](const std::string& hash, long long size,
                     const std::wstring& publisher, unsigned int candidate) {
    return PrepareOtaWindowsInstaller(path, hash, size, publisher,
        major, minor, patch, candidate, prepared);
  };
  try {
    check(prepare(digest, bytes, L"", build) == "missingPublisher" && !prepared &&
        !std::filesystem::exists(copy), "missing pin cannot stage");
    check(prepare(std::string(64, '0'), bytes, pin, build) == "integrityFailed" &&
        !prepared && !std::filesystem::exists(copy), "wrong digest cannot stage");
    check(prepare(digest, bytes, std::wstring(64, L'0'), build) == "signerMismatch" &&
        !prepared && !std::filesystem::exists(copy), "wrong publisher cannot stage");
    check(prepare(digest, bytes, pin, build == 65535 ? build - 1 : build + 1) ==
        "versionMismatch" && !prepared && !std::filesystem::exists(copy),
        "wrong version cannot stage");
    const auto status = prepare(digest, bytes, pin, build);
    std::cout << "Attachment preparation result: " << status << std::endl;
    check(status == "compatible" && prepared && std::filesystem::exists(copy),
        "trusted exact file prepared under attachment policy");
    HANDLE writer = CreateFileW(copy.c_str(), GENERIC_WRITE, FILE_SHARE_READ,
        nullptr, OPEN_EXISTING, 0, nullptr);
    const bool locked = writer == INVALID_HANDLE_VALUE;
    if (!locked) CloseHandle(writer);
    check(locked, "prepared executable cannot be opened for writing");
    prepared.reset();
    check(prepare(digest, bytes, pin, build) == "compatible" && prepared,
        "retry rechecks exact existing copy");
    prepared.reset();
    check(std::filesystem::exists(copy), "cancel releases handle without execution");
    std::cout << "WINDOWS_OTA_PREPARE_FIXTURE_OK | " << count << std::endl;
    return 0;
  } catch (const std::exception& e) {
    std::cerr << "FAIL " << e.what() << std::endl;
    return 1;
  }
}
