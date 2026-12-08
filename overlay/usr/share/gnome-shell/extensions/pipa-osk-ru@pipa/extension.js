import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as KeyboardUI from 'resource:///org/gnome/shell/ui/keyboard.js';
import * as InputSourceManager from 'resource:///org/gnome/shell/ui/status/keyboard.js';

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

        // Глобус сразу переключает на следующую раскладку, без меню выбора.
        this._origPopupLanguageMenu = proto._popupLanguageMenu;
        const origPopup = this._origPopupLanguageMenu;
        proto._popupLanguageMenu = function (keyActor) {
            const ism = InputSourceManager.getInputSourceManager();
            const sources = Object.values(ism.inputSources)
                .sort((a, b) => a.index - b.index);
            if (sources.length < 2)
                return origPopup.call(this, keyActor);
            const i = sources.indexOf(ism.currentSource);
            sources[(i + 1) % sources.length].activate(true);
            return undefined;
        };
    }

    disable() {
        if (this._origUpdateLayout) {
            KeyboardUI.Keyboard.prototype._updateLayout = this._origUpdateLayout;
            this._origUpdateLayout = null;
        }
        if (this._origPopupLanguageMenu) {
            KeyboardUI.Keyboard.prototype._popupLanguageMenu = this._origPopupLanguageMenu;
            this._origPopupLanguageMenu = null;
        }
        Gio.resources_unregister(this._res);
        this._res = null;
    }
}
