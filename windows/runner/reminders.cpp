#include <windows.h>
#include <NotificationActivationCallback.h>
#include <shellapi.h>
#include <shobjidl.h>
#include <winrt/Windows.Data.Xml.Dom.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.UI.Notifications.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <atomic>
#include <map>
#include <memory>
#include <set>
#include <vector>
#include <string>
#include <string_view>

#include "reminders.h"
#include "ringtone.h"

namespace dayloom {
namespace {
using flutter::EncodableMap;
using flutter::EncodableValue;
using namespace winrt::Windows::UI::Notifications;
using winrt::Windows::Data::Xml::Dom::XmlDocument;

// Match the installed start menu link. Body clicks use the fixed protocol,
// while snooze actions use the app-specific COM class.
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
  std::wstring activator = kActivator;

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
      activator = L"{3033AA75-241E-4737-8" + key.substr(1, 3) + L"-" +
                  key.substr(4) + L"}";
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
  setVolatile(key, L"CustomActivator", id.activator);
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

template <typename T>
T optional(const EncodableMap& data, const char* key) {
  const auto item = data.find(EncodableValue(key));
  if (item != data.end()) {
    if (const auto* value = std::get_if<T>(&item->second)) return *value;
  }
  return T{};
}

struct Alarm {
  std::wstring token;
  std::string at;
  std::string path;
  std::shared_ptr<Ringtone> player;
  EncodableMap data;
  ULONGLONG started = GetTickCount64();
  ULONGLONG missing = 0;
  bool seen = false;
  bool test = false;
  ToastNotification shown{nullptr};
  std::shared_ptr<std::atomic_bool> dismissed;

  void watch(const ToastNotification& toast) {
    // Closing a banner can leave an item in Notification Center. Event
    // callbacks run off the UI thread and outlive the current toast.
    shown = toast;
    dismissed = std::make_shared<std::atomic_bool>(false);
    try {
      shown.Dismissed([flag = dismissed](const auto&, const ToastDismissedEventArgs& args) {
        if (args.Reason() == ToastDismissalReason::UserCanceled) *flag = true;
      });
    } catch (const winrt::hresult_error&) {
      // History monitoring remains available if the shell rejects handlers.
    }
  }
};

// Windows invokes INotificationActivationCallback in the running STA. Keeping
// the COM server in-process avoids exposing a URL or command-line argument
// carrying a calendar id. Portable copies use different class identifiers.
struct AlarmActions : winrt::implements<AlarmActions, IClassFactory,
    INotificationActivationCallback, winrt::non_agile> {
  std::map<std::string, Alarm> active;
  flutter::BinaryMessenger* messenger = nullptr;

  void notify(const char* method, const std::string& id, const std::string& at) {
    if (!messenger) return;
    auto payload = std::make_unique<EncodableValue>(EncodableMap{
        {EncodableValue("id"), EncodableValue(id)},
        {EncodableValue("at"), EncodableValue(at)}});
    flutter::MethodChannel<EncodableValue> channel(
        messenger, "dayloom/reminders", &flutter::StandardMethodCodec::GetInstance());
    channel.InvokeMethod(method, std::move(payload));
  }

  HRESULT STDMETHODCALLTYPE CreateInstance(IUnknown* outer, REFIID iid,
                                           void** result) noexcept override {
    if (!result) return E_POINTER;
    *result = nullptr;
    if (outer) return CLASS_E_NOAGGREGATION;
    return QueryInterface(iid, result);
  }
  HRESULT STDMETHODCALLTYPE LockServer(BOOL) noexcept override { return S_OK; }

  HRESULT STDMETHODCALLTYPE Activate(LPCWSTR app, LPCWSTR argument,
      const NOTIFICATION_USER_INPUT_DATA*, ULONG) noexcept override {
    if (!messenger || !app || identity().app_id != app || !argument) return S_OK;
    try {
      for (auto item = active.begin(); item != active.end(); ++item) {
        if (item->second.token.empty() || item->second.token != argument) continue;
        const auto id = item->first;
        const auto at = item->second.at;
        active.erase(item);  // Stop playback before invoking Flutter.
        notify("snooze", id, at);
        break;
      }
      return S_OK;
    } catch (...) {
      return E_FAIL;
    }
  }
};

struct Registration {
  winrt::com_ptr<AlarmActions> actions = winrt::make_self<AlarmActions>();
  DWORD cookie = 0;
  inline static std::weak_ptr<Registration> current;
  UINT_PTR timer = 0;
  bool polling = false;
  void monitor();
  void poll();

  ~Registration() {
    if (timer) KillTimer(nullptr, timer);
    actions->messenger = nullptr;
    actions->active.clear();
    if (cookie) CoRevokeClassObject(cookie);
  }

  std::wstring newToken() {
    if (!cookie) {
      CLSID clsid{};
      winrt::check_hresult(CLSIDFromString(identity().activator.c_str(), &clsid));
      winrt::check_hresult(CoRegisterClassObject(
          clsid, actions.as<IClassFactory>().get(), CLSCTX_LOCAL_SERVER,
          REGCLS_MULTIPLEUSE, &cookie));
    }
    GUID nonce{};
    winrt::check_hresult(CoCreateGuid(&nonce));
    wchar_t text[39]{};
    StringFromGUID2(nonce, text, ARRAYSIZE(text));
    return std::wstring(L"snooze:") + text;
  }
};

int snoozeMinutes(const EncodableMap& data) {
  const auto it = data.find(EncodableValue("snooze"));
  if (it != data.end()) {
    const auto* minutes = std::get_if<int32_t>(&it->second);
    if (minutes && (*minutes == 5 || *minutes == 15 || *minutes == 30)) {
      return *minutes;
    }
  }
  return 10;
}

ToastNotification buildToast(const Identity& app, const EncodableMap& data,
                             const std::wstring& token, bool custom) {
  const auto ring = field<bool>(data, "ring");
  std::wstring payload = L"<toast activationType=\"protocol\" launch=\"" +
                         app.scheme + L":open\"";
  if (ring) payload += L" scenario=\"alarm\" duration=\"long\"";
  payload += L"><visual><binding template=\"ToastGeneric\">"
             L"<text/><text/></binding></visual>";
  if (ring) {
    payload += L"<actions>";
    if (!token.empty()) {
      payload += L"<action activationType=\"foreground\" arguments=\"" + token +
                 L"\" content=\"" + std::to_wstring(snoozeMinutes(data)) +
                 L" \u5206\u949f\u540e\u63d0\u9192\"/>";
    }
    payload += L"<action activationType=\"system\" "
               L"arguments=\"dismiss\" content=\"\u505c\u6b62\"/></actions>";
    payload += custom ? L"<audio silent=\"true\"/>" :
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

// GetHistory covers title clicks, the system Stop action, and removal from
// Notification Center. Toast.Dismissed alone misses some of these on Win32.
// All polling, COM activation and Dart calls stay on the window's STA.
void Registration::monitor() {
  if (timer) return;
  timer = SetTimer(nullptr, 0, 300, [](HWND, UINT, UINT_PTR key, DWORD) {
    auto self = current.lock();
    if (!self || self->timer != key || self->polling) return;
    self->polling = true;
    try {
      self->poll();
    } catch (...) {
      // Never let an exception escape a Windows timer callback.
    }
    self->polling = false;
  });
}

void Registration::poll() {
  auto& active = actions->active;
  std::vector<std::string> ids;
  for (const auto& [id, alarm] : active) {
    if (alarm.test || alarm.player || alarm.missing) ids.push_back(id);
  }
  if (ids.empty()) {
    KillTimer(nullptr, timer);
    timer = 0;
    return;
  }

  const auto& app = identity();
  std::set<std::wstring> visible;
  ToastNotifier notifier{nullptr};
  try {
    notifier = ToastNotificationManager::CreateToastNotifier(app.app_id);
    if (enabled(notifier)) {
      for (const auto& toast : ToastNotificationManager::History().GetHistory(app.app_id)) {
        if (toast.Group() == kGroup) visible.emplace(toast.Tag());
      }
    }
  } catch (const winrt::hresult_error&) {
    // Fail closed. Do not play through a disabled or inaccessible notification.
    visible.clear();
  }

  const auto now = GetTickCount64();
  for (const auto& id : ids) {
    auto item = active.find(id);
    if (item == active.end()) continue;
    auto& alarm = item->second;
    const auto tag = label(winrt::to_hstring(id));
    const bool timedOut = now - alarm.started >= 60000;
    const bool dismissed = alarm.dismissed && *alarm.dismissed;
    if (dismissed || !visible.contains(tag) || alarm.missing || timedOut) {
      if (!dismissed && !alarm.seen && now - alarm.started < 1800) continue;
      alarm.player.reset();
      if (timedOut && !alarm.test && !dismissed && visible.contains(tag)) {
        // Keep the normal toast and its snooze token available.
        alarm.shown = nullptr;
        alarm.data.clear();
        alarm.missing = 0;
        continue;
      }
      // A snooze click can remove the toast just before its COM call arrives.
      if (!alarm.missing) alarm.missing = now;
      if (!timedOut && now - alarm.missing < 900) continue;
      const auto at = alarm.at;
      active.erase(item);
      if (timedOut || dismissed) {
        try {
          ToastNotificationManager::History().Remove(tag, kGroup, app.app_id);
        } catch (const winrt::hresult_error&) {
        }
      }
      actions->notify("stopped", id, at);
      continue;
    }

    alarm.seen = true;
    if (alarm.player && !alarm.player->Play()) {
      alarm.player.reset();
      // The file was accessible but failed to decode. Replace only a still
      // visible alarm, never re-post a cancelled or dismissed notification.
      const auto at = alarm.at;
      auto fallback = buildToast(app, alarm.data, alarm.token, false);
      if (alarm.dismissed && *alarm.dismissed) continue;
      if (alarm.test) alarm.watch(fallback);
      notifier.Show(fallback);
      actions->notify("soundFallback", id, at);
    }
  }
}

EncodableValue status(const ToastNotifier& notifier, bool fallback) {
  return EncodableValue(EncodableMap{
      {EncodableValue("soundFallback"), EncodableValue(fallback)},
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
  auto registration = std::make_shared<Registration>();
  registration->actions->messenger = messenger;
  Registration::current = registration;
  channel.SetMethodCallHandler([registration](const auto& call, auto result) {
    try {
      const auto& app = identity();
      const auto& method = call.method_name();
      bool fallback = false;
      if (method == "pickRingtone") {
        const auto path = PickRingtone();
        EncodableMap response;
        if (!path.empty()) response[EncodableValue("path")] = EncodableValue(path);
        result->Success(EncodableValue(response));
        return;
      }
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
        const auto& data = std::get<EncodableMap>(*args);
        const auto& id = field<std::string>(data, "id");
        auto& active = registration->actions->active;
        active.erase(id);
        if (enabled(notifier)) {
          Alarm alarm;
          if (field<bool>(data, "ring")) {
            alarm.test = optional<bool>(data, "test");
            alarm.path = optional<std::string>(data, "soundPath");
            if (alarm.test || !alarm.path.empty()) registration->monitor();
            if (!alarm.path.empty()) {
              if (registration->timer) {
                for (const auto& other : active) {
                  if (other.second.player && other.second.path == alarm.path) {
                    alarm.player = other.second.player;
                    break;
                  }
                }
                if (!alarm.player) alarm.player = Ringtone::Open(alarm.path);
              }
              fallback = !alarm.player;
              if (alarm.player) alarm.data = data;
            }
            try {
              alarm.at = field<std::string>(data, "at");
              if (!alarm.at.empty()) alarm.token = registration->newToken();
            } catch (const winrt::hresult_error&) {
              // Still ring with the system Stop button if COM is unavailable.
            }
          }
          auto toast = buildToast(app, data, alarm.token, alarm.player != nullptr);
          if (alarm.test || alarm.player) alarm.watch(toast);
          notifier.Show(toast);
          if (alarm.test || alarm.player) registration->monitor();
          if (alarm.test || alarm.player || !alarm.token.empty()) {
            active.emplace(id, std::move(alarm));
          }
        }
      } else if (method == "cancel") {
        if (!args || !std::holds_alternative<std::string>(*args)) {
          throw winrt::hresult_invalid_argument();
        }
        const auto& id = std::get<std::string>(*args);
        registration->actions->active.erase(id);
        const auto tag = label(winrt::to_hstring(id));
        ToastNotificationManager::History().Remove(tag, kGroup, app.app_id);
      }
      result->Success(status(notifier, fallback));
    } catch (const winrt::hresult_error& error) {
      result->Error("windows_notification", std::to_string(error.code().value));
    } catch (...) {
      result->Error("windows_notification", "Native notification failed");
    }
  });
}
}  // namespace dayloom
