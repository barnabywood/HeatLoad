import Toybox.Activity;
import Toybox.ActivityRecording;
import Toybox.Application;
import Toybox.Attention;
import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Sensor;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

class SaunaLogGarminConnectionListener extends Communications.ConnectionListener {
    function initialize() {
        Communications.ConnectionListener.initialize();
    }

    public function onComplete() as Void {
        Application.Storage.deleteValue("saunaLog.pendingSession");
    }
    public function onError() as Void {}
}

class SaunaLogInputDelegate extends WatchUi.InputDelegate {
    private var _view as SaunaLogGarminView;

    function initialize(view as SaunaLogGarminView) {
        InputDelegate.initialize();
        _view = view;
    }

    // Handle physical keys explicitly. BehaviorDelegate also maps screen taps
    // to Select before onTap, which would lose the user's touch coordinates.
    function onKey(event as WatchUi.KeyEvent) as Boolean {
        var key = event.getKey();
        if (key == WatchUi.KEY_ENTER || key == WatchUi.KEY_START) { return onSelect(); }
        if (key == WatchUi.KEY_DOWN) { return onNextPage(); }
        if (key == WatchUi.KEY_UP) { return onPreviousPage(); }
        if (key == WatchUi.KEY_ESC || key == WatchUi.KEY_LAP) { return onBack(); }
        return false;
    }

    function onSelect() as Boolean {
        _view.selectAction();
        return true;
    }

    function onTap(event as WatchUi.ClickEvent) as Boolean {
        var point = event.getCoordinates();
        _view.touchAction(point[0], point[1]);
        return true;
    }

    function onBack() as Boolean {
        // Let Garmin dismiss the app when the activation screen is showing.
        // Consuming this event there would trap the user on the unlock prompt.
        return _view.backAction();
    }

    function onNextPage() as Boolean {
        _view.moveFocus(1);
        return true;
    }

    function onPreviousPage() as Boolean {
        _view.moveFocus(-1);
        return true;
    }

    function onSwipe(event as WatchUi.SwipeEvent) as Boolean {
        if (!_view.isAuthorized() && (event.getDirection() == WatchUi.SWIPE_DOWN || event.getDirection() == WatchUi.SWIPE_RIGHT)) {
            return onBack();
        }
        if (event.getDirection() == WatchUi.SWIPE_UP || event.getDirection() == WatchUi.SWIPE_LEFT) {
            _view.nextPage();
        } else {
            _view.previousPage();
        }
        return true;
    }
}

// A status acknowledgement must never remove a pending session.
class SaunaLogActivationListener extends Communications.ConnectionListener {
    function initialize() { Communications.ConnectionListener.initialize(); }
    function onComplete() as Void {}
    function onError() as Void {}
}

class SaunaLogGarminView extends WatchUi.View {
    private var _phoneHandler as Method(message as Communications.PhoneAppMessage) as Void;
    private const STATE_LOCKED = -1;
    private const STATE_TYPE = 0;
    private const STATE_TIMER = 1;
    private const STATE_ACTIVE = 2;
    private const STATE_FINISHED = 3;

    private const CYAN = 0x28A8BB;
    private const ORANGE = 0xF15A35;
    private const GREEN = 0x30D158;
    private const MUTED = 0x8A929B;
    private const CARD = 0x171B21;
    private const CARD_EDGE = 0x2B323B;
    private const SAUNA_TEMP_KEY = "sauna.temp.c";
    private const SAUNA_HUMIDITY_KEY = "sauna.humidity";
    private const STEAM_TEMP_KEY = "steam.temp.c";
    private const STEAM_HUMIDITY_KEY = "steam.humidity";
    private const PENDING_SESSION_KEY = "saunaLog.pendingSession";
    private const TEMPERATURE_UNIT_KEY = "sauna.temperature.unit";

    private var _state as Number = STATE_TYPE;
    private var _activityName as String = "Sauna";
    private var _activitySelected as Boolean = false;
    private var _selectedPreset as Number = 1;
    private var _presets as Array<Number> = [300, 600, 900, 1200];
    private var _remaining as Number = 600;
    private var _endTime as Number = 0;
    private var _session as ActivityRecording.Session?;
    private var _timer as Timer.Timer?;
    private var _heartRate as Numeric?;
    private var _averageHeartRate as Numeric?;
    private var _maxHeartRate as Numeric?;
    private var _totalCalories as Numeric = 0;
    private var _estimatedActiveCalories as Numeric = 0;
    private var _energyRate as Numeric = 0.0f;
    private var _hadColdShower as Boolean = false;
    private var _width as Number = 300;
    private var _height as Number = 300;
    private var _isRoundScreen as Boolean = false;
    private var _activePage as Number = 0;
    private var _focus as Number = 0;
    private var _buttonNavigation as Boolean = false;
    private var _temperatureC as Number = 80;
    private var _humidity as Number = 10;
    private var _usesFahrenheit as Boolean = false;
    private var _conditionsEdited as Boolean = false;
    private var _isAuthorized as Boolean = false;
    private var _trialSessionsCompleted as Number = 0;
    private var _trialHasUnlocked as Boolean = false;
    private var _trialLastCountedSourceId as String = "";
    private var _sessionStartTime as Number = 0;
    private var _sessionSourceId as String = "";
    private var _plannedDurationSeconds as Number = 0;

    function initialize() {
        View.initialize();
        _remaining = _presets[_selectedPreset];
        try {
            _isRoundScreen = System.SCREEN_SHAPE_ROUND == System.getDeviceSettings().screenShape;
        } catch (e) {
            _isRoundScreen = false;
        }
        _timer = new Timer.Timer();
        _isAuthorized = Application.Storage.getValue("saunaLog.authorized") == true;
        _trialSessionsCompleted = storedNumber("saunaLog.trialSessionsCompleted", 0);
        _trialHasUnlocked = Application.Storage.getValue("saunaLog.trialUnlocked") == true;
        var lastCounted = Application.Storage.getValue("saunaLog.trialLastCountedSourceId");
        if (lastCounted instanceof String) { _trialLastCountedSourceId = lastCounted; }
        if (!_isAuthorized) {
            _state = STATE_LOCKED;
        }
        _phoneHandler = method(:onPhoneMessage);
        if (Communications has :registerForPhoneAppMessages) {
            Communications.registerForPhoneAppMessages(_phoneHandler);
        }
        loadConditionDefaults();
        if (Toybox has :Sensor) {
            Sensor.setEnabledSensors([Sensor.SENSOR_HEARTRATE]);
            Sensor.enableSensorEvents(method(:onSensor));
        }
    }

    function onShow() as Void {
        transmitPendingSession();
        if (_isAuthorized) { acknowledgeActivation(); }
        WatchUi.requestUpdate();
    }

    function onHide() as Void {
        if (_timer != null) {
            (_timer as Timer.Timer).stop();
        }
    }

    function selectAction() as Void {
        if (!_isAuthorized) { return; }
        _buttonNavigation = true;
        if (_state == STATE_ACTIVE && _activePage == 0) {
            _activePage = 1;
            _focus = 0;
        } else {
            var rect = focusedButtonRect();
            if (rect != null) { tapAction(rect[0] + rect[2] / 2, rect[1] + rect[3] / 2); }
        }
        WatchUi.requestUpdate();
    }

    // Physical up/down keys move a visible focus through every action. Swipes
    // keep their page navigation; taps use the same action regions as Select.
    function moveFocus(direction as Number) as Void {
        if (!_isAuthorized) { return; }
        _buttonNavigation = true;
        var count = 0;
        if (_state == STATE_TYPE || _state == STATE_FINISHED) { count = 2; }
        else if (_state == STATE_TIMER) { count = 5; }
        else if (_state == STATE_ACTIVE) {
            if (_activePage == 0) {
                _activePage = 1;
                _focus = direction > 0 ? 0 : 2;
                WatchUi.requestUpdate();
                return;
            } else if (_activePage == 1) {
                _focus += direction;
                if (_focus < 0 || _focus > 2) { _activePage = 0; _focus = 0; }
                WatchUi.requestUpdate();
                return;
            } else { count = 5; }
        }
        if (count > 0) { _focus = (_focus + direction + count) % count; }
        WatchUi.requestUpdate();
    }

    function focusedButtonRect() as Array<Number>? {
        if (_state == STATE_TYPE) { return typeButtonRect(_focus % 2); }
        if (_state == STATE_TIMER) { return _focus < 4 ? timerButtonRect(_focus) : actionButtonRect(); }
        if (_state == STATE_FINISHED) { return finishedButtonRect(_focus % 2); }
        if (_state == STATE_ACTIVE && _activePage == 1) { return controlButtonRect(_focus); }
        if (_state == STATE_ACTIVE && _activePage == 2) {
            return _focus < 4 ? conditionButtonRect(_focus / 2, _focus % 2 == 1) : actionButtonRect();
        }
        return null;
    }

    function touchAction(x as Number, y as Number) as Void {
        _buttonNavigation = false;
        tapAction(x, y);
    }

    function nextPage() as Void {
        if (!_isAuthorized) {
            return;
        }
        if (_state == STATE_TYPE) {
            if (_activitySelected) {
                _state = STATE_TIMER;
                _focus = _selectedPreset;
            }
        } else if (_state == STATE_ACTIVE) {
            // Scroll only between the live metrics and controls. Heat settings
            // is opened explicitly from the controls page.
            if (_activePage == 0) {
                _activePage = 1;
                _focus = 0;
            }
        }
        WatchUi.requestUpdate();
    }

    function previousPage() as Void {
        if (!_isAuthorized) {
            return;
        }
        if (_state == STATE_TIMER) {
            _state = STATE_TYPE;
        } else if (_state == STATE_ACTIVE) {
            if (_activePage == 1) {
                _activePage = 0;
                _focus = 0;
            } else if (_activePage == 2) {
                _activePage = 1;
                _focus = 0;
            }
        } else if (_state == STATE_FINISHED) {
            reset();
        }
        WatchUi.requestUpdate();
    }

    function tapAction(x as Number, y as Number) as Void {
        if (!_isAuthorized) { return; }
        if (_state == STATE_TYPE) {
            for (var typeIndex = 0; typeIndex < 2; typeIndex++) {
                if (containsPoint(typeButtonRect(typeIndex), x, y)) {
                    _activityName = typeIndex == 0 ? "Sauna" : "Steam Room";
                    _activitySelected = true;
                    loadConditionDefaults();
                    _state = STATE_TIMER;
                    _focus = _selectedPreset;
                    break;
                }
            }
        } else if (_state == STATE_TIMER) {
            for (var presetIndex = 0; presetIndex < 4; presetIndex++) {
                if (containsPoint(timerButtonRect(presetIndex), x, y)) {
                    _selectedPreset = presetIndex;
                    _remaining = _presets[_selectedPreset];
                    _focus = 4;
                }
            }
            if (containsPoint(actionButtonRect(), x, y) && _activitySelected) { startSession(); }
        } else if (_state == STATE_ACTIVE) {
            if (_activePage == 0) {
                if (y >= _height * 0.80) { _activePage = 1; _focus = 0; }
            } else if (_activePage == 1) {
                if (containsPoint(controlButtonRect(0), x, y)) {
                    _activePage = 2;
                    _focus = 0;
                } else if (containsPoint(controlButtonRect(1), x, y)) {
                    _hadColdShower = !_hadColdShower;
                } else if (containsPoint(controlButtonRect(2), x, y)) {
                    stopSession();
                }
            } else if (_activePage == 2) {
                if (containsPoint(actionButtonRect(), x, y)) {
                    saveConditionDefaults();
                    _activePage = 0;
                    _focus = 0;
                } else { adjustConditions(x, y); }
            }
        } else if (_state == STATE_FINISHED) {
            if (containsPoint(finishedButtonRect(0), x, y)) { addTime(); }
            else if (containsPoint(finishedButtonRect(1), x, y)) { stopSession(); }
        }
        WatchUi.requestUpdate();
    }

    function backAction() as Boolean {
        if (!_isAuthorized) {
            return false;
        }
        if (_state == STATE_TIMER) {
            _state = STATE_TYPE;
            _focus = 0;
        } else if (_state == STATE_ACTIVE && _activePage == 2) {
            _activePage = 1;
            _focus = 0;
        } else if (_state == STATE_ACTIVE && _activePage == 1) {
            _activePage = 0;
            _focus = 0;
        } else if (_state != STATE_TYPE) {
            stopSession();
        }
        WatchUi.requestUpdate();
        return true;
    }

    function startSession() as Void {
        if (!_isAuthorized || !canStartTrialSession() || _session != null || !_activitySelected) {
            return;
        }

        _remaining = _presets[_selectedPreset];
        _endTime = Time.now().value() + _remaining;
        _sessionStartTime = Time.now().value();
        _sessionSourceId = _sessionStartTime.format("%d") + "-" + _activityName;
        _plannedDurationSeconds = _presets[_selectedPreset];
        _heartRate = null;
        _averageHeartRate = null;
        _maxHeartRate = null;
        _totalCalories = 0;
        _estimatedActiveCalories = 0;
        _energyRate = 0.0f;
        _hadColdShower = false;
        _activePage = 0;
        _focus = 0;
        loadConditionDefaults();
        _conditionsEdited = false;

        if (Toybox has :ActivityRecording) {
            _session = ActivityRecording.createSession({
                :name=>"Sauna Log - " + _activityName,
                // Generic sport/subsport are both 0 in the legacy recording
                // API. Activity constants were only added in Connect IQ 3.2.
                :sport=>(Activity has :SPORT_GENERIC) ? Activity.SPORT_GENERIC : 0,
                :subSport=>(Activity has :SUB_SPORT_GENERIC) ? Activity.SUB_SPORT_GENERIC : 0
            });
            (_session as ActivityRecording.Session).start();
        }

        _state = STATE_ACTIVE;
        if (_timer != null) {
            (_timer as Timer.Timer).start(method(:onTimer), 1000, true);
        }
        vibrate();
    }

    function addTime() as Void {
        if (_state == STATE_FINISHED) {
            _endTime = Time.now().value() + _presets[_selectedPreset];
            _remaining = _presets[_selectedPreset];
            _plannedDurationSeconds += _presets[_selectedPreset];
            _state = STATE_ACTIVE;
            if (_timer != null) {
                (_timer as Timer.Timer).start(method(:onTimer), 1000, true);
            }
            return;
        }
    }

    function stopSession() as Void {
        var endTime = Time.now().value();
        updateActivityMetrics();
        if (_session != null) {
            var session = _session as ActivityRecording.Session;
            if (session.isRecording()) {
                session.stop();
                session.save();
            }
            _session = null;
        }
        transmitCompletedSession(endTime);
        if (_timer != null) {
            (_timer as Timer.Timer).stop();
        }
        // An early stop is complete, not an invitation to start another round.
        // The add-time screen is reserved for a naturally completed timer.
        reset();
        vibrate();
        WatchUi.requestUpdate();
    }

    function transmitCompletedSession(endTime as Number) as Void {
        if (_sessionStartTime <= 0 || _sessionSourceId.length() == 0) {
            return;
        }

        recordTrialSession();
        var average = _averageHeartRate == null ? 0 : (_averageHeartRate as Number);
        var maximum = _maxHeartRate == null ? 0 : (_maxHeartRate as Number);
        var activeCalories = _estimatedActiveCalories == null ? 0 : (_estimatedActiveCalories as Number);
        var totalCalories = _totalCalories == null ? 0 : (_totalCalories as Number);
        var payload = {
            "type" => "saunaLog.session",
            "sourceId" => _sessionSourceId,
            "activityType" => _activityName.equals("Steam Room") ? "steamRoom" : "sauna",
            "startTime" => _sessionStartTime,
            "endTime" => endTime,
            "hadColdShower" => _hadColdShower,
            "plannedDurationSeconds" => _plannedDurationSeconds,
            "averageHeartRate" => average,
            "maxHeartRate" => maximum,
            "activeCalories" => activeCalories,
            "totalCalories" => totalCalories,
            "temperatureCelsius" => _temperatureC,
            "humidityPercent" => _humidity,
            "environmentWasDefault" => !_conditionsEdited
            ,"trialSessionsCompleted" => _trialSessionsCompleted
        };

        Application.Storage.setValue(PENDING_SESSION_KEY, payload);
        transmitPendingSession();
    }

    function transmitPendingSession() as Void {
        var payload = Application.Storage.getValue(PENDING_SESSION_KEY);
        if (payload == null || !(payload instanceof Dictionary)) {
            return;
        }
        try {
            Communications.transmit(payload, {}, new SaunaLogGarminConnectionListener());
        } catch (e) {
            // The Garmin activity remains saved locally if the phone is unavailable.
        }
    }

    function reset() as Void {
        _sessionStartTime = 0;
        _sessionSourceId = "";
        _plannedDurationSeconds = 0;
        _state = STATE_TYPE;
        _activitySelected = false;
        _activePage = 0;
        _focus = 0;
        _remaining = _presets[_selectedPreset];
        _hadColdShower = false;
    }

    function onTimer() as Void {
        if (_state != STATE_ACTIVE) {
            return;
        }

        _remaining = _endTime - Time.now().value();
        if (_remaining < 0) { _remaining = 0; }
        updateActivityMetrics();
        if (_remaining <= 0) {
            if (_timer != null) {
                (_timer as Timer.Timer).stop();
            }
            _state = STATE_FINISHED;
            _focus = 0;
            vibrate();
        }
        WatchUi.requestUpdate();
    }

    function onSensor(info as Sensor.Info) as Void {
        if (info.heartRate != null && info.heartRate > 0) {
            _heartRate = info.heartRate;
            if (_averageHeartRate == null) {
                _averageHeartRate = _heartRate;
            } else {
                _averageHeartRate = ((_averageHeartRate as Number) * 0.9) + ((_heartRate as Number) * 0.1);
            }
            if (_maxHeartRate == null || (_heartRate as Number) > (_maxHeartRate as Number)) {
                _maxHeartRate = _heartRate;
            }
        }
    }

    function updateActivityMetrics() as Void {
        try {
            var info = Activity.getActivityInfo();
            if (info.currentHeartRate != null) {
                _heartRate = info.currentHeartRate;
            }
            if (info.averageHeartRate != null) {
                _averageHeartRate = info.averageHeartRate;
            }
            if (info.maxHeartRate != null) {
                _maxHeartRate = info.maxHeartRate;
            }
            if (info.calories != null) {
                _totalCalories = info.calories;
            }
            if (info.energyExpenditure != null) {
                _energyRate = info.energyExpenditure;
                _estimatedActiveCalories = (_energyRate * (_presets[_selectedPreset] - _remaining)) / 60.0f;
            }
        } catch (e) {
            // Some older devices expose fewer live activity fields.
        }
    }

    function vibrate() as Void {
        if (Attention has :vibrate) {
            Attention.vibrate([
                new Attention.VibeProfile(100, 100),
                new Attention.VibeProfile(25, 100),
                new Attention.VibeProfile(100, 100)
            ]);
        }
    }

    function onUpdate(dc as Dc) as Void {
        var width = dc.getWidth();
        var height = dc.getHeight();
        configureLayout(width, height);
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);

        if (!_isAuthorized) {
            drawLockedScreen(dc, width, height);
        } else if (_state == STATE_TYPE) {
            drawTypeScreen(dc, width, height);
        } else if (_state == STATE_TIMER) {
            if (canStartTrialSession()) { drawTimerScreen(dc, width, height); }
            else { drawTrialCompleteScreen(dc, width, height); }
        } else if (_state == STATE_ACTIVE) {
            if (_activePage == 0) {
                drawActiveMetricsScreen(dc, width, height);
            } else if (_activePage == 1) {
                drawActiveControlsScreen(dc, width, height);
            } else {
                drawActiveConditionsScreen(dc, width, height);
            }
        } else {
            drawFinishedScreen(dc, width, height);
        }
    }

    function onPhoneMessage(message as Communications.PhoneAppMessage) as Void {
        if (message == null || message.data == null || !(message.data instanceof Dictionary)) {
            return;
        }
        var payload = message.data as Dictionary;
        var messageType = payload["type"];
        if ("saunaLog.configuration".equals(messageType)) {
            applyConfiguration(payload);
            return;
        }
        if (!"saunaLog.entitlement".equals(messageType) || payload["authorized"] != true) {
            return;
        }
        var incomingCompleted = payload["sessionsCompleted"];
        if (incomingCompleted instanceof Number || incomingCompleted instanceof Float || incomingCompleted instanceof Double || incomingCompleted instanceof Long) {
            _trialSessionsCompleted = largerOf(_trialSessionsCompleted, incomingCompleted.toNumber());
            Application.Storage.setValue("saunaLog.trialSessionsCompleted", _trialSessionsCompleted);
        }
        if (payload["unlocked"] == true) {
            _trialHasUnlocked = true;
            Application.Storage.setValue("saunaLog.trialUnlocked", true);
        }
        var wasAuthorized = _isAuthorized;
        _isAuthorized = true;
        Application.Storage.setValue("saunaLog.authorized", true);
        // Repeated phone sync must not interrupt a timer or running session.
        if (!wasAuthorized || _state == STATE_LOCKED) { _state = STATE_TYPE; }
        acknowledgeActivation();
        WatchUi.requestUpdate();
    }

    function canStartTrialSession() as Boolean {
        return _trialHasUnlocked || _trialSessionsCompleted < 3;
    }

    function recordTrialSession() as Void {
        if (_trialHasUnlocked || _sessionSourceId.length() == 0 || _trialLastCountedSourceId.equals(_sessionSourceId)) { return; }
        _trialSessionsCompleted += 1;
        _trialLastCountedSourceId = _sessionSourceId;
        Application.Storage.setValue("saunaLog.trialSessionsCompleted", _trialSessionsCompleted);
        Application.Storage.setValue("saunaLog.trialLastCountedSourceId", _trialLastCountedSourceId);
    }

    function isAuthorized() as Boolean { return _isAuthorized; }

    function acknowledgeActivation() as Void {
        try {
            Communications.transmit({
                "type" => "saunaLog.activation",
                "authorized" => _isAuthorized,
                "watchBuild" => "compatibility-4"
            }, {}, new SaunaLogActivationListener());
        } catch (e) {
            // The next phone sync or app opening sends the acknowledgement again.
        }
    }

    function applyConfiguration(payload as Dictionary) as Void {
        var incomingPresets = payload["presets"];
        if (incomingPresets != null && incomingPresets instanceof Array && (incomingPresets as Array).size() == 4) {
            for (var presetIndex = 0; presetIndex < (incomingPresets as Array).size(); presetIndex++) {
                _presets[presetIndex] = (incomingPresets as Array)[presetIndex] as Number;
            }
        }

        var selected = payload["selectedPresetSeconds"];
        if (selected != null) {
            for (var i = 0; i < _presets.size(); i++) {
                if ((_presets[i] as Number) == (selected as Number)) {
                    _selectedPreset = i;
                    break;
                }
            }
        }

        _usesFahrenheit = "fahrenheit".equals(payload["temperatureUnit"]);
        Application.Storage.setValue(TEMPERATURE_UNIT_KEY, _usesFahrenheit ? "fahrenheit" : "celsius");
        storeNumberIfPresent(payload, "saunaTemperatureCelsius", SAUNA_TEMP_KEY);
        storeNumberIfPresent(payload, "saunaHumidityPercent", SAUNA_HUMIDITY_KEY);
        storeNumberIfPresent(payload, "steamTemperatureCelsius", STEAM_TEMP_KEY);
        storeNumberIfPresent(payload, "steamHumidityPercent", STEAM_HUMIDITY_KEY);
        loadConditionDefaults();
        if (_state == STATE_TYPE || _state == STATE_TIMER) {
            _remaining = _presets[_selectedPreset];
        }
        WatchUi.requestUpdate();
    }

    function storeNumberIfPresent(payload as Dictionary, payloadKey as String, storageKey as String) as Void {
        var value = payload[payloadKey];
        if (value != null) {
            if (value instanceof Number || value instanceof Float || value instanceof Double || value instanceof Long) {
                Application.Storage.setValue(storageKey, value.toNumber());
            }
        }
    }

    function drawLockedScreen(dc as Dc, width as Number, height as Number) as Void {
        drawHeader(dc, width, "Sauna Log");
        dc.setColor(MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(width / 2, (height * 0.43).toNumber(), Graphics.FONT_XTINY, "Open Sauna Log", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(width / 2, (height * 0.54).toNumber(), Graphics.FONT_XTINY, "on iPhone to activate", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function drawTypeScreen(dc as Dc, width as Number, height as Number) as Void {
        drawHeader(dc, width, "Sauna Log");
        var sauna = typeButtonRect(0);
        var steam = typeButtonRect(1);
        drawButton(dc, sauna[0], sauna[1], sauna[2], sauna[3], "Sauna", CARD, CYAN);
        drawButton(dc, steam[0], steam[1], steam[2], steam[3], "Steam Room", CARD, ORANGE);
    }

    function drawTimerScreen(dc as Dc, width as Number, height as Number) as Void {
        drawHeader(dc, width, _activityName);
        for (var i = 0; i < 4; i++) {
            var rect = timerButtonRect(i);
            drawButton(dc, rect[0], rect[1], rect[2], rect[3], formatTime(_presets[i]), i == _selectedPreset ? GREEN : CARD, Graphics.COLOR_WHITE);
        }
        drawActionBar(dc, width, height, "START");
    }

    function drawTrialCompleteScreen(dc as Dc, width as Number, height as Number) as Void {
        drawHeader(dc, width, "Trial complete");
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(width / 2, (height * 0.34).toNumber(), Graphics.FONT_SMALL, "Unlock on iPhone", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(width / 2, (height * 0.45).toNumber(), Graphics.FONT_XTINY, "to keep logging sessions", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(width / 2, (height * 0.55).toNumber(), Graphics.FONT_XTINY, "Completed: " + _trialSessionsCompleted.format("%d") + " / 3", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function drawActiveMetricsScreen(dc as Dc, width as Number, height as Number) as Void {
        drawAccentLine(dc, width);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(width / 2, (height * 0.23).toNumber(), Graphics.FONT_MEDIUM, formatTime(_remaining), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        var margin = (width * 0.13).toNumber();
        var gap = (width * 0.025).toNumber();
        var metricWidth = (width - margin * 2 - gap) / 2;
        var metricHeight = (height * 0.18).toNumber();
        var metricTop = (height * 0.34).toNumber();
        drawMetric(dc, margin, metricTop, metricWidth, metricHeight, "HR", _heartRate == null ? "--" : (_heartRate as Number).format("%d") + " bpm", CYAN);
        drawMetric(dc, margin + metricWidth + gap, metricTop, metricWidth, metricHeight, "TOTAL", (_totalCalories as Number).format("%d") + " kcal", ORANGE);
        drawMetric(dc, margin, metricTop + metricHeight + gap, metricWidth, metricHeight, "ACTIVE", (_estimatedActiveCalories as Number).format("%d") + " kcal", GREEN);
        drawMetric(dc, margin + metricWidth + gap, metricTop + metricHeight + gap, metricWidth, metricHeight, "AVG", _averageHeartRate == null ? "--" : (_averageHeartRate as Number).format("%d") + " bpm", MUTED);
        drawScrollHint(dc, "Scroll for settings", false);
    }

    function drawActiveControlsScreen(dc as Dc, width as Number, height as Number) as Void {
        drawAccentLine(dc, width);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(width / 2, (height * 0.20).toNumber(), Graphics.FONT_MEDIUM, formatTime(_remaining), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(width / 2, (height * 0.28).toNumber(), Graphics.FONT_XTINY, _activityName, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        var labels = ["Heat Settings", "Cold Shower", "Stop Session"];
        for (var i = 0; i < 3; i++) {
            var rect = controlButtonRect(i);
            var color = i == 2 ? ORANGE : ((i == 1 && _hadColdShower) ? GREEN : CARD);
            drawButton(dc, rect[0], rect[1], rect[2], rect[3], labels[i], color, Graphics.COLOR_WHITE);
        }
        if (height >= 280) { drawScrollHint(dc, "Scroll back", true); }
        else { drawScrollChevron(dc, width / 2, (height * 0.94).toNumber(), true); }
    }

    function drawActiveConditionsScreen(dc as Dc, width as Number, height as Number) as Void {
        drawHeader(dc, width, "Heat Settings");
        var displayedTemperature = _usesFahrenheit ? ((_temperatureC * 9 / 5) + 32) : _temperatureC;
        var unitLabel = _usesFahrenheit ? " F" : " C";
        drawConditionRow(dc, width, 0, "TEMP", displayedTemperature.format("%d") + unitLabel);
        drawConditionRow(dc, width, 1, "HUMIDITY", _humidity.format("%d") + " %");
        var rect = actionButtonRect();
        drawButton(dc, rect[0], rect[1], rect[2], rect[3], "SAVE", GREEN, Graphics.COLOR_WHITE);
    }

    function drawConditionRow(dc as Dc, width as Number, row as Number, label as String, value as String) as Void {
        var minus = conditionButtonRect(row, false);
        var plus = conditionButtonRect(row, true);
        dc.setColor(MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(width / 2, minus[1] - (_height * 0.045).toNumber(), Graphics.FONT_XTINY, label, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(width / 2, minus[1] + minus[3] / 2, Graphics.FONT_SMALL, value, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        drawButton(dc, minus[0], minus[1], minus[2], minus[3], "-", CARD, Graphics.COLOR_WHITE);
        drawButton(dc, plus[0], plus[1], plus[2], plus[3], "+", GREEN, Graphics.COLOR_WHITE);
    }

    function adjustConditions(x as Number, y as Number) as Void {
        for (var row = 0; row < 2; row++) {
            var change = 0;
            if (containsPoint(conditionButtonRect(row, false), x, y)) { change = -1; }
            if (containsPoint(conditionButtonRect(row, true), x, y)) { change = 1; }
            if (change != 0) {
                if (row == 0) { _temperatureC = largerOf(0, _temperatureC + change); }
                else { _humidity = smallerOf(100, largerOf(0, _humidity + change)); }
                _conditionsEdited = true;
                saveConditionDefaults();
                return;
            }
        }
    }

    function loadConditionDefaults() as Void {
        if (_activityName.equals("Sauna")) {
            _temperatureC = storedNumber(SAUNA_TEMP_KEY, 80);
            _humidity = storedNumber(SAUNA_HUMIDITY_KEY, 10);
        } else {
            _temperatureC = storedNumber(STEAM_TEMP_KEY, 45);
            _humidity = storedNumber(STEAM_HUMIDITY_KEY, 90);
        }
        _usesFahrenheit = "fahrenheit".equals(Application.Storage.getValue(TEMPERATURE_UNIT_KEY));
    }

    function saveConditionDefaults() as Void {
        if (_activityName.equals("Sauna")) {
            Application.Storage.setValue(SAUNA_TEMP_KEY, _temperatureC);
            Application.Storage.setValue(SAUNA_HUMIDITY_KEY, _humidity);
        } else {
            Application.Storage.setValue(STEAM_TEMP_KEY, _temperatureC);
            Application.Storage.setValue(STEAM_HUMIDITY_KEY, _humidity);
        }
    }

    function storedNumber(key as String, fallback as Number) as Number {
        var stored = Application.Storage.getValue(key);
        return stored == null ? fallback : stored as Number;
    }

    function drawFinishedScreen(dc as Dc, width as Number, height as Number) as Void {
        drawHeader(dc, width, "Session saved");
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(width / 2, (height * 0.27).toNumber(), Graphics.FONT_MEDIUM, _activityName, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(width / 2, (height * 0.39).toNumber(), Graphics.FONT_SMALL, "Add another round?", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        for (var i = 0; i < 2; i++) {
            var rect = finishedButtonRect(i);
            drawButton(dc, rect[0], rect[1], rect[2], rect[3], i == 0 ? "ADD MORE TIME" : "DONE", i == 0 ? ORANGE : CARD, Graphics.COLOR_WHITE);
        }
    }

    function drawHeader(dc as Dc, width as Number, title as String) as Void {
        var centerY = (_height * 0.13).toNumber();
        var font = Graphics.FONT_SMALL;
        if (_isRoundScreen) {
            var fontHeight = dc.getFontHeight(font);
            var distance = (_height / 2 - centerY + fontHeight / 2).abs();
            var radius = width / 2.0;
            var available = (2 * Math.sqrt(largerOf(0, (radius * radius - distance * distance).toNumber()))).toNumber() - 12;
            if (dc.getTextWidthInPixels(title, font) > available) { font = Graphics.FONT_XTINY; }
        }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(width / 2, centerY, font, title, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(CYAN, CYAN);
        dc.fillRoundedRectangle((width * 0.22).toNumber(), (_height * 0.20).toNumber(), (width * 0.56).toNumber(), 3, 1);
    }

    function drawAccentLine(dc as Dc, width as Number) as Void {
        dc.setColor(CYAN, CYAN);
        dc.fillRoundedRectangle((width * 0.22).toNumber(), (_height * 0.14).toNumber(), (width * 0.56).toNumber(), 3, 1);
    }

    // Drawing and touch handling share these rectangles, including bezel insets.
    function configureLayout(width as Number, height as Number) as Void {
        _width = width;
        _height = height;
    }

    function safeButtonRect(x as Number, y as Number, width as Number, height as Number) as Array<Number> {
        if (_isRoundScreen) {
            var radius = _width / 2.0;
            var distance = largerOf((y - _height / 2).abs(), (y + height - _height / 2).abs());
            var chord = (2 * Math.sqrt(largerOf(0, (radius * radius - distance * distance).toNumber()))).toNumber() - 12;
            if (width > chord) {
                width = largerOf(20, chord);
                x = (_width - width) / 2;
            }
        }
        return [x, y, width, height];
    }

    function containsPoint(rect as Array<Number>, x as Number, y as Number) as Boolean {
        return x >= rect[0] && x < rect[0] + rect[2] && y >= rect[1] && y < rect[1] + rect[3];
    }

    function typeButtonRect(index as Number) as Array<Number> {
        return safeButtonRect((_width * 0.12).toNumber(), (_height * (0.22 + index * 0.30)).toNumber(), (_width * 0.76).toNumber(), (_height * 0.26).toNumber());
    }

    function timerButtonRect(index as Number) as Array<Number> {
        var margin = (_width * 0.13).toNumber();
        var gap = (_width * 0.025).toNumber();
        var width = (_width - margin * 2 - gap) / 2;
        var row = index / 2;
        return safeButtonRect(margin + (index % 2) * (width + gap), (_height * 0.25).toNumber() + row * ((_height * 0.18).toNumber() + gap), width, largerOf(36, (_height * 0.18).toNumber()));
    }

    function actionButtonRect() as Array<Number> {
        return safeButtonRect((_width * 0.16).toNumber(), (_height * 0.76).toNumber(), (_width * 0.68).toNumber(), largerOf(36, (_height * 0.14).toNumber()));
    }

    function controlButtonRect(index as Number) as Array<Number> {
        var height = largerOf(32, (_height * 0.13).toNumber());
        var gap = largerOf(6, (_height * 0.035).toNumber());
        return safeButtonRect((_width * 0.10).toNumber(), (_height * 0.34).toNumber() + index * (height + gap), (_width * 0.80).toNumber(), height);
    }

    function conditionButtonRect(row as Number, positive as Boolean) as Array<Number> {
        return safeButtonRect((_width * (positive ? 0.73 : 0.12)).toNumber(), (_height * (0.29 + row * 0.25)).toNumber(), largerOf(36, (_width * 0.15).toNumber()), largerOf(36, (_height * 0.13).toNumber()));
    }

    function finishedButtonRect(index as Number) as Array<Number> {
        return safeButtonRect((_width * 0.13).toNumber(), (_height * (0.51 + index * 0.19)).toNumber(), (_width * 0.74).toNumber(), largerOf(36, (_height * 0.15).toNumber()));
    }

    function drawMetric(dc as Dc, x as Number, y as Number, width as Number, height as Number, label as String, value as String, accent as Number) as Void {
        drawButtonSurface(dc, x, y, width, height, CARD);
        dc.setColor(accent, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x + width / 2, y + (height * 0.25).toNumber(), Graphics.FONT_XTINY, label, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        var font = Graphics.FONT_SMALL;
        if (dc.getTextWidthInPixels(value, font) > width - 10) { font = Graphics.FONT_XTINY; }
        dc.drawText(x + width / 2, y + (height * 0.70).toNumber(), font, value, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function drawButton(dc as Dc, x as Number, y as Number, width as Number, height as Number, label as String, background as Number, foreground as Number) as Void {
        drawButtonSurface(dc, x, y, width, height, background);
        var focused = focusedButtonRect();
        if (_buttonNavigation && focused != null && focused[0] == x && focused[1] == y && focused[2] == width && focused[3] == height) {
            dc.setColor(CYAN, Graphics.COLOR_TRANSPARENT);
            dc.drawRoundedRectangle(x + 2, y + 2, width - 4, height - 4, (height - 4) / 2);
            dc.drawRoundedRectangle(x + 3, y + 3, width - 6, height - 6, (height - 6) / 2);
        }
        dc.setColor(foreground, Graphics.COLOR_TRANSPARENT);
        var font = Graphics.FONT_SMALL;
        if (dc.getTextWidthInPixels(label, font) > width - 12) { font = Graphics.FONT_XTINY; }
        dc.drawText(x + width / 2, y + height / 2, font, label, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function drawButtonSurface(dc as Dc, x as Number, y as Number, width as Number, height as Number, background as Number) as Void {
        var radius = height / 2;
        dc.setColor(background, background);
        dc.fillRoundedRectangle(x, y, width, height, radius);
        dc.setColor(CARD_EDGE, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x, y, width, height, radius);
    }

    function drawMultilineButton(dc as Dc, x as Number, y as Number, width as Number, height as Number, firstLine as String, secondLine as String, background as Number, foreground as Number) as Void {
        var edgeInset = 0;
        if (_isRoundScreen && (y <= 62 || y + height >= _height - 54)) {
            edgeInset = 7;
        }
        x += edgeInset;
        width -= edgeInset * 2;
        drawButtonSurface(dc, x, y, width, height, background);
        dc.setColor(foreground, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x + width / 2, y + height / 2 - 8, Graphics.FONT_XTINY, firstLine, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.drawText(x + width / 2, y + height / 2 + 8, Graphics.FONT_XTINY, secondLine, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function drawActionBar(dc as Dc, width as Number, height as Number, label as String) as Void {
        var rect = actionButtonRect();
        drawButton(dc, rect[0], rect[1], rect[2], rect[3], label, ORANGE, Graphics.COLOR_WHITE);
    }

    function drawScrollHint(dc as Dc, label as String, pointsUp as Boolean) as Void {
        dc.setColor(CYAN, Graphics.COLOR_TRANSPARENT);
        dc.drawText(_width / 2, (_height * 0.86).toNumber(), Graphics.FONT_XTINY, label, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        drawScrollChevron(dc, _width / 2, (_height * 0.93).toNumber(), pointsUp);
    }

    function drawFooter(dc as Dc, width as Number, height as Number, label as String) as Void {
        dc.setColor(MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(width / 2, height - 24, Graphics.FONT_XTINY, label, Graphics.TEXT_JUSTIFY_CENTER);
    }

    function drawPageHint(dc as Dc, width as Number, height as Number, label as String) as Void {
        dc.setColor(MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(width / 2, height - 14, Graphics.FONT_XTINY, label, Graphics.TEXT_JUSTIFY_CENTER);
    }

    function drawScrollChevron(dc as Dc, centerX as Number, centerY as Number, pointsUp as Boolean) as Void {
        dc.setColor(CYAN, Graphics.COLOR_TRANSPARENT);
        var halfWidth = largerOf(7, (_width * 0.025).toNumber());
        var halfHeight = largerOf(4, (_height * 0.012).toNumber());
        if (pointsUp) {
            dc.drawLine(centerX - halfWidth, centerY + halfHeight, centerX, centerY - halfHeight);
            dc.drawLine(centerX, centerY - halfHeight, centerX + halfWidth, centerY + halfHeight);
        } else {
            dc.drawLine(centerX - halfWidth, centerY - halfHeight, centerX, centerY + halfHeight);
            dc.drawLine(centerX, centerY + halfHeight, centerX + halfWidth, centerY - halfHeight);
        }
    }

    function formatTime(seconds as Number) as String {
        var mins = seconds / 60;
        var secs = seconds % 60;
        return mins.format("%02d") + ":" + secs.format("%02d");
    }

    function largerOf(first as Number, second as Number) as Number {
        return first > second ? first : second;
    }

    function smallerOf(first as Number, second as Number) as Number {
        return first < second ? first : second;
    }
}
