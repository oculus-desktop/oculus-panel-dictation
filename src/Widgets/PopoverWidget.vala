/*
 * SPDX-License-Identifier: GPL-2.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

public class Dictation.Widgets.PopoverWidget : Gtk.Box {
    public signal void close_requested ();

    private Gtk.Label state_label;
    private Gtk.LevelBar level_bar;
    private Gtk.Button toggle_button;
    private unowned Service service;

    construct {
        service = Service.get_default ();

        state_label = new Gtk.Label ("") {
            halign = START,
            wrap = true,
            xalign = 0,
            max_width_chars = 32
        };
        state_label.add_css_class (Granite.STYLE_CLASS_H4_LABEL);

        level_bar = new Gtk.LevelBar.for_interval (0, 1) {
            visible = false
        };

        toggle_button = new Gtk.Button ();
        toggle_button.clicked.connect (() => {
            service.toggle.begin ();
            close_requested ();
        });

        // The standard row, as the sound, power and bluetooth indicators use, so it highlights on hover and press
        var settings_button = new Wingpanel.PopoverMenuItem () {
            text = _("Dictation Settings…"),
            margin_bottom = 3
        };
        settings_button.clicked.connect (() => {
            try {
                AppInfo.launch_default_for_uri ("settings://input/keyboard/dictation", null);
            } catch (Error e) {
                warning ("Could not open the dictation settings: %s", e.message);
            }
            close_requested ();
        });

        var content = new Gtk.Box (VERTICAL, 6) {
            margin_start = 12,
            margin_end = 12
        };
        content.append (state_label);
        content.append (level_bar);
        content.append (toggle_button);

        orientation = VERTICAL;
        spacing = 6;
        margin_top = 12;
        margin_bottom = 0;
        width_request = 240;
        append (content);
        append (new Gtk.Separator (HORIZONTAL) { margin_top = 3 });
        append (settings_button);

        service.notify.connect (update);
        map.connect (update);
    }

    // Only while shown: a closed popover is brought up to date when it opens
    private void update () {
        if (!get_mapped ()) {
            return;
        }

        var state = service.state;
        state_label.label = state_text (state, service.status_message);

        level_bar.visible = state == "recording";
        // Speech sits low on the 0 to 1 scale; this keeps normal speaking volume in the upper half
        level_bar.value = (service.level * 6).clamp (0, 1);

        var active = state == "loading" || state == "recording" || state == "transcribing" || state == "finalizing";
        toggle_button.label = active ? _("Stop Dictation") : _("Start Dictation");
        toggle_button.sensitive = state != "transcribing" && state != "finalizing";
        if (active) {
            toggle_button.remove_css_class (Granite.CssClass.SUGGESTED);
        } else {
            toggle_button.add_css_class (Granite.CssClass.SUGGESTED);
        }
    }

    public static string state_text (string state, string message) {
        switch (state) {
            case "loading":
                return _("Loading the speech model…");
            case "recording":
                return _("Listening…");
            case "transcribing":
                return _("Transcribing…");
            case "finalizing":
                return _("Finishing…");
            case "notice":
            case "error":
                return message != "" ? message : _("Dictation had a problem");
            default:
                return _("Dictation is ready");
        }
    }
}
