"""Central settings. Everything hardware-related lives here so wiring changes are one-line edits."""
import os

DB_PATH = os.environ.get("PARKING_DB", "parking.db")

# Allocation
RESERVATION_TIMEOUT_S = int(os.environ.get("PARKING_RESERVATION_S", "180"))  # spot held for an arriving car
ENTRANCE_MESSAGE_S = 15  # how long the entrance screen shows an assignment

# Barrier (servo, signal on a PWM-capable pin; power from an EXTERNAL 5 V supply, common ground!)
SERVO_PIN = 12
SERVO_OPEN_ANGLE = 90
SERVO_CLOSED_ANGLE = 0
BARRIER_OPEN_S = 5

# Spot sensors
SENSOR_POLL_S = 0.1
SENSOR_DEBOUNCE_S = 1.0          # a reading must be stable this long before it counts
# Ultrasonic: closer than this = car present. Measure an empty spot with `tools/hwtest.py ultrasonic` and set it
# between that and a parked car, e.g. PARKING_ULTRASONIC_CM=8 in /etc/smartparking.env for a model lot.
ULTRASONIC_THRESHOLD_M = float(os.environ.get("PARKING_ULTRASONIC_CM", "30")) / 100
ULTRASONIC_MAX_M = 1.5
ULTRASONIC_MIN_VALID_M = 0.02    # below the HC-SR04's 2 cm range = no echo (gpiozero then reports 0 cm), not a car
ULTRASONIC_SILENT_S = 5.0        # no valid reading for this long -> logged as a sensor problem

# RGB status LED at the entrance: blue = hold your chip, green = go, red = lot full / chip refused.
# Each colour channel through its own ~330 ohm resistor (common-cathode LED: common leg to GND).
LED_PINS = {"red": 17, "green": 27, "blue": 18}
LED_DENY_S = 3.0                 # how long a refusal / help request blinks

# Two push buttons on a button module powered from 3.3 V (VCC). Its S1 / S2 outputs go HIGH when pressed.
# If your module goes LOW when pressed instead, set PARKING_BUTTONS_ACTIVE_HIGH=0 (tools/hwtest.py buttons shows which).
BUTTONS_ACTIVE_HIGH = os.environ.get("PARKING_BUTTONS_ACTIVE_HIGH", "1").lower() not in ("0", "false", "no")
REPEAT_BUTTON_PIN = 22           # button 1 (S1): show the assigned place again
HELP_BUTTON_PIN = 26             # button 2 (S2): call for help

# Where the entrance sits on the lot map (same grid units as spot x/y)
ENTRANCE_POS = (0.0, 3.0)

# Admin login. Set PARKING_ADMIN_PASSWORD in production; the default is for demos only.
ADMIN_PASSWORD = os.environ.get("PARKING_ADMIN_PASSWORD")
# Applied only when new; a password changed in the admin panel is kept until this pair changes.
# setup.sh --password bumps the version, so it always resets the password.
ADMIN_PASSWORD_VERSION = os.environ.get("PARKING_ADMIN_PASSWORD_VERSION", "")
DEFAULT_ADMIN_PASSWORD = "admin"
