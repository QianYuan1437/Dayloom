#ifndef RUNNER_REMINDERS_H_
#define RUNNER_REMINDERS_H_

#include <canberra.h>
#include <gio/gio.h>

#include <functional>
#include <map>
#include <memory>
#include <string>

#include "ringtone.h"

// All operations run on the GLib main loop, also while the window is hidden.
class Reminders : public std::enable_shared_from_this<Reminders> {
 public:
  using EventHandler = std::function<void(const char*, const std::string&,
                                          const std::string&)>;
  using Completion = std::function<void(bool, bool)>;  // Delivered, sound fallback.
  explicit Reminders(GDBusConnection* bus, EventHandler event = {},
                     guint ring_seconds = 60);
  ~Reminders();
  bool available() const;
  void show(const std::string& key, const char* title, const char* body,
            bool ring, Completion done, const std::string& at = {},
            gint64 minutes = 10, const std::string& sound_path = {}, bool test = false);
  void cancel(const std::string& key);

 private:
  struct Item {
    guint id = 0;
    gint64 until = 0;
    std::string at;
    std::string sound_path;
    bool test = false;
  };
  struct Pending {
    std::weak_ptr<Reminders> receiver;
    std::string key;
    std::shared_ptr<Item> item;
    guint generation;
    bool ring;
    Completion done;
  };

  static void sent(GObject* source, GAsyncResult* result, gpointer data);
  void signal(const gchar* name, GVariant* parameters);
  void play();
  void remove(std::string key, bool close, bool snooze);
  void update_audio();
  void clear(bool notify = true);
  bool tick();

  const EventHandler event_;
  const guint ring_seconds_;
  guint generation_ = 0;
  std::map<std::string, std::shared_ptr<Item>> items_;
  GDBusProxy* proxy_ = nullptr;
  ca_context* sound_ = nullptr;
  Ringtone ringtone_;
  std::string playing_path_;
  guint timer_ = 0;
  gint64 next_play_ = 0;
};

#endif  // RUNNER_REMINDERS_H_
