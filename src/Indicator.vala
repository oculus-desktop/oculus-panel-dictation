/*
 * SPDX-License-Identifier: GPL-2.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

/**
 * Panel indicator for dictation (Myna). Shown while the Myna daemon runs, which is while dictation is turned on in
 * System Settings.
 */
public class Dictation.Indicator : Wingpanel.Indicator {
    private Gtk.Image? icon = null;
    private Widgets.PopoverWidget? popover_widget = null;
    private unowned Service service;

    public Indicator () {
        GLib.Intl.bindtextdomain (GETTEXT_PACKAGE, LOCALEDIR);
        GLib.Intl.bind_textdomain_codeset (GETTEXT_PACKAGE, "UTF-8");

        Object (code_name: "dictation");
    }

    construct {
        service = Service.get_default ();
        service.notify["running"].connect (() => visible = service.running);
        service.notify["state"].connect (update_icon);
        visible = service.running;
    }

    public override Gtk.Widget get_display_widget () {
        if (icon == null) {
            icon = new Gtk.Image () {
                pixel_size = 24
            };
            update_icon ();
        }
        return icon;
    }

    public override Gtk.Widget? get_widget () {
        if (popover_widget == null) {
            popover_widget = new Widgets.PopoverWidget ();
            popover_widget.close_requested.connect (() => close ());
        }
        return popover_widget;
    }

    public override void opened () {}

    public override void closed () {}

    private void update_icon () {
        if (icon == null) {
            return;
        }

        var state = service.state;
        string[] names;
        switch (state) {
            case "recording":
                names = { "audio-input-microphone-high-symbolic", "audio-input-microphone-symbolic" };
                break;
            case "loading":
            case "transcribing":
            case "finalizing":
                names = { "audio-input-microphone-medium-symbolic", "audio-input-microphone-symbolic" };
                break;
            case "error":
            case "notice":
                names = { "microphone-sensitivity-muted-symbolic", "audio-input-microphone-symbolic" };
                break;
            default:
                names = { "audio-input-microphone-low-symbolic", "audio-input-microphone-symbolic" };
                break;
        }
        icon.gicon = new ThemedIcon.from_names (names);

        if (state == "recording") {
            icon.add_css_class (Granite.CssClass.ERROR);
        } else {
            icon.remove_css_class (Granite.CssClass.ERROR);
        }

        icon.tooltip_text = Widgets.PopoverWidget.state_text (state, service.status_message);
    }
}

public Wingpanel.Indicator? get_indicator (Module module, Wingpanel.ServerType server_type) {
    debug ("Activating Dictation Indicator");

    if (server_type != Wingpanel.ServerType.SESSION) {
        debug ("Wingpanel is not in session, not loading dictation");
        return null;
    }

    return new Dictation.Indicator ();
}
