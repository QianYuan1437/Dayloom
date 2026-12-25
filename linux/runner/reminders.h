#ifndef RUNNER_REMINDERS_H_
#define RUNNER_REMINDERS_H_

#include <canberra.h>
#include <gio/gio.h>

#include <functional>
#include <map>
#include <memory>
#include <string>

// All operations run on the GLib main loop, also while the window is hidden.
class Reminders : public std::enable_shared_from_this<Reminders> {
 public:
  explicit Reminders(GDBusConnection* bus, guint ring_seconds = 60);
  ~Reminders();
  bool available() const;
  void show(const std::string& key, const char* title, const char* body,
            bool ring, std::function<void(bool)> done);
  void cancel(const std::string& key);

 private:
  struct Item {
    guint id = 0;
    gint64 until = 0;
  };
  struct Pending {
    std::weak_ptr<Reminders> receiver;
    std::string key;
    std::shared_ptr<Item> item;
    bool ring;
    std::function<void(bool)> done;
  };

  static void sent(GObject* source, GAsyncResult* result, gpointer data);
  void signal(const gchar* name, GVariant* parameters);
  void play();
  void stop_if_idle();
  void clear();
  bool tick();

  const guint ring_seconds_;
  std::map<std::string, std::shared_ptr<Item>> items_;
  GDBusProxy* proxy_ = nullptr;
  ca_context* sound_ = nullptr;
  guint timer_ = 0;
  gint64 next_play_ = 0;
};

#endif  // RUNNER_REMINDERS_H_
