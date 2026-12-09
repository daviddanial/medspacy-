# Web app output

The API serves the Flutter web build from `current/` at `/app/`.

Build it with:

```bash
cd ../app
bash scripts/build-web.sh bet ../deploy/web-app/current
```

The generated files are intentionally not committed. Create the folder before starting the stack:

```bash
mkdir -p deploy/web-app/current
```

See `WEB_APP.md` for iPhone installation and the driver GPS limitation.
