// Linked only into a standalone test executable. Replace libcanberra with
// counters so CI validates the sound lifecycle without playing audible alarms.
#include "reminders.h"

#include <cassert>

namespace {
int played = 0;
int stopped = 0;

void pump(guint milliseconds) {
  g_autoptr(GMainLoop) loop = g_main_loop_new(nullptr, false);
  g_timeout_add(milliseconds, [](gpointer data) -> gboolean {
    g_main_loop_quit(static_cast<GMainLoop*>(data));
    return false;
  }, loop);
  g_main_loop_run(loop);
}
}  // namespace

struct ca_context {};
int ca_context_create(ca_context** context) {
  *context = new ca_context;
  return 0;
}
int ca_context_destroy(ca_context* context) {
  delete context;
  return 0;
}
int ca_context_playing(ca_context*, uint32_t, int* playing) {
  *playing = 0;
  return 0;
}
int ca_context_play(ca_context*, uint32_t, ...) {
  ++played;
  return 0;
}
int ca_context_cancel(ca_context*, uint32_t) {
  ++stopped;
  return 0;
}

int main(int argc, char** argv) {
  assert(argc == 4);
  g_autoptr(GDBusConnection) bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
  const std::string at = "2026-12-24T15:07:00.000";
  int snoozed = 0;
  std::map<std::string, int> closed;
  int errors = 0;
  auto event = [&](const char* method, const std::string& id, const std::string& original) {
    assert(original == at);
    if (g_str_equal(method, "stopped")) {
      ++closed[id];
      return;
    }
    if (g_str_equal(method, "soundFallback")) {
      assert(id == "bad");
      ++errors;
      return;
    }
    assert(g_str_equal(method, "snooze"));
    assert(id == "6" && original == at);
    assert(stopped == 4);
    ++snoozed;
  };
  auto service = std::make_shared<Reminders>(bus, event, 1);
  assert(service->available());
  int deliveries = 0;
  auto done = [&deliveries](bool ok, bool fallback) {
    assert(ok && !fallback);
    ++deliveries;
  };
  service->show("1", "notice", "会议 & 练习", false, done, at, 10, argv[3]);
  service->show("2", "early", "会议 & 练习", true, done, at, 5);
  service->cancel("2");
  pump(300);
  assert(deliveries == 2 && played == 0);
  service->cancel("1");
  service->show("3", "action", "会议 & 练习", true, done, at, 30);
  pump(400);
  assert(played == 1 && stopped == 1);
  service->show("4", "dismiss", "会议 & 练习", true, done, at, 99);
  pump(400);
  assert(played == 2 && stopped == 2);
  service->show("5", "timeout", "会议 & 练习", true, done, at);
  pump(1500);
  assert(played == 3 && stopped == 3 && deliveries == 5);
  assert(closed["3"] == 1 && closed["4"] == 1 && closed["5"] == 0);
  service->cancel("5");
  assert(closed["5"] == 1);
  // A delayed action for the superseded instance must not snooze its replacement.
  service->show("6", "replace", "会议 & 练习", true, done, "obsolete");
  service->show("6", "snooze", "会议 & 练习", true, done, at, 15);
  pump(500);
  assert(played == 4 && stopped == 4 && deliveries == 7 && snoozed == 1);
  assert(closed["6"] == 0);

  // Decode actual silent WAV and MP3 files through a clocked fake audio sink.
  service->show("wav", "wav", "会议 & 练习", true, done, at, 10, argv[1], true);
  pump(300);
  service->show("mp3", "mp3", "会议 & 练习", true, done, at, 10, argv[2]);
  pump(400);
  service->cancel("mp3");
  pump(850);
  assert(played == 4 && closed["wav"] == 1 && closed["mp3"] == 1);
  int fallback_count = 0;
  auto fallback = [&](bool ok, bool used_system) {
    assert(ok && used_system);
    ++fallback_count;
  };
  service->show("missing", "missing", "会议 & 练习", true, fallback, at, 10,
                std::string(argv[1]) + ".gone.wav");
  pump(200);
  service->cancel("missing");
  assert(fallback_count == 1 && played == 5 && closed["missing"] == 1);
  service->show("bad", "bad", "会议 & 练习", true, done, at, 10, argv[3]);
  pump(500);
  service->cancel("bad");
  pump(150);
  assert(errors == 1 && played == 6 && stopped == 6 && closed["bad"] == 1);
  assert(deliveries == 10);
}
