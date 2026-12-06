# Build PaperRail from source

Install the Xcode command-line tools and Python 3, then run this from the repository root.

```sh
zsh Scripts/build_app.sh
```

The build produces an ad hoc signed universal app and disk image in `dist/`. Pass `--skip-dmg` to build just the app. Lua is compiled from the sources in `Vendor/Lua`.

## Release

Update `CFBundleShortVersionString` and increment `CFBundleVersion` in
`Resources/Info.plist`. Commit and push the changes, then push a version tag
that matches the app version. For example, for version `1.0.1`:

```sh
git tag -a v1.0.1 -m "PaperRail v1.0.1"
git push origin v1.0.1
```

[GitHub Actions](.github/workflows/release.yml) builds the universal app,
runs the engine tests, verifies the DMG, and publishes it alongside its
SHA-256 checksum. Releases are ad hoc signed.
The hosted runner reports dispatch latency as a benchmark metric while still
checking that every window write completes.
