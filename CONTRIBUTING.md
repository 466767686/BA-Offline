# Contributing

Thanks for taking the time to improve Schale GM Toolkit.

## Bug reports

Please include:

- The module version shown in **LSPosed Manager** (for example `v1.0.14`)
- The Blue Archive client version (`1.75.479435` unless stated otherwise)
- Device model, Android version and kernel/root stack (KernelSU, Magisk, ...)
- The relevant log from inside the game's private `files/` directory:
  - `ba_hook.log` for hook/initialization problems
  - `ba_gm_ui.log` for AnimeGamesProxy dialog detection
- A screenshot if the problem is visual

Please keep logs to the relevant sections and remove any personal information
before posting.

## Pull requests

- Keep changes focused and describe the reason in the PR template.
- For native/Java code, make sure `module/build.sh` still produces an APK.
- For server patches, regenerate `patches/shittim-server.patch` from the modified
  Shittim-Server tree (`git diff` in that checkout) and mention the upstream
  commit it applies to (`4a5c56f`).
- Do not commit game data, game APKs, captured CDN responses, databases or
  account identifiers. See `.gitignore` for the exclusions.

## Development notes

- Build requirements and module layout are documented in
  [`module/README.md`](module/README.md).
- The server-side reference setup is documented in
  [`docs/SERVER_SETUP.md`](docs/SERVER_SETUP.md).
- The JP 1.75 client is the only validated target so far.
