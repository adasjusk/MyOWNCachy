// Bad Orange :: grayscale
//
// This is a KWin *Effect* (scripted, uses the `effect`/`effects` globals and
// per-window animation API), not a KWin *Script* (`workspace` global) like
// the ones in kwin/effects/ -- different KWin subsystem, different D-Bus
// interface. See kwin_engine.py's toggle_effect() / EFFECTS.md for how the
// two get driven.
//
// Confirmed working on Plasma 6.7.3 Wayland: animates every window's
// Effect.Saturation to 0 on load; KWin tears the animation down and windows
// snap back to full color on unload, with no explicit cleanup code needed
// here (verified by loading/unloading live and screenshotting before/after).
//
// Desktop wallpaper isn't affected -- it's owned by plasmashell, not a KWin
// window (same limitation noted in EFFECTS.md for other effects).

"use strict";

var grayscale = {
    apply: function (window) {
        if (window.badorangeGrayscale) cancel(window.badorangeGrayscale);
        window.badorangeGrayscale = set({
            window: window,
            duration: 400,
            animations: [{ type: Effect.Saturation, to: 0 }]
        });
    },
    init: function () {
        effects.windowAdded.connect(grayscale.apply);
        for (const w of effects.stackingOrder) grayscale.apply(w);
    }
};

grayscale.init();
