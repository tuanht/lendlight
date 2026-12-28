#!/bin/sh
# Can an ordinary app switch the iMac's "Automatically adjust brightness"?
# Run it in Terminal on the iMac itself, with that setting ON:
#   sh imac-auto-brightness-test.sh
# No admin password. It switches the setting off for 30 seconds, then puts it back.
# It uses private Apple functions and has not been run on a real Mac yet.
exec /usr/bin/osascript -l JavaScript <<'JXA'
ObjC.import('AppKit');
ObjC.bindFunction('dlopen', ['void *', ['char *', 'int']]);
$.dlopen('/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices', 1);
ObjC.bindFunction('DisplayServicesHasAmbientLightCompensation', ['bool', ['uint32']]);
ObjC.bindFunction('DisplayServicesAmbientLightCompensationEnabled', ['int', ['uint32', 'bool *']]);
ObjC.bindFunction('DisplayServicesEnableAmbientLightCompensation', ['int', ['uint32', 'bool']]);

function state(id) {
    const value = Ref();
    if ($.DisplayServicesAmbientLightCompensationEnabled(id, value) !== 0) return 'unreadable';
    return value[0] ? 'on' : 'off';
}

function run() {
    const screens = $.NSScreen.screens;
    let id = null;
    for (let i = 0; i < screens.count; i++) {
        const n = ObjC.unwrap(screens.objectAtIndex(i).deviceDescription.objectForKey('NSScreenNumber'));
        if ($.DisplayServicesHasAmbientLightCompensation(n)) id = n;
    }
    if (id === null) return 'FAIL: no screen with a light sensor found';
    const before = state(id);
    if (before !== 'on') return 'Turn on "Automatically adjust brightness" first. It reads: ' + before;

    let during = 'not tried';
    let offCode = null;
    try {
        offCode = $.DisplayServicesEnableAmbientLightCompensation(id, false);
        during = state(id);
        console.log('Reads "' + during + '" now. For 30 seconds: cover the sensor at the top of the iMac. The brightness should stay the same.');
        delay(30);
    } finally {
        $.DisplayServicesEnableAmbientLightCompensation(id, true);
    }
    delay(2);
    const after = state(id);
    const ok = offCode === 0 && during === 'off' && after === 'on';
    return (ok ? 'PASS' : 'FAIL') + ': before ' + before + ', switched ' + during + ' (code ' + offCode + '), afterwards ' + after;
}
JXA
