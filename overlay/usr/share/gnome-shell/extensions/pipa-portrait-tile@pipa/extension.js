import GLib from 'gi://GLib';
import Meta from 'gi://Meta';
import Mtk from 'gi://Mtk';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

// Mutter не даёт ставить окна в половину экрана, если экран выше, чем шире
// («Do not allow tiling in portrait orientation»). Здесь то же поведение,
// что в горизонтальном положении: тащишь окно, палец упирается в левый или
// правый край — синяя подсветка, отпустил — окно занимает половину.
const EDGE = 24;          // логических пикселей от края экрана
const POLL_MS = 30;

function coordsOf(sprite) {
    try {
        const c = sprite?.get_coords?.();
        if (!c) return null;
        if (Array.isArray(c)) return c.length >= 2 ? [c[c.length - 2], c[c.length - 1]] : null;
        if ('x' in c) return [c.x, c.y];
    } catch (e) {}
    return null;
}

export default class PipaPortraitTile extends Extension {
    enable() {
        this._grab = null;
        global.display.connectObject(
            'grab-op-begin', (d, win, op, sprite) => this._begin(win, op, sprite),
            'grab-op-end', (d, win) => this._end(win), this);
    }

    disable() {
        global.display.disconnectObject(this);
        this._stop();
    }

    _begin(win, op, sprite) {
        this._stop();
        if (!win || !(op === Meta.GrabOp.MOVING || op === Meta.GrabOp.MOVING_UNCONSTRAINED))
            return;
        if (!win.allows_resize?.() || win.is_fullscreen())
            return;
        const start = win.get_frame_rect();
        const p = coordsOf(sprite) ?? global.get_pointer().slice(0, 2);
        this._grab = {
            win, sprite, side: 0,
            offX: p[0] - start.x,      // где палец взялся за окно
            timer: GLib.timeout_add(GLib.PRIORITY_DEFAULT, POLL_MS, () => this._poll()),
        };
    }

    _finger() {
        const g = this._grab;
        const p = coordsOf(g.sprite);
        if (p) return p[0];
        return g.win.get_frame_rect().x + g.offX;  // запасной путь
    }

    _rectFor(side) {
        const win = this._grab.win;
        const wa = win.get_work_area_current_monitor();
        const half = Math.floor(wa.width / 2);
        return new Mtk.Rectangle({
            x: side < 0 ? wa.x : wa.x + wa.width - half,
            y: wa.y, width: half, height: wa.height,
        });
    }

    _poll() {
        const g = this._grab;
        if (!g) return GLib.SOURCE_REMOVE;
        const mi = g.win.get_monitor();
        const mon = Main.layoutManager.monitors[mi];
        let side = 0;
        if (mon && mon.height > mon.width) {   // в горизонтальном положении работает сам GNOME
            const x = this._finger();
            if (x <= mon.x + EDGE) side = -1;
            else if (x >= mon.x + mon.width - EDGE) side = 1;
        }
        if (side !== g.side) {
            g.side = side;
            if (side) Main.wm._showTilePreview(null, g.win, this._rectFor(side), mi);
            else Main.wm._hideTilePreview();
        }
        return GLib.SOURCE_CONTINUE;
    }

    _end(win) {
        const g = this._grab;
        if (!g || g.win !== win) return;
        this._poll();
        const side = g.side;
        const rect = side ? this._rectFor(side) : null;
        this._stop();
        if (!rect) return;
        if (win.is_maximized()) win.unmaximize();
        // После отпускания mutter ещё дорабатывает перемещение — ставим чуть позже.
        GLib.timeout_add(GLib.PRIORITY_DEFAULT, 60, () => {
            win.move_resize_frame(true, rect.x, rect.y, rect.width, rect.height);
            return GLib.SOURCE_REMOVE;
        });
    }

    _stop() {
        if (!this._grab) return;
        if (this._grab.timer) GLib.source_remove(this._grab.timer);
        if (this._grab.side) Main.wm._hideTilePreview();
        this._grab = null;
    }
}
