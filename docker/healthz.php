<?php
// Always-200 health endpoint for Kamal's proxy health check
// (proxy.healthcheck.path in config/deploy.yml). It lives in the
// docroot so it answers at /healthz.php even before WordPress has been
// installed, which is what lets the very first deploy go green.
//
// Deliberately does NOT bootstrap WordPress or touch the database — it
// only proves the PHP/Apache container is up and serving.
http_response_code(200);
header('Content-Type: text/plain');
echo "ok\n";
