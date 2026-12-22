/*
 * SPDX-License-Identifier: GPL-2.0-or-later
 * SPDX-FileCopyrightText: 2026 Oculus Desktop Project
 */

[DBus (name = "com.canonical.Myna.Dictation")]
public interface Dictation.Daemon : Object {
    public abstract void toggle () throws DBusError, IOError;
    public abstract uint register_client () throws DBusError, IOError;
    public abstract string state { owned get; }
    public abstract string status_message { owned get; }
    public abstract double audio_rms { get; }
    public abstract string last_error { owned get; }
}

/**
 * Follows the Myna daemon on the session bus. `running` is true while it owns the name; the other properties mirror
 * its published state (never any transcript text: the interface carries none).
 */
public class Dictation.Service : Object {
    public const string BUS_NAME = "com.canonical.Myna.Dictation";
    public const string OBJECT_PATH = "/com/canonical/Myna/Dictation";

    public bool running { get; private set; default = false; }
    // idle, loading, recording, transcribing, finalizing, notice or error
    public string state { get; private set; default = "idle"; }
    public string status_message { get; private set; default = ""; }
    public double level { get; private set; default = 0; }

    private Daemon? daemon = null;
    private uint watch_id = 0;

    private static Service? instance = null;
    public static unowned Service get_default () {
        if (instance == null) {
            instance = new Service ();
        }
        return instance;
    }

    construct {
        watch_id = Bus.watch_name (BusType.SESSION, BUS_NAME, BusNameWatcherFlags.NONE, on_appeared, on_vanished);
    }

    private void on_appeared (DBusConnection connection, string name, string owner) {
        attach.begin (connection);
    }

    private async void attach (DBusConnection connection) {
        try {
            daemon = yield connection.get_proxy<Daemon> (BUS_NAME, OBJECT_PATH, DBusProxyFlags.NONE);
            // A registered client tells Myna that something else shows its state, so it does not fall back to notifications
            daemon.register_client ();
            ((DBusProxy) daemon).g_properties_changed.connect (() => read ());
            read ();
            running = true;
        } catch (Error e) {
            warning ("Could not reach the dictation daemon: %s", e.message);
            daemon = null;
            running = false;
        }
    }

    private void on_vanished (DBusConnection connection, string name) {
        daemon = null;
        running = false;
        state = "idle";
        status_message = "";
        level = 0;
    }

    private void read () {
        if (daemon == null) {
            return;
        }
        state = daemon.state;
        status_message = daemon.status_message;
        level = daemon.audio_rms;
    }

    public async void toggle () {
        if (daemon == null) {
            return;
        }
        try {
            daemon.toggle ();
        } catch (Error e) {
            warning ("Could not toggle dictation: %s", e.message);
        }
    }
}
