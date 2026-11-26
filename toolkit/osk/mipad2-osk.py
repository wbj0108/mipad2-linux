#!/usr/bin/env python3
"""
Mi Pad 2 全局屏幕键盘 (OSK) —— X11/XFCE 专用。

设计要点
--------
* 自绘 GTK3 界面（大触控键、扁平现代风格），适配 1536x2048 竖屏。
* 窗口 **不夺取输入焦点**(accept-focus=False / focus-on-click=False)，
  因此目标窗口始终保持 X input focus。
* 按键通过 XTEST 注入到焦点窗口（python-xlib），与真实键盘等价，
  所以目标应用里的 fcitx5 中文输入法可以正常组字。
* 托盘图标 + 全局热键 Ctrl+Alt+K 显隐。
"""

import os
import subprocess
import sys

import gi

gi.require_version("Gtk", "3.0")
gi.require_version("AyatanaAppIndicator3", "0.1")
from gi.repository import Gtk, Gdk, GLib, AyatanaAppIndicator3  # noqa: E402
from Xlib import display as xdisplay, X, XK  # noqa: E402
from Xlib.ext import xtest  # noqa: E402

# --------------------------------------------------------------------------- #
# 布局定义
# --------------------------------------------------------------------------- #
# key = (label, keysym_name, shift, kind)
#   kind: 'char' | 'special' | 'action'
# action 名称: 'shift' 'symbols' 'lang' 'hide'

MAIN = [
    [("1", "1", False, "char"), ("2", "2", False, "char"), ("3", "3", False, "char"),
     ("4", "4", False, "char"), ("5", "5", False, "char"), ("6", "6", False, "char"),
     ("7", "7", False, "char"), ("8", "8", False, "char"), ("9", "9", False, "char"),
     ("0", "0", False, "char")],

    [("q", "q", False, "char"), ("w", "w", False, "char"), ("e", "e", False, "char"),
     ("r", "r", False, "char"), ("t", "t", False, "char"), ("y", "y", False, "char"),
     ("u", "u", False, "char"), ("i", "i", False, "char"), ("o", "o", False, "char"),
     ("p", "p", False, "char")],

    [("a", "a", False, "char"), ("s", "s", False, "char"), ("d", "d", False, "char"),
     ("f", "f", False, "char"), ("g", "g", False, "char"), ("h", "h", False, "char"),
     ("j", "j", False, "char"), ("k", "k", False, "char"), ("l", "l", False, "char")],

    [("⇧", None, False, "action:shift"), ("z", "z", False, "char"), ("x", "x", False, "char"),
     ("c", "c", False, "char"), ("v", "v", False, "char"), ("b", "b", False, "char"),
     ("n", "n", False, "char"), ("m", "m", False, "char"),
     ("⌫", "BackSpace", False, "special")],

    [("Ctrl", None, False, "mod:Control_L"), ("Alt", None, False, "mod:Alt_L"),
     ("Tab", "Tab", False, "special"), ("space", "space", False, "special"),
     ("中/EN", None, False, "action:lang"), ("Esc", "Escape", False, "special"),
     ("←", "Left", False, "special"), ("↑", "Up", False, "special"),
     ("↓", "Down", False, "special"), ("→", "Right", False, "special")],
]

SYMBOLS = [
    [("1", "1", False, "char"), ("2", "2", False, "char"), ("3", "3", False, "char"),
     ("4", "4", False, "char"), ("5", "5", False, "char"), ("6", "6", False, "char"),
     ("7", "7", False, "char"), ("8", "8", False, "char"), ("9", "9", False, "char"),
     ("0", "0", False, "char")],

    [("-", "minus", False, "char"), ("/", "slash", False, "char"), (":", "colon", False, "char"),
     (";", "semicolon", False, "char"), ("(", "parenleft", False, "char"),
     (")", "parenright", False, "char"), ("$", "dollar", False, "char"),
     ("&", "ampersand", False, "char"), ("@", "at", False, "char"),
     ("\"", "quotedbl", False, "char")],

    [("_", "underscore", False, "char"), ("+", "plus", False, "char"),
     ("=", "equal", False, "char"), ("{", "braceleft", False, "char"),
     ("}", "braceright", False, "char"), ("[", "bracketleft", False, "char"),
     ("]", "bracketright", False, "char"), ("|", "bar", False, "char"),
     ("\\", "backslash", False, "char"), ("~", "asciitilde", False, "char")],

    [("abc", None, False, "action:symbols"), ("!", "exclam", True, "char"),
     ("@", "at", True, "char"), ("#", "numbersign", True, "char"),
     ("%", "percent", True, "char"), ("^", "asciicircum", True, "char"),
     ("*", "asterisk", True, "char"), ("(", "parenleft", True, "char"),
     (")", "parenright", True, "char"), ("⌫", "BackSpace", False, "special")],

    [("Ctrl", None, False, "mod:Control_L"), ("Alt", None, False, "mod:Alt_L"),
     ("Tab", "Tab", False, "special"), ("space", "space", False, "special"),
     ("中/EN", None, False, "action:lang"), ("Esc", "Escape", False, "special"),
     ("←", "Left", False, "special"), ("↑", "Up", False, "special"),
     ("↓", "Down", False, "special"), ("→", "Right", False, "special")],
]

# --------------------------------------------------------------------------- #
# CSS
# --------------------------------------------------------------------------- #
CSS = b"""
window.osk {
    background-color: #17171c;
}
button.key {
    background-color: #2b2b34;
    color: #f3f3f6;
    border: none;
    border-radius: 16px;
    font-family: "Noto Sans CJK SC", "WenQuanYi Micro Hei", sans-serif;
    font-size: 30px;
    font-weight: 600;
    min-width: 40px;
    min-height: 40px;
}
button.key:hover { background-color: #3a3a46; }
button.key:active, button.key:checked { background-color: #4f8cc9; color: #ffffff; }
button.key.mod { background-color: #232329; font-size: 20px; color: #b9b9c6; }
button.key.special { background-color: #232329; color: #dcdce6; }
button.key.lang { background-color: #3d3d4a; font-size: 22px; }
button.key.hide { background-color: #232329; font-size: 20px; color: #b9b9c6; }
"""


# --------------------------------------------------------------------------- #
# 按键注入
# --------------------------------------------------------------------------- #
class Injector:
    """用 XTEST 把按键送到当前持有输入焦点的窗口。"""

    def __init__(self):
        self.d = xdisplay.Display()
        self._keycode_cache = {}
        self._shift_kc = self.d.keysym_to_keycode(XK.string_to_keysym("Shift_L"))

    def keycode(self, keysym_name):
        if keysym_name not in self._keycode_cache:
            ks = XK.string_to_keysym(keysym_name)
            self._keycode_cache[keysym_name] = self.d.keysym_to_keycode(ks)
        return self._keycode_cache[keysym_name]

    def tap(self, keysym_name, shift=False, ctrl=False, alt=False, super_=False):
        kc = self.keycode(keysym_name)
        if not kc:
            return
        mods = []
        if ctrl:
            mods.append("Control_L")
        if alt:
            mods.append("Alt_L")
        if super_:
            mods.append("Super_L")
        for m in mods:
            xtest.fake_input(self.d, X.KeyPress, self.keycode(m))
        if shift:
            xtest.fake_input(self.d, X.KeyPress, self._shift_kc)
        xtest.fake_input(self.d, X.KeyPress, kc)
        xtest.fake_input(self.d, X.KeyRelease, kc)
        if shift:
            xtest.fake_input(self.d, X.KeyRelease, self._shift_kc)
        for m in reversed(mods):
            xtest.fake_input(self.d, X.KeyRelease, self.keycode(m))
        self.d.sync()


# --------------------------------------------------------------------------- #
# 主窗口
# --------------------------------------------------------------------------- #
class OskWindow(Gtk.Window):
    def __init__(self, injector):
        super().__init__(title="MiPad2 OSK")
        self.injector = injector
        self.layout = MAIN
        self.shift_on = False
        self.modifiers = set()

        self.set_decorated(False)
        self.set_keep_above(True)
        self.set_skip_taskbar_hint(True)
        self.set_skip_pager_hint(True)
        self.set_accept_focus(False)      # 不抢 X input focus
        self.set_focus_on_map(False)
        self.set_type_hint(Gdk.WindowTypeHint.UTILITY)
        self.get_style_context().add_class("osk")

        provider = Gtk.CssProvider()
        provider.load_from_data(CSS)
        Gtk.StyleContext.add_provider_for_screen(
            Gdk.Screen.get_default(), provider,
            Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)

        self.grid = Gtk.Grid()
        self.grid.set_row_homogeneous(True)
        self.grid.set_column_homogeneous(True)
        self.grid.set_row_spacing(8)
        self.grid.set_column_spacing(6)
        self.grid.set_margin_start(8)
        self.grid.set_margin_end(8)
        self.grid.set_margin_top(8)
        self.grid.set_margin_bottom(8)
        self.add(self.grid)

        self._rebuild()

    # ---------------- 布局渲染 ----------------
    def _rebuild(self):
        for child in self.grid.get_children():
            self.grid.remove(child)
        for r, row in enumerate(self.layout):
            for c, key in enumerate(row):
                self.grid.attach(self._make_button(key), c, r, 1, 1)
        self.grid.show_all()

    def place_bottom(self):
        display = Gdk.Display.get_default()
        if display is None:
            return
        monitor = display.get_primary_monitor() or display.get_monitor(0)
        if monitor is None:
            return
        geometry = monitor.get_geometry()
        height = min(640, max(360, geometry.height // 3))
        self.set_default_size(geometry.width, height)
        self.move(geometry.x, geometry.y + geometry.height - height)

    def _make_button(self, key):
        label, keysym, shift, kind = key
        btn = Gtk.Button(label=label)
        btn.set_focus_on_click(False)     # 点击不夺焦点
        btn.get_style_context().add_class("key")
        if kind.startswith("action:"):
            act = kind.split(":", 1)[1]
            if act == "shift":
                btn.get_style_context().add_class("special")
            elif act == "lang":
                btn.get_style_context().add_class("lang")
            elif act == "symbols":
                btn.get_style_context().add_class("special")
            btn.connect("pressed", self._on_action, act)
        elif kind.startswith("mod:"):
            btn.get_style_context().add_class("mod")
            btn.connect("pressed", self._on_mod, kind.split(":", 1)[1])
        elif kind == "special":
            btn.get_style_context().add_class("special")
            btn.connect("pressed", self._on_key, keysym, shift)
            btn.connect("released", self._on_release, keysym)
            btn.connect("clicked", self._on_key_release, keysym)
        else:
            if kind == "char":
                btn.connect("pressed", self._on_char, keysym)
        return btn

    # ---------------- 事件 ----------------
    def _on_char(self, btn, keysym):
        shift = self.shift_on if keysym.isalpha() else False
        self.injector.tap(keysym, shift=shift)

    def _on_key(self, btn, keysym, shift):
        self.injector.tap(keysym, shift=shift)

    def _on_release(self, btn, keysym):
        pass

    def _on_key_release(self, btn, keysym):
        pass

    def _on_mod(self, btn, mod):
        if mod in self.modifiers:
            self.modifiers.discard(mod)
        else:
            self.modifiers.add(mod)
        btn.set_active(mod in self.modifiers)

    def _on_action(self, btn, act):
        if act == "shift":
            self.shift_on = not self.shift_on
            self._rebuild()
        elif act == "symbols":
            self.layout = MAIN if self.layout is SYMBOLS else SYMBOLS
            self.shift_on = False
            self._rebuild()
        elif act == "lang":
            self._toggle_lang()
        elif act == "hide":
            self.hide()

    def _toggle_lang(self):
        """中/英切换：优先 fcitx5-remote，失败则向焦点窗口发 Ctrl+Space。"""
        env = dict(os.environ)
        env.setdefault("DBUS_SESSION_BUS_ADDRESS",
                       "unix:path=/run/user/%d/bus" % os.getuid())
        try:
            r = subprocess.run(["fcitx5-remote", "-t"], env=env,
                               stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL, timeout=3)
            if r.returncode == 0:
                return
        except Exception:
            pass
        self.injector.tap("space", ctrl=True)


# --------------------------------------------------------------------------- #
# 全局热键 (Ctrl+Alt+K)
# --------------------------------------------------------------------------- #
class Hotkey:
    def __init__(self, callback):
        self.callback = callback
        self.d = xdisplay.Display()
        root = self.d.screen().root
        keycode = self.d.keysym_to_keycode(XK.string_to_keysym("k"))
        mask = X.ControlMask | X.Mod1Mask
        self.d.onerror = lambda *a: None
        try:
            root.grab_key(keycode, mask)
        except Exception as e:
            print("hotkey grab failed: %s" % e, file=sys.stderr)
            return
        self.ok = True
        self.d.sync()

    def poll(self):
        if not getattr(self, "ok", False):
            return False
        try:
            while self.d.pending_events():
                ev = self.d.next_event()
                if ev.type == X.KeyPress:
                    self.callback()
                    return True
        except Exception:
            pass
        return False


# --------------------------------------------------------------------------- #
# 托盘图标
# --------------------------------------------------------------------------- #
class Tray:
    def __init__(self, win):
        self.win = win
        self.icon = AyatanaAppIndicator3.Indicator.new(
            "mipad2-osk", "input-keyboard",
            AyatanaAppIndicator3.IndicatorCategory.APPLICATION_STATUS)
        self.icon.set_status(AyatanaAppIndicator3.IndicatorStatus.ACTIVE)
        self.icon.set_title("OSK")
        menu = Gtk.Menu()
        item = Gtk.MenuItem(label="显示/隐藏屏幕键盘")
        item.connect("activate", lambda _i: self._toggle())
        menu.append(item)
        quit_item = Gtk.MenuItem(label="退出")
        quit_item.connect("activate", lambda _i: Gtk.main_quit())
        menu.append(quit_item)
        self.icon.set_menu(menu)

    def _toggle(self):
        if self.win.get_visible():
            self.win.hide()
        else:
            self.win.place_bottom()
            self.win.show_all()


# --------------------------------------------------------------------------- #
def main():
    if not os.environ.get("DISPLAY"):
        print("no DISPLAY", file=sys.stderr)
        return 1

    injector = Injector()
    win = OskWindow(injector)
    win.place_bottom()

    tray = Tray(win)
    hotkey = Hotkey(lambda: (win.hide() if win.get_visible() else win.show_all()))

    def tick():
        if hotkey.poll():
            pass
        return True

    GLib.timeout_add(50, tick)
    win.show_all()
    Gtk.main()
    return 0


if __name__ == "__main__":
    sys.exit(main())
