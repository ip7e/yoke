// Yoke has no config file. This is the whole config, except the bindings from injectYokeBindingsIntoConfig
let minimalConfigToml = """
    config-version = 2
    after-startup-command = []
    enable-normalization-flatten-containers = true
    enable-normalization-opposite-orientation-for-nested-containers = true
    default-root-container-layout = 'tiles'
    default-root-container-orientation = 'auto'
    key-mapping.preset = 'qwerty'
    accordion-padding = 30

    [[on-window-detected]]
    if = 'true'
    run = ['layout floating']

    [gaps]
    inner.horizontal = 10
    inner.vertical = 10
    outer.left = 10
    outer.bottom = 10
    outer.top = 10
    outer.right = 10

    [mode.main.binding]

    [mode.yoke.binding]
    """
