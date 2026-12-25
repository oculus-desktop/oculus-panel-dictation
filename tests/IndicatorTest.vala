// The indicator and its popover, following a stand-in for Myna on the session bus

[DBus (name = "com.canonical.Myna.Dictation")]
public class FakeMyna : Object {
    [DBus (visible = false)]
    public int toggles = 0;
    [DBus (visible = false)]
    public int clients = 0;

    public string state { owned get; set; default = "idle"; }
    public string status_message { owned get; set; default = ""; }
    [DBus (name = "AudioRms")]
    public double audio_rms { get; set; default = 0; }
    public string last_error { owned get; set; default = ""; }

    public void toggle () throws DBusError, IOError {
        AtomicInt.inc (ref toggles);
    }

    public uint register_client () throws DBusError, IOError {
        AtomicInt.inc (ref clients);
        return 1;
    }
}

// Myna answers on its own thread, because the program calls it synchronously
class Daemon {
    public FakeMyna myna = new FakeMyna ();
    private MainContext context = new MainContext ();
    private MainLoop loop;
    private DBusConnection connection;
    private Thread<void> thread;

    public Daemon () {
        loop = new MainLoop (context);
        var ready = new AsyncQueue<string> ();
        thread = new Thread<void> ("myna", () => {
            context.push_thread_default ();
            try {
                connection = new DBusConnection.for_address_sync (
                    BusType.SESSION.get_address_sync (),
                    DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION
                );
                connection.register_object (Dictation.Service.OBJECT_PATH, myna);
                connection.call_sync (
                    "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                    new Variant ("(su)", Dictation.Service.BUS_NAME, 0), null, DBusCallFlags.NONE, -1
                );
            } catch (Error e) {
                error (e.message);
            }
            ready.push ("ready");
            loop.run ();
            context.pop_thread_default ();
        });
        ready.pop ();
    }

    // Publishes a change the way Myna does, from its own thread
    public void publish (string state, string message = "", double rms = 0) {
        var source = new IdleSource ();
        source.set_callback (() => {
            myna.state = state;
            myna.status_message = message;
            myna.audio_rms = rms;
            var changed = new VariantBuilder (VariantType.VARDICT);
            changed.add ("{sv}", "State", new Variant.string (state));
            changed.add ("{sv}", "StatusMessage", new Variant.string (message));
            changed.add ("{sv}", "AudioRms", new Variant.double (rms));
            try {
                connection.emit_signal (
                    null, Dictation.Service.OBJECT_PATH, "org.freedesktop.DBus.Properties", "PropertiesChanged",
                    new Variant ("(sa{sv}as)", Dictation.Service.BUS_NAME, changed, null)
                );
            } catch (Error e) {
                error (e.message);
            }
            return Source.REMOVE;
        });
        source.attach (context);
    }

    public void quit () {
        try {
            connection.close_sync ();
        } catch (Error e) {
            error (e.message);
        }
        loop.quit ();
        thread.join ();
    }
}

delegate bool Condition ();

static void wait_for (Condition condition) {
    var deadline = get_monotonic_time () + 5 * TimeSpan.SECOND;
    while (!condition ()) {
        assert_true (get_monotonic_time () < deadline);
        if (!MainContext.default ().iteration (false)) {
            Thread.usleep (1000);
        }
    }
}

static Gtk.Widget? find (Gtk.Widget root, Type type) {
    if (root.get_type ().is_a (type)) {
        return root;
    }

    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find (child, type);
        if (found != null) {
            return found;
        }
    }

    return null;
}

static void state_texts () {
    assert_cmpstr (Dictation.Widgets.PopoverWidget.state_text ("idle", ""), EQ, "Dictation is ready");
    assert_cmpstr (Dictation.Widgets.PopoverWidget.state_text ("loading", ""), EQ, "Loading the speech model…");
    assert_cmpstr (Dictation.Widgets.PopoverWidget.state_text ("transcribing", ""), EQ, "Transcribing…");
    assert_cmpstr (Dictation.Widgets.PopoverWidget.state_text ("finalizing", ""), EQ, "Finishing…");
    assert_cmpstr (Dictation.Widgets.PopoverWidget.state_text ("error", "No microphone"), EQ, "No microphone");
    assert_cmpstr (Dictation.Widgets.PopoverWidget.state_text ("notice", ""), EQ, "Dictation had a problem");
}

static void follows_the_daemon () {
    var indicator = new Dictation.Indicator ();
    var icon = (Gtk.Image) indicator.get_display_widget ();
    var popover = (Dictation.Widgets.PopoverWidget) indicator.get_widget ();
    var label = (Gtk.Label) find (popover, typeof (Gtk.Label));
    var level = (Gtk.LevelBar) find (popover, typeof (Gtk.LevelBar));
    var button = (Gtk.Button) find (popover, typeof (Gtk.Button));
    int closed = 0;
    popover.close_requested.connect (() => closed++);

    assert_false (indicator.visible);

    var daemon = new Daemon ();
    wait_for (() => indicator.visible);
    assert_cmpint (AtomicInt.get (ref daemon.myna.clients), EQ, 1);
    assert_cmpstr (button.label, EQ, "Start Dictation");
    assert_true (button.has_css_class (Granite.CssClass.SUGGESTED));

    daemon.publish ("recording", "", 0.1);
    wait_for (() => label.label == "Listening…");
    assert_true (level.visible);
    assert_cmpfloat_with_epsilon (level.value, 0.6, 0.001);
    assert_true (icon.has_css_class (Granite.CssClass.ERROR));
    assert_cmpstr (icon.tooltip_text, EQ, "Listening…");
    assert_cmpstr (((ThemedIcon) icon.gicon).names[0], EQ, "audio-input-microphone-high-symbolic");
    assert_cmpstr (button.label, EQ, "Stop Dictation");
    assert_false (button.has_css_class (Granite.CssClass.SUGGESTED));

    // Loud speech stays on the scale
    daemon.publish ("recording", "", 0.9);
    wait_for (() => level.value == 1.0);

    daemon.publish ("transcribing");
    wait_for (() => label.label == "Transcribing…");
    assert_false (level.visible);
    assert_false (button.sensitive);
    assert_false (icon.has_css_class (Granite.CssClass.ERROR));
    assert_cmpstr (((ThemedIcon) icon.gicon).names[0], EQ, "audio-input-microphone-medium-symbolic");

    daemon.publish ("error", "No microphone");
    wait_for (() => label.label == "No microphone");
    assert_cmpstr (((ThemedIcon) icon.gicon).names[0], EQ, "microphone-sensitivity-muted-symbolic");
    assert_true (button.sensitive);

    daemon.publish ("idle");
    wait_for (() => label.label == "Dictation is ready");
    assert_cmpstr (((ThemedIcon) icon.gicon).names[0], EQ, "audio-input-microphone-low-symbolic");

    button.clicked ();
    assert_cmpint (closed, EQ, 1);
    wait_for (() => AtomicInt.get (ref daemon.myna.toggles) == 1);

    daemon.publish ("recording", "", 0.1);
    wait_for (() => level.visible);
    daemon.quit ();
    wait_for (() => !indicator.visible);
    assert_cmpstr (label.label, EQ, "Dictation is ready");
    assert_false (level.visible);
}

static void settings_link () {
    var popover = new Dictation.Widgets.PopoverWidget ();
    int closed = 0;
    popover.close_requested.connect (() => closed++);

    var log = Environment.get_variable ("MYNA_TEST_LAUNCH_LOG");
    FileUtils.unlink (log);
    var item = (Wingpanel.PopoverMenuItem) find (popover, typeof (Wingpanel.PopoverMenuItem));
    item.clicked ();
    assert_cmpint (closed, EQ, 1);

    string contents = "";
    wait_for (() => {
        try {
            return FileUtils.get_contents (log, out contents) && contents.has_suffix ("\n");
        } catch (FileError e) {
            return false;
        }
    });
    assert_cmpstr (contents, EQ, "settings://input/keyboard/dictation\n");
}

static void only_in_the_session () {
    var module = Module.open (null, ModuleFlags.LAZY);
    assert_null (get_indicator (module, Wingpanel.ServerType.GREETER));
    assert_nonnull (get_indicator (module, Wingpanel.ServerType.SESSION));
}

// A handler for settings:// links that only writes down what it was asked to open
static void fake_settings_app () throws Error {
    var apps = Path.build_filename (Environment.get_variable ("XDG_DATA_HOME"), "applications");
    DirUtils.create_with_parents (apps, 0700);
    var script = Path.build_filename (apps, "fake-settings.sh");
    FileUtils.set_contents (script, "#!/bin/sh\necho \"$1\" > \"$MYNA_TEST_LAUNCH_LOG\"\n");
    FileUtils.chmod (script, 0700);
    FileUtils.set_contents (
        Path.build_filename (apps, "fake-settings.desktop"),
        "[Desktop Entry]\nType=Application\nName=Fake Settings\nExec=\"%s\" %%u\nMimeType=x-scheme-handler/settings;\n"
            .printf (script)
    );
    FileUtils.set_contents (
        Path.build_filename (apps, "mimeapps.list"),
        "[Default Applications]\nx-scheme-handler/settings=fake-settings.desktop\n"
    );
}

public static int main (string[] args) {
    try {
        fake_settings_app ();
    } catch (Error e) {
        error (e.message);
    }

    if (!Gtk.init_check ()) {
        return 77;
    }

    Test.init (ref args);
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
    Granite.init ();
    Test.add_func ("/popover/state-texts", state_texts);
    Test.add_func ("/indicator/follows-daemon", follows_the_daemon);
    Test.add_func ("/popover/settings-link", settings_link);
    Test.add_func ("/indicator/session-only", only_in_the_session);
    return Test.run ();
}
