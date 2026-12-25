#include <windows.h>
#include <shellapi.h>
#include <shobjidl.h>
#include <winrt/Windows.Data.Xml.Dom.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.UI.Notifications.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <string>
#include <string_view>

#include "reminders.h"

namespace dayloom {
namespace {
using flutter::EncodableMap;
using flutter::EncodableValue;
using namespace winrt::Windows::UI::Notifications;
using winrt::Windows::Data::Xml::Dom::XmlDocument;

// Match the installed start menu link. A stub CLSID enables retention in
// Notification Center, while protocol activation handles clicks after exit.
constexpr wchar_t kAppId[] = L"io.github.qianyuan1437.Dayloom";
constexpr wchar_t kScheme[] = L"dayloom-reminder";
constexpr wchar_t kActivator[] = L"{3033AA75-241E-4737-AC81-A86D155AE854}";
constexpr wchar_t kGroup[] = L"calendar";

// Windows toast tags have a 16-character limit. Stable, non-sensitive labels
// keep different events (and different portable installations) independent.
std::wstring label(std::wstring_view name) {
  uint64_t hash = 14695981039346656037ULL;
  for (auto c : name) {
    hash ^= c;
    hash *= 1099511628211ULL;
  }
  wchar_t result[17]{};
  swprintf_s(result, L"%016llx", static_cast<unsigned long long>(hash));
  return result;
}

struct Identity {
  std::wstring executable;
  std::wstring command;
  std::wstring app_id = kAppId;
  std::wstring scheme = kScheme;

  Identity() {
    wchar_t path[32768]{};
    if (!GetModuleFileNameW(nullptr, path, ARRAYSIZE(path))) return;
    executable = path;
    command = L"\"" + executable + L"\"";
    wchar_t installed[32768]{};
    DWORD bytes = sizeof(installed);
    const auto status = RegGetValueW(
        HKEY_CURRENT_USER,
        L"Software\\Classes\\dayloom-reminder\\shell\\open\\command", nullptr,
        RRF_RT_REG_SZ, nullptr, installed, &bytes);
    if (status != ERROR_SUCCESS || _wcsicmp(installed, command.c_str()) != 0) {
      const auto key = label(executable);
      app_id += L".Portable." + key;
      scheme += L"-" + key;
    }
  }
};

const Identity& identity() {
  static const Identity current;
  return current;
}

// Portable apps have no installer or start menu shortcut. Register only
// on first use, under this user's volatile classes, never global defaults.
void setVolatile(const std::wstring& suffix, const wchar_t* field,
                 const std::wstring& value) {
  HKEY key = nullptr;
  const auto path = L"Software\\Classes\\" + suffix;
  winrt::check_win32(RegCreateKeyExW(HKEY_CURRENT_USER, path.c_str(), 0,
      nullptr, REG_OPTION_VOLATILE, KEY_SET_VALUE, nullptr, &key, nullptr));
  const auto bytes = static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t));
  const auto status = RegSetValueExW(key, field, 0, REG_SZ,
      reinterpret_cast<const BYTE*>(value.c_str()), bytes);
  RegCloseKey(key);
  winrt::check_win32(status);
}

void registerPortable(const Identity& id) {
  if (id.app_id == kAppId) return;
  if (id.executable.empty()) throw winrt::hresult_error(E_FAIL);
  const auto key = L"AppUserModelId\\" + id.app_id;
  setVolatile(key, L"DisplayName", L"Dayloom");
  setVolatile(key, L"CustomActivator", kActivator);
  const auto folder = id.executable.substr(0, id.executable.find_last_of(L'\\'));
  setVolatile(key, L"IconUri",
              folder + L"\\data\\flutter_assets\\assets\\dayloom.png");
  setVolatile(id.scheme, nullptr, L"URL:Dayloom");
  setVolatile(id.scheme, L"URL Protocol", L"");
  // No %1 substitution. A URL cannot pass arguments to this executable.
  setVolatile(id.scheme + L"\\shell\\open\\command", nullptr, id.command);
}

template <typename T>
const T& field(const EncodableMap& data, const char* key) {
  const auto it = data.find(EncodableValue(key));
  if (it == data.end() || !std::holds_alternative<T>(it->second)) {
    throw winrt::hresult_invalid_argument();
  }
  return std::get<T>(it->second);
}

winrt::hstring plainText(const std::string& value) {
  std::wstring text(winrt::to_hstring(value));
  std::replace_if(text.begin(), text.end(),
      [](wchar_t c) { return c < 0x20 || c == 0xfffe || c == 0xffff; }, L' ');
  return winrt::hstring(text);
}

ToastNotification buildToast(const Identity& app, const EncodableMap& data) {
  const auto ring = field<bool>(data, "ring");
  std::wstring payload = L"<toast activationType=\"protocol\" launch=\"" +
                         app.scheme + L":open\"";
  if (ring) payload += L" scenario=\"alarm\" duration=\"long\"";
  payload += L"><visual><binding template=\"ToastGeneric\">"
             L"<text/><text/></binding></visual>";
  if (ring) {
    payload += L"<actions><action activationType=\"system\" "
               L"arguments=\"dismiss\" content=\"\u505c\u6b62\"/></actions>"
               L"<audio src=\"ms-winsoundevent:Notification.Looping.Alarm\" "
               L"loop=\"true\"/>";
  }
  payload += L"</toast>";

  XmlDocument doc;
  doc.LoadXml(payload);
  // Treat all fields from the calendar, including synced titles, as text.
  const auto nodes = doc.GetElementsByTagName(L"text");
  nodes.Item(0).InnerText(plainText(field<std::string>(data, "title")));
  nodes.Item(1).InnerText(plainText(field<std::string>(data, "body")));
  ToastNotification toast(doc);
  toast.Group(kGroup);
  toast.Tag(label(winrt::to_hstring(field<std::string>(data, "id"))));
  return toast;
}

// A new app has no entry in Windows notification preferences until its
// first toast. Only this specific result allows an initial delivery attempt.
bool enabled(const ToastNotifier& notifier) {
  try {
    return notifier.Setting() == NotificationSetting::Enabled;
  } catch (const winrt::hresult_error& error) {
    if (error.code().value == HRESULT_FROM_WIN32(ERROR_NOT_FOUND)) return true;
    throw;
  }
}

EncodableValue status(const ToastNotifier& notifier) {
  return EncodableValue(EncodableMap{
      {EncodableValue("notifications"),
       EncodableValue(enabled(notifier))},
      {EncodableValue("exact"), EncodableValue(true)}});
}
}  // namespace

void SetNotificationIdentity() {
  SetCurrentProcessExplicitAppUserModelID(identity().app_id.c_str());
}

void RegisterReminders(flutter::BinaryMessenger* messenger) {
  flutter::MethodChannel<EncodableValue> channel(
      messenger, "dayloom/reminders", &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler([](const auto& call, auto result) {
    try {
      const auto& app = identity();
      const auto& method = call.method_name();
      if (method == "settings") {
        const auto rc = ShellExecuteW(nullptr, L"open", L"ms-settings:notifications",
                                      nullptr, nullptr, SW_SHOWNORMAL);
        if (reinterpret_cast<INT_PTR>(rc) <= 32) throw winrt::hresult_error(E_FAIL);
      } else if (method != "status" && method != "show" && method != "cancel") {
        result->NotImplemented();
        return;
      }
      if (method == "show") registerPortable(app);
      const auto notifier = ToastNotificationManager::CreateToastNotifier(app.app_id);
      const auto* args = call.arguments();
      if (method == "show") {
        if (!args || !std::holds_alternative<EncodableMap>(*args)) {
          throw winrt::hresult_invalid_argument();
        }
        if (enabled(notifier)) {
          notifier.Show(buildToast(app, std::get<EncodableMap>(*args)));
        }
      } else if (method == "cancel") {
        if (!args || !std::holds_alternative<std::string>(*args)) {
          throw winrt::hresult_invalid_argument();
        }
        const auto tag = label(winrt::to_hstring(std::get<std::string>(*args)));
        ToastNotificationManager::History().Remove(tag, kGroup, app.app_id);
      }
      result->Success(status(notifier));
    } catch (const winrt::hresult_error& error) {
      result->Error("windows_notification", std::to_string(error.code().value));
    } catch (...) {
      result->Error("windows_notification", "Native notification failed");
    }
  });
}
}  // namespace dayloom
