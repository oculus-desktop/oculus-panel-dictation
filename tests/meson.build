# Built only for `meson test`
src = meson.project_source_root() / 'src'

test_env = environment()
test_env.set('XDG_DATA_HOME', meson.current_build_dir() / 'data-home')
test_env.set('MYNA_TEST_LAUNCH_LOG', meson.current_build_dir() / 'launched')

test('indicator', executable(
        'test-indicator',
        'IndicatorTest.vala',
        'Stall.vala',
        src / 'Indicator.vala',
        src / 'Services' / 'Dictation.vala',
        src / 'Widgets' / 'PopoverWidget.vala',
        config_file,
        dependencies: [
            dependency('glib-2.0'),
            dependency('gio-2.0'),
            dependency('gobject-2.0'),
            dependency('gmodule-2.0'),
            dependency('granite-7'),
            dependency('gtk4'),
            wingpanel_dep
        ],
        build_by_default: false,
    ),
    env: test_env,
)
