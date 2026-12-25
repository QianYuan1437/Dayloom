#ifndef RUNNER_REMINDERS_H_
#define RUNNER_REMINDERS_H_

#include <flutter/binary_messenger.h>

namespace dayloom {
void SetNotificationIdentity();
void RegisterReminders(flutter::BinaryMessenger* messenger);
}  // namespace dayloom

#endif  // RUNNER_REMINDERS_H_
