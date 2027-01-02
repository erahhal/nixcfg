"""Make RPG Maker VX Ace games in Steam start fullscreen.

They open in a fixed 640x480 window, which is tiny on a 4K screen. The engine
has its own fullscreen mode, set in its F1 menu ("Launch in Full Screen") and
stored in the game's Wine registry once someone confirms that menu. This adds
the same settings where there are none, so turning it off in F1 sticks.

A prefix only exists after the game's first launch, and Wine overwrites its
registry on exit, so wait for a running game to close first.
"""
import glob
import os
import re
import sys
import time

KEY = r"[Software\\Enterbrain\\RGSS3]"
# What the F1 menu writes with everything else at its default.
SETTINGS = KEY + r""" %d
"ButtonAssign"=hex:0b,0c,0d,0e,0f,10,11,12,00,00,0d,0d,0c,0c,0b,0d,0c,00,00,00,\
  0e,0f,10,11,12
"LaunchInFullScreen"=dword:00000001
"PlayMusic"=dword:00000001
"PlaySound"=dword:00000001
"WaitForVsync"=dword:00000000
"""
POLL = float(os.environ.get("POLL", 5))


def read(path):
    with open(path, encoding="utf-8", errors="surrogateescape", newline="") as file:
        return file.read()


def vdf_values(text, key):
    return re.findall(rf'^\s*"{key}"\s*"(.*)"\s*$', text, re.M | re.I)


def registries(steam_roots):
    """Yields (app id, user.reg) of installed games that use the engine."""
    libraries = set(steam_roots)
    for root in steam_roots:
        vdf = f"{root}/steamapps/libraryfolders.vdf"
        if os.path.isfile(vdf):
            libraries.update(vdf_values(read(vdf), "path"))
    for library in sorted(libraries):
        apps = f"{library}/steamapps"
        for manifest in glob.glob(f"{glob.escape(apps)}/appmanifest_*.acf"):
            text = read(manifest)
            app, folder = vdf_values(text, "appid"), vdf_values(text, "installdir")
            if not app or not folder:
                continue
            ini = f"{apps}/common/{folder[0]}/Game.ini"
            if os.path.isfile(ini) and re.search(
                r"^Library=.*RGSS3", read(ini), re.M | re.I
            ):
                yield app[0], f"{apps}/compatdata/{app[0]}/pfx/user.reg"


def is_running(app):
    """Whether Steam's launcher for the game, which waits for Wine, is up."""
    for path in glob.glob("/proc/[0-9]*/cmdline"):
        try:
            with open(path, "rb") as file:
                args = file.read().split(b"\0")
        except OSError:
            continue
        if b"SteamLaunch" in args and f"AppId={app}".encode() in args:
            return True
    return False


def add_settings(registry):
    text = read(registry)
    if KEY.lower() in text.lower():
        return False
    temporary = f"{registry}.fullscreen"
    with open(temporary, "w", encoding="utf-8", errors="surrogateescape",
              newline="") as file:
        file.write(text.rstrip("\n") + "\n\n" + SETTINGS % time.time())
    os.chmod(temporary, os.stat(registry).st_mode & 0o7777)
    os.replace(temporary, registry)
    return True


def main():
    roots = sys.argv[1:]
    while True:
        waiting = False
        for app, registry in registries(roots):
            if is_running(app):
                if not os.path.isfile(registry) or KEY.lower() not in read(registry).lower():
                    waiting = True
            elif os.path.isfile(registry) and add_settings(registry):
                print(f"Set fullscreen for {app}", flush=True)
        if not waiting:
            return
        time.sleep(POLL)


main()
