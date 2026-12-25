#ifndef RUNNER_RINGTONE_H_
#define RUNNER_RINGTONE_H_

#include <gst/gst.h>

#include <functional>
#include <string>

// A single local file stream shared by alarms. GLib dispatches decoder errors
// and end-of-stream messages on the same main loop as the notification service.
class Ringtone {
 public:
  ~Ringtone() { stop(); }
  bool start(const std::string& path, std::function<void()> failed);
  void stop();
  bool playing() const { return pipeline_ != nullptr; }

 private:
  GstElement* pipeline_ = nullptr;
  guint watch_ = 0;
  std::function<void()> failed_;
};

#endif  // RUNNER_RINGTONE_H_
