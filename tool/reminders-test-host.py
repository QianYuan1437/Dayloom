"""Isolated freedesktop notification server for the Linux runner tests."""
import subprocess
import sys

import dbus
import dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib


SERVICE = "org.freedesktop.Notifications"


class Host(dbus.service.Object):
    def __init__(self, bus):
        super().__init__(bus, "/org/freedesktop/Notifications")
        self.received = []
        self.closed = set()

    @dbus.service.signal(SERVICE, signature="us")
    def ActionInvoked(self, notification, action):
        pass

    @dbus.service.signal(SERVICE, signature="uu")
    def NotificationClosed(self, notification, reason):
        pass

    @dbus.service.method(SERVICE, in_signature="susssasa{sv}i", out_signature="u")
    def Notify(self, name, replaces, icon, title, body, actions, hints, timeout):
        assert name == "Dayloom"
        assert icon == hints["desktop-entry"] == "io.github.qianyuan1437.dayloom"
        assert body == "会议 &amp; 练习"
        if title == "notice":
            assert not actions and timeout == -1 and hints["urgency"] == 1
        else:
            minutes = {"early": 5, "action": 30, "snooze": 15}.get(title, 10)
            assert list(actions) == [
                "snooze", f"稍后提醒（{minutes} 分钟）", "stop", "停止响铃"
            ]
            assert hints["urgency"] == 2 and hints["suppress-sound"]
        self.received.append(str(title))
        number = len(self.received)
        if title == "action":
            GLib.timeout_add(80, self.ActionInvoked, number, "stop")
        if title == "dismiss":
            GLib.timeout_add(80, self.NotificationClosed, number, 2)
        if title != "timeout":
            # Stale and duplicate actions should be harmless. Only "snooze"
            # has a current, actionable alarm at this point.
            GLib.timeout_add(140, self.ActionInvoked, number, "snooze")
        if title == "snooze":
            GLib.timeout_add(200, self.ActionInvoked, number, "snooze")
        return number

    @dbus.service.method(SERVICE, in_signature="u")
    def CloseNotification(self, notification):
        self.closed.add(self.received[notification - 1])
        self.NotificationClosed(notification, 3)


DBusGMainLoop(set_as_default=True)
bus = dbus.SessionBus()
name = dbus.service.BusName(SERVICE, bus)
host = Host(bus)
loop = GLib.MainLoop()
child = subprocess.Popen([sys.argv[1]])
GLib.timeout_add(50, lambda: True if child.poll() is None else loop.quit())
loop.run()
assert child.returncode == 0
assert host.closed == {"notice", "action", "early", "timeout", "replace", "snooze"}, host.closed
assert host.received == ["notice", "early", "action", "dismiss", "timeout", "replace", "snooze"]
print("Notification delivery, cancellation, stop, dismissal, timeout and snooze passed.")
