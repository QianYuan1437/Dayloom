#ifndef RUNNER_RINGTONE_H_
#define RUNNER_RINGTONE_H_

#include <memory>
#include <string>

namespace dayloom {

// Empty means the dialog was cancelled.
std::string PickRingtone();

// One player can be shared by concurrent alarms using the same file.
// Releasing the last reference ends playback.
struct Ringtone {
  static std::shared_ptr<Ringtone> Open(const std::string& path);
  virtual ~Ringtone() = default;
  // Called on the UI thread only while a toast is still active.
  virtual bool Play() = 0;
};

}  // namespace dayloom
#endif  // RUNNER_RINGTONE_H_
