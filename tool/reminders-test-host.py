"""Isolated freedesktop notification server for the Linux runner tests."""
import subprocess
import sys
import tempfile
import wave
from pathlib import Path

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
        if title in {"notice", "early", "action", "dismiss", "replace", "snooze"}:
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
with tempfile.TemporaryDirectory() as tmp:
    wav = Path(tmp, "日程 ! 'sound'.WAV")
    mp3 = Path(tmp, "闹钟.mp3")
    bad = Path(tmp, "invalid.wav")
    with wave.open(str(wav), "wb") as output:
        output.setparams((1, 2, 44100, 0, "NONE", ""))
        output.writeframes(bytes(8820))
    subprocess.run(["lame", "--silent", wav, mp3], check=True)
    bad.write_bytes(b"invalid audio")
    child = subprocess.Popen([sys.argv[1], wav, mp3, bad])
    GLib.timeout_add(50, lambda: True if child.poll() is None else loop.quit())
    loop.run()
assert child.returncode == 0
assert host.received == [
    "notice", "early", "action", "dismiss", "timeout", "replace", "snooze",
    "wav", "mp3", "missing", "bad",
]
assert host.closed == set(host.received) - {"dismiss"}, host.closed
print("Notifications, alarm controls, WAV/MP3 playback and sound fallback passed.")
