#include "reminders.h"

#include <utility>
#include <vector>

namespace {
constexpr char kService[] = "org.freedesktop.Notifications";
constexpr char kPath[] = "/org/freedesktop/Notifications";
constexpr guint kPlayback = 1;
}  // namespace

Reminders::Reminders(GDBusConnection* bus, EventHandler event, guint ring_seconds)
    : event_(std::move(event)), ring_seconds_(ring_seconds) {
  if (!bus) return;
  proxy_ = g_dbus_proxy_new_sync(bus, G_DBUS_PROXY_FLAGS_DO_NOT_LOAD_PROPERTIES,
                                 nullptr, kService, kPath, kService,
                                 nullptr, nullptr);
  if (!proxy_) return;
  g_signal_connect(proxy_, "g-signal",
      G_CALLBACK(+[](GDBusProxy*, const gchar*, const gchar* name,
                     GVariant* params, gpointer data) {
        static_cast<Reminders*>(data)->signal(name, params);
      }), this);
  // A restarted notification server can reuse the old numeric IDs.
  g_signal_connect_swapped(proxy_, "notify::g-name-owner",
      G_CALLBACK(+[](Reminders* self, GParamSpec*, GObject*) {
        self->clear();
      }), this);
}

Reminders::~Reminders() {
  clear(false);
  if (sound_) ca_context_destroy(sound_);
  if (proxy_) {
    g_signal_handlers_disconnect_by_data(proxy_, this);
    g_object_unref(proxy_);
  }
}

bool Reminders::available() const {
  if (!proxy_) return false;
  g_autofree gchar* owner = g_dbus_proxy_get_name_owner(proxy_);
  if (!owner) return false;
  // GNOME may be running a healthy notification daemon while the user has
  // specifically blocked Dayloom. Respect that switch for the alarm too.
  const char* desktop = g_getenv("XDG_CURRENT_DESKTOP");
  if (!desktop || !g_strrstr(desktop, "GNOME")) return true;
  auto source = g_settings_schema_source_get_default();
  if (!source) return true;
  g_autoptr(GSettingsSchema) schema = g_settings_schema_source_lookup(
      source, "org.gnome.desktop.notifications.application", TRUE);
  if (!schema || !g_settings_schema_has_key(schema, "enable")) return true;
  g_autofree gchar* slug = g_ascii_strdown(APPLICATION_ID, -1);
  g_strdelimit(slug, ".", '-');
  g_autofree gchar* path = g_strdup_printf(
      "/org/gnome/desktop/notifications/application/%s/", slug);
  g_autoptr(GSettings) settings = g_settings_new_full(schema, nullptr, path);
  return g_settings_get_boolean(settings, "enable");
}

void Reminders::show(const std::string& key, const char* title, const char* body,
                     bool ring, Completion done, const std::string& at,
                     gint64 minutes, const std::string& sound_path, bool test) {
  if (!available()) return done(false, false);
  cancel(key);
  auto item = std::make_shared<Item>();
  items_[key] = item;
  GVariantBuilder hints, actions;
  g_variant_builder_init(&hints, G_VARIANT_TYPE_VARDICT);
  g_variant_builder_init(&actions, G_VARIANT_TYPE_STRING_ARRAY);
  g_variant_builder_add(&hints, "{sv}", "desktop-entry",
                        g_variant_new_string(APPLICATION_ID));
  g_variant_builder_add(&hints, "{sv}", "urgency",
                        g_variant_new_byte(ring ? 2 : 1));
  if (ring) {
    item->sound_path = sound_path;
    item->at = at;
    item->test = test;
    if (event_ && !at.empty()) {
      if (minutes != 5 && minutes != 10 && minutes != 15 && minutes != 30) {
        minutes = 10;
      }
      g_autofree gchar* label = g_strdup_printf(
          "稍后提醒（%d 分钟）", static_cast<int>(minutes));
      g_variant_builder_add(&actions, "s", "snooze");
      g_variant_builder_add(&actions, "s", label);
    }
    g_variant_builder_add(&actions, "s", "stop");
    g_variant_builder_add(&actions, "s", "停止响铃");
    g_variant_builder_add(&hints, "{sv}", "suppress-sound",
                          g_variant_new_boolean(TRUE));
  }
  g_autofree gchar* escaped = g_markup_escape_text(body, -1);
  auto args = g_variant_new("(susssasa{sv}i)", "Dayloom", 0u, APPLICATION_ID,
                            title, escaped, &actions, &hints, ring ? 0 : -1);
  auto pending = new Pending{shared_from_this(), key, item, generation_, ring,
                             std::move(done)};
  g_dbus_proxy_call(proxy_, "Notify", args, G_DBUS_CALL_FLAGS_NONE, 5000,
                    nullptr, sent, pending);
}

void Reminders::sent(GObject* source, GAsyncResult* result, gpointer data) {
  std::unique_ptr<Pending> pending(static_cast<Pending*>(data));
  auto proxy = G_DBUS_PROXY(source);
  g_autoptr(GVariant) reply = g_dbus_proxy_call_finish(proxy, result, nullptr);
  auto self = pending->receiver.lock();
  if (!self) return;
  // Never close a reused ID on a new server on behalf of an older request.
  if (self->generation_ != pending->generation) return pending->done(false, false);
  auto it = self->items_.find(pending->key);
  const bool current = it != self->items_.end() && it->second == pending->item;
  if (!reply || !g_variant_is_of_type(reply, G_VARIANT_TYPE("(u)"))) {
    if (current) self->items_.erase(it);
    return pending->done(false, false);
  }
  g_variant_get(reply, "(u)", &pending->item->id);
  if (!current) {
    // A task was completed, deleted or rescheduled while Notify was in flight.
    g_dbus_proxy_call(proxy, "CloseNotification",
        g_variant_new("(u)", pending->item->id), G_DBUS_CALL_FLAGS_NONE,
        3000, nullptr, nullptr, nullptr);
  } else if (pending->ring) {
    pending->item->until = g_get_monotonic_time() +
                           self->ring_seconds_ * G_TIME_SPAN_SECOND;
    self->update_audio();
  }
  pending->done(true, current && !pending->item->sound_path.empty() &&
                      !self->ringtone_.playing());
}

void Reminders::signal(const gchar* name, GVariant* params) {
  guint id;
  const gchar* action = nullptr;
  if (g_str_equal(name, "ActionInvoked") &&
      g_variant_is_of_type(params, G_VARIANT_TYPE("(us)"))) {
    g_variant_get(params, "(u&s)", &id, &action);
    if (!g_str_equal(action, "stop") && !g_str_equal(action, "snooze")) return;
  } else if (g_str_equal(name, "NotificationClosed") &&
             g_variant_is_of_type(params, G_VARIANT_TYPE("(uu)"))) {
    guint reason;
    g_variant_get(params, "(uu)", &id, &reason);
  } else {
    return;
  }
  if (!id) return;  // No action can refer to a pending Notify request.
  for (auto it = items_.begin(); it != items_.end(); ++it) {
    if (it->second->id != id) continue;
    bool snooze = action && g_str_equal(action, "snooze");
    if (snooze && it->second->at.empty()) return;
    remove(it->first, action != nullptr, snooze);
    return;
  }
}

void Reminders::cancel(const std::string& key) {
  remove(key, true, false);
}

void Reminders::remove(std::string key, bool close, bool snooze) {
  auto it = items_.find(key);
  if (it == items_.end()) return;
  auto item = it->second;
  items_.erase(it);
  if (close && item->id) {
    g_dbus_proxy_call(proxy_, "CloseNotification", g_variant_new("(u)", item->id),
                      G_DBUS_CALL_FLAGS_NONE, 3000, nullptr, nullptr, nullptr);
  }
  update_audio();
  // Consume the action before calling Dart, even if Dart reschedules now.
  if (event_ && item->id && !item->at.empty()) {
    event_(snooze ? "snooze" : "stopped", key, item->at);
  }
}

void Reminders::clear(bool notify) {
  ++generation_;
  decltype(items_) cleared;
  items_.swap(cleared);
  update_audio();
  if (notify && event_) {
    for (const auto& pair : cleared) {
      if (pair.second->id && !pair.second->at.empty()) {
        event_("stopped", pair.first, pair.second->at);
      }
    }
  }
}

void Reminders::update_audio() {
  // Share a single stream. The newest ringing alarm picks the sound; stopping
  // it resumes an older alarm if the two had different choices.
  const Item* latest = nullptr;
  for (const auto& pair : items_) {
    const auto* item = pair.second.get();
    if (item->until && (!latest || latest->until < item->until)) latest = item;
  }
  if (timer_ && latest && playing_path_ == latest->sound_path) return;
  if (timer_) {
    if (ringtone_.playing()) ringtone_.stop();
    else if (sound_) ca_context_cancel(sound_, kPlayback);
    playing_path_.clear();
    if (!latest) {
      g_source_remove(timer_);
      timer_ = 0;
    }
  }
  if (!latest) return;
  if (!timer_) {
    timer_ = g_timeout_add(1000, [](gpointer data) -> gboolean {
      return static_cast<Reminders*>(data)->tick();
    }, this);
  }
  playing_path_ = latest->sound_path;
  if (!playing_path_.empty() && ringtone_.start(playing_path_, [this] {
    play();
    if (!event_) return;
    for (const auto& pair : items_) {
      if (pair.second->until && pair.second->sound_path == playing_path_) {
        event_("soundFallback", pair.first, pair.second->at);
      }
    }
  })) return;
  play();
}

bool Reminders::tick() {
  const auto now = g_get_monotonic_time();
  std::vector<std::string> expired_tests;
  for (auto& pair : items_) {
    if (pair.second->until && pair.second->until <= now) {
      pair.second->until = 0;
      if (pair.second->test) expired_tests.push_back(pair.first);
    }
  }
  update_audio();
  if (timer_ && !ringtone_.playing() && now >= next_play_) play();
  // Real reminders stay actionable in the notification centre after silence.
  for (const auto& key : expired_tests) cancel(key);
  return timer_ != 0;
}

void Reminders::play() {
  // One audio stream even for simultaneous alarms. The notification remains
  // visible in the notification centre if there is no local sound card.
  next_play_ = g_get_monotonic_time() + 3 * G_TIME_SPAN_SECOND;
  if (!sound_ && ca_context_create(&sound_) < 0) return;
  int playing = 0;
  if (ca_context_playing(sound_, kPlayback, &playing) >= 0 && playing) return;
  if (ca_context_play(sound_, kPlayback, CA_PROP_EVENT_ID,
                      "alarm-clock-elapsed", nullptr) < 0) {
    ca_context_play(sound_, kPlayback, CA_PROP_EVENT_ID, "bell", nullptr);
  }
}
