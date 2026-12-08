import Meta from 'gi://Meta';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

// The DSI panel has no EDID, so mutter leaves vendor, product and serial NULL.
// gnome-shell's brightnessManager packs them into a GVariant and throws, so the
// panel brightness is never saved. Report "unknown", as mutter's own D-Bus API
// does, until the null check lands in gnome-shell.
const GETTERS = ['get_vendor', 'get_product', 'get_serial'];

export default class PipaShellFixes extends Extension {
    enable() {
        this._orig = {};
        for (const name of GETTERS) {
            const orig = Meta.Monitor.prototype[name];
            this._orig[name] = orig;
            Meta.Monitor.prototype[name] = function () {
                return orig.call(this) ?? 'unknown';
            };
        }
    }

    disable() {
        for (const name of GETTERS)
            Meta.Monitor.prototype[name] = this._orig[name];
        this._orig = null;
    }
}
