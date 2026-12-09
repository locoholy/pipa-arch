import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import GObject from 'gi://GObject';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {QuickToggle, SystemIndicator} from 'resource:///org/gnome/shell/ui/quickSettings.js';

// Пишет предел в /etc/pipa-charge-limit; pipa-charge-limit.path видит правку
// и выставляет потолок напряжения в контроллере зарядки (работает и во сне).
// session-modes с unlock-dialog: переключатель виден и на экране блокировки.
const CONF = '/etc/pipa-charge-limit';
const LIMIT = 80;

function readLimit() {
    try {
        const [ok, b] = GLib.file_get_contents(CONF);
        if (ok) return parseInt(new TextDecoder().decode(b).trim()) || LIMIT;
    } catch {}
    return LIMIT;
}

function writeLimit(v) {
    // Пишем прямо в файл: file_set_contents создаёт временный файл в /etc,
    // а туда у пользователя нет прав (сам файл — его).
    try {
        const io = Gio.File.new_for_path(CONF).open_readwrite(null);
        io.truncate(0, null);
        io.get_output_stream().write_all(new TextEncoder().encode(`${v}\n`), null);
        io.close(null);
    } catch (e) {
        logError(e, 'pipa-charge-limit: не записал предел');
    }
}

const ChargeToggle = GObject.registerClass(
class ChargeToggle extends QuickToggle {
    _init() {
        super._init({
            title: 'Зарядка до 80%',
            subtitle: 'бережёт батарею',
            iconName: 'battery-good-charging-symbolic',
            toggleMode: true,
        });
    }
});

const ChargeIndicator = GObject.registerClass(
class ChargeIndicator extends SystemIndicator {
    _init() {
        super._init();
        this.toggle = new ChargeToggle();
        this.quickSettingsItems.push(this.toggle);
    }
});

export default class PipaChargeLimit extends Extension {
    enable() {
        this._indicator = new ChargeIndicator();
        const t = this._indicator.toggle;
        t.checked = readLimit() < 100;
        t.connect('notify::checked', () => writeLimit(t.checked ? LIMIT : 100));
        Main.panel.statusArea.quickSettings.addExternalIndicator(this._indicator);
    }

    disable() {
        this._indicator?.quickSettingsItems.forEach(i => i.destroy());
        this._indicator?.destroy();
        this._indicator = null;
    }
}
