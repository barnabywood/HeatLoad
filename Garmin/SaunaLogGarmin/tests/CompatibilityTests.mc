import Toybox.Application;
import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Test;

// Keep tests independent of an Android bridge or physical phone. Phone-message
// parsing and pending-session creation still run through the production view.
class SaunaLogTestView extends SaunaLogGarminView {
    function initialize() { SaunaLogGarminView.initialize(); }
    function acknowledgeActivation() as Void {}
    function transmitPendingSession() as Void {}
}

function resetTestTrial() as Void {
    Application.Storage.setValue("saunaLog.authorized", true);
    Application.Storage.setValue("saunaLog.trialUnlocked", false);
    Application.Storage.setValue("saunaLog.trialSessionsCompleted", 0);
    Application.Storage.deleteValue("saunaLog.trialLastCountedSourceId");
    Application.Storage.deleteValue("saunaLog.pendingSession");
}

(:test)
function keyboardCanSelectBothHeatTypes(logger as Test.Logger) as Boolean {
    resetTestTrial();
    var view = new SaunaLogTestView();
    var delegate = new SaunaLogInputDelegate(view);
    delegate.onNextPage();
    var focused = view.focusedButtonRect() as Array<Number>;
    Test.assert(focused[1] == view.typeButtonRect(1)[1]);
    delegate.onSelect();
    focused = view.focusedButtonRect() as Array<Number>;
    Test.assert(focused[1] == view.timerButtonRect(1)[1]);
    delegate.onSelect(); // choose preset, then focus START
    focused = view.focusedButtonRect() as Array<Number>;
    Test.assert(focused[1] == view.actionButtonRect()[1]);
    delegate.onBack();
    focused = view.focusedButtonRect() as Array<Number>;
    Test.assert(focused[1] == view.typeButtonRect(0)[1]);
    delegate.onPreviousPage(); // wrap to Steam Room
    focused = view.focusedButtonRect() as Array<Number>;
    Test.assert(focused[1] == view.typeButtonRect(1)[1]);
    return true;
}

(:test)
function keyboardCanUseSessionControlsAndUnlock(logger as Test.Logger) as Boolean {
    resetTestTrial();
    Application.Storage.setValue("sauna.temp.c", 80);
    var view = new SaunaLogTestView();
    var delegate = new SaunaLogInputDelegate(view);
    delegate.onSelect(); // Sauna
    delegate.onSelect(); // selected preset -> START
    delegate.onSelect(); // start
    Test.assert(view.focusedButtonRect() == null); // metrics, no accidental stop
    delegate.onNextPage(); // controls, Heat Settings
    delegate.onSelect(); // edit conditions
    delegate.onNextPage(); // temperature +
    delegate.onSelect();
    Test.assert(Application.Storage.getValue("sauna.temp.c") == 81);
    delegate.onNextPage(); delegate.onNextPage(); delegate.onNextPage(); // SAVE
    delegate.onSelect();
    Test.assert(view.focusedButtonRect() == null);
    delegate.onNextPage(); delegate.onNextPage(); // Cold Shower
    delegate.onSelect();
    delegate.onNextPage(); // Stop Session
    delegate.onSelect();
    var pending = Application.Storage.getValue("saunaLog.pendingSession") as Dictionary;
    Test.assert(pending["hadColdShower"] == true);
    Test.assert(pending["temperatureCelsius"] == 81);
    Test.assert(Application.Storage.getValue("saunaLog.trialSessionsCompleted") == 1);
    var entitlement = new Communications.PhoneAppMessage();
    entitlement.data = {"type" => wireString("saunaLog.entitlement"), "authorized" => true, "sessionsCompleted" => 3};
    view.onPhoneMessage(entitlement);
    Test.assert(!view.canStartTrialSession());
    entitlement.data = {"type" => wireString("saunaLog.entitlement"), "authorized" => true, "sessionsCompleted" => 3, "unlocked" => true};
    view.onPhoneMessage(entitlement);
    Test.assert(view.canStartTrialSession());
    var reopened = new SaunaLogTestView();
    Test.assert(reopened.canStartTrialSession());
    return true;
}

(:test)
function everyScreenRendersAtNativeResolution(logger as Test.Logger) as Boolean {
    resetTestTrial();
    var settings = System.getDeviceSettings();
    var options = {:width => settings.screenWidth, :height => settings.screenHeight};
    // Use native colour: Garmin's anti-aliased fonts cannot draw into a
    // paletted offscreen buffer, even when the screen itself supports them.
    var bitmap = null;
    if (Graphics has :createBufferedBitmap) {
        var bitmapRef = Graphics.createBufferedBitmap(options);
        bitmap = bitmapRef.get() as Graphics.BufferedBitmap;
    } else { bitmap = new Graphics.BufferedBitmap(options); }
    var dc = (bitmap as Graphics.BufferedBitmap).getDc();
    var view = new SaunaLogTestView();
    view.onUpdate(dc);
    view.drawLockedScreen(dc, dc.getWidth(), dc.getHeight());
    view.drawTypeScreen(dc, dc.getWidth(), dc.getHeight());
    view.drawTimerScreen(dc, dc.getWidth(), dc.getHeight());
    view.drawTrialCompleteScreen(dc, dc.getWidth(), dc.getHeight());
    view.drawActiveMetricsScreen(dc, dc.getWidth(), dc.getHeight());
    view.drawActiveControlsScreen(dc, dc.getWidth(), dc.getHeight());
    view.drawActiveConditionsScreen(dc, dc.getWidth(), dc.getHeight());
    view.drawFinishedScreen(dc, dc.getWidth(), dc.getHeight());
    return true;
}
