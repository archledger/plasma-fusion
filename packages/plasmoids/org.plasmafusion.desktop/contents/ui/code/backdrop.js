/*
    SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later

    The desktop cards' contrast floor. A card is the Plasma style's translucent `blurred` frame over
    the wallpaper blur, and its text colours (CardPalette.qml) are checked over Plasma Fusion's own
    wallpapers only (check_contrast.py --surfaces). Over a user's picture or video the wallpaper can
    be as bright as white behind a dark card (labels 1.63:1, the calendar's weekday initials 1.30:1)
    or as dark as black behind a light one, so the containment puts an underlay of the card's own
    colour under the frame, enough for every text colour to keep 4.5:1 over any wallpaper.
    Tested by tests/backdrop.test.js (node), which reads the style's values and the card palette.
*/

.pragma library

// generators/plasma-style/gen_plasma_style.py, `widget`: the card's radius and fill, both variants.
const CARD_RADIUS = 18;
const DARK_FILL = [14, 18, 34];
const LIGHT_FILL = [255, 255, 255];
// Underlay opacity under the frame's own fill (dark 0.52, light 0.62). Combined: dark 0.904, which
// gives the weekday initials (#8f98b3) 5.05:1 over white; light 0.981, 4.59:1 for #6b7288 over black.
const DARK_FLOOR = 0.80;
const LIGHT_FLOOR = 0.95;

// For QML: a `const` of a JavaScript library is not visible through its import name.
function cardRadius() {
    return CARD_RADIUS;
}

function text(value) {
    return value === undefined || value === null ? "" : String(value).trim();
}

// A Plasma Fusion wallpaper package, by name or by a path or URL inside an installed one
// ("PlasmaFusion", "/usr/share/wallpapers/PlasmaFusion-Glacier/",
// "file:///.../wallpapers/PlasmaFusion/contents/images/x.png"). Packages live in a wallpapers/
// directory (/usr/share/wallpapers, ~/.local/share/wallpapers); a folder of the user's own that is
// called PlasmaFusion holds the user's pictures, which may be bright anywhere.
function isFusionPackage(image) {
    const value = text(image);
    return /^PlasmaFusion(-[A-Za-z]+)?$/.test(value)
        || /\/wallpapers\/PlasmaFusion(-[A-Za-z]+)?(\/|$)/.test(value);
}

// Whether the wallpaper is Plasma Fusion's own art, the backgrounds the card colours are checked
// over. The ambient wallpaper without a picture or a video draws the packaged scene; the stock image
// wallpaper with no image falls back to the Global Theme's (PlasmaFusion). Anything else - a picture,
// a video, a slideshow, a plain colour, another plugin, or a plugin not known yet - may be bright or
// dark anywhere, so it gets the floor.
function isFusionArt(pluginName, configuration) {
    const plugin = text(pluginName);
    const config = configuration || {};
    if (plugin === "org.plasmafusion.ambient") {
        return text(config.Image) === "" && text(config.Video) === "";
    }
    if (plugin === "org.kde.image") {
        const image = text(config.Image);
        return image === "" || isFusionPackage(image);
    }
    return false;
}

// The underlay's colour: the card's fill at the floor opacity, or transparent on Plasma Fusion art.
// `dark` is the card's text set (CardPalette.dark), so the surface always matches the text on it.
function underlay(fusionArt, dark) {
    if (fusionArt) {
        return [0, 0, 0, 0];
    }
    const fill = dark ? DARK_FILL : LIGHT_FILL;
    return [fill[0], fill[1], fill[2], dark ? DARK_FLOOR : LIGHT_FLOOR];
}
