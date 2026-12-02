import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Test;

(:test)
function roundButtonsFitVisibleDisplay(logger as Test.Logger) as Boolean {
    Application.Storage.setValue("saunaLog.authorized", true);
    var sizes = [208, 218, 240, 260, 280, 360, 390, 416, 454, 466];
    for (var sizeIndex = 0; sizeIndex < sizes.size(); sizeIndex++) {
        var size = sizes[sizeIndex];
        var view = new $.SaunaLogTestView();
        view.configureLayout(size, size);
        var rects = [view.typeButtonRect(0), view.typeButtonRect(1),
                    view.timerButtonRect(0), view.timerButtonRect(1),
                    view.timerButtonRect(2), view.timerButtonRect(3),
                    view.controlButtonRect(0), view.controlButtonRect(1), view.controlButtonRect(2),
                    view.conditionButtonRect(0, false), view.conditionButtonRect(0, true),
                    view.conditionButtonRect(1, false), view.conditionButtonRect(1, true),
                    view.actionButtonRect(), view.finishedButtonRect(0), view.finishedButtonRect(1)];
        var radius = size / 2.0;
        for (var i = 0; i < rects.size(); i++) {
            var rect = rects[i];
            Test.assert(rect[2] > 0 && rect[3] >= 32);
            var corners = [[rect[0], rect[1]], [rect[0] + rect[2], rect[1]],
                           [rect[0], rect[1] + rect[3]], [rect[0] + rect[2], rect[1] + rect[3]]];
            for (var corner = 0; corner < corners.size(); corner++) {
                var dx = corners[corner][0] - radius;
                var dy = corners[corner][1] - radius;
                Test.assertMessage(dx * dx + dy * dy <= radius * radius,
                    "Button outside circular screen; size=" + size + " button=" + i);
            }
            Test.assert(view.containsPoint(rect, rect[0] + rect[2] / 2, rect[1] + rect[3] / 2));
            Test.assert(!view.containsPoint(rect, rect[0] + rect[2] + 1, rect[1]));
        }
        var first = view.controlButtonRect(0);
        var second = view.controlButtonRect(1);
        var third = view.controlButtonRect(2);
        Test.assert(first[1] + first[3] < second[1]);
        Test.assert(second[1] + second[3] < third[1]);
        var timer = view.timerButtonRect(2);
        var start = view.actionButtonRect();
        Test.assert(timer[1] + timer[3] < start[1]);
    }
    return true;
}
