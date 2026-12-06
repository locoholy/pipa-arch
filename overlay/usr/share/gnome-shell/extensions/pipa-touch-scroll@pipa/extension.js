// Прокрутка пальцем в терминалах (Xiaomi Pad 6, GNOME 51).
//
// VTE 0.84 (Ptyxis, GNOME Console) принимает перетаскивание пальцем за
// выделение текста мышью, поэтому свайп ничего не листает. Обычные GTK-окна
// листаются пальцем нормально — ломаются только терминалы.
//
// Здесь на всю сцену вешается Clutter.PanGesture (как у самой оболочки для
// свайпов тремя пальцами): один палец, вертикально, только над окном
// терминала и только с настоящего сенсорного экрана. Когда жест распознан,
// Clutter отменяет касание у приложения, а мы шлём через виртуальную мышь
// плавную прокрутку в точку под пальцем. VTE сам решает, что с ней делать:
// листает историю или (Claude Code и прочие полноэкранные программы)
// передаёт колёсико программе. После отпускания — инерция.

import Clutter from 'gi://Clutter';
import GLib from 'gi://GLib';
import GObject from 'gi://GObject';
import Shell from 'gi://Shell';

import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {QuickToggle, SystemIndicator} from 'resource:///org/gnome/shell/ui/quickSettings.js';

const TERMINAL_RE = /ptyxis|kgx|console|terminal|tilix|blackbox|terminator|xterm/i;

// Сколько единиц прокрутки Clutter на пиксель пальца. Mutter отдаёт клиенту
// значение ×10, GTK для прокрутки «пальцем» считает его в пикселях —
// 0.1 даёт ход примерно 1:1 с пальцем.
const SCROLL_PER_PX = 0.1;
const INERTIA_DECAY = 0.94;      // за кадр (16 мс)
const INERTIA_MIN = 0.02;        // единиц/кадр, ниже — стоп
const INERTIA_MAX_START = 8;     // ограничение стартовой скорости, ед./кадр

const STATE_DIR = GLib.build_filenamev([GLib.get_user_config_dir(), 'pipa-touch-scroll']);
const STATE_FILE = GLib.build_filenamev([STATE_DIR, 'enabled']);

function loadEnabled() {
    try {
        const [ok, bytes] = GLib.file_get_contents(STATE_FILE);
        if (ok)
            return new TextDecoder().decode(bytes).trim() !== '0';
    } catch {}
    return true;
}

function saveEnabled(on) {
    try {
        GLib.mkdir_with_parents(STATE_DIR, 0o755);
        GLib.file_set_contents(STATE_FILE, on ? '1\n' : '0\n');
    } catch (e) {
        logError(e, 'pipa-touch-scroll: не сохранил состояние');
    }
}

function terminalAt(x, y) {
    // Сверху вниз по стопке окон: первое окно под точкой решает.
    const actors = global.get_window_actors().slice().reverse();
    for (const a of actors) {
        const w = a.get_meta_window();
        if (!w || w.minimized || !a.visible)
            continue;
        const r = w.get_frame_rect();
        if (x < r.x || y < r.y || x >= r.x + r.width || y >= r.y + r.height)
            continue;
        const id = `${w.get_wm_class() ?? ''} ${w.get_gtk_application_id() ?? ''}`;
        return TERMINAL_RE.test(id);
    }
    return false;
}

const TouchScrollToggle = GObject.registerClass(
class TouchScrollToggle extends QuickToggle {
    _init() {
        super._init({
            title: 'Прокрутка пальцем',
            subtitle: 'в терминале',
            iconName: 'input-touchscreen-symbolic',
            toggleMode: true,
        });
    }
});

const TouchScrollIndicator = GObject.registerClass(
class TouchScrollIndicator extends SystemIndicator {
    _init() {
        super._init();
        this.toggle = new TouchScrollToggle();
        this.quickSettingsItems.push(this.toggle);
    }
});

export default class PipaTouchScroll extends Extension {
    enable() {
        this._enabled = loadEnabled();
        this._inertiaId = 0;

        const seat = global.stage.context.get_backend().get_default_seat();
        this._vptr = seat.create_virtual_device(Clutter.InputDeviceType.POINTER_DEVICE);

        this._gesture = new Clutter.PanGesture({
            min_n_points: 1,
            max_n_points: 1,
            pan_axis: Clutter.PanAxis.Y,
        });
        this._gesture.set_name('pipa-touch-scroll');
        this._gesture.connect('should-handle-sequence', (g, event) => this._shouldHandle(event));
        this._gesture.connect('may-recognize', () => this._enabled &&
            Main.actionMode === Shell.ActionMode.NORMAL);
        this._gesture.connect('recognize', g => this._onBegin(g));
        this._gesture.connect('pan-update', g => this._onUpdate(g));
        this._gesture.connect('end', g => this._onEnd(g));
        this._gesture.connect('cancel', () => this._stopInertia());
        global.stage.add_action_full('pipa-touch-scroll', Clutter.EventPhase.CAPTURE, this._gesture);

        this._indicator = new TouchScrollIndicator();
        this._indicator.toggle.checked = this._enabled;
        this._indicator.toggle.connect('notify::checked', t => {
            this._enabled = t.checked;
            saveEnabled(this._enabled);
            if (!this._enabled)
                this._stopInertia();
        });
        Main.panel.statusArea.quickSettings.addExternalIndicator(this._indicator);
    }

    disable() {
        this._stopInertia();
        if (this._gesture) {
            global.stage.remove_action(this._gesture);
            this._gesture = null;
        }
        this._indicator?.quickSettingsItems.forEach(i => i.destroy());
        this._indicator?.destroy();
        this._indicator = null;
        this._vptr = null;
    }

    _shouldHandle(event) {
        if (!this._enabled || Main.actionMode !== Shell.ActionMode.NORMAL)
            return false;
        // Только настоящий сенсорный экран: не мышь и не наши же виртуальные события.
        if (event.type() !== Clutter.EventType.TOUCH_BEGIN)
            return false;
        const dev = event.get_source_device();
        if (!dev || dev.get_device_type() !== Clutter.InputDeviceType.TOUCHSCREEN_DEVICE ||
            !dev.get_device_node())
            return false;
        const [x, y] = event.get_coords();
        return terminalAt(x, y);
    }

    _now() {
        return GLib.get_monotonic_time();
    }

    _scroll(dy) {
        this._vptr.notify_scroll_continuous(this._now(), 0, dy,
            Clutter.ScrollSource.FINGER, Clutter.ScrollFinishFlags.NONE);
    }

    _onBegin(g) {
        this._stopInertia();
        const c = g.get_centroid_abs();
        // Колёсико уходит окну под указателем — ставим указатель под палец.
        this._vptr.notify_absolute_motion(this._now(), c.get_x(), c.get_y());
    }

    _onUpdate(g) {
        const d = g.get_delta_abs();
        // Палец вниз — содержимое вниз, то есть прокрутка вверх.
        const dy = -d.get_y() * SCROLL_PER_PX;
        if (dy !== 0)
            this._scroll(dy);
    }

    _onEnd(g) {
        // get_velocity_abs — пикселей в миллисекунду.
        const v = g.get_velocity_abs();
        let speed = -v.get_y() * 16 * SCROLL_PER_PX;   // единиц за кадр
        speed = Math.clamp(speed, -INERTIA_MAX_START, INERTIA_MAX_START);
        if (Math.abs(speed) < INERTIA_MIN * 5) {
            this._finish();
            return;
        }
        this._inertiaId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 16, () => {
            this._scroll(speed);
            speed *= INERTIA_DECAY;
            if (Math.abs(speed) < INERTIA_MIN) {
                this._inertiaId = 0;
                this._finish();
                return GLib.SOURCE_REMOVE;
            }
            return GLib.SOURCE_CONTINUE;
        });
    }

    _finish() {
        this._vptr?.notify_scroll_continuous(this._now(), 0, 0,
            Clutter.ScrollSource.FINGER, Clutter.ScrollFinishFlags.VERTICAL);
    }

    _stopInertia() {
        if (this._inertiaId) {
            GLib.source_remove(this._inertiaId);
            this._inertiaId = 0;
        }
    }
}
