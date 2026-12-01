"""Native Android verification of the frontier revision on a disposable emulator.

Requires adb and Pillow. Clears only com.tabara.lasthearth on the selected test
emulator. ANDROID_APK, ANDROID_ADB, ANDROID_SERIAL, ANDROID_ADB_PORT,
ANDROID_REPORT_NAME, ANDROID_COMMAND_TIMEOUT customize the local setup.
"""
from __future__ import annotations
import copy
import shlex
import hashlib
import io
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from xml.etree import ElementTree
from PIL import Image, ImageChops, ImageStat

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = os.environ.get("ANDROID_PACKAGE_ID", "com.tabara.lasthearth")
# Production templates disable Android run-as. Rooted test emulators can inspect
# the very same release APK using its private data directory.
ROOTED_EMULATOR = os.environ.get("ANDROID_TEST_ROOT") == "1"
SAVE_DIRECTORY = f"/data/data/{PACKAGE}/files"
SAVE_FILE = SAVE_DIRECTORY + "/frontier-settlement.json"
APK = Path(os.environ.get("ANDROID_APK", ROOT / "builds/tabara-frontier-v0.14.0.apk"))
OUT = ROOT / "test-results" / Path(os.environ.get("ANDROID_REPORT_NAME", "android-frontier")).name
ADB = os.environ.get("ANDROID_ADB", "adb")
SERIAL = os.environ.get("ANDROID_SERIAL", "emulator-5554")
PORT = os.environ.get("ANDROID_ADB_PORT", "5037")
TIMEOUT = float(os.environ.get("ANDROID_COMMAND_TIMEOUT", "90"))
TAP_DELAY = float(os.environ.get("ANDROID_TAP_DELAY", "3"))
CURRENT_YARDS = {"wood": (4920, 2480), "stone": (5440, 2880)}
checks: list[dict] = []
size = (1280, 720)
started = 0.0
reference = Image.open(ROOT / "assets/frontier/menu.png").convert("RGB").resize((1440, 810))
MENU_REGION = (1100, 100, 1390, 570)
with APK.open("rb") as stream:
    APK_SHA256 = hashlib.file_digest(stream, "sha256").hexdigest()

def adb(*args, binary=False, timeout=None, input_data=None):
    result = subprocess.run([ADB, "-P", PORT, "-s", SERIAL, *map(str, args)],
                            input=input_data, capture_output=True, timeout=timeout or TIMEOUT)
    if result.returncode:
        raise RuntimeError(f"adb {args}: " + result.stderr.decode(errors="replace")[-1200:] + result.stdout.decode(errors="replace")[-1200:])
    return result.stdout if binary else result.stdout.decode().strip()

def check(ok, label):
    checks.append({"label": label, "passed": bool(ok)})
    print(("PASS: " if ok else "FAIL: ") + label, flush=True)
    if not ok:
        raise AssertionError(label)

def screen(name=None):
    global size
    data = adb("exec-out", "screencap", "-p", binary=True, timeout=120)
    image = Image.open(io.BytesIO(data)).convert("RGB")
    size = image.size
    if name:
        (OUT / (name + ".png")).write_bytes(data)
    width, height = size
    scale = min(width / 1440, height / 810)
    left = (width - 1440 * scale) / 2
    top = (height - 810 * scale) / 2
    return image.crop((round(left), round(top), round(left + 1440 * scale), round(top + 810 * scale))).resize((1440, 810))

def menu_matches(image):
    diff = ImageStat.Stat(ImageChops.difference(image.crop(MENU_REGION), reference.crop(MENU_REGION)))
    return sum(diff.mean) / 3 < 20


def wait_for_quickstep():
    # Slow hosted boots can leave the AOSP launcher's ANR over a healthy game.
    # Act only on its focused dialog and Android's actual Wait button.
    windows = adb("shell", "dumpsys", "window", "windows", timeout=15)
    focus = next((line for line in windows.splitlines() if "mCurrentFocus=" in line), "")
    if not re.search(r"Application Not Responding:\s+com\.android\.launcher3(?=[}\s]|$)", focus):
        return False
    dump = adb("shell", "uiautomator", "dump", "/dev/tty", timeout=20)
    hierarchy = re.search(r"<hierarchy\b.*?</hierarchy>", dump, re.S)
    if not hierarchy:
        return False
    for node in ElementTree.fromstring(hierarchy.group()).iter("node"):
        if node.get("resource-id") != "android:id/aerr_wait":
            continue
        bounds = re.fullmatch(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", node.get("bounds", ""))
        if bounds:
            left, top, right, bottom = map(int, bounds.groups())
            screen("launcher-anr-before-wait")
            adb("shell", "input", "tap", (left + right) // 2, (top + bottom) // 2)
            print("HOST: tapped Wait on Android's Quickstep launcher dialog", flush=True)
            return True
    return False


def wait_menu():
    end = time.monotonic() + float(os.environ.get("ANDROID_MENU_TIMEOUT", "300"))
    launcher_recovered = False
    while time.monotonic() < end:
        try:
            frame = screen()
        except subprocess.TimeoutExpired:
            # GPU startup on a software emulator can stall its first screencap.
            continue
        if menu_matches(frame):
            check(True, "Native menu renders the new illustrated landscape")
            expected = os.environ.get("ANDROID_EXPECTED_RASTER")
            if expected:
                check(f"{size[0]}x{size[1]}" == expected,
                      f"Android landscape screenshot matches the requested {expected} raster")
            return
        if not launcher_recovered:
            try:
                launcher_recovered = wait_for_quickstep()
            except (RuntimeError, subprocess.TimeoutExpired, ElementTree.ParseError):
                pass  # Keep waiting for the actual illustrated menu.
        time.sleep(4)
    screen("menu-timeout")
    raise TimeoutError("Native menu did not match the rendered frontier art")

def world_point(x, y, camera):
    center_x, center_y, zoom = camera
    px, py = round((x - center_x) * zoom + 552), round((y - center_y) * zoom + 447)
    if not (0 <= px < 1104 and 84 <= py < 810):
        raise ValueError(f"World point {(x, y)} projects outside the battlefield at {(px, py)} from {camera}")
    return px, py

def physical(x, y):
    width, height = size
    scale = min(width / 1440, height / 810)
    return round((width - 1440 * scale) / 2 + x * scale), round((height - 810 * scale) / 2 + y * scale)

def tap(x, y):
    adb("shell", "input", "tap", *physical(x, y))
    time.sleep(TAP_DELAY)

def launch():
    result = adb("shell", "am", "start", "-W", "-n", PACKAGE + "/com.godot.game.GodotAppLauncher", timeout=180)
    check("Error" not in result, "Android launcher opens the game")
    time.sleep(10)

def save():
    if ROOTED_EMULATOR:
        return json.loads(adb("shell", "cat", SAVE_FILE))
    return json.loads(adb("shell", "run-as", PACKAGE, "cat", "files/frontier-settlement.json"))

def wait_saved_structure(index, kind):
    end = time.monotonic() + 75
    while time.monotonic() < end:
        data = save()
        if len(data["buildings"]) > index and data["buildings"][index] and data["buildings"][index]["kind"] == kind:
            return data
        time.sleep(4)
    raise TimeoutError(f"Missing saved structure {index}: {kind}")

def wait_saved_kind(kind):
    end = time.monotonic() + 75
    while time.monotonic() < end:
        data = save()
        if any(b and b["kind"] == kind for b in data["buildings"]):
            return data
        time.sleep(4)
    raise TimeoutError(f"Missing saved building: {kind}")

def write_save(data):
    # Normal shell protocol works on API 24 as well as modern adbd.
    payload = data if isinstance(data, bytes) else json.dumps(data).encode()
    destination = SAVE_FILE if ROOTED_EMULATOR else "files/frontier-settlement.json"
    temporary = shlex.quote(destination + ".testing")
    inner = "cat > " + temporary + " && mv " + temporary + " " + shlex.quote(destination)
    if ROOTED_EMULATOR:
        owner = adb("shell", "stat", "-c", "%u:%g", SAVE_DIRECTORY)
        adb("shell", "-T", inner, input_data=payload, timeout=120)
        adb("shell", "chown", owner, destination)
        adb("shell", "restorecon", destination)
    else:
        adb("shell", "-T", "run-as " + shlex.quote(PACKAGE) + " sh -c " + shlex.quote(inner),
            input_data=payload, timeout=120)
    if save() != json.loads(payload):
        raise RuntimeError("Test fixture transfer did not preserve the complete save")


def resume_with_touch():
    # Setup actions use the actual Resume button. System Back is tested separately.
    adb("shell", "input", "tap", *physical(720, 505))


def wait_supplies(data, required):
    # Called while paused; all supplies come from production and real kills.
    end = time.monotonic() + 900
    while any(data["resources"][kind] < amount for kind, amount in required.items()):
        print("WAITING FOR SUPPLIES:", data["resources"], "game seconds:", data["elapsed"], flush=True)
        if time.monotonic() >= end:
            raise TimeoutError("Native defender did not earn its paid upgrade supplies")
        resume_with_touch()
        time.sleep(15)
        tap(1338, 43)
        data = save()
    return data


def enable_gesture_navigation():
    adb("shell", "cmd", "overlay", "enable-exclusive", "--category",
        "com.android.internal.systemui.navbar.gestural")
    deadline = time.monotonic() + 20
    while time.monotonic() < deadline:
        if adb("shell", "settings", "get", "secure", "navigation_mode") == "2":
            return
        time.sleep(1)
    raise RuntimeError("Android emulator did not enable system gesture navigation")


def navigation_diagnostics(label):
    # Only preserve evidence about the emulator's focused window and Back routing.
    window = adb("shell", "dumpsys", "window", "displays")
    system_ui = adb("shell", "dumpsys", "activity", "service", "com.android.systemui/.SystemUIService")
    lines = window.splitlines() + system_ui.splitlines()
    markers = ("mCurrentFocus", "navigationBars", "mIsNavBarShownTransiently",
               "mIsBackGestureAllowed", "mExcludeRegion", "mUnrestrictedExcludeRegion",
               "mIsNavBarGestureButtonAllowed", "mIsEnabled", "mGestureLog", "mPredictionLog")
    selected = []
    for i, line in enumerate(lines):
        if any(marker in line for marker in markers):
            selected.append(line)
            if "mGestureLog" in line or "mPredictionLog" in line:
                selected.extend(lines[i + 1:i + 8])
    (OUT / (label + ".txt")).write_text("\n".join(selected) + "\n")


def back_sequence():
    # Target-36 apps receive predictive Back through the Android navigation
    # dispatcher. Inject a gesture from the physical display edge, outside the
    # letterboxed game. Older images also expose Back as a hardware key.
    gesture = int(adb("shell", "getprop", "ro.build.version.sdk")) >= 36
    action = "System Back gesture" if gesture else "Hardware Back"

    def navigate_back(label):
        if gesture:
            # Android's immersive game excludes the hidden system edges. Reveal
            # the system navigation handle, then swipe Back while it is visible.
            width, height = size
            # Start below the right-hand panel; revealing through the playable
            # battlefield can also pan the map while the system bar slides in.
            panel_x = physical(1300, 800)[0]
            adb("shell", "input", "touchscreen", "swipe", panel_x, height - 1,
                panel_x, height * 2 // 3, "175")
            with ThreadPoolExecutor(max_workers=1) as observer:
                insets = observer.submit(adb, "shell", "dumpsys", "window", "displays")
                time.sleep(.25)
                adb("shell", "input", "touchscreen", "swipe", 1, height // 2,
                    width // 4, height // 2, "190")
            transient = [line for line in insets.result().splitlines() if "navigationBars" in line]
            (OUT / (label + "-transient-insets.txt")).write_text("\n".join(transient) + "\n")
        else:
            adb("shell", "input", "keyevent", "4")

    before = save()["elapsed"]
    if gesture:
        navigation_diagnostics("system-back-before")
    navigate_back("system-back-first")
    time.sleep(12)
    if gesture:
        screen("system-back-first")
    navigate_back("system-back-second")
    time.sleep(5)
    after = save()["elapsed"]
    if gesture:
        navigation_diagnostics("system-back-after")
    print(f"BACK CLOCKS: {before} -> {after}", flush=True)
    check(after > before + 0.01, f"{action} resumes the clock before pausing again")
    time.sleep(12)  # Longer than the real-time autosave interval.
    check(save()["elapsed"] == after, f"{action} then keeps combat paused")
    windows = adb("shell", "dumpsys", "window", timeout=60)
    check(any(PACKAGE in line for line in windows.splitlines() if "mCurrentFocus" in line), "Back handling retains the native game activity")
    screen("hardware-back-paused")

def native_checks(back_only=False):
    global started
    OUT.mkdir(parents=True, exist_ok=True)
    started = time.monotonic()
    error = None
    resume_log = os.environ.get("ANDROID_RESUME_WORKSHOP_LOG") if not back_only else None
    prior_segment = None
    try:
        end = time.monotonic() + 1800
        while time.monotonic() < end:
            try:
                if adb("shell", "getprop", "sys.boot_completed", timeout=15) == "1" and adb("shell", "service", "check", "package", timeout=15).endswith(": found"):
                    break
            except (RuntimeError, subprocess.SubprocessError):
                pass
            time.sleep(5)
        else:
            raise TimeoutError("Disposable emulator did not finish booting")
        check(True, "Android boot and package service are ready")
        if int(adb("shell", "getprop", "ro.build.version.sdk")) >= 36:
            enable_gesture_navigation()
        if not back_only and not resume_log:
            installed = adb("install", "--no-incremental", "-r", APK, timeout=300)
            check("Success" in installed, "Frontier APK installs")
            adb("shell", "pm", "clear", PACKAGE)
            try:
                adb("logcat", "-c")
                adb("shell", "settings", "put", "secure", "immersive_mode_confirmations", "confirmed")
            except RuntimeError as problem:
                print("Optional emulator setup:", str(problem)[:250], flush=True)
        else:
            adb("shell", "am", "force-stop", PACKAGE)
        if resume_log:
            previous = Path(resume_log).read_text()
            if any(line.startswith(("FAIL:", "NATIVE ERROR:")) for line in previous.splitlines()):
                raise RuntimeError("Cannot resume a failed segment")
            labels = [line.removeprefix("PASS: ") for line in previous.splitlines() if line.startswith("PASS: ")]
            if "Native touch constructs an operational Workshop" not in labels:
                raise RuntimeError("The previous segment did not reach an operational Workshop")
            package_path = adb("shell", "pm", "path", PACKAGE).splitlines()[0].removeprefix("package:")
            # API 24 adbd can reject sync/pull stat calls for an existing file;
            # exec-out preserves the actual package bytes without that protocol.
            installed_bytes = adb("exec-out", "cat", package_path, binary=True, timeout=300)
            digest = hashlib.sha256(installed_bytes).hexdigest()
            del installed_bytes
            check(digest == APK_SHA256, "Preserved installed APK exactly matches the signed download")
            checks[:0] = [{"label": label, "passed": True} for label in labels]
            (OUT / "previous-segment.log").write_text(previous)
            prior_segment = {"completed_checks": len(labels),
                             "log_sha256": hashlib.sha256(previous.encode()).hexdigest(),
                             "timing": "Interrupted by environment outage; its active duration was not retained"}
        launch()
        wait_menu()
        screen("01-menu")
        tap(260, 462)
        if not resume_log:
            if not back_only:
                screen("02-briefing")
                tap(805, 650)
                time.sleep(5)
                screen("03-initial-mission")
                opening_camera = save()["camera"]
                # Full-height catalogue; selecting and placing hides it until Build structures.
                tap(1194, 218)
                tap(*world_point(*CURRENT_YARDS["wood"], opening_camera))
                image = screen("03a-green-grid-preview")
                wx, wy = world_point(*CURRENT_YARDS["wood"], opening_camera)
                patch = image.crop((wx-60, wy-60, wx+60, wy+60))
                green = sum(g > r*1.2 and g > b*1.15 and g > 75 for r, g, b in patch.getdata())
                check(green > 400, "Native producer preview renders green buildable tiles")
                tap(1338, 43)
                preview_save = save()
                check(len(preview_save["buildings"]) == 1, "Native preview never constructs before confirmation")
                resume_with_touch()
                time.sleep(4)
                tap(1194, 218)
                tap(*world_point(*CURRENT_YARDS["wood"], preview_save["camera"]))
                tap(1273, 685)
                tap(1352, 218)  # Single timber yard returns to the catalogue.
                tap(*world_point(*CURRENT_YARDS["stone"], preview_save["camera"]))
                tap(1273, 685)
                tap(1194, 376)
                tap(*world_point(4480, 2760, preview_save["camera"]))
                tap(1273, 685)
                # Place another tower directly: no catalogue or building selection.
                tap(*world_point(4640, 2760, preview_save["camera"]))
                tap(1273, 685)
                tap(1338, 43)
                before_wall = save()
                check(len(before_wall["buildings"]) == 5, "Native placement constructs two producers and two towers without reopening the tower catalogue")
                before_wall = wait_supplies(before_wall, {"wood": 300, "stone": 660, "gold": 120})
                resume_with_touch()
                time.sleep(4)
                tap(1352, 376)
                start = world_point(4180, 2400, before_wall["camera"])
                finish = world_point(4180, 3200, before_wall["camera"])
                adb("shell", "input", "swipe", *physical(*start), *physical(*finish), "700")
                time.sleep(4)
                screen("03b-wall-preview")
                tap(1338, 43)
                check(len(save()["buildings"]) == 5, "Native wall drag previews without constructing")
                resume_with_touch()
                time.sleep(4)
                tap(1352, 376)
                adb("shell", "input", "swipe", *physical(*start), *physical(*finish), "700")
                time.sleep(4)
                tap(1273, 685)
                screen("03c-wall-built")
            tap(1338, 43)  # Explicit known pause.
            screen("04-built-and-paused")
            data = wait_saved_structure(16, "wall")
            paid_defenses = data
            check(data["version"] == 13 and data["terrain_revision"] == 8 and data["settlement_age"] == 1, "Native mission starts in Wood age on the two-yard terrain")
            for index, kind in [(1, "wood"), (2, "stone"), (3, "arrow"), (4, "arrow")]:
                check(data["buildings"][index]["kind"] == kind, "Native touch constructs " + kind)
                check(len(data["buildings"][index]["pos"]) == 2, "Native save retains " + kind + " world coordinates")
            expected = [CURRENT_YARDS["wood"], CURRENT_YARDS["stone"], (4480,2760), (4640,2760)]
            for index, position in enumerate(expected, 1):
                check(tuple(data["buildings"][index]["pos"]) == position, "Native confirmed building follows the grid at " + str(position))
            for index, y in enumerate(range(2580,3021,40),5):
                building=data["buildings"][index]
                check(building["kind"] == "wall" and tuple(building["pos"]) == (4180,y) and building["wall_size"]==40,
                      "Native wall stroke creates a single-cell joined piece at " + str((4180,y)))
            check(len(data["deposits"]) == 2, "Native mission contains exactly one timber yard and one quarry")
            check(data["elapsed"] > 0 and data["wave"] >= 1, "Native mission advances")
            before = data["elapsed"]
            time.sleep(12)
            check(save()["elapsed"] == before, "Native pause freezes the saved clock beyond autosave interval")
            back_sequence()
            if not back_only:
                wait_supplies(save(), {"wood": 50, "stone": 25, "gold": 15})
                resume_with_touch()
                time.sleep(max(4, TAP_DELAY))
                tap(1194, 218)  # The occupied Woodcutter card centers its real building.
                tap(1273, 584)
                screen("04a-local-producer")
                tap(1273, 763)
                tap(1338, 43)
                local_save = save()
                wood = next(b for b in local_save["buildings"] if b and b["kind"] == "wood")
                stone = next(b for b in local_save["buildings"] if b and b["kind"] == "stone")
                print("LOCAL UPGRADE STATE:", {"wood": wood["level"], "stone": stone["level"], "camera": local_save["camera"]}, flush=True)
                check(local_save["camera"][:2] == wood["pos"],
                      "The occupied Woodcutter card centers its standing producer")
                check(wood["level"] == 2 and stone["level"] == 1,
                      "Native producer upgrade is local and needs no Workshop")
        else:
            # A retained checkpoint can include arbitrary camera motion. The Hall
            # button returns to the actual base before selecting its paid Workshop.
            tap(1194, 43)
            tap(1338, 43)
            base = save()
            workshop = next(b for b in base["buildings"] if b and b["kind"] == "workshop")
            resume_with_touch()
            time.sleep(4)
            tap(1273, 763)
            tap(*world_point(*workshop["pos"], base["camera"]))
            tap(1338, 43)
            checkpoint = save()
            paid_defenses = checkpoint
            check(checkpoint["version"] == 13 and checkpoint["terrain_revision"] == 8,
                  "Resumed checkpoint retains the current save format and map")
            check(checkpoint["tower_tracks"]["arrow_damage"] == 1 and checkpoint["regeneration_level"] == 0,
                  "Resumed checkpoint starts before the remaining paid upgrade tests")
            check(any(b and b["kind"] == "workshop" and b["age"] >= 6 for b in checkpoint["buildings"]),
                  "Resumed checkpoint retains the operational Workshop")
        if not back_only:
            if not resume_log:
                # Add the Workshop using its larger catalogue card and research controls.
                wait_supplies(save(), {"wood": 140, "stone": 100, "gold": 70})
                resume_with_touch()
                time.sleep(4)
                tap(1273, 692)
                tap(*world_point(5200, 2800, local_save["camera"]))
                tap(1273, 685)
                tap(1273, 763)  # Done building, then explicitly select the Workshop.
                tap(*world_point(5200, 2800, local_save["camera"]))
                end = time.monotonic() + 240
                while True:
                    tap(1338, 43)
                    workshop_save = wait_saved_kind("workshop")
                    if next(b for b in workshop_save["buildings"] if b and b["kind"] == "workshop")["age"] >= 6:
                        break
                    if time.monotonic() >= end:
                        raise TimeoutError("Native Workshop did not finish construction")
                    resume_with_touch()
                    time.sleep(8)
                check(True, "Native touch constructs an operational Workshop")
            else:
                workshop_save = save()
            workshop_save = wait_supplies(workshop_save, {"wood": 110, "stone": 70, "gold": 40})
            resume_with_touch()
            time.sleep(4)
            tap(1194, 250)  # Arrow upgrade subject.
            tap(1273, 678)
            tap(1338, 43)
            research_save = save()
            check(research_save["tower_tracks"]["arrow_damage"] == 2 and
                  all(rank == 1 for track, rank in research_save["tower_tracks"].items() if track != "arrow_damage"),
                  "Workshop Arrow damage purchase advances only its damage line")
            screen("04b-workshop-research")
            # Regeneration is a paid global upgrade, with no local repair buttons.
            wait_supplies(save(), {"wood": 120, "stone": 90, "gold": 60})
            resume_with_touch()
            time.sleep(4)
            tap(1352, 330)  # Regeneration is in the same Upgrades list.
            tap(1273, 678)
            tap(1338, 43)
            check(save()["regeneration_level"] == 1, "Native Workshop purchases global automatic Regeneration")
            screen("04c-regeneration")
            wait_supplies(save(), {"wood": 130, "stone": 90, "gold": 50})
            resume_with_touch()
            time.sleep(max(4, TAP_DELAY))
            tap(1194, 43)  # Main hall
            screen("04d-wood-to-stone-preview")
            tap(1273, 678)
            tap(1338, 43)
            retained = save()
            check(retained["settlement_age"] == 2 and retained["tower_tracks"]["arrow_damage"] == 2,
                  "Paid Hall advancement reaches Stone while keeping Arrow damage research")

            adb("shell", "am", "force-stop", PACKAGE)
            # Isolate restore/lifecycle from legitimate destruction during the
            # subsequent UI waits. Economy, buildings, upgrades and time stay.
            retained["enemies"] = []
            retained["spawn_remaining"] = 0
            retained["spawn_clock"] = 30.0
            write_save(retained)
            launch()
            wait_menu()
            screen("05-continue-menu")
            tap(260, 462)
            time.sleep(6)
            tap(1338, 43)
            restored = save()
            check(restored["elapsed"] >= retained["elapsed"], "Cold restart retains elapsed time")
            signature = lambda rows: [(b["kind"], b["pos"]) if b else None for b in rows]
            check(signature(restored["buildings"]) == signature(retained["buildings"]), "Cold restart retains all confirmed structures and coordinates")
            check(restored["tower_tracks"]["arrow_damage"] == 2 and restored["settlement_age"] == 2 and restored["regeneration_level"] == 1,
                  "Cold restart retains instant upgrades and automatic Regeneration")
            screen("06-restored-and-paused")
            # Test camera movement with a real drag; this must not construct anything.
            resume_with_touch()
            time.sleep(4)
            start = physical(700, 350)
            finish = physical(900, 380)
            adb("shell", "input", "swipe", *start, *finish, "650")
            time.sleep(4)
            tap(1338, 43)
            dragged = save()
            check(dragged["camera"][:2] != restored["camera"][:2], "Native one-finger drag moves the camera")
            check(len(dragged["buildings"]) == len(restored["buildings"]), "Native drag creates no accidental building")
            screen("07-panned")
            # Home must save and pause; foreground may recreate the activity.
            resume_with_touch()
            time.sleep(5)
            adb("shell", "input", "keyevent", "3")
            time.sleep(5)
            backgrounded = save()
            check(backgrounded["elapsed"] >= dragged["elapsed"], "Backgrounding persists the current settlement")
            launch()
            image = screen("08-foreground")
            if menu_matches(image):
                tap(260, 462)
                time.sleep(4)
                tap(1338, 43)
            # Clock resumption is checked again, exposing a stuck emulator surface.
            back_sequence()
        if not back_only:
            # Explicit clock-boundary fixture, not a five-minute real campaign claim.
            # No resources are granted; restore the normal native settlement after.
            normal = save()
            try:
                adb("shell", "am", "force-stop", PACKAGE)
                boundary = copy.deepcopy(normal)
                boundary.update(elapsed=299.95, wave=10, boss_intervals=0,
                                spawn_remaining=0, spawn_clock=1.0, enemies=[], victory_seen=False)
                boundary["camera"] = [500.0, 2700.0, 1.0]
                boundary["buildings"][0]["hp"] = 2100.0
                write_save(boundary)
                launch()
                wait_menu()
                tap(260, 462)
                time.sleep(6)
                tap(1338, 43)
                observed = save()
                bosses = [e for e in observed["enemies"] if e["kind"] == "boss"]
                check(observed["boss_intervals"] == 1 and len(bosses) == 1,
                      "Native five-minute boundary spawns exactly one miniboss at the western entrance")
                check(bosses[0]["pos"][0] < 1200 and bosses[0]["hp"] > 1000,
                      "Native miniboss has its own stronger stats and starts on the approach")
                check(observed["buildings"][0]["hp"] > 2100,
                      "Native Regeneration heals the damaged Hall without a repair tap")
                screen("09-miniboss-and-regeneration")
                # Explicit final-boss boundary, followed by an actual tower kill.
                adb("shell", "am", "force-stop", PACKAGE)
                # Both towers can legitimately fall during the later live test.
                # Use the original paid formation for this isolated tower shot.
                final_boundary = copy.deepcopy(paid_defenses)
                final_boundary.update(elapsed=899.95, wave=30, boss_intervals=2, enemies=[],
                                      spawn_remaining=0, spawn_clock=30.0, victory=False, victory_seen=False,
                                      final_boss_id=0, final_boss_defeated=False, legacy_completion=False)
                final_boundary["camera"] = [500.0, 2700.0, 1.0]
                write_save(final_boundary)
                launch()
                wait_menu()
                tap(260, 462)
                time.sleep(6)
                screen("10-final-boss-arrival")
                tap(1338, 43)
                final_observed = save()
                final_bosses = [e for e in final_observed["enemies"] if e.get("mission_boss")]
                check(final_observed["elapsed"] >= 900 and not final_observed["victory"] and len(final_bosses) == 1,
                      "Native final boss enters at fifteen minutes without ending the battle")
                check(final_bosses[0]["id"] == final_observed["final_boss_id"] and final_bosses[0]["max_hp"] > 20000,
                      "Native final boss has a unique identity and much stronger health")
                finish = copy.deepcopy(final_observed)
                arrow = next((b for b in finish["buildings"] if b and b["kind"] == "arrow"), None)
                check(arrow is not None, "The final encounter fixture retains a paid Arrow tower")
                final_actor = copy.deepcopy(final_bosses[0])
                final_actor.update(hp=1.0, pos=[arrow["pos"][0]-240, arrow["pos"][1]],
                                   target=-1, aim=0.0, attacking=False, attack_left=0.0)
                finish["enemies"] = [final_actor]
                finish["spawn_remaining"] = 0
                finish["spawn_clock"] = 30.0
                finish["camera"] = [4840.0, 2800.0, .72]
                for b in finish["buildings"]:
                    if b and b["kind"] == "arrow":
                        b["cooldown"] = 0.0
                    elif b and b["kind"] in ("cannon", "hall"):
                        b["cooldown"] = 20.0
                adb("shell", "am", "force-stop", PACKAGE)
                write_save(finish)
                launch()
                wait_menu()
                tap(260, 462)
                time.sleep(6)
                screen("11-final-boss-victory")
                won = save()
                check(won["victory"] and won["final_boss_defeated"] and won["victory_seen"],
                      "Actual native tower damage kills the final boss and opens victory")
                tap(720, 505)
                time.sleep(4)
                tap(1338, 43)
                check(save()["elapsed"] > won["elapsed"] and save()["victory"],
                      "Native endless survival continues after final-boss victory")

                # Isolated native ability target: high HP and low attack keep the
                # real settlement safe while checking input, damage and recharge.
                # The selected wall was built by the same native drag earlier.
                rain_fixture=copy.deepcopy(paid_defenses)
                rain_fixture.update(enemies=[],spawn_remaining=0,spawn_clock=30.0,rain_cooldown=0.0,arrow_rains=[])
                rain_fixture["camera"]=[4840.0,2800.0,.72]
                # Use a real western wall and isolate the Rain hit from friendly tower fire.
                wall_index, target_wall = min(
                    ((i, b) for i, b in enumerate(rain_fixture["buildings"]) if b and b["kind"] == "wall"),
                    key=lambda row: abs(row[1]["pos"][1] - 2780),
                )
                for i, building in enumerate(rain_fixture["buildings"]):
                    if building and building["kind"] in ("arrow", "cannon"):
                        rain_fixture["buildings"][i] = None
                victim=copy.deepcopy(final_bosses[0])
                victim.update(id=rain_fixture["next_id"],kind="elite",mission_boss=False,boss_rank=0,
                              hp=5000.0,max_hp=5000.0,damage=1.0,speed=86.0,pos=[target_wall["pos"][0]-44, target_wall["pos"][1]],
                              target=wall_index,aim=0.2,anger=wall_index,anger_left=7.0,attacking=False,attack_left=0.0,
                              smash_clock=0.0,smash_left=0.0,smash_center=[0.0,0.0])
                rain_fixture["next_id"]+=1
                rain_fixture["enemies"]=[victim]
                adb("shell","am","force-stop",PACKAGE)
                write_save(rain_fixture)
                launch()
                wait_menu()
                tap(260,462)
                time.sleep(6)
                tap(1338,43)
                current=save()
                rain_target=next(e for e in current["enemies"] if e["id"]==victim["id"])
                print("RAIN TARGET SNAPSHOT:",rain_target["pos"],flush=True)
                tap(720,505)
                tap(391,756)
                tap(*world_point(*rain_target["pos"], current["camera"]))
                screen("12-rain-preview")
                check(save()["rain_cooldown"]==0 and not save()["arrow_rains"],
                      "Native Rain selection and target tap only preview without casting")
                tap(1273,685)
                tap(1338,43)
                cast=save()
                print("RAIN CAST STATE:",{"recharge":cast["rain_cooldown"],"barrages":cast["arrow_rains"],
                      "enemies":[(e["id"],e["hp"],e["pos"]) for e in cast["enemies"]]},flush=True)
                check(cast["rain_cooldown"]>0 and cast["enemies"][0]["hp"]<5000,
                      "Native Rain confirmation starts recharge and damages the real target")
                screen("13-rain-cast")
                adb("shell","am","force-stop",PACKAGE)
                launch()
                wait_menu()
                tap(260,462)
                time.sleep(6)
                tap(1338,43)
                restored_rain=save()
                check(0<restored_rain["rain_cooldown"]<cast["rain_cooldown"],
                      "Native Rain recharge survives a cold restart without resetting")

            finally:
                adb("shell", "am", "force-stop", PACKAGE)
                write_save(normal)
        log = adb("logcat", "-d", "-t", "500", "-v", "brief", timeout=90)
        (OUT / "logcat.txt").write_text(log)
        check(not any(text in log for text in ["FATAL EXCEPTION", "SCRIPT ERROR:", "SHADER ERROR:", "Shader compilation failed"]), "Captured native diagnostics contain no script, shader, or fatal error")
    except BaseException as problem:
        error = str(problem)
        print("NATIVE ERROR:", error, flush=True)
        try:
            diagnostic = save()
            (OUT / "failed-save.json").write_text(json.dumps(diagnostic, indent=2))
            print("FAILED STATE:", {key: diagnostic.get(key) for key in
                  ["elapsed", "resources", "research_levels", "regeneration_level", "boss_intervals", "rain_cooldown", "arrow_rains", "camera"]}, flush=True)
            screen("failed-state")
        except Exception:
            pass
    finally:
        try:
            log = adb("logcat", "-d", "-t", "500", "-v", "brief", timeout=90)
            (OUT / "logcat.txt").write_text(log)
        except Exception as problem:
            print("Diagnostic capture unavailable:", str(problem)[:250], flush=True)
        report = {"passed": error is None and bool(checks) and all(c["passed"] for c in checks),
                  "error": error, "checks": checks, "actual_seconds": time.monotonic() - started,
                  "apk_sha256": APK_SHA256, "mode": "foreground-back" if back_only else ("resumed-native" if resume_log else "full-native"),
                  "prior_segment": prior_segment,
                  "fixtures": "Restore/lifecycle checks clear incoming attackers after paid construction. Boss checks advance saved clocks to 299.95 and 899.95 seconds. The first damages the Hall; the final kill uses the original paid defensive formation, sets final-boss HP to 1 and delays Hall fire to isolate actual Arrow tower damage. Rain reuses its paid wall and a repositioned 5,000-HP elite with one attack damage to isolate targeting, real damage and recharge persistence. No resources are granted. These are transition fixtures, not paid-campaign evidence. The original native settlement is restored" if not back_only else "existing settlement"}
        (OUT / "report.json").write_text(json.dumps(report, indent=2))
        print(json.dumps(report), flush=True)
    return 0 if report["passed"] else 1

def navigation_probe():
    OUT.mkdir(parents=True, exist_ok=True)
    started_at = time.monotonic()
    error = None
    try:
        check("Success" in adb("install", "--no-incremental", "-r", APK, timeout=300),
              "The signed game installs for the Android 16 navigation check")
        adb("shell", "pm", "clear", PACKAGE)
        enable_gesture_navigation()
        adb("shell", "settings", "put", "secure", "immersive_mode_confirmations", "confirmed")
        launch()
        wait_menu()
        tap(260, 462)
        tap(805, 650)
        time.sleep(5)
        tap(1338, 43)
        screen("system-back-paused-baseline")
        back_sequence()
    except Exception as problem:
        error = str(problem) or type(problem).__name__
        print("NAVIGATION ERROR:", error, flush=True)
        screen("failed-state")
    report = {"passed": error is None, "error": error, "checks": checks,
              "actual_seconds": time.monotonic() - started_at, "apk_sha256": APK_SHA256,
              "mode": "Android system navigation"}
    (OUT / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report), flush=True)
    return int(not report["passed"])


if __name__ == "__main__":
    sys.exit(navigation_probe() if "--back-probe" in sys.argv else native_checks())
