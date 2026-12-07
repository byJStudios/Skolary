#include "ota_inspection.h"

#include <windows.h>
#include <bcrypt.h>
#include <softpub.h>
#include <wintrust.h>
#include <wincrypt.h>
#include <filesystem>
#include <memory>
#include <vector>
#include <array>
#include <cwctype>
#include <algorithm>
#include <shellapi.h>
#include <shobjidl.h>
#include <utility>

namespace {
struct HandleCloser {
  void operator()(void* handle) const {
    if (handle && handle != INVALID_HANDLE_VALUE) CloseHandle(handle);
  }
};
using FileHandle = std::unique_ptr<void, HandleCloser>;

std::string Hex(const unsigned char* bytes, size_t count) {
  constexpr char digits[] = "0123456789abcdef";
  std::string result;
  result.reserve(count * 2);
  for (size_t i = 0; i < count; ++i) {
    result.push_back(digits[bytes[i] >> 4]);
    result.push_back(digits[bytes[i] & 15]);
  }
  return result;
}

bool Hex64(const std::string& value) {
  return value.size() == 64 &&
      std::all_of(value.begin(), value.end(), [](char c) {
        return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f');
      });
}

bool NoLinks(const std::filesystem::path& path) {
  for (auto current = path; !current.empty();) {
    const auto attributes = GetFileAttributesW(current.c_str());
    if (attributes == INVALID_FILE_ATTRIBUTES ||
        (attributes & FILE_ATTRIBUTE_REPARSE_POINT)) return false;
    const auto parent = current.parent_path();
    if (parent == current) break;
    current = parent;
  }
  return true;
}

bool Sha256(HANDLE file, long long expected_bytes, const std::string& expected) {
  BCRYPT_ALG_HANDLE alg = nullptr;
  BCRYPT_HASH_HANDLE hash = nullptr;
  std::vector<unsigned char> object;
  std::array<unsigned char, 32> digest{};
  bool ok = false;
  do {
    if (BCryptOpenAlgorithmProvider(&alg, BCRYPT_SHA256_ALGORITHM, nullptr, 0) < 0) break;
    DWORD size = 0, actual = 0;
    if (BCryptGetProperty(alg, BCRYPT_OBJECT_LENGTH,
        reinterpret_cast<PUCHAR>(&size), sizeof(size), &actual, 0) < 0 ||
        size == 0 || size > 1024 * 1024) break;
    object.resize(size);
    if (BCryptCreateHash(alg, &hash, object.data(), size, nullptr, 0, 0) < 0) break;
    LARGE_INTEGER zero{};
    if (!SetFilePointerEx(file, zero, nullptr, FILE_BEGIN)) break;
    std::array<unsigned char, 65536> buffer{};
    long long total = 0;
    bool read_ok = true;
    while (true) {
      DWORD count = 0;
      if (!ReadFile(file, buffer.data(), static_cast<DWORD>(buffer.size()), &count, nullptr)) {
        read_ok = false; break;
      }
      if (!count) break;
      total += count;
      if (total > expected_bytes ||
          BCryptHashData(hash, buffer.data(), count, 0) < 0) {
        read_ok = false; break;
      }
    }
    if (!read_ok || total != expected_bytes ||
        BCryptFinishHash(hash, digest.data(), static_cast<ULONG>(digest.size()), 0) < 0) break;
    ok = Hex(digest.data(), digest.size()) == expected;
  } while (false);
  if (hash) BCryptDestroyHash(hash);
  if (alg) BCryptCloseAlgorithmProvider(alg, 0);
  return ok;
}

bool ExactVersion(const std::wstring& path, unsigned int major,
                  unsigned int minor, unsigned int patch, unsigned int build) {
  DWORD ignored = 0;
  const DWORD size = GetFileVersionInfoSizeW(path.c_str(), &ignored);
  if (!size || size > 1024 * 1024) return false;
  std::vector<unsigned char> buffer(size);
  if (!GetFileVersionInfoW(path.c_str(), 0, size, buffer.data())) return false;
  VS_FIXEDFILEINFO* info = nullptr;
  UINT length = 0;
  if (!VerQueryValueW(buffer.data(), L"\\", reinterpret_cast<void**>(&info), &length) ||
      !info || length < sizeof(VS_FIXEDFILEINFO) || info->dwSignature != 0xFEEF04BD) return false;
  return HIWORD(info->dwFileVersionMS) == major &&
      LOWORD(info->dwFileVersionMS) == minor &&
      HIWORD(info->dwFileVersionLS) == patch &&
      LOWORD(info->dwFileVersionLS) == build;
}

std::string InspectWindowsFile(const std::wstring& path,
                               const std::string& expected_sha256,
                               long long expected_bytes,
                               const std::wstring& expected_signer,
                               unsigned int major, unsigned int minor,
                               unsigned int patch, unsigned int build,
                               bool installer_copy, FileHandle* keep) {
  const bool manifest_only = expected_signer.empty();
#ifndef SKOLARY_WINDOWS_MANIFEST_TRUST
  if (manifest_only) return "missingPublisher";
#endif
  std::string pin;
  for (wchar_t c : expected_signer) {
    if (c > 127) return "invalid";
    pin.push_back(static_cast<char>(c));
  }
  if ((!manifest_only && !Hex64(pin)) || !Hex64(expected_sha256) || expected_bytes < 1 ||
      expected_bytes > 1024LL * 1024 * 1024 || major > 65535 ||
      minor > 65535 || patch > 65535 || build == 0 || build > 65535 ||
      path.empty() || path.size() > 32767) return "invalid";
  try {
    const std::filesystem::path file(path);
    const auto folder = file.parent_path();
    const auto staging = folder.parent_path();
    if (!file.is_absolute() || file != file.lexically_normal() ||
        file.filename() != (installer_copy ? L"Skolary-Setup.exe" : L"verified.bin") ||
        folder.filename().wstring().rfind(L"skolary-ota-", 0) != 0 ||
        staging.filename() != L"staging" ||
        staging.parent_path().filename() != L"skolary_updates_v1" ||
        !NoLinks(file)) return "integrityFailed";
    FileHandle handle(CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ,
        nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
    if (handle.get() == INVALID_HANDLE_VALUE) return "unavailable";
    BY_HANDLE_FILE_INFORMATION info{};
    LARGE_INTEGER bytes{};
    if (!GetFileInformationByHandle(handle.get(), &info) ||
        (info.dwFileAttributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY)) ||
        !GetFileSizeEx(handle.get(), &bytes) || bytes.QuadPart != expected_bytes ||
        !Sha256(handle.get(), expected_bytes, expected_sha256)) return "integrityFailed";

    // Dart has verified the pinned Ed25519 catalog and its current watermark.
    // The locked handle is independently checked for exact bytes and version.
    // Attachment Services and ShellExecute remain mandatory for execution.
    if (manifest_only) {
      if (!ExactVersion(path, major, minor, patch, build)) return "versionMismatch";
      if (keep) *keep = std::move(handle);
      return "compatible";
    }

    WINTRUST_FILE_INFO subject{};
    subject.cbStruct = sizeof(subject);
    subject.pcwszFilePath = path.c_str();
    subject.hFile = handle.get();
    WINTRUST_DATA data{};
    data.cbStruct = sizeof(data);
    data.dwUIChoice = WTD_UI_NONE;
    data.fdwRevocationChecks = WTD_REVOKE_WHOLECHAIN;
    data.dwUnionChoice = WTD_CHOICE_FILE;
    data.pFile = &subject;
    data.dwStateAction = WTD_STATEACTION_VERIFY;
    data.dwProvFlags = WTD_REVOCATION_CHECK_CHAIN_EXCLUDE_ROOT;
    GUID policy = WINTRUST_ACTION_GENERIC_VERIFY_V2;
    const LONG trust = WinVerifyTrust(nullptr, &policy, &data);
    std::string outcome = "signerMismatch";
    if (trust == ERROR_SUCCESS) {
      auto* provider = WTHelperProvDataFromStateData(data.hWVTStateData);
      auto* signer = provider && provider->csSigners == 1
          ? WTHelperGetProvSignerFromChain(provider, 0, FALSE, 0) : nullptr;
      auto* cert = signer && signer->csCertChain > 0
          ? WTHelperGetProvCertFromChain(signer, 0) : nullptr;
      if (cert && cert->pCert) {
        std::array<unsigned char, 32> digest{};
        DWORD size = static_cast<DWORD>(digest.size());
        if (CryptHashCertificate2(BCRYPT_SHA256_ALGORITHM, 0, nullptr,
              cert->pCert->pbCertEncoded, cert->pCert->cbCertEncoded,
              digest.data(), &size) && size == digest.size() &&
              Hex(digest.data(), size) == pin) {
          outcome = ExactVersion(path, major, minor, patch, build)
              ? "compatible" : "versionMismatch";
        }
      }
    }
    data.dwStateAction = WTD_STATEACTION_CLOSE;
    WinVerifyTrust(nullptr, &policy, &data);
    if (outcome == "compatible" && keep) *keep = std::move(handle);
    return outcome;
  } catch (...) {
    return "unavailable";
  }
}
}  // namespace

std::string InspectOtaWindowsFile(const std::wstring& path,
                                 const std::string& expected_sha256,
                                 long long expected_bytes,
                                 const std::wstring& expected_signer,
                                 unsigned int major, unsigned int minor,
                                 unsigned int patch, unsigned int build) {
  return InspectWindowsFile(path, expected_sha256, expected_bytes,
      expected_signer, major, minor, patch, build, false, nullptr);
}

namespace {
// Use Windows Attachment Services to apply the internet source policy.
// No zone-check suppression or security-setting changes.
bool ApplyAttachmentPolicy(const std::wstring& path) {
  const HRESULT initialized = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  if (FAILED(initialized)) return false;
  IAttachmentExecute* attachment = nullptr;
  HRESULT hr = CoCreateInstance(CLSID_AttachmentServices, nullptr,
      CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&attachment));
  if (SUCCEEDED(hr)) {
    const GUID client = {0x87fa9209, 0x3273, 0x492c,
        {0x82, 0xc3, 0x9a, 0x15, 0x51, 0xb5, 0xc4, 0x18}};
    hr = attachment->SetClientGuid(client);
    if (SUCCEEDED(hr)) hr = attachment->SetLocalPath(path.c_str());
    if (SUCCEEDED(hr)) hr = attachment->SetSource(L"https://github.com/");
    if (SUCCEEDED(hr)) hr = attachment->Save();
    attachment->Release();
  }
  CoUninitialize();
  return hr == S_OK;
}
}

OtaWindowsPrepared::OtaWindowsPrepared(std::wstring path, HANDLE handle)
    : path_(std::move(path)), handle_(handle) {}

OtaWindowsPrepared::~OtaWindowsPrepared() {
  if (handle_ && handle_ != INVALID_HANDLE_VALUE) CloseHandle(handle_);
}

std::string OtaWindowsPrepared::Launch(HWND owner) {
  if (attempted_ || !IsWindow(owner) ||
      GetAncestor(GetForegroundWindow(), GA_ROOT) != owner)
    return "notReady";
  attempted_ = true;
  SHELLEXECUTEINFOW info{};
  info.cbSize = sizeof(info);
  info.fMask = SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC;
  info.hwnd = owner;
  info.lpVerb = L"open";
  info.lpFile = path_.c_str();
  // Only request a normal post-install restart. The installer retains
  // its legal review and user confirmation, and Windows retains policy.
  info.lpParameters = L"--restart-after-update";
  const auto folder = std::filesystem::path(path_).parent_path().wstring();
  info.lpDirectory = folder.c_str();
  info.nShow = SW_SHOWNORMAL;
  if (!ShellExecuteExW(&info))
    return GetLastError() == ERROR_CANCELLED ? "cancelled" : "failed";
  if (!info.hProcess) return "failed";
  CloseHandle(info.hProcess);
  // Started, NOT installed. No elevation, silent switches or forced exit.
  return "launched";
}

std::string PrepareOtaWindowsInstaller(
    const std::wstring& path, const std::string& expected_sha256,
    long long expected_bytes, const std::wstring& expected_signer,
    unsigned int major, unsigned int minor, unsigned int patch,
    unsigned int build, std::unique_ptr<OtaWindowsPrepared>& prepared) {
  prepared.reset();
  FileHandle original;
  const auto status = InspectWindowsFile(path, expected_sha256, expected_bytes,
      expected_signer, major, minor, patch, build, false, &original);
  if (status != "compatible") return status;
  try {
    const auto target = std::filesystem::path(path).parent_path() /
        L"Skolary-Setup.exe";
    // Never overwrite another file. Retrying an existing copy requires the
    // same complete validation; it can never substitute another executable.
    if (!CopyFileW(path.c_str(), target.c_str(), TRUE)) {
      const auto error = GetLastError();
      if (error != ERROR_FILE_EXISTS && error != ERROR_ALREADY_EXISTS)
        return "unavailable";
      const auto existing = InspectWindowsFile(target.wstring(), expected_sha256,
          expected_bytes, expected_signer, major, minor, patch, build, true, nullptr);
      if (existing != "compatible") return existing;
    }
    if (!NoLinks(target) || !ApplyAttachmentPolicy(target.wstring()))
      return "unavailable";
    FileHandle locked;
    const auto checked = InspectWindowsFile(target.wstring(), expected_sha256,
        expected_bytes, expected_signer, major, minor, patch, build, true, &locked);
    if (checked != "compatible") return checked;
    prepared.reset(new OtaWindowsPrepared(target.wstring(), locked.release()));
    return "compatible";
  } catch (...) {
    return "unavailable";
  }
}
