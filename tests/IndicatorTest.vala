// The indicator and its popover, following a stand-in for Myna on the session bus

[DBus (name = "com.canonical.Myna.Dictation")]
public class FakeMyna : Object {
    [DBus (visible = false)]
    public int toggles = 0;
    [DBus (visible = false)]
    public int clients = 0;
    /* How long each call takes, as when Myna is busy loading its model */
    [DBus (visible = false)]
    public int delay_ms = 0;

    public string state { owned get; set; default = "idle"; }
    public string status_message { owned get; set; default = ""; }
    [DBus (name = "AudioRms")]
    public double audio_rms { get; set; default = 0; }
    public string last_error { owned get; set; default = ""; }

    public void toggle () throws DBusError, IOError {
        Thread.usleep (delay_ms * 1000);
        AtomicInt.inc (ref toggles);
    }

    public uint register_client () throws DBusError, IOError {
        Thread.usleep (delay_ms * 1000);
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

    public Daemon (int delay_ms = 0) {
        myna.delay_ms = delay_ms;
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

    // Gives up the name, as a daemon that quits does, while still answering what it was asked
    public void drop_name () {
        try {
            connection.call_sync (
                "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "ReleaseName",
                new Variant ("(s)", Dictation.Service.BUS_NAME), null, DBusCallFlags.NONE, -1
            );
        } catch (Error e) {
            error (e.message);
        }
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

// The appearance settings Granite asks for at start, which the private bus has nobody else to answer
[DBus (name = "org.freedesktop.portal.Settings")]
public class FakePortal : Object {
    public Variant read (string name_space, string key) throws DBusError, IOError {
        // No preference: a colour out of range for the accent, zero for the rest
        var value = key == "accent-color"
            ? new Variant ("(ddd)", -1.0, -1.0, -1.0)
            : new Variant.uint32 (0);
        return new Variant.variant (value);
    }
}

// Answers on its own thread, because Granite calls it synchronously
static void serve_portal (AsyncQueue<string> ready) {
    var context = new MainContext ();
    context.push_thread_default ();
    try {
        var connection = new DBusConnection.for_address_sync (
            BusType.SESSION.get_address_sync (),
            DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION
        );
        connection.register_object ("/org/freedesktop/portal/desktop", new FakePortal ());
        connection.call_sync (
            "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
            new Variant ("(su)", "org.freedesktop.portal.Desktop", 0), null, DBusCallFlags.NONE, -1
        );
    } catch (Error e) {
        error (e.message);
    }
    ready.push ("ready");
    // Until the process ends
    new MainLoop (context).run ();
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

// Each indicator case gets a daemon to start and an indicator of its own, and leaves the service as it found it: with
// no daemon
static Daemon? fake;
static Dictation.Indicator? indicator;

static void set_up_indicator (void* fixture) {
    indicator = new Dictation.Indicator ();
}

static void start_daemon () {
    fake = new Daemon ();
    wait_for (() => indicator.visible);
}

static void stop_daemon () {
    fake.quit ();
    fake = null;
}

static void tear_down_indicator (void* fixture) {
    if (fake != null) {
        stop_daemon ();
    }
    wait_for (() => !Dictation.Service.get_default ().running);
    indicator = null;
}

static Dictation.Widgets.PopoverWidget? settings_popover;
static string? launch_log;

static void set_up_popover (void* fixture) {
    launch_log = Environment.get_variable ("MYNA_TEST_LAUNCH_LOG");
    FileUtils.unlink (launch_log);
    settings_popover = new Dictation.Widgets.PopoverWidget ();
}

static void tear_down_popover (void* fixture) {
    FileUtils.unlink (launch_log);
    settings_popover = null;
}

static Gtk.Window show (Gtk.Widget widget) {
    var window = new Gtk.Window () { child = widget };
    window.present ();
    wait_for (() => widget.get_mapped ());
    return window;
}

static void pass (uint ms) {
    var until = get_monotonic_time () + ms * TimeSpan.MILLISECOND;
    wait_for (() => get_monotonic_time () > until);
}

// A daemon that answers slowly never holds up the main loop, at sign-in or on the button
static void slow_daemon (void* fixture) {
    var popover = (Dictation.Widgets.PopoverWidget) indicator.get_widget ();
    var window = show (popover);
    var button = (Gtk.Button) find (popover, typeof (Gtk.Button));

    var stall = new Test.Stall ();
    fake = new Daemon (400);
    wait_for (() => indicator.visible);
    button.clicked ();
    wait_for (() => AtomicInt.get (ref fake.myna.toggles) == 1);
    assert_true (stall.finish (50) < Test.Stall.LIMIT_MS);
    window.destroy ();
}

// A daemon that quits while being registered with is not shown when its answer arrives
static void daemon_leaves_while_asked (void* fixture) {
    fake = new Daemon (300);
    pass (100);
    fake.drop_name ();
    pass (600);
    assert_cmpint (AtomicInt.get (ref fake.myna.clients), EQ, 1);
    assert_false (indicator.visible);
    assert_false (Dictation.Service.get_default ().running);
}

// A popover nobody sees is left alone, and is up to date when shown
static void closed_popover_waits (void* fixture) {
    var popover = (Dictation.Widgets.PopoverWidget) indicator.get_widget ();
    var label = (Gtk.Label) find (popover, typeof (Gtk.Label));
    var level = (Gtk.LevelBar) find (popover, typeof (Gtk.LevelBar));
    var service = Dictation.Service.get_default ();

    start_daemon ();
    fake.publish ("recording", "", 0.1);
    wait_for (() => service.state == "recording");
    assert_cmpstr (label.label, EQ, "");
    assert_cmpfloat (level.value, EQ, 0);

    var window = show (popover);
    assert_cmpstr (label.label, EQ, "Listening…");
    assert_cmpfloat_with_epsilon (level.value, 0.6, 0.001);
    window.destroy ();
}

static void follows_the_daemon (void* fixture) {
    var icon = (Gtk.Image) indicator.get_display_widget ();
    var popover = (Dictation.Widgets.PopoverWidget) indicator.get_widget ();
    var label = (Gtk.Label) find (popover, typeof (Gtk.Label));
    var level = (Gtk.LevelBar) find (popover, typeof (Gtk.LevelBar));
    var button = (Gtk.Button) find (popover, typeof (Gtk.Button));
    int closed = 0;
    popover.close_requested.connect (() => closed++);
    var window = show (popover);

    assert_false (indicator.visible);

    start_daemon ();
    assert_cmpint (AtomicInt.get (ref fake.myna.clients), EQ, 1);
    assert_cmpstr (button.label, EQ, "Start Dictation");
    assert_true (button.has_css_class (Granite.CssClass.SUGGESTED));

    fake.publish ("recording", "", 0.1);
    wait_for (() => label.label == "Listening…");
    assert_true (level.visible);
    assert_cmpfloat_with_epsilon (level.value, 0.6, 0.001);
    assert_true (icon.has_css_class (Granite.CssClass.ERROR));
    assert_cmpstr (icon.tooltip_text, EQ, "Listening…");
    assert_cmpstr (((ThemedIcon) icon.gicon).names[0], EQ, "audio-input-microphone-high-symbolic");
    assert_cmpstr (button.label, EQ, "Stop Dictation");
    assert_false (button.has_css_class (Granite.CssClass.SUGGESTED));

    // Loud speech stays on the scale
    fake.publish ("recording", "", 0.9);
    wait_for (() => level.value == 1.0);

    fake.publish ("transcribing");
    wait_for (() => label.label == "Transcribing…");
    assert_false (level.visible);
    assert_false (button.sensitive);
    assert_false (icon.has_css_class (Granite.CssClass.ERROR));
    assert_cmpstr (((ThemedIcon) icon.gicon).names[0], EQ, "audio-input-microphone-medium-symbolic");

    fake.publish ("error", "No microphone");
    wait_for (() => label.label == "No microphone");
    assert_cmpstr (((ThemedIcon) icon.gicon).names[0], EQ, "microphone-sensitivity-muted-symbolic");
    assert_true (button.sensitive);

    fake.publish ("idle");
    wait_for (() => label.label == "Dictation is ready");
    assert_cmpstr (((ThemedIcon) icon.gicon).names[0], EQ, "audio-input-microphone-low-symbolic");

    button.clicked ();
    assert_cmpint (closed, EQ, 1);
    wait_for (() => AtomicInt.get (ref fake.myna.toggles) == 1);

    fake.publish ("recording", "", 0.1);
    wait_for (() => level.visible);
    stop_daemon ();
    wait_for (() => !indicator.visible);
    assert_cmpstr (label.label, EQ, "Dictation is ready");
    assert_false (level.visible);
    window.destroy ();
}

static void settings_link (void* fixture) {
    var popover = settings_popover;
    int closed = 0;
    popover.close_requested.connect (() => closed++);

    var item = (Wingpanel.PopoverMenuItem) find (popover, typeof (Wingpanel.PopoverMenuItem));
    item.clicked ();
    assert_cmpint (closed, EQ, 1);

    string contents = "";
    wait_for (() => {
        try {
            return FileUtils.get_contents (launch_log, out contents) && contents.has_suffix ("\n");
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

static TestDBus bus;

public static int main (string[] args) {
    try {
        fake_settings_app ();
    } catch (Error e) {
        error (e.message);
    }

    // A bus of the test's own, so the stand-in daemon never meets a real one. GTestDBus clears the display and the
    // runtime folder along with the bus address.
    string?[] saved = {};
    string[] keep = { "DISPLAY", "WAYLAND_DISPLAY", "XDG_RUNTIME_DIR" };
    foreach (unowned var name in keep) {
        saved += Environment.get_variable (name);
    }
    // Kept until the process ends: disposing of a TestDBus waits half a minute for the shared connections
    bus = new TestDBus (TestDBusFlags.NONE);
    bus.up ();
    for (int i = 0; i < keep.length; i++) {
        if (saved[i] != null) {
            Environment.set_variable (keep[i], saved[i], true);
        }
    }
    // It doubles as the system bus, so nothing reaches a real one
    Environment.set_variable ("DBUS_SYSTEM_BUS_ADDRESS", bus.get_bus_address (), true);
    var portal_ready = new AsyncQueue<string> ();
    new Thread<void> ("portal", () => serve_portal (portal_ready));
    portal_ready.pop ();

    if (!Gtk.init_check ()) {
        bus.stop ();
        return 77;
    }

    GLib.Test.init (ref args);
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
    Granite.init ();
    GLib.Test.add_func ("/popover/state-texts", state_texts);
    var indicator_suite = new TestSuite ("indicator-with-daemon");
    indicator_suite.add (new TestCase ("follows-daemon", set_up_indicator, follows_the_daemon, tear_down_indicator));
    indicator_suite.add (new TestCase ("closed-popover-waits", set_up_indicator, closed_popover_waits,
                                       tear_down_indicator));
    indicator_suite.add (new TestCase ("slow-daemon", set_up_indicator, slow_daemon, tear_down_indicator));
    indicator_suite.add (new TestCase ("daemon-leaves-while-asked", set_up_indicator, daemon_leaves_while_asked,
                                       tear_down_indicator));
    TestSuite.get_root ().add_suite ((owned) indicator_suite);
    var link_suite = new TestSuite ("popover-links");
    link_suite.add (new TestCase ("settings-link", set_up_popover, settings_link, tear_down_popover));
    TestSuite.get_root ().add_suite ((owned) link_suite);
    GLib.Test.add_func ("/indicator/session-only", only_in_the_session);
    var result = GLib.Test.run ();
    // The shared connections would end the process when the bus goes
    try {
        Bus.get_sync (BusType.SESSION).exit_on_close = false;
        Bus.get_sync (BusType.SYSTEM).exit_on_close = false;
    } catch (IOError e) {
        error ("%s", e.message);
    }
    bus.stop ();
    return result;
}
