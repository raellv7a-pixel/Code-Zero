# rashin-app

`rashin-app` is the native GTK3 host for X-IA. It renders the same Svelte
interface that the `ryoku-rashin` daemon serves to the loopback dashboard.
The UI itself lives in `ryoku/rashin/web`; this directory contains only the
desktop host.

The host reads `port` from `$XDG_CONFIG_HOME/ryoku/rashin.json`, falling back
to port 3600, and opens `http://127.0.0.1:<port>/#/agent`. While the daemon is
unavailable it shows an inline X-IA boot page and probes `/api/ping` every
500 milliseconds. A later failed page load returns to that page and resumes
probing.

`GtkApplication` owns the `dev.ryoku.rashin` application ID. Launching
`rashin-app` again presents the existing window instead of creating another.
The window size is stored in
`$XDG_STATE_HOME/ryoku/rashin-app.json`. Ctrl+R reloads the console and Ctrl+Q
closes it.

## Build

```sh
cmake -S ryoku/rashin/app -B /tmp/rashin-app-build -G Ninja
cmake --build /tmp/rashin-app-build
```

The build requires CMake, Ninja, pkg-config, GTK3, and WebKit2GTK 4.1. The
result is `/tmp/rashin-app-build/rashin-app`.
