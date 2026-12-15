#!/usr/bin/env python3
"""Behavior of the native session agents against fake D-Bus services.

minimal-usbd (removable drives) and minimal-polkit (authentication agent)
run against a private dbus-daemon that stands in for both the system and the
session bus. This process plays UDisks2, the notification server and
polkitd, plus polkit's helper, rofi, the file manager and the shell's
password dialog. Nothing touches real disks or real passwords.

    python3 tools/session-agents-tests.py BUILD_DIR

BUILD_DIR holds the compiled minimal-usbd and minimal-polkit.
"""
# dbus-next reads D-Bus signatures from string annotations ("a{sv}").
# ruff: noqa: F722, F821
from __future__ import annotations

import asyncio
import logging
import os
import shutil
import signal
import subprocess
import sys
import tempfile
from pathlib import Path

from dbus_next import Message, MessageType, Variant
from dbus_next.aio import MessageBus
from dbus_next.service import ServiceInterface, method
from dbus_next.service import signal as dbus_signal

UDISKS = "/org/freedesktop/UDisks2"
FAILURES: list[str] = []


def check(condition: bool, label: str) -> None:
    if condition:
        print(f"PASS: {label}")
    else:
        print(f"FAIL: {label}")
        FAILURES.append(label)


async def stop(proc: subprocess.Popen) -> int:
    """SIGTERM and wait without blocking the loop: the fakes must keep
    answering (the agent unregisters on its way out)."""
    proc.send_signal(signal.SIGTERM)
    if not await until(lambda: proc.poll() is not None, 5):
        proc.kill()
        proc.wait()
    return proc.returncode


async def until(predicate, timeout: float = 5.0) -> bool:
    loop = asyncio.get_running_loop()
    end = loop.time() + timeout
    while loop.time() < end:
        if predicate():
            return True
        await asyncio.sleep(0.02)
    return predicate()


# --- Fake services ------------------------------------------------------------


class ObjectManager(ServiceInterface):
    def __init__(self, world: "World"):
        super().__init__("org.freedesktop.DBus.ObjectManager")
        self.world = world

    @dbus_signal()
    def InterfacesAdded(self, path, ifaces) -> "oa{sa{sv}}":
        return [path, ifaces]

    @dbus_signal()
    def InterfacesRemoved(self, path, names) -> "oas":
        return [path, names]


class Filesystem(ServiceInterface):
    def __init__(self, world: "World", path: str):
        super().__init__("org.freedesktop.UDisks2.Filesystem")
        self.world, self.path = world, path

    @method()
    def Mount(self, options: "a{sv}") -> "s":
        return self.world.mount(self.path)

    @method()
    def Unmount(self, options: "a{sv}"):
        self.world.unmount(self.path)


class Drive(ServiceInterface):
    def __init__(self, world: "World", path: str):
        super().__init__("org.freedesktop.UDisks2.Drive")
        self.world, self.path = world, path

    @method()
    def PowerOff(self, options: "a{sv}"):
        self.world.calls.append(("PowerOff", self.path))

    @method()
    def Eject(self, options: "a{sv}"):
        self.world.calls.append(("Eject", self.path))


class Notifications(ServiceInterface):
    def __init__(self, world: "World"):
        super().__init__("org.freedesktop.Notifications")
        self.world = world
        self.next_id = 40

    @method()
    def Notify(self, app: "s", replaces: "u", icon: "s", summary: "s", body: "s", actions: "as",
               hints: "a{sv}", timeout: "i") -> "u":
        if replaces:
            nid = replaces
        else:
            self.next_id += 1
            nid = self.next_id
        self.world.notes.append({"id": nid, "replaces": replaces, "app": app, "icon": icon,
                                 "summary": summary, "body": body, "actions": list(actions),
                                 "hints": {k: v.value for k, v in hints.items()}, "timeout": timeout})
        return nid

    @method()
    def CloseNotification(self, nid: "u"):
        self.world.closed.append(nid)

    @dbus_signal()
    def ActionInvoked(self, nid, key) -> "us":
        return [nid, key]

    @dbus_signal()
    def NotificationClosed(self, nid, reason) -> "uu":
        return [nid, reason]


class Authority(ServiceInterface):
    def __init__(self, world: "World"):
        super().__init__("org.freedesktop.PolicyKit1.Authority")
        self.world = world

    @method()
    def RegisterAuthenticationAgent(self, subject: "(sa{sv})", locale: "s", path: "s"):
        sender = self.world.current_sender
        self.world.agents.append({"subject": subject[0], "details": {k: v.value for k, v in subject[1].items()},
                                  "locale": locale, "path": path, "sender": sender})

    @method()
    def UnregisterAuthenticationAgent(self, subject: "(sa{sv})", path: "s"):
        self.world.unregistered.append(path)


class World:
    def __init__(self, root: Path):
        self.root = root
        self.objects: dict[str, dict] = {}
        self.calls: list[tuple] = []
        self.notes: list[dict] = []
        self.closed: list[int] = []
        self.agents: list[dict] = []
        self.unregistered: list[str] = []
        self.current_sender = ""
        self.busy: set[str] = set()
        self.bus: MessageBus | None = None
        self.manager = ObjectManager(self)
        self.exported: dict[str, list] = {}

    def mount(self, path: str) -> str:
        label = self.objects[path]["org.freedesktop.UDisks2.Block"]["IdLabel"].value or "disk"
        where = self.root / "media" / label
        where.mkdir(parents=True, exist_ok=True)
        self.calls.append(("Mount", path))
        self.set_mounts(path, [str(where)])
        return str(where)

    def unmount(self, path: str) -> None:
        self.calls.append(("Unmount", path))
        if path in self.busy:
            from dbus_next.errors import DBusError
            raise DBusError("org.freedesktop.UDisks2.Error.DeviceBusy", "Error unmounting: target is busy")
        self.set_mounts(path, [])

    def set_mounts(self, path: str, mounts: list[str]) -> None:
        value = Variant("aay", [m.encode() + b"\0" for m in mounts])
        self.objects[path]["org.freedesktop.UDisks2.Filesystem"]["MountPoints"] = value
        self.bus.send(Message.new_signal(path, "org.freedesktop.DBus.Properties", "PropertiesChanged",
                                         "sa{sv}as", ["org.freedesktop.UDisks2.Filesystem",
                                                      {"MountPoints": value}, []]))

    def add_drive(self, name: str, vendor="", model="", label="", size=32_000_000_000, auto=True,
                  ignore=False, usage="filesystem", announce=True) -> str:
        drive = f"{UDISKS}/drives/{name}"
        block = f"{UDISKS}/block_devices/{name}1"
        drive_ifaces = {"org.freedesktop.UDisks2.Drive": {
            "Vendor": Variant("s", vendor), "Model": Variant("s", model),
            "Ejectable": Variant("b", False), "CanPowerOff": Variant("b", True),
            "Removable": Variant("b", True)}}
        block_ifaces = {
            "org.freedesktop.UDisks2.Block": {
                "Drive": Variant("o", drive), "IdLabel": Variant("s", label), "IdUsage": Variant("s", usage),
                "Size": Variant("t", size), "HintAuto": Variant("b", auto), "HintIgnore": Variant("b", ignore),
                "HintSystem": Variant("b", False), "CryptoBackingDevice": Variant("o", "/")},
        }
        if usage == "filesystem":
            block_ifaces["org.freedesktop.UDisks2.Filesystem"] = {"MountPoints": Variant("aay", [])}
        self.objects[drive] = drive_ifaces
        self.objects[block] = block_ifaces
        exported = [Drive(self, drive)]
        self.bus.export(drive, exported[0])
        if usage == "filesystem":
            fs = Filesystem(self, block)
            self.bus.export(block, fs)
            exported.append(fs)
        self.exported[name] = exported
        if announce:
            self.manager.InterfacesAdded(drive, drive_ifaces)
            self.manager.InterfacesAdded(block, block_ifaces)
        return block

    def remove_drive(self, name: str) -> None:
        drive = f"{UDISKS}/drives/{name}"
        block = f"{UDISKS}/block_devices/{name}1"
        names = list(self.objects.pop(block).keys())
        self.objects.pop(drive)
        for iface in self.exported.pop(name):
            self.bus.unexport(iface.path if hasattr(iface, "path") else drive, iface)
        self.manager.InterfacesRemoved(block, names)
        self.manager.InterfacesRemoved(drive, ["org.freedesktop.UDisks2.Drive"])


# --- Harness ------------------------------------------------------------------


def start_bus(tmp: Path) -> tuple[subprocess.Popen, str]:
    config = tmp / "bus.conf"
    config.write_text(f"""<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <type>session</type>
  <listen>unix:path={tmp}/bus</listen>
  <auth>EXTERNAL</auth>
  <policy context="default">
    <allow send_destination="*" eavesdrop="true"/>
    <allow eavesdrop="true"/>
    <allow own="*"/>
  </policy>
</busconfig>
""")
    daemon = subprocess.Popen(["dbus-daemon", f"--config-file={config}", "--nofork", "--print-address=1"],
                              stdout=subprocess.PIPE, text=True)
    address = daemon.stdout.readline().strip()
    return daemon, address


async def run_usbd(build: Path, tmp: Path, env: dict) -> None:
    world = World(tmp)
    bus = await MessageBus(bus_address=env["DBUS_SYSTEM_BUS_ADDRESS"]).connect()
    world.bus = bus
    bus.export(UDISKS, world.manager)

    # dbus-next answers GetManagedObjects itself from exported properties;
    # UDisks2 objects carry plain dictionaries here, so answer first.
    def managed_objects(msg: Message):
        if msg.member == "GetManagedObjects" and msg.path == UDISKS:
            return Message.new_method_return(msg, "a{oa{sa{sv}}}", [world.objects])
        return None
    bus.add_message_handler(managed_objects)
    notifications = Notifications(world)
    bus.export("/org/freedesktop/Notifications", notifications)
    await bus.request_name("org.freedesktop.UDisks2")
    await bus.request_name("org.freedesktop.Notifications")

    fm_log = tmp / "fm.log"
    fm = tmp / "fake-fm"
    fm.write_text(f"#!/bin/sh\nprintf '%s\\n' \"$*\" >> '{fm_log}'\n")
    fm.chmod(0o755)

    # Plugged in before login: mounted quietly.
    early = world.add_drive("sda", label="BACKUP", announce=False)
    usbd = subprocess.Popen([str(build / "minimal-usbd"), "--file-manager", str(fm)], env=env)
    try:
        check(await until(lambda: ("Mount", early) in world.calls), "usbd: a drive present at login is mounted")
        await asyncio.sleep(0.3)
        check(not world.notes, "usbd: the login mount stays quiet")

        second = subprocess.run([str(build / "minimal-usbd")], env=env, capture_output=True, text=True,
                                timeout=5)
        check(second.returncode == 0 and "already running" in second.stderr, "usbd: one watcher per session")

        # Hotplug with a label.
        block = world.add_drive("sdb", vendor="SanDisk", model="Ultra", label="SANDISK", size=32_000_000_000)
        check(await until(lambda: ("Mount", block) in world.calls), "usbd: a new drive is mounted")
        check(await until(lambda: len(world.notes) == 1), "usbd: the new drive is announced once")
        note = world.notes[0] if world.notes else {}
        check(note.get("summary") == "SANDISK", "usbd: the card title is the drive's name")
        body = note.get("body", "")
        check(body.endswith("free of 32 GB") and len(body) <= 28,
              f"usbd: the body is short enough for one line ({body!r})")
        check(note.get("actions") == ["default", "", "open", "Open", "eject", "Eject"],
              "usbd: the card has Open and Eject, and a click opens")
        check(note.get("hints", {}).get("suppress-sound") is True, "usbd: no chime on top of the device tone")
        check(note.get("app") == "Storage", "usbd: the kicker reads Storage")
        nid = note.get("id", 0)

        notifications.ActionInvoked(nid, "open")
        mount_path = str(tmp / "media" / "SANDISK")
        check(await until(lambda: fm_log.exists() and mount_path in fm_log.read_text()),
              "usbd: Open shows the drive in the file manager")
        fm_log.unlink()
        notifications.ActionInvoked(nid, "default")
        check(await until(lambda: fm_log.exists() and mount_path in fm_log.read_text()),
              "usbd: clicking the card opens it too")
        notifications.ActionInvoked(nid + 100, "open")  # someone else's card
        await asyncio.sleep(0.2)
        check(fm_log.read_text().count("\n") == 1, "usbd: other cards' actions are ignored")

        # Eject while busy: a clear reason and the buttons stay.
        world.busy.add(block)
        notifications.ActionInvoked(nid, "eject")
        check(await until(lambda: len(world.notes) == 2), "usbd: a busy drive says why it did not eject")
        busy = world.notes[-1] if len(world.notes) > 1 else {}
        check(busy.get("replaces") == nid and "Still in use" in busy.get("body", "")
              and "eject" in busy.get("actions", []), "usbd: the busy message replaces the card and keeps Eject")
        world.busy.discard(block)

        notifications.ActionInvoked(nid, "eject")
        check(await until(lambda: ("PowerOff", "/org/freedesktop/UDisks2/drives/sdb") in world.calls),
              "usbd: Eject unmounts and powers the drive down")
        check(await until(lambda: world.notes[-1].get("body") == "Safe to remove"),
              "usbd: the card then says it is safe to remove")
        check(world.notes[-1].get("replaces") == nid and world.notes[-1].get("actions") == [],
              "usbd: the same card is updated, without buttons")

        # No label: maker and model.
        plain = world.add_drive("sdc", vendor="Kingston", model="DataTraveler 3.0", label="")
        check(await until(lambda: ("Mount", plain) in world.calls), "usbd: an unlabeled drive is mounted")
        check(await until(lambda: world.notes[-1].get("summary") == "Kingston DataTraveler 3.0"),
              "usbd: an unlabeled drive is named by its maker and model")
        plain_id = world.notes[-1]["id"]

        # Unmounted elsewhere (Thunar's eject): the card goes.
        world.set_mounts(plain, [])
        check(await until(lambda: plain_id in world.closed), "usbd: unmounting elsewhere closes the card")

        # Unplugged while mounted: the card goes.
        third = world.add_drive("sdd", label="CARD")
        check(await until(lambda: world.notes[-1].get("summary") == "CARD"), "usbd: an SD card is announced")
        card_id = world.notes[-1]["id"]
        world.remove_drive("sdd")
        check(await until(lambda: card_id in world.closed), "usbd: unplugging closes the card")

        # Never auto-mounted: system-ignored and encrypted volumes.
        count = len([c for c in world.calls if c[0] == "Mount"])
        world.add_drive("sde", label="IGNORED", ignore=True)
        world.add_drive("sdf", label="", usage="crypto")
        world.add_drive("sdg", label="NOAUTO", auto=False)
        await asyncio.sleep(0.4)
        check(len([c for c in world.calls if c[0] == "Mount"]) == count,
              "usbd: ignored, encrypted and non-auto volumes are left alone")
        _ = third
    finally:
        check(await stop(usbd) == 0, "usbd: exits cleanly on SIGTERM")
        bus.disconnect()


class Ui:
    """The shell's password dialog, speaking the agent's line protocol."""

    def __init__(self):
        self.lines: list[list[str]] = []
        self.writer = None

    async def connect(self, path: Path) -> None:
        reader, self.writer = await asyncio.open_unix_connection(str(path))
        asyncio.get_running_loop().create_task(self.read(reader))

    async def read(self, reader) -> None:
        while line := await reader.readline():
            fields = [f.replace("\\t", "\t").replace("\\n", "\n").replace("\\\\", "\\")
                      for f in line.decode().rstrip("\n").split("\t")]
            self.lines.append(fields)

    def send(self, *fields: str) -> None:
        self.writer.write(("\t".join(fields) + "\n").encode())

    def kinds(self) -> list[str]:
        return [line[0] for line in self.lines]

    def close(self) -> None:
        self.writer.close()


async def begin(bus: MessageBus, agent: dict, cookie: str, message="Authentication is required to mount SANDISK",
                uid: int | None = None) -> Message:
    identities = [["unix-user", {"uid": Variant("u", os.getuid() if uid is None else uid)}]]
    return await bus.call(Message(
        destination=agent["sender"], path=agent["path"],
        interface="org.freedesktop.PolicyKit1.AuthenticationAgent", member="BeginAuthentication",
        signature="sssa{ss}sa(sa{sv})",
        body=["org.freedesktop.udisks2.filesystem-mount", message, "drive-removable-media", {}, cookie,
              identities]))


async def run_polkit(build: Path, tmp: Path, env: dict) -> None:
    world = World(tmp)
    bus = await MessageBus(bus_address=env["DBUS_SYSTEM_BUS_ADDRESS"]).connect()
    world.bus = bus
    authority = Authority(world)

    # Remember who calls Register (the agent's unique name).
    def remember(msg: Message):
        if msg.member == "RegisterAuthenticationAgent":
            world.current_sender = msg.sender
        return None
    bus.add_message_handler(remember)
    bus.export("/org/freedesktop/PolicyKit1/Authority", authority)
    await bus.request_name("org.freedesktop.PolicyKit1")

    helper_log = tmp / "helper.log"
    helper = tmp / "fake-helper"
    helper.write_text(f"""#!/bin/sh
read -r cookie
printf 'spawn %s %s\\n' "$1" "$cookie" >> '{helper_log}'
printf 'PAM_PROMPT_ECHO_OFF Password: \\n'
read -r secret
if [ "$secret" = hunter2 ]; then
    printf 'SUCCESS\\n'
else
    printf 'PAM_ERROR_MSG Authentication failure\\nFAILURE\\n' 2>/dev/null
fi
""")
    helper.chmod(0o755)
    rofi_log = tmp / "rofi.log"
    rofi = tmp / "fake-rofi"
    rofi.write_text(f"""#!/bin/sh
for a in "$@"; do printf '%s\\n' "$a"; done > '{rofi_log}'
mode=$(cat '{tmp}/rofi.mode' 2>/dev/null)
[ "$mode" = cancel ] && exit 1
printf 'hunter2\\n'
""")
    rofi.chmod(0o755)

    runtime = tmp / "runtime"
    runtime.mkdir(mode=0o700)
    env = {k: v for k, v in env.items() if k not in ("LC_ALL", "LC_MESSAGES")}
    agent_env = dict(env, XDG_RUNTIME_DIR=str(runtime), XDG_SESSION_ID="7", LANG="en_GB.UTF-8",
                     MINIMAL_POLKIT_HELPER=str(helper), MINIMAL_POLKIT_HELPER_SOCKET=str(tmp / "no-socket"),
                     MINIMAL_POLKIT_ROFI=str(rofi))
    agent_proc = subprocess.Popen([str(build / "minimal-polkit")], env=agent_env)
    sock = runtime / "minimal" / "polkit.sock"
    try:
        check(await until(lambda: world.agents), "polkit: the agent registers with polkitd")
        agent = world.agents[0] if world.agents else {}
        check(agent.get("locale") == "en_GB.UTF-8" and agent.get("path", "").startswith("/org/minimal/"),
              "polkit: registration carries the locale and the agent path")
        check(agent.get("subject") in ("unix-session", "unix-process"), "polkit: registers for this session")
        check(await until(sock.exists) and (sock.stat().st_mode & 0o777) == 0o600,
              "polkit: the shell socket is private")

        ui = Ui()
        await ui.connect(sock)
        await asyncio.sleep(0.1)

        # Wrong, then right.
        call = asyncio.ensure_future(begin(bus, agent, "cookie-1"))
        check(await until(lambda: "PROMPT" in ui.kinds()), "polkit: the shell is asked for the password")
        first = ui.lines[0] if ui.lines else []
        check(first[:1] == ["BEGIN"] and first[2] == "Authentication is required to mount SANDISK"
              and first[3] == os.environ.get("USER", first[3]),
              "polkit: BEGIN carries the message and the user")
        prompt = next((line for line in ui.lines if line[0] == "PROMPT"), [])
        check(prompt[2:] == ["Password: ", "0"], "polkit: the prompt is hidden input")
        sid = prompt[1] if prompt else "0"
        ui.send("RESPOND", sid, "wrong")
        check(await until(lambda: ui.kinds().count("PROMPT") == 2), "polkit: a wrong password asks again")
        check(any(line[0] == "ERROR" and "Wrong password" in line[2] for line in ui.lines),
              "polkit: the shell is told the password was wrong")
        ui.send("RESPOND", sid, "hunter2")
        reply = await asyncio.wait_for(call, 5)
        check(reply.message_type == MessageType.METHOD_RETURN, "polkit: the right password authenticates")
        check(ui.lines[-1][0] == "DONE" and ui.lines[-1][2] == "success", "polkit: the dialog closes on success")
        check("spawn" in helper_log.read_text() and "cookie-1" in helper_log.read_text(),
              "polkit: polkit's helper checks the password with the cookie")

        # Cancel from the dialog.
        ui.lines.clear()
        call = asyncio.ensure_future(begin(bus, agent, "cookie-2"))
        check(await until(lambda: "PROMPT" in ui.kinds()), "polkit: a second request is asked")
        sid = next(line for line in ui.lines if line[0] == "PROMPT")[1]
        ui.send("CANCEL", sid)
        reply = await asyncio.wait_for(call, 5)
        check(reply.message_type == MessageType.ERROR
              and reply.error_name == "org.freedesktop.PolicyKit1.Error.Cancelled",
              "polkit: Cancel in the dialog cancels the request")

        # polkitd cancels (the caller went away).
        ui.lines.clear()
        call = asyncio.ensure_future(begin(bus, agent, "cookie-3"))
        check(await until(lambda: "PROMPT" in ui.kinds()), "polkit: a third request is asked")
        await bus.call(Message(destination=agent["sender"], path=agent["path"],
                               interface="org.freedesktop.PolicyKit1.AuthenticationAgent",
                               member="CancelAuthentication", signature="s", body=["cookie-3"]))
        reply = await asyncio.wait_for(call, 5)
        check(reply.error_name == "org.freedesktop.PolicyKit1.Error.Cancelled"
              and ui.lines[-1][2] == "cancelled", "polkit: polkitd's cancel closes the dialog")

        # Three wrong passwords fail.
        ui.lines.clear()
        call = asyncio.ensure_future(begin(bus, agent, "cookie-4"))
        for attempt in range(3):
            check(await until(lambda: ui.kinds().count("PROMPT") == attempt + 1),
                  f"polkit: attempt {attempt + 1} is asked")
            sid = [line for line in ui.lines if line[0] == "PROMPT"][-1][1]
            ui.send("RESPOND", sid, "nope")
        reply = await asyncio.wait_for(call, 5)
        check(reply.error_name == "org.freedesktop.PolicyKit1.Error.Failed",
              "polkit: three wrong passwords fail the request")

        # Two at once: one dialog at a time, in order.
        ui.lines.clear()
        call_a = asyncio.ensure_future(begin(bus, agent, "cookie-5", message="First"))
        await until(lambda: "PROMPT" in ui.kinds())
        call_b = asyncio.ensure_future(begin(bus, agent, "cookie-6", message="Second"))
        await asyncio.sleep(0.2)
        check([line[2] for line in ui.lines if line[0] == "BEGIN"] == ["First"],
              "polkit: a second request waits for the first")
        ui.send("RESPOND", [line for line in ui.lines if line[0] == "PROMPT"][-1][1], "hunter2")
        await asyncio.wait_for(call_a, 5)
        check(await until(lambda: [line[2] for line in ui.lines if line[0] == "BEGIN"] == ["First", "Second"]
                          and ui.kinds().count("PROMPT") == 2), "polkit: then the second is asked")
        ui.send("RESPOND", [line for line in ui.lines if line[0] == "PROMPT"][-1][1], "hunter2")
        reply = await asyncio.wait_for(call_b, 5)
        check(reply.message_type == MessageType.METHOD_RETURN, "polkit: both succeed")

        # The shell is gone: rofi asks instead.
        ui.close()
        await asyncio.sleep(0.2)
        call = asyncio.ensure_future(begin(bus, agent, "cookie-7", message="Mount <USB> & more"))
        reply = await asyncio.wait_for(call, 8)
        check(reply.message_type == MessageType.METHOD_RETURN, "polkit: without the shell, rofi asks")
        args = rofi_log.read_text().splitlines()
        check("-password" in args and "Mount &lt;USB&gt; &amp; more" in args,
              "polkit: rofi hides the input and shows the escaped message")
        (tmp / "rofi.mode").write_text("cancel")
        reply = await asyncio.wait_for(begin(bus, agent, "cookie-8"), 8)
        check(reply.error_name == "org.freedesktop.PolicyKit1.Error.Cancelled",
              "polkit: Escape in rofi cancels")
        (tmp / "rofi.mode").unlink()

        # A shell that reconnects mid-question gets the question.
        call = asyncio.ensure_future(begin(bus, agent, "cookie-9"))
        await asyncio.sleep(0.3)
        ui = Ui()
        await ui.connect(sock)
        check(await until(lambda: "PROMPT" in ui.kinds()), "polkit: a restarted shell picks up the question")
        ui.send("RESPOND", next(line for line in ui.lines if line[0] == "PROMPT")[1], "hunter2")
        reply = await asyncio.wait_for(call, 5)
        check(reply.message_type == MessageType.METHOD_RETURN, "polkit: and answers it")

        # Another user's identity only (no wheel membership): asked for theirs.
        ui.lines.clear()
        call = asyncio.ensure_future(begin(bus, agent, "cookie-10", uid=0))
        check(await until(lambda: "BEGIN" in ui.kinds()), "polkit: an admin-only request is asked")
        check(ui.lines[0][3] == "root", "polkit: it names the account whose password is needed")
        ui.send("CANCEL", ui.lines[0][1])
        await asyncio.wait_for(call, 5)
        ui.close()
    finally:
        check(await stop(agent_proc) == 0, "polkit: exits cleanly on SIGTERM")
        check(world.unregistered == [agent.get("path")], "polkit: unregisters on exit")
        check(not sock.exists(), "polkit: removes its socket on exit")

    # polkit's socket-activated helper (polkit 124+), no setuid binary.
    socket_log: list[str] = []

    async def serve(reader, writer):
        user = (await reader.readline()).decode().strip()
        cookie = (await reader.readline()).decode().strip()
        socket_log.extend([user, cookie])
        writer.write(b"PAM_PROMPT_ECHO_OFF Password:\\040\n")
        await writer.drain()
        secret = (await reader.readline()).decode().strip()
        writer.write(b"SUCCESS\n" if secret == "hunter2" else b"FAILURE\n")
        await writer.drain()
        writer.close()

    helper_sock = tmp / "agent-helper.socket"
    server = await asyncio.start_unix_server(serve, path=str(helper_sock))
    world.agents.clear()
    agent_env2 = dict(agent_env, MINIMAL_POLKIT_HELPER_SOCKET=str(helper_sock), MINIMAL_POLKIT_HELPER="/nonexistent")
    agent_proc = subprocess.Popen([str(build / "minimal-polkit")], env=agent_env2, stderr=subprocess.PIPE,
                                  text=True)
    try:
        await until(lambda: world.agents)
        agent = world.agents[0]
        await until(sock.exists)
        ui = Ui()
        await ui.connect(sock)
        call = asyncio.ensure_future(begin(bus, agent, "cookie-s"))
        check(await until(lambda: "PROMPT" in ui.kinds()), "polkit: the socket helper prompts")
        prompt = next(line for line in ui.lines if line[0] == "PROMPT")
        check(prompt[2] == "Password: ", "polkit: helper lines are unescaped")
        ui.send("RESPOND", prompt[1], "hunter2")
        reply = await asyncio.wait_for(call, 5)
        check(reply.message_type == MessageType.METHOD_RETURN and socket_log[1:] == ["cookie-s"]
              and socket_log[0] == ui.lines[0][3], "polkit: the socket helper gets the user, then the cookie")
        ui.close()
    finally:
        await stop(agent_proc)
        server.close()

    # Only polkitd may start or cancel a dialog. Real polkitd runs as its own
    # unprivileged user (User=polkitd), like the fake one above: what counts
    # is owning org.freedesktop.PolicyKit1, not uid 0. Everything above ran
    # with the agent's real check, so a non-root polkitd is accepted; another
    # connection on the same bus is not.
    world.agents.clear()
    agent_proc = subprocess.Popen([str(build / "minimal-polkit")], env=agent_env, stderr=subprocess.PIPE,
                                  text=True)
    stranger = await MessageBus(bus_address=env["DBUS_SYSTEM_BUS_ADDRESS"]).connect()
    try:
        check(await until(lambda: world.agents), "polkit: the agent registers again")
        reply = await asyncio.wait_for(begin(stranger, world.agents[0], "cookie-x"), 5)
        check(reply.error_name == "org.freedesktop.DBus.Error.AccessDenied",
              "polkit: a caller that is not polkitd cannot start a dialog")
        reply = await asyncio.wait_for(stranger.call(Message(
            destination=world.agents[0]["sender"], path=world.agents[0]["path"],
            interface="org.freedesktop.PolicyKit1.AuthenticationAgent", member="CancelAuthentication",
            signature="s", body=["cookie-x"])), 5)
        check(reply.error_name == "org.freedesktop.DBus.Error.AccessDenied",
              "polkit: a caller that is not polkitd cannot cancel a dialog")
        call = asyncio.ensure_future(begin(bus, world.agents[0], "cookie-y"))
        await asyncio.sleep(0.3)
        check(not call.done(), "polkit: a non-root polkitd (owner of the bus name) starts a dialog")
        call.cancel()
    finally:
        stranger.disconnect()
        await stop(agent_proc)

    # The shell socket lives in $XDG_RUNTIME_DIR/minimal. A directory someone
    # else could have planted (a symlink, a directory another user owns) must
    # never receive the password dialog.
    world.agents.clear()
    evil = tmp / "evil"
    evil.mkdir(mode=0o755)
    runtime_link = tmp / "runtime-link"
    runtime_link.mkdir(mode=0o700)
    (runtime_link / "minimal").symlink_to(evil)
    agent_proc = subprocess.Popen([str(build / "minimal-polkit")],
                                  env=dict(agent_env, XDG_RUNTIME_DIR=str(runtime_link)),
                                  stderr=subprocess.PIPE, text=True)
    try:
        check(await until(lambda: world.agents), "polkit: a symlinked runtime directory still registers")
        await asyncio.sleep(0.3)
        check(not (evil / "polkit.sock").exists(),
              "polkit: a symlinked runtime directory is refused for the shell socket")
    finally:
        check(await stop(agent_proc) == 0, "polkit: exits cleanly after refusing a symlinked runtime directory")
        check("shell socket" in agent_proc.stderr.read(), "polkit: the refused shell socket is logged")

    # A real directory with wider permissions is tightened to 0700 and used.
    world.agents.clear()
    loose = tmp / "runtime-loose"
    (loose / "minimal").mkdir(parents=True, mode=0o755)
    sock_loose = loose / "minimal" / "polkit.sock"
    agent_proc = subprocess.Popen([str(build / "minimal-polkit")],
                                  env=dict(agent_env, XDG_RUNTIME_DIR=str(loose)))
    try:
        check(await until(lambda: world.agents), "polkit: a pre-existing runtime directory still registers")
        check(await until(sock_loose.exists) and (sock_loose.stat().st_mode & 0o777) == 0o600
              and ((loose / "minimal").stat().st_mode & 0o777) == 0o700,
              "polkit: a pre-existing runtime directory is tightened to 0700")
    finally:
        check(await stop(agent_proc) == 0, "polkit: exits cleanly after tightening the runtime directory")
        check(not sock_loose.exists(), "polkit: removes the socket from the tightened directory")
    bus.disconnect()


async def main() -> int:
    # The fake UDisks2 raises DeviceBusy on purpose; dbus-next logs each one.
    logging.disable(logging.ERROR)
    build = Path(sys.argv[1]).resolve()
    tmp = Path(tempfile.mkdtemp(prefix="minimal-agents."))
    daemon, address = start_bus(tmp)
    env = {k: v for k, v in os.environ.items() if not k.startswith("XDG_")}
    env.update(DBUS_SYSTEM_BUS_ADDRESS=address, DBUS_SESSION_BUS_ADDRESS=address, HOME=str(tmp))
    try:
        await run_usbd(build, tmp, env)
        await run_polkit(build, tmp, env)
    finally:
        daemon.terminate()
        daemon.wait(timeout=5)
        shutil.rmtree(tmp, ignore_errors=True)
    if FAILURES:
        print(f"\n{len(FAILURES)} failure(s)")
        return 1
    print("\nAll session agent checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
