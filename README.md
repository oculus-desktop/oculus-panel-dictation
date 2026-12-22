# Wingpanel Dictation Indicator

Shows the state of dictation ([Myna](https://github.com/canonical/myna)) in the Oculus Desktop panel. It follows
`com.canonical.Myna.Dictation` on the session bus: state, status message and input level, with a button to start or
stop and a link to System Settings → Keyboard → Dictation. It appears only while the Myna daemon is running, and
registers as a client so Myna does not fall back to desktop notifications.

    meson setup build && ninja -C build
