import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as KeyboardUI from 'resource:///org/gnome/shell/ui/keyboard.js';

// Обычные текстовые поля получают ту же «расширенную» раскладку, что и
// терминал: с Ctrl, Alt, Tab и стрелками. Без неё в Telegram и прочих
// приложениях не нажать Ctrl+V, чтобы вставить картинку из буфера.
// Пароли, цифры, телефон, почта и адреса остаются на своих раскладках.
const P = Clutter.InputContentPurpose;
const EXTENDED_FOR = new Set([P.NORMAL, P.ALPHA, P.NAME]);

export default class PipaOskRu extends Extension {
    enable() {
        this._res = Gio.Resource.load(`${this.path}/osk-extra.gresource`);
        Gio.resources_register(this._res);

        const proto = KeyboardUI.Keyboard.prototype;
        this._origUpdateLayout = proto._updateLayout;
        const orig = this._origUpdateLayout;
        proto._updateLayout = function (groupName, purpose) {
            return orig.call(this, groupName,
                EXTENDED_FOR.has(purpose) ? P.TERMINAL : purpose);
        };
    }

    disable() {
        if (this._origUpdateLayout) {
            KeyboardUI.Keyboard.prototype._updateLayout = this._origUpdateLayout;
            this._origUpdateLayout = null;
        }
        Gio.resources_unregister(this._res);
        this._res = null;
    }
}
