# Build PaperRail from source

Install the Xcode command-line tools and Python 3, then run this from the repository root.

```sh
zsh Scripts/build_app.sh
```

The build produces an ad hoc signed universal app and disk image in `dist/`. Pass `--skip-dmg` to build just the app. Lua is compiled from the sources in `Vendor/Lua`.
