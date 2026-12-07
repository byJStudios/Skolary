// Isolated native inspection fixture. Never launch the candidate installer.
#include "../windows/runner/ota_inspection.h"
#include <iostream>
#include <stdexcept>
int wmain(int argc, wchar_t** argv) {
  if (argc != 8) return 2;
  const std::wstring path=argv[1], wide=argv[2];
  std::string hash; for (const wchar_t c : wide) { if (c > 127) return 2; hash.push_back(static_cast<char>(c)); }
  const long long size=std::stoll(argv[3]);
  const auto major=std::stoul(argv[4]), minor=std::stoul(argv[5]), patch=std::stoul(argv[6]), build=std::stoul(argv[7]);
  auto inspect=[&](const std::string& digest,long long bytes,
                   const std::wstring& pin,unsigned int candidate){
    return InspectOtaWindowsFile(path,digest,bytes,pin,major,minor,patch,candidate);
  };
  int count=0;
  auto check=[&](bool ok,const char* label){
    if(!ok) throw std::runtime_error(label);
    ++count; std::cout<<"PASS "<<label<<std::endl;
  };
  try {
#ifdef SKOLARY_WINDOWS_MANIFEST_TRUST
    check(inspect(hash,size,L"",build)=="compatible","manifest-only exact PE");
    check(inspect(std::string(64,'0'),size,L"",build)=="integrityFailed","wrong digest");
    check(inspect(hash,size+1,L"",build)=="integrityFailed","wrong length");
    check(inspect(hash,size,L"",build==65535?build-1:build+1)=="versionMismatch","wrong embedded build");
#else
    check(inspect(hash,size,L"",build)=="missingPublisher","default remains publisher-required");
#endif
    check(inspect(hash,size,L"invalid",build)=="invalid","malformed configured publisher");
    check(inspect(hash,size,std::wstring(64,L'c'),build)=="signerMismatch","unsigned PE cannot satisfy configured publisher");
    std::cout<<"WINDOWS_MANIFEST_INSPECTION_OK | "<<count<<std::endl;
#ifdef SKOLARY_WINDOWS_MANIFEST_TRUST
    // Exercise normal Windows Attachment Services on an isolated copy.
    // No ShellExecute / Launch, no policy changes.
    std::unique_ptr<OtaWindowsPrepared> prepared;
    const auto status=PrepareOtaWindowsInstaller(path,hash,size,L"",
        major,minor,patch,build,prepared);
    std::cout<<"ATTACHMENT_PREPARATION_STATUS="<<status<<std::endl;
    if(status!="compatible" || !prepared) return 3;
    const auto target=path.substr(0,path.find_last_of(L"\\/")+1)+L"Skolary-Setup.exe";
    HANDLE writer=CreateFileW(target.c_str(),GENERIC_WRITE,FILE_SHARE_READ,
        nullptr,OPEN_EXISTING,0,nullptr);
    const bool locked=writer==INVALID_HANDLE_VALUE;
    if(!locked) CloseHandle(writer);
    check(locked,"prepared setup locked against writes");
    prepared.reset();
    check(PrepareOtaWindowsInstaller(path,hash,size,L"",major,minor,patch,build,prepared)=="compatible" && prepared,
        "retry rechecks exact setup copy under attachment policy");
    prepared.reset();
    std::cout<<"WINDOWS_MANIFEST_PREPARATION_OK | "<<count<<std::endl;
#endif
    return 0;
  }catch(const std::exception& e){std::cerr<<"FAIL "<<e.what()<<std::endl;return 1;}
}
