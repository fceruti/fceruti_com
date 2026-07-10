# fceruti_com

WordPress for **fceruti.com**, deployed with Kamal to the shared
Kimsufi box — same pattern as the sibling Stupendous repos (`macatlas`,
`dotty_web`, `super_barato`, `stupendous_static`, `stupendous_ops`).

It's a "pure Kamal" repo: no application code, just the Kamal config, a
thin Dockerfile over the official `wordpress:php8.3-apache` image, and a
MariaDB accessory. The Kamal proxy already running on the box terminates
TLS and routes by Host header; this deploy just adds another service.

```
fceruti_com/
├─ config/deploy.yml     # Kamal: web service + MariaDB accessory + proxy
├─ Dockerfile            # FROM wordpress:php8.3-apache + tuning, wp-cli, healthz
├─ docker/
│  ├─ uploads.ini        # PHP limits (64M uploads, 256M memory)
│  └─ healthz.php        # always-200 endpoint for the proxy health check
├─ .kamal/secrets        # pulls GHCR PAT + DB passwords from macOS keychain
├─ Gemfile               # just `kamal`
└─ bin/kamal             # binstub
```

## Migration note

This repo is the **sole owner of fceruti.com**. The domain used to be a
Jekyll static site served by `stupendous_static`; that site has been
removed from that repo (its `proxy.hosts`, `Caddyfile` block, and
Dockerfile build stage) and its source archived to
`../archive/fceruti.com`. Because the Kamal proxy maps each hostname to
exactly one service, nothing else must list `fceruti.com` /
`www.fceruti.com`.

> Not yet committed/deployed. `stupendous_static` needs a `bin/kamal
> deploy` to drop the old route, and this repo a `bin/kamal setup` to
> claim it — see below.

## Architecture

- **Web:** one container, the official WordPress image (Apache +
  mod_php) on port 80. The Kamal proxy does TLS and forwards plain HTTP;
  `WORDPRESS_CONFIG_EXTRA` trusts `X-Forwarded-Proto` so WordPress knows
  it's on HTTPS (otherwise you get redirect loops / mixed content).
- **DB:** a MariaDB 11.4 **accessory** on the same box. Not published on
  any host port — the web container reaches it by container name
  (`fceruti_com-db`) over Kamal's shared `kamal` Docker network.
- **State:** two bind mounts under `/data/fceruti_com/` on the host:
  - `html/`  → `/var/www/html`  (WordPress core, wp-content, wp-config.php)
  - `mysql/` → `/var/lib/mysql` (the database)

### Why mount the *whole* `/var/www/html`?

So this behaves like an ordinary WordPress install: plugins and themes
installed from the dashboard, uploads, and core auto-updates all persist
across deploys. The Docker image only **bootstraps the first boot**;
after that the volume is the source of truth, and you update WordPress
from inside the dashboard like everyone else.

Trade-off: the image tag no longer pins the WordPress core version
(the volume shadows it), and `wp-config.php` is frozen after first boot
(see [Gotchas](#gotchas)). If you'd rather have an **immutable,
image-pinned core** (update WP only by rebuilding the image), change the
volume to mount just content:

```yaml
volumes:
  - "/data/fceruti_com/wp-content:/var/www/html/wp-content"
```

…and seed the default themes into that dir once (the entrypoint won't
populate a content-only mount because it sees core already present). For
a personal site, the whole-tree mount is simpler and is the default.

## One-time workstation setup

Assumes Ruby 3.4.5 (see `.ruby-version` / `mise.toml`), Docker, and a
GitHub PAT generator — same as the sibling repos.

### 1. Gems + binstub

```sh
bundle install
bundle binstubs kamal   # (bin/kamal is already committed)
```

### 2. Keychain secrets (three entries)

Interactive form (paste each value at the prompt), matching the sibling
repos:

```sh
security add-generic-password -a "$USER" -s fceruti-com-ghcr-pat  -w   # paste a GHCR PAT
security add-generic-password -a "$USER" -s fceruti-com-db-root   -w   # paste `openssl rand -hex 32`
security add-generic-password -a "$USER" -s fceruti-com-db-pass   -w   # paste `openssl rand -hex 32`
```

Or the **copy-paste version that fills correct values automatically** —
reuses the GHCR token you already use for the other repos and generates
random DB passwords (`-U` makes it safe to re-run; only do so *before*
the DB's first successful boot, otherwise you must wipe
`/data/fceruti_com/mysql`):

```sh
# GHCR PAT — reuse the token already stored for another repo (value never printed)
security add-generic-password -U -a "$USER" -s fceruti-com-ghcr-pat -w \
  "$(security find-generic-password -a "$USER" -s stupendous-static-ghcr-pat -w)"

# DB passwords — fresh random hex (internal, never typed by a human)
security add-generic-password -U -a "$USER" -s fceruti-com-db-root -w "$(openssl rand -hex 32)"
security add-generic-password -U -a "$USER" -s fceruti-com-db-pass -w "$(openssl rand -hex 32)"
```

Verify all three resolve (lengths > 0, never prints values):

```sh
source .kamal/secrets 2>/dev/null
for v in KAMAL_REGISTRY_PASSWORD MARIADB_ROOT_PASSWORD WORDPRESS_DB_PASSWORD MARIADB_PASSWORD; do
  eval "echo \"$v: \${#$v}\""
done
```

### 3. Docker login to GHCR

```sh
source .kamal/secrets
echo "$KAMAL_REGISTRY_PASSWORD" | docker login ghcr.io -u fceruti --password-stdin
```

## First deploy

1. **Release the old route** — in `stupendous_static`, run `bin/kamal
   deploy` so the proxy stops serving the (now-removed) Jekyll
   fceruti.com. Do this *before* step 3 so the proxy has the route free.

2. **DNS** — make sure `fceruti.com` and `www.fceruti.com` A records
   point at `51.161.116.221`, **DNS-only (grey cloud)** on Cloudflare so
   Kamal's proxy can mint the Let's Encrypt certs directly. (They likely
   already do, since the box served the old site.)

3. **Deploy** (boots the MariaDB accessory, builds + pushes the image,
   starts the web container, mints the certs):

   ```sh
   bin/kamal setup
   ```

   The host dirs under `/data/fceruti_com/` are created automatically by
   Docker on first run; the official images' entrypoints run as root and
   set the right internal ownership (www-data / mysql). Unlike the
   Phoenix repos, **do not** chown them to `ubuntu:1000`.

4. **Install WordPress** — open `https://fceruti.com/` and run the
   famous 5-minute install. The health check is already green (it hits
   `/healthz.php`, not the homepage), so the container stays up while you
   click through the wizard.

## Day-two cheat sheet

```sh
bin/kamal deploy            # rebuild image + roll the web container (DB untouched)
bin/kamal logs              # tail Apache/PHP logs
bin/kamal shell             # bash inside the web container
bin/kamal db                # interactive MySQL shell (prompts for root pw)
bin/kamal db-logs           # tail MariaDB logs

# wp-cli (baked into the image). If your Kamal forwards args to aliases:
bin/kamal wp core version
# Otherwise use the explicit form (always works):
bin/kamal app exec --reuse "wp --allow-root plugin list"
```

To change DB env or reboot the database accessory:

```sh
bin/kamal accessory reboot db
```

## Backups

Everything lives in two places, both on the host under
`/data/fceruti_com/`:

```sh
# Database dump (run via the accessory)
bin/kamal accessory exec db "sh -c 'mariadb-dump -uroot -p\"\$MARIADB_ROOT_PASSWORD\" fceruti_com'" > fceruti_com.sql

# Uploads + everything else is just the html/ bind mount:
#   /data/fceruti_com/html/wp-content/uploads
```

Snapshot both together (DB dump + `wp-content`) for a consistent restore.

## Gotchas

- **`WORDPRESS_CONFIG_EXTRA` must be a single line.** The official image
  runs `eval()` on it at runtime (`wp-config-docker.php`), and Kamal
  ships env through a line-based docker `--env-file` that keeps only the
  *first line* of a multi-line value — so a multi-line block silently
  becomes a PHP parse error (500 on every page). Keep it on one line in
  `deploy.yml`.
- **The health endpoint lives outside the volume.** `/var/www/html` is a
  bind-mount volume, and the image populates it from `/usr/src/wordpress`
  at boot — so anything baked into the image *under* `/var/www/html`
  (e.g. a `healthz.php`) is shadowed and never served. `healthz.php` is
  therefore placed at `/var/www/healthz.php` and exposed via an Apache
  alias (`docker/healthz.conf`). Don't move it into the docroot.
- **DB creds + config-extra are read at runtime; salts are baked once.**
  The generated `wp-config.php` reads `WORDPRESS_DB_*` and
  `WORDPRESS_CONFIG_EXTRA` via `getenv_docker()` on every request, so
  changing those in `deploy.yml` takes effect on the next deploy — no
  volume edit needed. The auth salts, by contrast, are written into
  `/data/fceruti_com/html/wp-config.php` at first-boot generation
  (random unless you pin `WORDPRESS_AUTH_KEY` &c.); rotate them by
  editing that file or deleting it to regenerate.
- **Health check path** stays `/healthz.php` (always 200). Don't point
  `proxy.healthcheck.path` at `/` or `/wp-login.php` — both redirect
  before install and would stall the first deploy.

## The old Jekyll site

Archived at `../archive/fceruti.com` (full Jekyll source + last built
`_site/`). Kept for reference / content migration; not deployed by
anything. Delete it once the WordPress site has everything it needs.
