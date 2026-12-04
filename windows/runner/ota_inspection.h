#ifndef RUNNER_OTA_INSPECTION_H_
#define RUNNER_OTA_INSPECTION_H_

#include <windows.h>
#include <memory>
#include <string>

std::string InspectOtaWindowsFile(const std::wstring& path,
                                 const std::string& expected_sha256,
                                 long long expected_bytes,
                                 const std::wstring& expected_signer,
                                 unsigned int major, unsigned int minor,
                                 unsigned int patch, unsigned int build);

// Holds an exact reverified, read-locked .exe until normal Windows handoff.
class OtaWindowsPrepared {
 public:
  OtaWindowsPrepared(const OtaWindowsPrepared&) = delete;
  OtaWindowsPrepared& operator=(const OtaWindowsPrepared&) = delete;
  ~OtaWindowsPrepared();
  std::string Launch(HWND owner);

 private:
  OtaWindowsPrepared(std::wstring path, HANDLE handle);
  std::wstring path_;
  HANDLE handle_;
  bool attempted_ = false;
  friend std::string PrepareOtaWindowsInstaller(
      const std::wstring&, const std::string&, long long, const std::wstring&,
      unsigned int, unsigned int, unsigned int, unsigned int,
      std::unique_ptr<OtaWindowsPrepared>&);
};

// Read-only verification of the signed source, followed by a private copy
// and Windows attachment-policy check. Does not execute any file.
std::string PrepareOtaWindowsInstaller(
    const std::wstring& path, const std::string& expected_sha256,
    long long expected_bytes, const std::wstring& expected_signer,
    unsigned int major, unsigned int minor, unsigned int patch,
    unsigned int build, std::unique_ptr<OtaWindowsPrepared>& prepared);

#endif
