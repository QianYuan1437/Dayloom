#include "ringtone.h"

#include <windows.h>
#include <shcore.h>
#include <shlwapi.h>
#include <shobjidl.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.Core.h>
#include <winrt/Windows.Media.Playback.h>
#include <winrt/Windows.Storage.Streams.h>

#include <atomic>

namespace dayloom {
namespace {
using winrt::Windows::Media::Core::MediaSource;
using winrt::Windows::Media::Playback::MediaPlayer;
using winrt::Windows::Storage::Streams::IRandomAccessStream;

// Pass a read-only local stream to Media Foundation. Do not interpret a
// preference as a URL, command, UNC path, device, or alternate data stream.
const wchar_t* localAudio(const std::wstring& path) {
  if (path.size() < 7 || path[1] != L':' || path[2] != L'\\' ||
      path.find_first_of(L":/", 2) != std::wstring::npos ||
      path.find(L'\0') != std::wstring::npos) return nullptr;
  const auto drive = GetDriveTypeW(path.substr(0, 3).c_str());
  if (drive != DRIVE_FIXED && drive != DRIVE_REMOVABLE) return nullptr;
  for (size_t end = 3; end != std::wstring::npos;) {
    const auto first = end;
    end = path.find(L'\\', first);
    const auto part = path.substr(first, end - first);
    if (part.empty() || part.back() == L'.' || part.back() == L' ') return nullptr;
    const auto attributes = GetFileAttributesW(path.substr(0, end).c_str());
    if (attributes == INVALID_FILE_ATTRIBUTES ||
        (attributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_OFFLINE))) {
      return nullptr;
    }
    if (end == std::wstring::npos) {
      if (attributes & FILE_ATTRIBUTE_DIRECTORY) return nullptr;
      break;
    }
    ++end;
  }
  const auto extension = PathFindExtensionW(path.c_str());
  if (!_wcsicmp(extension, L".mp3")) return L"audio/mpeg";
  if (!_wcsicmp(extension, L".wav")) return L"audio/wav";
  if (!_wcsicmp(extension, L".m4a")) return L"audio/mp4";
  if (!_wcsicmp(extension, L".aac")) return L"audio/aac";
  if (!_wcsicmp(extension, L".flac")) return L"audio/flac";
  return nullptr;
}

struct Player final : Ringtone {
  MediaPlayer player;
  // The MediaPlayer event is raised on a worker thread. It must never
  // access the Flutter messenger, the active alarm table or a dead player.
  std::shared_ptr<std::atomic_bool> failed = std::make_shared<std::atomic_bool>(false);
  ULONGLONG started = 0;
  bool playing = false;

  Player(const std::wstring& path, const wchar_t* type) {
    IRandomAccessStream stream{nullptr};
    winrt::check_hresult(CreateRandomAccessStreamOnFile(path.c_str(), STGM_READ,
        winrt::guid_of<IRandomAccessStream>(), winrt::put_abi(stream)));
    player.CommandManager().IsEnabled(false);
    player.IsLoopingEnabled(true);
    player.MediaFailed([flag = failed](const auto&, const auto&) {
      *flag = true;
    });
    player.Source(MediaSource::CreateFromStream(stream, type));
  }

  bool Play() override {
    try {
      if (*failed) return false;
      if (!started) {
        started = GetTickCount64();
        player.Play();
      }
      if (!playing) {
        using winrt::Windows::Media::Playback::MediaPlaybackState;
        playing = player.PlaybackSession().PlaybackState() == MediaPlaybackState::Playing;
        if (!playing && GetTickCount64() - started > 5000) return false;
      }
      return true;
    } catch (const winrt::hresult_error&) {
      return false;
    }
  }

  ~Player() override {
    try {
      player.Close();
    } catch (const winrt::hresult_error&) {
    }
  }
};
}  // namespace

std::string PickRingtone() {
  auto dialog = winrt::create_instance<IFileOpenDialog>(CLSID_FileOpenDialog);
  const COMDLG_FILTERSPEC audio[] = {
      {L"\u97f3\u9891\u6587\u4ef6 (MP3, WAV, M4A, AAC, FLAC)",
       L"*.mp3;*.wav;*.m4a;*.aac;*.flac"}};
  DWORD options = 0;
  winrt::check_hresult(dialog->GetOptions(&options));
  winrt::check_hresult(dialog->SetOptions(options | FOS_FORCEFILESYSTEM |
      FOS_FILEMUSTEXIST | FOS_PATHMUSTEXIST | FOS_DONTADDTORECENT |
      FOS_NOCHANGEDIR | FOS_NODEREFERENCELINKS));
  winrt::check_hresult(dialog->SetFileTypes(ARRAYSIZE(audio), audio));
  const HRESULT hr = dialog->Show(GetActiveWindow());
  if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) return {};
  winrt::check_hresult(hr);
  winrt::com_ptr<IShellItem> item;
  winrt::check_hresult(dialog->GetResult(item.put()));
  PWSTR buffer = nullptr;
  winrt::check_hresult(item->GetDisplayName(SIGDN_FILESYSPATH, &buffer));
  std::unique_ptr<wchar_t, decltype(&CoTaskMemFree)> result(buffer, CoTaskMemFree);
  const std::wstring path(result.get());
  if (!localAudio(path)) throw winrt::hresult_invalid_argument();
  return winrt::to_string(path);
}

std::shared_ptr<Ringtone> Ringtone::Open(const std::string& path) {
  try {
    const std::wstring file(winrt::to_hstring(path));
    if (const auto type = localAudio(file)) return std::make_shared<Player>(file, type);
  } catch (const winrt::hresult_error&) {
    // A missing codec, inaccessible file or audio device uses the OS alarm.
  }
  return {};
}
}  // namespace dayloom
