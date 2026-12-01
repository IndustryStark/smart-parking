"""Per-spot occupancy sensors: IR obstacle modules (1 pin) or HC-SR04 ultrasonic (echo + trigger).

Raw readings are noisy, so every spot goes through a median filter (ultrasonic) and a Debouncer:
a new state only counts after it has been stable for `debounce_s`.
"""
import statistics
import threading
import time
from collections import deque


class Debouncer:
    """Report a state change only after `required` consecutive samples agree."""

    def __init__(self, required=10, initial=False):
        self.required = max(1, required)
        self.state = initial
        self._candidate = None
        self._count = 0

    def update(self, sample):
        """Feed one boolean sample. Returns the new state if it changed, else None."""
        sample = bool(sample)
        if sample == self.state:
            self._candidate, self._count = None, 0
            return None
        if sample == self._candidate:
            self._count += 1
        else:
            self._candidate, self._count = sample, 1
        if self._count >= self.required:
            self.state, self._candidate, self._count = sample, None, 0
            return sample
        return None


class SensorBank:
    """Real GPIO sensors. configure(spots) (re)builds devices from the spots table."""

    def __init__(self, on_change, poll_s=0.1, debounce_s=1.0, threshold_m=0.30, max_m=1.5,
                 min_valid_m=0.02, silent_s=5.0, on_problem=None):
        self.on_change = on_change
        self.poll_s, self.debounce_s = poll_s, debounce_s
        self.threshold_m, self.max_m = threshold_m, max_m
        # gpiozero reports 0 cm when no echo comes back (wiring, 3.3 V power, swapped pins). Such readings are
        # ignored instead of counting as "car present"; after `silent_s` without a valid one, on_problem() is told.
        self.min_valid_m, self.silent_s = min_valid_m, silent_s
        self.on_problem = on_problem
        self._entries = {}   # spot_id -> dict(device, kind, deb, window)
        self._lock = threading.RLock()
        self._stop = threading.Event()
        self._thread = None

    def configure(self, spots):
        """(Re)build one device per spot. A spot whose pin cannot be opened is skipped, never fatal:
        returns a list of error texts (empty when every sensor started).

        Each spot's debouncer starts from its saved state (state == 'OCCUPIED'), so a car that left
        while the app was off, or while sensors were being reconfigured, is still reported as gone."""
        from gpiozero import DigitalInputDevice, DistanceSensor  # Pi only
        errors = []
        with self._lock:
            for e in self._entries.values():
                try:
                    e["device"].close()
                except Exception:
                    pass
            self._entries = {}
            for s in spots:
                if s.get("gpio_pin") is None:
                    continue
                label = s.get("name") or f"#{s['id']}"
                try:
                    if s.get("sensor_kind") == "ultrasonic":
                        if s.get("trigger_pin") is None:
                            raise ValueError("ultrasonic sensor needs a trigger pin")
                        dev = DistanceSensor(echo=s["gpio_pin"], trigger=s["trigger_pin"], max_distance=self.max_m)
                        kind = "ultrasonic"
                    else:
                        dev = DigitalInputDevice(s["gpio_pin"], pull_up=True)  # IR modules pull LOW on obstacle
                        kind = "ir"
                except Exception as exc:
                    errors.append(f"spot {label} (GPIO{s['gpio_pin']}): {exc}")
                    continue
                self._entries[s["id"]] = dict(
                    device=dev, kind=kind, window=deque(maxlen=5), name=label, spot_id=s["id"],
                    last_valid=time.monotonic(), silent=False,
                    deb=Debouncer(max(1, round(self.debounce_s / self.poll_s)),
                                  initial=s.get("state") == "OCCUPIED"))
        if self._thread is None:
            self.start()
        for err in errors:
            print("sensor not started:", err)
        return errors

    def start(self):
        self._thread = threading.Thread(target=self._loop, name="spot-sensors", daemon=True)
        self._thread.start()

    def stop(self):
        self._stop.set()
        if self._thread:
            self._thread.join(timeout=2)
        with self._lock:
            for e in self._entries.values():
                e["device"].close()
            self._entries = {}

    def _sample(self, e):
        """True / False = car present / absent; None = no valid reading this time (state is left alone)."""
        if e["kind"] == "ir":
            return bool(e["device"].is_active)  # active = pin LOW = obstacle seen
        d = e["device"].distance  # metres
        now = time.monotonic()
        if d is None or d < self.min_valid_m:
            if not e["silent"] and now - e["last_valid"] >= self.silent_s:
                e["silent"] = True
                self._problem(e, f"Spot {e['name']}: ultrasonic sensor is not answering (no echo). Check that "
                                 "GPIO pin = ECHO and trigger pin = TRIG, VCC is 5 V, and the ECHO divider and GND.")
            return None
        e["last_valid"] = now
        if e["silent"]:
            e["silent"] = False
            self._problem(e, f"Spot {e['name']}: ultrasonic sensor is answering again.")
        e["window"].append(d)
        return statistics.median(e["window"]) < self.threshold_m

    def _problem(self, e, message):
        print(message)
        if self.on_problem:
            try:
                self.on_problem(e.get("spot_id"), message)
            except Exception as exc:
                print("sensor problem handler error:", exc)

    def _loop(self):
        while not self._stop.is_set():
            with self._lock:
                items = list(self._entries.items())
            for spot_id, e in items:
                try:
                    sample = self._sample(e)
                    if sample is None:
                        continue
                    changed = e["deb"].update(sample)
                except Exception as exc:
                    print("sensor error on spot", spot_id, exc)
                    continue
                if changed is not None:
                    try:
                        self.on_change(spot_id, changed)
                    except Exception as exc:
                        print("sensor handler error:", exc)
            time.sleep(self.poll_s)


class MockSensorBank:
    def __init__(self, on_change):
        self.on_change = on_change

    def configure(self, spots):
        return []

    def start(self):
        pass

    def stop(self):
        pass

    def set(self, spot_id, occupied):
        """Simulate a car arriving at / leaving a spot."""
        return self.on_change(int(spot_id), bool(occupied))
