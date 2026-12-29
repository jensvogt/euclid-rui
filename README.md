# Euclid RUI

![Release](https://img.shields.io/github/v/release/jensvogt/euclid-rui)
![Downloads](https://img.shields.io/github/downloads/jensvogt/euclid-rui/total)
![License](https://img.shields.io/github/license/jensvogt/euclid-rui)
![Language](https://img.shields.io/github/languages/top/jensvogt/euclid-rui)
![CI](https://img.shields.io/github/actions/workflow/status/jensvogt/euclid-rui/build-release.yml)

A Qt 6 / QML desktop dashboard for [Euclid](https://github.com/jensvogt/euclid) - the services an
application usually needs a cloud for (queues, topics, object storage, a key/value store, secrets,
identity, DNS, an API gateway), on one machine. Euclid RUI is its graphical front end: the resources
`euclid-cli` manages, browsed and edited in one window.

![Euclid RUI dashboard](docs/images/dashboard.png)

## Modules

| Module | In the navigation | What you can do |
|--------|-------------------|-----------------|
| EAM | Access | Accounts, namespaces, users and user groups; roles, their permissions and grants; access keys; rename users, change e-mail addresses and passwords |
| EAP | Apps | Applications: create, deploy, start/stop/restart, scale, set resource limits, plan and apply infrastructure declarations, job runs, egress limits, live logs and a graph of how applications connect; worker nodes, including draining one |
| EKM | Keys | Encryption keys (create, revoke, tag) and TLS certificates (create, import, export) |
| EKV | Key/Value | Tables, and their items - scan, query by key, put, get and delete |
| ENS | Topics | Topics, subscriptions and their filters, publishing and resending messages, retention and size limits |
| EQS | Queues | Queues, sending and inspecting messages, visibility timeout, delay, retries, dead-letter queues and redrive |
| ESM | Storage | Buckets (versioning, lifecycle, encryption, priority) and objects: upload, download, preview, copy, move, rename, versions, attributes |
| ESS | Secrets | Secrets: create, copy, rename, reveal, rotate and re-key under another EKM key |
| ETS | Transfer | FTP and SFTP transfer servers, plus a built-in FTP/SFTP client to check one end to end |
| EDS | DNS | DNS zones and their records, and test lookups |
| EAG | Gateway | API gateway routes (create, edit, enable/disable) and listeners - administrators only |
| EMM | Modules | The module registry: start, stop, restart, instance and thread counts, backups, export and import - administrators only |

Each module has a status overview plus list and detail pages for its resources, with tags,
copy-to-clipboard identifiers and context-menu actions throughout.

Besides the module pages:

- **Dashboard** - the active account and namespace, CPU and memory, database size and the recent
  activity from the audit trail (EAD). Its System Load tile opens the load of each worker node.
- **Analytics** - traffic and database charts per module and per application pool (EMO metrics).
- **Alerts** - alert rules on any metric, what is firing now, and each rule's history (EMO).
- **Settings** - display and refresh options, date and time format, your access keys, e-mail
  notifications, and backup and restore.

## How it talks to the backend

Euclid exposes a single POST endpoint; the target service and action are selected via
`x-euclid-target` / `x-euclid-action` request headers rather than distinct URLs.
`EuclidBaseClient` owns the shared `QNetworkAccessManager`, the session and the
account/region/namespace state; each module has its own thin client in `client/` (`EamClient`,
`EapClient`, `EqsClient`, ...) that issues its requests through it, so every client rides the same
authenticated session.

- **Signing in** with a user name and password gives a JWT session. Requests can also be signed
  with an EAM access key instead (`RequestSigner`: an RFC 9421 message signature or SigV4, as the
  gateway accepts).
- **Live application logs** come over the gateway's WebSocket (`LogStreamClient`).
- **The ETS "Connect" dialog** (`TransferClient`) speaks FTP itself and SFTP through libssh, the way
  a customer's file-transfer client would.

## Requirements

- Qt 6.8+ (Core, Gui, Network, Svg, Qml, Quick, QuickControls2, QuickDialogs2, WebSockets); releases
  are built against a static Qt 6.11
- CMake 3.16+
- A C++23 compiler
- OpenSSL, for SFTP (optional: without it, or with `-DEUCLID_RUI_SFTP=OFF`, the app builds without
  SFTP). libssh itself is fetched and built by CMake.
- A running Euclid gateway (defaults to `https://localhost:5566/`, self-signed dev cert)

## Building

```bash
cmake -S . -B build -G Ninja -DCMAKE_PREFIX_PATH=/path/to/qt
cmake --build build
```

If `CMAKE_PREFIX_PATH` isn't set, it defaults to `/opt/qt-static` (a statically-linked Qt build).

## Running

```bash
./build/euclid-rui
```

By default the app shows a login dialog, where you choose the gateway (host, port, TLS) and sign in.
To skip it (e.g. for scripting or development), pass credentials on the command line:

```bash
./build/euclid-rui --user admin --password admin --namespace development
```

| Option | Description |
|--------|-------------|
| `-u`, `--user` | Username or email to sign in with |
| `-p`, `--password` | Password to sign in with |
| `-a`, `--account` | Account to work in after signing in; defaults to your home account |
| `-n`, `--namespace` | Namespace to select after signing in; defaults to the first available |

## Releases

Tagged releases are built via GitHub Actions (`.github/workflows/build-release.yml`), which builds
a static Qt from source (cached per OS) and packages `euclid_rui` as a self-contained binary for
Linux (`.deb`/`.rpm`), macOS (`.dmg`), and Windows (a Qt Installer Framework installer) - see the
[releases page](https://github.com/jensvogt/euclid-rui/releases) or [Changelog](CHANGELOG.md).

### Installing via APT (Debian/Ubuntu)

Every release is also published to a signed APT repository, so updates can be picked up with the
regular `apt update`/`apt upgrade` workflow instead of manually downloading a new `.deb` each time:

```bash
curl -fsSL https://jensvogt.github.io/euclid-rui/apt/euclid-rui.gpg.asc \
  | sudo gpg --dearmor -o /usr/share/keyrings/euclid-rui.gpg
echo "deb [signed-by=/usr/share/keyrings/euclid-rui.gpg] https://jensvogt.github.io/euclid-rui/apt stable main" \
  | sudo tee /etc/apt/sources.list.d/euclid-rui.list
sudo apt update
sudo apt install euclid-rui
```

From then on, `sudo apt update && sudo apt upgrade` will pick up new releases.

### Installing on Windows

Download and run the installer (`euclid-rui-<version>-windows.exe`) from the
[releases page](https://github.com/jensvogt/euclid-rui/releases). It's built with the Qt Installer
Framework and points at an online repository, so its bundled maintenance tool (`maintenancetool.exe`,
installed alongside the app) can check for and install new releases without re-downloading the
installer - just run it and choose "Check for updates".

## License

[MPL-2.0](LICENSE), the same license as [Euclid](https://github.com/jensvogt/euclid). Changes to
euclid-rui's own source files stay open; using or building on it puts no obligation on the rest of
your code.
