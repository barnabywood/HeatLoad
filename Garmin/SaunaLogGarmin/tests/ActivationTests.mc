import Toybox.Application;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.Test;

// Build strings dynamically to match deserialized phone messages, not literals.
function wireString(value as String) as String {
    var prefixed = "xx" + value;
    return prefixed.substring(2, prefixed.length());
}

(:test)
function acceptsActivationFromPhone(logger as Test.Logger) as Boolean {
    Application.Storage.deleteValue("saunaLog.authorized");
    var view = new $.SaunaLogTestView();
    var message = new Communications.PhoneAppMessage();
    message.data = { "type" => wireString("saunaLog.entitlement"), "authorized" => true };
    Test.assert(!view.isAuthorized());
    view.onPhoneMessage(message);
    Test.assert(view.isAuthorized());
    Test.assert(Application.Storage.getValue("saunaLog.authorized") == true);
    // A new view must preserve activation after leaving and reopening the app.
    var reopened = new $.SaunaLogTestView();
    Test.assert(reopened.isAuthorized());
    return true;
}

(:test)
function rejectsInvalidActivation(logger as Test.Logger) as Boolean {
    Application.Storage.deleteValue("saunaLog.authorized");
    var view = new $.SaunaLogTestView();
    var message = new Communications.PhoneAppMessage();
    message.data = { "type" => wireString("saunaLog.entitlement"), "authorized" => false };
    view.onPhoneMessage(message);
    Test.assert(!view.isAuthorized());
    message.data = { "type" => wireString("unknown"), "authorized" => true };
    view.onPhoneMessage(message);
    Test.assert(!view.isAuthorized());
    return true;
}

(:test)
function acceptsPhoneConfiguration(logger as Test.Logger) as Boolean {
    var view = new $.SaunaLogTestView();
    var message = new Communications.PhoneAppMessage();
    message.data = {
        "type" => wireString("saunaLog.configuration"),
        "temperatureUnit" => wireString("fahrenheit"),
        "saunaTemperatureCelsius" => 82.0,
        "presets" => [300, 600, 900, 1200],
        "selectedPresetSeconds" => 600
    };
    view.onPhoneMessage(message);
    Test.assert("fahrenheit".equals(Application.Storage.getValue("sauna.temperature.unit")));
    Test.assert(Application.Storage.getValue("sauna.temp.c") == 82);
    return true;
}
