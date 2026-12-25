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

int main() {
  g_autoptr(GDBusConnection) bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
  auto service = std::make_shared<Reminders>(bus, 1);
  assert(service->available());
  int deliveries = 0;
  auto done = [&deliveries](bool ok) {
    assert(ok);
    ++deliveries;
  };
  service->show("1", "notice", "会议 & 练习", false, done);
  service->show("2", "early", "会议 & 练习", true, done);
  service->cancel("2");
  pump(300);
  assert(deliveries == 2 && played == 0);
  service->cancel("1");
  service->show("3", "action", "会议 & 练习", true, done);
  pump(400);
  assert(played == 1 && stopped == 1);
  service->show("4", "dismiss", "会议 & 练习", true, done);
  pump(400);
  assert(played == 2 && stopped == 2);
  service->show("5", "timeout", "会议 & 练习", true, done);
  pump(1500);
  assert(played == 3 && stopped == 3 && deliveries == 5);
  service->cancel("5");
  pump(200);
}
