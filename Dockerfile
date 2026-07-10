# fceruti.com WordPress image — a thin wrapper over the official
# WordPress (Apache + mod_php) image. Same "thin wrapper built from
# ./Dockerfile so Kamal's build → push → tag-with-SHA flow works"
# pattern as stupendous_static / stupendous_ops.
#
# What we add on top of the stock image:
#   * sane PHP upload/memory limits (stock defaults are tiny: 2M uploads)
#   * wp-cli, for `bin/kamal wp ...` and content imports
#   * mariadb-client, so mysqldump-style ops work from the app container
#   * healthz.php in the docroot so Kamal's proxy health check is green
#     on the very first deploy (before WordPress is even installed)
#   * a ServerName, to silence Apache's FQDN warning
#
# NOTE: /var/www/html is a bind-mount volume at runtime (see
# deploy.yml). On the FIRST boot the entrypoint copies everything baked
# here — including healthz.php — into the empty volume, and it persists.
# Files added to the image *after* the volume is populated are NOT
# copied in automatically; see README "Gotchas" if you need to refresh
# baked files.

FROM wordpress:php8.3-apache

# --- Extra OS tooling ---------------------------------------------------
# The php:*-apache base (Debian) ships libcurl for the PHP extension but
# not the curl CLI, and no DB client. wp-cli needs `less` for paged output.
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        ca-certificates curl less default-mysql-client; \
    rm -rf /var/lib/apt/lists/*

# --- PHP runtime tuning -------------------------------------------------
COPY docker/uploads.ini /usr/local/etc/php/conf.d/uploads.ini

# --- Apache: silence "could not reliably determine the server's FQDN" --
RUN printf 'ServerName localhost\n' > /etc/apache2/conf-available/servername.conf \
    && a2enconf servername

# --- wp-cli -------------------------------------------------------------
RUN set -eux; \
    curl -fsSL -o /usr/local/bin/wp \
        https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar; \
    chmod +x /usr/local/bin/wp; \
    wp --allow-root --version

# --- Always-200 health endpoint ----------------------------------------
# Served from OUTSIDE /var/www/html. The official image copies WordPress
# from /usr/src/wordpress over /var/www/html at boot, and our deploy
# bind-mounts a volume there — so anything COPY'd into /var/www/html is
# shadowed at runtime. Instead we drop the file in /var/www (never
# shadowed) and Apache-alias the URL to it; the global PHP handler still
# executes it. This keeps the proxy health check green regardless of
# WordPress install state or what's mounted.
COPY docker/healthz.php /var/www/healthz.php
COPY docker/healthz.conf /etc/apache2/conf-available/healthz.conf
RUN a2enconf healthz

# Stock image's ENTRYPOINT (docker-entrypoint.sh) + CMD
# (apache2-foreground) are inherited unchanged.
